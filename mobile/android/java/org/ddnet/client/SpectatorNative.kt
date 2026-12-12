package org.ddnet.client

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.IOException

internal data class SpectatorSettingsSnapshot(
	val frameRate: Int,
	val autoSpectate: Boolean,
	val hideHud: Boolean,
	val vsync: Boolean,
	val revision: Long,
	val skinSource: Int = 0,
	val showFps: Int = 0,
	val nameplates: Int = 1,
	val nameplatesClan: Int = 0,
	val showGuide: Int = 1,
	val showOthers: Int = 0,
	val showOthersAlpha: Int = 40,
	val showChat: Int = 1,
	val showKillfeed: Int = 1,
	val highDetail: Int = 1,
	val showMotd: Int = 1,
	val autoDemoRecord: Int = 1,
	val autoDemoMax: Int = 10,
	val sndVolume: Int = 30,
	val sndVolumeAmbient: Int = 30,
	val sndVolumeEffect: Int = 30,
	val sndVolumeUi: Int = 30,
)

internal data class SpectatorPingSnapshot(
	val state: Int,
	val latencyMs: Int,
)

internal object SpectatorNative {
	const val PING_STATE_PENDING = 0
	const val PING_STATE_READY = 1
	const val PING_STATE_TIMEOUT = 2
	const val PING_STATE_CANCELLED = 3
	const val PING_STATE_FAILED = 4

	const val RCON_STATE_IDLE = 0
	const val RCON_STATE_CONNECTING = 1
	const val RCON_STATE_JOINING = 2
	const val RCON_STATE_READY = 3
	const val RCON_STATE_AUTHENTICATING = 4
	const val RCON_STATE_AUTHENTICATED = 5
	const val RCON_STATE_DISCONNECTED = 6
	const val RCON_STATE_AUTH_FAILED = 7
	const val RCON_STATE_FAILED = 8
	const val RCON_STATE_TIMEOUT = 9

	// Must match QM_SPECTATOR_STATUS_* in spectator_api.h.
	const val STATUS_OK = 0
	const val STATUS_INVALID_ARGUMENT = 1
	const val STATUS_UNSUPPORTED = 2
	const val STATUS_NOT_FOUND = 3
	const val STATUS_BUSY = 4
	const val STATUS_TIMEOUT = 5
	const val STATUS_CANCELLED = 6
	const val STATUS_NETWORK_ERROR = 7
	const val STATUS_INTERNAL_ERROR = 8

	// FriendProfile flag bits from QmSpectatorFriendProfile.
	const val FRIEND_PROFILE_FLAG_HAS_COLOR_BODY = 1
	const val FRIEND_PROFILE_FLAG_HAS_COLOR_FEET = 2

	// Must match QM_SPECTATOR_ABI_VERSION in spectator_api.h.
	private const val EXPECTED_ABI_VERSION = 3

	init {
		System.loadLibrary("DDNet")
	}

	private val handle: Long by lazy {
		// Version handshake: refuse a mismatched native ABI instead of
		// silently driving a handle built for another ABI version.
		check(nativeSpectatorAbiVersion() == EXPECTED_ABI_VERSION) { "spectator ABI 版本不匹配" }
		val value = nativeSpectatorCreate()
		check(value != 0L) { "无法创建 spectator 句柄" }
		value
	}
	private var settingsInitialized = false

	suspend fun lookupPlayer(name: String): String? = withContext(Dispatchers.IO) {
		val bytes = name.toByteArray(Charsets.UTF_8)
		if(bytes.size !in 1..128) return@withContext null
		val result = nativeLookupPlayer(bytes) ?: throw IOException("无法查询 DDNet 官方档案")
		result.toString(Charsets.UTF_8).takeIf(String::isNotEmpty)
	}

	/** Blocking DDStats profile fetch via the C ABI (worker thread). Returns null bytes when the bridge itself fails. */
	suspend fun fetchFriendProfile(name: String): ByteArray? = withContext(Dispatchers.IO) {
		val bytes = name.toByteArray(Charsets.UTF_8)
		if(bytes.size !in 1..128) return@withContext ByteArray(0)
		nativeSpectatorFetchFriendProfile(bytes)
	}

	fun serverBrowserRefresh(): Int = nativeServerBrowserRefresh(handle)

	fun serverBrowserSnapshot(): String? =
		nativeServerBrowserSnapshot(handle)?.toString(Charsets.UTF_8)

	fun replaceFriends(entries: List<FriendEntry>): Int {
		val array = org.json.JSONArray()
		for(entry in entries) {
			array.put(
				org.json.JSONObject()
					.put("name", entry.name)
					.put("clan", entry.clan)
					.put("pinned", entry.pinned)
					.put("note", entry.note)
					.put("category", entry.category),
			)
		}
		return nativeFriendsReplace(handle, array.toString().toByteArray(Charsets.UTF_8))
	}

