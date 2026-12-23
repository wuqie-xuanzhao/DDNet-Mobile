package org.ddnet.client

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException

internal data class LobbyRevisionSnapshot(
	val serverRevision: Long,
	val pingRevision: Long,
	val loading: Boolean,
)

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
	val autoDemoMax: Int = 20,
	val sndVolume: Int = 30,
	val sndVolumeAmbient: Int = 30,
	val sndVolumeEffect: Int = 30,
	val sndVolumeUi: Int = 30,
	val showHudScore: Int = 0,
)

internal object SpectatorNative {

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

	// RCON player actions; must match QM_SPECTATOR_RCON_ACTION_* in spectator_api.h.
	const val RCON_ACTION_KICK = 1
	const val RCON_ACTION_BAN = 2
	const val RCON_ACTION_MUTE = 3
	const val RCON_ACTION_UNMUTE = 4
	const val RCON_ACTION_MOVE_SPECTATORS = 5

	// FriendProfile flag bits from QmSpectatorFriendProfile.
	const val FRIEND_PROFILE_FLAG_HAS_COLOR_BODY = 1
	const val FRIEND_PROFILE_FLAG_HAS_COLOR_FEET = 2

	// Must match QM_SPECTATOR_ABI_VERSION in spectator_api.h.
	private const val EXPECTED_ABI_VERSION = 6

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
		val result = nativeLookupPlayer(handle, bytes) ?: throw IOException("无法查询 DDNet 官方档案")
		result.toString(Charsets.UTF_8).takeIf(String::isNotEmpty)
	}

	/** Blocking DDStats profile fetch via the C ABI (worker thread). Returns null bytes when the bridge itself fails. */
	suspend fun fetchFriendProfile(name: String): ByteArray? = withContext(Dispatchers.IO) {
		val bytes = name.toByteArray(Charsets.UTF_8)
		if(bytes.size !in 1..128) return@withContext ByteArray(0)
		nativeSpectatorFetchFriendProfile(handle, bytes)
	}

	fun normalizeServerAddress(input: String): String? =
		nativeNormalizeServerAddress(input.toByteArray(Charsets.UTF_8))?.toString(Charsets.UTF_8)?.takeIf(String::isNotEmpty)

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

	fun playerSearch(query: String): String? =
		nativePlayerSearch(handle, query.toByteArray(Charsets.UTF_8))?.toString(Charsets.UTF_8)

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
					playerName.toByteArray(Charsets.UTF_8), playerClan.toByteArray(Charsets.UTF_8),
					skinSource, skinUrl.toByteArray(Charsets.UTF_8),
					languageFile.toByteArray(Charsets.UTF_8), backend.toByteArray(Charsets.UTF_8), gameOptions,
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
			autoDemoMax = tail(17, 20),
			sndVolume = tail(18, 30),
			sndVolumeAmbient = tail(19, 30),
			sndVolumeEffect = tail(20, 30),
			sndVolumeUi = tail(21, 30),
			showHudScore = tail(22, 0),
		)
	}

	fun setCacheDir(cacheDir: File): Int =
		nativeSpectatorSetCacheDir(handle, cacheDir.absolutePath.toByteArray(Charsets.UTF_8))

	fun setUserRoot(userRoot: File): Int =
		nativeSpectatorSetUserRoot(handle, userRoot.absolutePath.toByteArray(Charsets.UTF_8))

	fun resourceRefresh(): Int = nativeResourceRefresh(handle)

	fun resourceCatalog(): String? =
		nativeResourceCatalog(handle)?.toString(Charsets.UTF_8)

	fun resourceCatalogQuery(folder: String, search: String, sort: Int): String? =
		nativeResourceCatalogQuery(
			handle,
			folder.toByteArray(Charsets.UTF_8),
			search.toByteArray(Charsets.UTF_8),
			sort,
		)?.toString(Charsets.UTF_8)

	fun resourceLibrary(): String? =
		nativeResourceLibrary(handle)?.toString(Charsets.UTF_8)

	fun resourceDownload(hash: String): Int =
		nativeResourceDownload(handle, hash.toByteArray(Charsets.UTF_8))

	fun resourceApply(slotIndex: Int, id: String): Int =
		nativeResourceApply(handle, slotIndex, id.toByteArray(Charsets.UTF_8))

	fun resourceClearActive(slotIndex: Int): Int =
		nativeResourceClearActive(handle, slotIndex)

	fun resourceClearPointer(slotIndex: Int): Int =
		nativeResourceClearPointer(handle, slotIndex)

	fun resourceDelete(slotIndex: Int, id: String): Int =
		nativeResourceDelete(handle, slotIndex, id.toByteArray(Charsets.UTF_8))

	// Blocking (validates up to 12/32 MB in C++); call from Dispatchers.IO.
	fun resourceImport(slotIndex: Int, path: File, displayName: String): Int =
		nativeResourceImport(handle, slotIndex, path.absolutePath.toByteArray(Charsets.UTF_8), displayName.toByteArray(Charsets.UTF_8))

	// Blocking network fetch/cache in C++; call from Dispatchers.IO.
	fun resourcePreviewPath(hash: String, url: String): String? =
		nativeResourcePreviewPath(handle, hash.toByteArray(Charsets.UTF_8), url.toByteArray(Charsets.UTF_8))?.toString(Charsets.UTF_8)

	fun lobbyRevision(): LobbyRevisionSnapshot? {
		val values = nativeSpectatorLobbyRevision(handle) ?: return null
		if(values.size < 3) return null
		return LobbyRevisionSnapshot(
			serverRevision = values[0],
			pingRevision = values[1],
			loading = values[2] != 0L,
		)
	}

	fun setPingTargets(addresses: List<String>): Int {
		val encoded = Array(addresses.take(2048).size) { addresses[it].toByteArray(Charsets.UTF_8) }
		return nativeSpectatorSetPingTargets(handle, encoded)
	}

	fun clearPings(): Int = nativeSpectatorClearPings(handle)

	fun resortServers(): Int = nativeSpectatorResortServers(handle)

	fun serverBrowserPings(): String? =
		nativeServerBrowserPings(handle)?.toString(Charsets.UTF_8)

	data class RconPlayer(
		val id: Int,
		val flags: Int,
		val name: String,
		val address: String,
		val client: String,
		val team: Int? = null,
	)

	// 一次拿全的管理视图：状态 + 地址/错误 + 玩家 + complete。
	// 第一行是表头（tab 分隔）：status, state, connected, revision,
	// serverAddress, lastError, playersComplete；其余每行一个玩家
	// （id, flags, name, address, client）。
	data class RconAdminSnapshot(
		val state: Int,
		val connected: Boolean,
		val revision: Long,
		val serverAddress: String,
		val lastError: String,
		val players: List<RconPlayer>,
		val playersComplete: Boolean,
	)

	fun rconNormalizeAddress(input: String): String? =
		nativeSpectatorRconNormalizeAddress(input.toByteArray(Charsets.UTF_8))?.toString(Charsets.UTF_8)?.takeIf(String::isNotEmpty)

	fun rconConnect(address: String, timeoutMs: Int = 5_000, username: String = "", password: String = ""): Int =
		nativeSpectatorRconConnect(
			handle,
			address.toByteArray(Charsets.UTF_8),
			timeoutMs,
			username.toByteArray(Charsets.UTF_8),
			password.toByteArray(Charsets.UTF_8),
		)

	fun rconExecute(command: String): Int =
		nativeSpectatorRconExecute(handle, command.toByteArray(Charsets.UTF_8))

	fun rconPlayerAction(playerId: Int, expectedName: String, action: Int, duration: Int = 0, reason: String = ""): Int =
		nativeSpectatorRconPlayerAction(
			handle,
			playerId,
			expectedName.toByteArray(Charsets.UTF_8),
			action,
			duration,
			reason.toByteArray(Charsets.UTF_8),
		)

	fun rconDisconnect(): Int = nativeSpectatorRconDisconnect(handle)

	fun rconAdminSnapshot(): RconAdminSnapshot? {
		val text = nativeSpectatorRconAdminSnapshot(handle)?.toString(Charsets.UTF_8) ?: return null
		val lines = text.lineSequence().filter { it.isNotEmpty() }.toList()
		if(lines.isEmpty()) return null
		val head = lines[0].split('\t', limit = 7)
		if(head.size < 7 || head[0].toIntOrNull() != STATUS_OK) return null
		val players = lines.drop(1).mapNotNull { line ->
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
		return RconAdminSnapshot(
			state = head[1].toIntOrNull() ?: return null,
			connected = head[2].toIntOrNull() != 0,
			revision = head[3].toLongOrNull() ?: return null,
			serverAddress = head[4],
			lastError = head[5],
			players = players,
			playersComplete = head[6].toIntOrNull() != 0,
		)
	}

	fun rconSnapshotState(): Int = rconAdminSnapshot()?.state ?: -1

	fun rconPollLog(maxBytes: Int = 8_192): String =
		nativeSpectatorRconPollLog(handle, maxBytes)?.toString(Charsets.UTF_8) ?: ""

	// Blocking (zip extract + WavPack decode in C++); call from Dispatchers.IO.
	fun soundPackImport(path: File): Int =
		nativeSoundPackImport(handle, path.absolutePath.toByteArray(Charsets.UTF_8))

	fun soundPackClear(): Int = nativeSoundPackClear(handle)

	fun soundPackActive(): Boolean = nativeSoundPackActive(handle) != 0
	fun validateTexture(data: ByteArray, columns: Int, rows: Int, requireRgba: Boolean): Boolean =
		nativeValidateTexture(data, columns, rows, requireRgba)
	fun validateDemo(path: String): Boolean = nativeValidateDemo(path.toByteArray(Charsets.UTF_8))

	private external fun nativeSoundPackImport(handle: Long, path: ByteArray): Int
	private external fun nativeSoundPackClear(handle: Long): Int
	private external fun nativeSoundPackActive(handle: Long): Int
	private external fun nativeValidateTexture(data: ByteArray, columns: Int, rows: Int, requireRgba: Boolean): Boolean
	private external fun nativeValidateDemo(path: ByteArray): Boolean
	private external fun nativeSpectatorAbiVersion(): Int
	private external fun nativeSpectatorCreate(): Long
	private external fun nativeLookupPlayer(handle: Long, name: ByteArray): ByteArray?
	private external fun nativeSpectatorFetchFriendProfile(handle: Long, name: ByteArray): ByteArray?
	private external fun nativeNormalizeServerAddress(input: ByteArray): ByteArray?
	private external fun nativeServerBrowserRefresh(handle: Long): Int
	private external fun nativeServerBrowserSnapshot(handle: Long): ByteArray?
	private external fun nativeServerBrowserPings(handle: Long): ByteArray?
	private external fun nativeSpectatorLobbyQuerySet(handle: Long, json: ByteArray): Int
	private external fun nativeSpectatorLobbyView(handle: Long): ByteArray?
	private external fun nativePlayerSearch(handle: Long, query: ByteArray): ByteArray?
	private external fun nativeFriendsReplace(handle: Long, json: ByteArray): Int
	private external fun nativeSpectatorDestroy(handle: Long)
	private external fun nativeSpectatorSettingsInit(
		handle: Long,
		frameRate: Int,
		autoSpectate: Boolean,
		hideHud: Boolean,
		vsync: Boolean,
		playerName: ByteArray,
		playerClan: ByteArray,
		skinSource: Int,
		skinUrl: ByteArray,
		languageFile: ByteArray,
		backend: ByteArray,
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
	private external fun nativeSpectatorSetCacheDir(handle: Long, cacheDir: ByteArray): Int
	private external fun nativeSpectatorSetUserRoot(handle: Long, userRoot: ByteArray): Int
	private external fun nativeResourceRefresh(handle: Long): Int
	private external fun nativeResourceCatalog(handle: Long): ByteArray?
	private external fun nativeResourceCatalogQuery(handle: Long, folder: ByteArray, search: ByteArray, sort: Int): ByteArray?
	private external fun nativeResourceLibrary(handle: Long): ByteArray?
	private external fun nativeResourceDownload(handle: Long, hash: ByteArray): Int
	private external fun nativeResourceApply(handle: Long, slot: Int, id: ByteArray): Int
	private external fun nativeResourceClearActive(handle: Long, slot: Int): Int
	private external fun nativeResourceClearPointer(handle: Long, slot: Int): Int
	private external fun nativeResourceDelete(handle: Long, slot: Int, id: ByteArray): Int
	private external fun nativeResourceImport(handle: Long, slot: Int, path: ByteArray, name: ByteArray): Int
	private external fun nativeResourcePreviewPath(handle: Long, hash: ByteArray, url: ByteArray): ByteArray?
	private external fun nativeSpectatorLobbyRevision(handle: Long): LongArray?
	private external fun nativeSpectatorSetPingTargets(handle: Long, addresses: Array<ByteArray>): Int
	private external fun nativeSpectatorClearPings(handle: Long): Int
	private external fun nativeSpectatorResortServers(handle: Long): Int
	private external fun nativeSpectatorRconNormalizeAddress(input: ByteArray): ByteArray?
	private external fun nativeSpectatorRconConnect(handle: Long, address: ByteArray, timeoutMs: Int, username: ByteArray, password: ByteArray): Int
	private external fun nativeSpectatorRconExecute(handle: Long, command: ByteArray): Int
	private external fun nativeSpectatorRconPlayerAction(handle: Long, playerId: Int, expectedName: ByteArray, action: Int, duration: Int, reason: ByteArray): Int
	private external fun nativeSpectatorRconDisconnect(handle: Long): Int
	private external fun nativeSpectatorRconAdminSnapshot(handle: Long): ByteArray?
	private external fun nativeSpectatorRconPollLog(handle: Long, maxBytes: Int): ByteArray?
}