	fun setLobbyQuery(json: String): Int =
		nativeSpectatorLobbyQuerySet(handle, json.toByteArray(Charsets.UTF_8))

	fun lobbyView(): String? =
		nativeSpectatorLobbyView(handle)?.toString(Charsets.UTF_8)

	@Synchronized
	fun initializeSettings(
		frameRate: Int,
		autoSpectate: Boolean,
		hideHud: Boolean,
		vsync: Boolean,
		playerName: String = "",
		playerClan: String = "",
		skinSource: Int = 0,
		skinUrl: String = "https://skins.ddnet.org/skin/",
		languageFile: String = "",
		backend: String = "",
		gameOptions: IntArray? = null,
	): SpectatorSettingsSnapshot {
		if(!settingsInitialized) {
			check(
				nativeSpectatorSettingsInit(
					handle, frameRate.coerceIn(0, 1000), autoSpectate, hideHud, vsync,
					playerName, playerClan, skinSource, skinUrl, languageFile, backend, gameOptions,
				) == STATUS_OK,
			) { "初始化 spectator 设置失败" }
			settingsInitialized = true
		}
		return settingsSnapshot()
	}

	@Synchronized
	fun commitSettings(frameRate: Int, autoSpectate: Boolean, hideHud: Boolean, vsync: Boolean): SpectatorSettingsSnapshot {
		check(nativeSpectatorSettingsApply(handle, frameRate.coerceIn(0, 1000), autoSpectate, hideHud, vsync) == STATUS_OK) {
			"设置 spectator 参数失败"
		}
		settingsInitialized = true
		return settingsSnapshot()
	}

	@Synchronized
	fun settingsSnapshot(): SpectatorSettingsSnapshot {
		val values = checkNotNull(nativeSpectatorSettingsSnapshot(handle)) { "读取 spectator 设置失败" }
		check(values.size >= 5) { "spectator 设置快照不完整" }
		fun tail(index: Int, default: Int): Int = if(values.size > index) values[index].toInt() else default
		return SpectatorSettingsSnapshot(
			frameRate = values[0].toInt(),
			autoSpectate = values[1] != 0L,
			hideHud = values[2] != 0L,
			vsync = values[3] != 0L,
			revision = values[4],
			skinSource = tail(5, 0),
			showFps = tail(6, 0),
			nameplates = tail(7, 1),
			nameplatesClan = tail(8, 0),
			showGuide = tail(9, 1),
			showOthers = tail(10, 0),
			showOthersAlpha = tail(11, 40),
			showChat = tail(12, 1),
			showKillfeed = tail(13, 1),
			highDetail = tail(14, 1),
			showMotd = tail(15, 1),
			autoDemoRecord = tail(16, 1),
			autoDemoMax = tail(17, 10),
			sndVolume = tail(18, 30),
			sndVolumeAmbient = tail(19, 30),
			sndVolumeEffect = tail(20, 30),
			sndVolumeUi = tail(21, 30),
		)
	}

	fun pingStart(address: String, timeoutMs: Int): Long =
		nativeSpectatorPingStart(handle, address.toByteArray(Charsets.UTF_8), timeoutMs)

	fun pingPoll(request: Long): SpectatorPingSnapshot {
		val values = nativeSpectatorPingPoll(request)
		if(values == null || values.size < 3) {
			return SpectatorPingSnapshot(PING_STATE_FAILED, -1)
		}
		return SpectatorPingSnapshot(values[1], values[2])
	}

	fun pingCancel(request: Long) {
		nativeSpectatorPingCancel(request)
	}

	fun pingDestroy(request: Long) {
		nativeSpectatorPingDestroy(request)
	}

	data class RconSnapshot(
		val state: Int,
		val connected: Boolean,
		val revision: Long,
	)

	data class RconPlayer(
		val id: Int,
		val flags: Int,
		val name: String,
		val address: String,
		val client: String,
		val team: Int? = null,
	)

	fun rconConnect(address: String, timeoutMs: Int = 5_000): Int =
		nativeSpectatorRconConnect(handle, address.toByteArray(Charsets.UTF_8), timeoutMs)

	fun rconAuth(username: String, password: String): Int =
		nativeSpectatorRconAuth(
			handle,
			username.toByteArray(Charsets.UTF_8),
			password.toByteArray(Charsets.UTF_8),
		)

	fun rconExecute(command: String): Int =
		nativeSpectatorRconExecute(handle, command.toByteArray(Charsets.UTF_8))

	fun rconStatus(): Int = nativeSpectatorRconStatus(handle)

	fun rconDisconnect(): Int = nativeSpectatorRconDisconnect(handle)

	fun rconSnapshot(): RconSnapshot? {
		val values = nativeSpectatorRconSnapshot(handle) ?: return null
		if(values.size < 4 || values[0].toInt() != STATUS_OK) {
			return null
		}
		return RconSnapshot(values[1].toInt(), values[2] != 0L, values[3])
	}

	fun rconServerAddress(): String =
		nativeSpectatorRconServerAddress(handle)?.toString(Charsets.UTF_8) ?: ""

	fun rconLastError(): String =
		nativeSpectatorRconLastError(handle)?.toString(Charsets.UTF_8) ?: ""

	fun rconPollLog(maxBytes: Int = 8_192): String =
		nativeSpectatorRconPollLog(handle, maxBytes)?.toString(Charsets.UTF_8) ?: ""

	fun rconPlayers(): List<RconPlayer> =
		(nativeSpectatorRconPlayers(handle)?.toString(Charsets.UTF_8) ?: "")
			.lineSequence()
			.filter { it.isNotBlank() }
			.mapNotNull { line ->
				val parts = line.split('\t', limit = 5)
				if(parts.size < 5) return@mapNotNull null
				RconPlayer(
					id = parts[0].toIntOrNull() ?: return@mapNotNull null,
					flags = parts[1].toIntOrNull() ?: 0,
					name = parts[2],
					address = parts[3],
					client = parts[4],
				)
			}
			.toList()

	fun rconPlayersComplete(): Boolean = nativeSpectatorRconPlayersComplete(handle)

	fun validateSound(data: ByteArray): Int = nativeValidateSound(data)
	fun validateTexture(data: ByteArray, columns: Int, rows: Int, requireRgba: Boolean): Boolean =
		nativeValidateTexture(data, columns, rows, requireRgba)
	fun validateDemo(path: String): Boolean = nativeValidateDemo(path.toByteArray(Charsets.UTF_8))

	private external fun nativeValidateSound(data: ByteArray): Int
	private external fun nativeValidateTexture(data: ByteArray, columns: Int, rows: Int, requireRgba: Boolean): Boolean
	private external fun nativeValidateDemo(path: ByteArray): Boolean
	private external fun nativeSpectatorAbiVersion(): Int
	private external fun nativeSpectatorCreate(): Long
	private external fun nativeLookupPlayer(name: ByteArray): ByteArray?
	private external fun nativeSpectatorFetchFriendProfile(name: ByteArray): ByteArray?
	private external fun nativeServerBrowserRefresh(handle: Long): Int
	private external fun nativeServerBrowserSnapshot(handle: Long): ByteArray?
	private external fun nativeSpectatorLobbyQuerySet(handle: Long, json: ByteArray): Int
	private external fun nativeSpectatorLobbyView(handle: Long): ByteArray?
	private external fun nativeFriendsReplace(handle: Long, json: ByteArray): Int
	private external fun nativeSpectatorDestroy(handle: Long)
	private external fun nativeSpectatorSettingsInit(
		handle: Long,
		frameRate: Int,
		autoSpectate: Boolean,
		hideHud: Boolean,
		vsync: Boolean,
		playerName: String,
		playerClan: String,
		skinSource: Int,
		skinUrl: String,
		languageFile: String,
		backend: String,
		gameOptions: IntArray?,
	): Int
	private external fun nativeSpectatorSettingsApply(
		handle: Long,
		frameRate: Int,
		autoSpectate: Boolean,
		hideHud: Boolean,
		vsync: Boolean,
	): Int
	private external fun nativeSpectatorSettingsSnapshot(handle: Long): LongArray?
	private external fun nativeSpectatorPingStart(handle: Long, address: ByteArray, timeoutMs: Int): Long
	private external fun nativeSpectatorPingPoll(request: Long): IntArray?
	private external fun nativeSpectatorPingCancel(request: Long): Int
	private external fun nativeSpectatorPingDestroy(request: Long)
	private external fun nativeSpectatorRconConnect(handle: Long, address: ByteArray, timeoutMs: Int): Int
	private external fun nativeSpectatorRconAuth(handle: Long, username: ByteArray, password: ByteArray): Int
	private external fun nativeSpectatorRconExecute(handle: Long, command: ByteArray): Int
	private external fun nativeSpectatorRconStatus(handle: Long): Int
	private external fun nativeSpectatorRconDisconnect(handle: Long): Int
	private external fun nativeSpectatorRconSnapshot(handle: Long): LongArray?
	private external fun nativeSpectatorRconServerAddress(handle: Long): ByteArray?
	private external fun nativeSpectatorRconLastError(handle: Long): ByteArray?
	private external fun nativeSpectatorRconPollLog(handle: Long, maxBytes: Int): ByteArray?
	private external fun nativeSpectatorRconPlayers(handle: Long): ByteArray?
	private external fun nativeSpectatorRconPlayersComplete(handle: Long): Boolean
}
