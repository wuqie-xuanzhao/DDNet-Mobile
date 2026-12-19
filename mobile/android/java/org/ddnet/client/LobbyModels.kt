package org.ddnet.client

import androidx.compose.runtime.Immutable
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.Paint
import android.net.Uri
import android.provider.OpenableColumns
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.Locale
import java.util.Collections

@Immutable
data class ServerClient(
	val name: String,
	val clan: String,
	val skinName: String,
	val country: Int,
	val afk: Boolean,
	val score: Int,
	val colorBody: Int? = null,
	val colorFeet: Int? = null,
)

private val ChinaServerShortNameRegex = Regex("""^DDNet\s+CHN\s*(\d+)\s+(.+?)\s+[-–—]\s+.+$""", RegexOption.IGNORE_CASE)

internal fun shortenChinaServerName(name: String): String {
	if(!name.startsWith("DDNet CHN", ignoreCase = true)) return name
	val match = ChinaServerShortNameRegex.matchEntire(name) ?: return name
	return "CHN ${match.groupValues[1]} ${match.groupValues[2]}"
}

// 与 QmClient 菜单 GetServerbrowserDisplayName 的 Axiom 分支同口径：
// 「Axiom ⌬ 上海 ✦ 困难 - CHN4 钩累死」→「困难 - CHN4 上海」；
// 钩累死/AXRace 是玩法模式不进短名，尾部只保留区段标记，城市取 ✦ 前的词或 Axiom 后的词。
private fun axiomDifficultyKey(name: String): String? {
	val lower = name.lowercase()
	if("ddmax" in lower) {
		return when {
			"easy" in lower -> "DDmaX Easy"
			"next" in lower -> "DDmaX Next"
			"pro" in lower -> "DDmaX Pro"
			"nut" in lower -> "DDmaX Nut"
			else -> "DDmaX"
		}
	}
	return when {
		"oldschool" in lower || "传统" in name -> "Oldschool"
		"novice" in lower || "普通" in name || "简单" in name -> "Novice"
		"moderate" in lower || "中阶" in name -> "Moderate"
		"brutal" in lower || "高阶" in name || "困难" in name -> "Brutal"
		"insane" in lower || "疯狂" in name -> "Insane"
		"dummy" in lower || "分身" in name -> "Dummy"
		"solo" in lower || "单人" in name -> "Solo"
		"event" in lower || "活动" in name -> "活动"
		"极限" in name -> "极限"
		"训练" in name -> "训练"
		"娱乐" in name -> "娱乐"
		else -> null
	}
}

private fun axiomShortType(type: String): String = when(type) {
	"Novice" -> "简单"
	"Moderate" -> "普通"
	"Brutal" -> "困难"
	"Insane" -> "疯狂"
	"Solo" -> "单人"
	"Dummy" -> "分身"
	else -> type
}

private fun axiomAxraceShortType(type: String): String = when(type) {
	"DDmaX Easy" -> "古典 Easy"
	"DDmaX Next" -> "古典 Next"
	"DDmaX Pro" -> "古典 Pro"
	"DDmaX Nut" -> "古典 Nut"
	"DDmaX" -> "古典"
	"Oldschool" -> "传统"
	else -> axiomShortType(type)
}

internal fun shortenServerDisplayName(name: String, gameType: String): String {
	if(!name.contains("Axiom", ignoreCase = true)) return shortenChinaServerName(name)
	var difficulty = axiomDifficultyKey(name) ?: return name
	// Axiom 的「普通」对应 Moderate；旧通用解析会归为 Novice，这里单独修正。
	if("普通" in name && !name.contains("Novice", ignoreCase = true) && !name.contains("简单")) difficulty = "Moderate"
	val dash = name.indexOf(" - ")
	if(dash < 0) return name
	val tail = name.substring(dash + 3).trimStart()
	if(tail.isEmpty()) return name
	val tailFirst = tail.substringBefore(' ')
	val location = axiomLocation(name)
	val shortDifficulty = if(gameType.contains("axrace", ignoreCase = true)) axiomAxraceShortType(difficulty) else axiomShortType(difficulty)
	return if(location != null) "$shortDifficulty - $tailFirst $location" else "$shortDifficulty - $tailFirst"
}

private fun axiomLocation(name: String): String? {
	fun String.isCjkStart(): Boolean = isNotEmpty() && this[0].code in 0x4E00..0x9FFF
	val star = name.indexOf('✦')
	if(star >= 0) {
		var end = star
		while(end > 0 && name[end - 1] == ' ') end--
		var start = end
		while(start > 0 && name[start - 1] != ' ') start--
		val token = name.substring(start, end)
		if(!token.isCjkStart()) return null
		return token.ifEmpty { null }
	}
	val brand = name.indexOf("Axiom", ignoreCase = true)
	if(brand < 0) return null
	val candidate = name.substring(brand + 5).trimStart()
	if(!candidate.isCjkStart()) return null
	return candidate.substringBefore(' ').ifEmpty { null }
}

private val ServerLocationLabels = mapOf(
	"cn" to "中国",
	"hk" to "香港",
	"tw" to "台湾",
	"mo" to "澳门",
	"jp" to "日本",
	"kr" to "韩国",
	"sg" to "新加坡",
	"de" to "德国",
	"fr" to "法国",
	"nl" to "荷兰",
	"fi" to "芬兰",
	"pl" to "波兰",
	"ru" to "俄罗斯",
	"tr" to "土耳其",
	"gb" to "英国",
	"uk" to "英国",
	"us" to "美国",
	"ca" to "加拿大",
	"br" to "巴西",
	"cl" to "智利",
	"ar" to "阿根廷",
	"au" to "澳大利亚",
	"za" to "南非",
	"ua" to "乌克兰",
	"se" to "瑞典",
)

internal fun formatServerLocation(location: String): String {
	val trimmed = location.trim()
	if(trimmed.isEmpty()) return ""
	val rawCode = trimmed.substringAfter(':', trimmed).trim().lowercase(Locale.ROOT)
	if(rawCode.isEmpty()) return ""
	return when(rawCode) {
		"eu" -> "欧洲"
		"as" -> "亚洲"
		"na" -> "北美洲"
		"sa" -> "南美洲"
		"af" -> "非洲"
		"oc" -> "大洋洲"
		else -> countryLabelForCode(rawCode)
	}
}

internal fun countryLabelForCode(code: String): String {
	val normalized = code.trim().lowercase(Locale.ROOT)
	if(normalized.isEmpty()) return ""
	ServerLocationLabels[normalized]?.let { return it }
	if(normalized.length == 2) {
		val display = runCatching {
			Locale.Builder().setRegion(normalized.uppercase(Locale.ROOT)).build()
				.getDisplayCountry(Locale.SIMPLIFIED_CHINESE)
		}.getOrDefault("")
		if(display.isNotBlank() && display != normalized.uppercase(Locale.ROOT)) return display
	}
	return normalized.uppercase(Locale.ROOT)
}

@Immutable
data class ServerInfo(
	val address: String,
	val name: String,
	val mapName: String,
	val gameType: String,
	val communityId: String,
	val location: String,
	val players: Int,
	val maxPlayers: Int,
	val clients: List<ServerClient>,
	val connectAddress: String = address,
	val mapDifficultyLabel: String = "",
	val pingMs: Int = -2,
	// QM_SPECTATOR_SERVER_FLAG_PASSWORD (1u << 0) lives in this bit.
	val flags: Int = 0,
	val displayName: String = shortenServerDisplayName(name, gameType),
	val regionLabel: String = formatServerLocation(location),
) {
	val hasPassword: Boolean get() = flags and 1 != 0
}

@Immutable
data class FriendPresence(
	val server: ServerInfo,
	val client: ServerClient,
)

@Immutable
data class CommunityInfo(
	val id: String,
	val name: String,
	val serverCount: Int,
	val onlinePlayers: Int,
)

@Immutable
data class LobbySnapshot(
	val communities: List<CommunityInfo>,
	val servers: List<ServerInfo>,
)

@Immutable
data class LobbyFriendServerView(
	val address: String,
	val clientName: String,
	val clientClan: String,
	val pingMs: Int,
	val clientSkin: String = "",
	val clientCountry: Int = -1,
	val clientColorBody: Int? = null,
	val clientColorFeet: Int? = null,
)

@Immutable
data class LobbyFriendView(
	val name: String,
	val clan: String,
	val pinned: Boolean,
	val online: Boolean,
	val lastSeen: String,
	val servers: List<LobbyFriendServerView>,
)

@Immutable
data class LobbyFriendGroupView(
	val key: String,
	val friends: List<LobbyFriendView>,
)

@Immutable
data class LobbyView(
	val servers: List<ServerInfo>,
	val friendGroups: List<LobbyFriendGroupView>,
	val friendOnlineCount: Int,
	val pingSortStale: Boolean = false,
)

sealed interface LobbyState {
	data object Loading : LobbyState
	data class Error(val message: String) : LobbyState
	data class Ready(val snapshot: LobbySnapshot, val cached: Boolean = false) : LobbyState
}

object LobbyRepository {
	private const val MAP_DIFFICULTY_SEED_ASSET = "asset_integrity_files/data/ddnet-map-difficulty.json"

	// Last live-decoded server snapshot, keyed by its JSON revision.
	// Only primed by load() in this process: a revision read back from
	// the offline cache file belongs to a previous process whose
	// revision counter restarted, so it must never short-circuit.
	@Volatile private var lastRevision: Long = -1L
	@Volatile private var lastSnapshot: LobbySnapshot? = null

	fun seedMapDifficultyCache(context: Context, cacheDir: File) {
		val target = cacheDir.resolve("ddnet-maps.json")
		if(target.exists() && target.length() > 0L) return
		val tmp = cacheDir.resolve("ddnet-maps.json.tmp")
		runCatching {
			context.assets.open(MAP_DIFFICULTY_SEED_ASSET).use { input ->
				tmp.outputStream().use { output -> input.copyTo(output) }
			}
			if(!tmp.renameTo(target)) {
				tmp.copyTo(target, overwrite = true)
				tmp.delete()
			}
		}.onFailure { tmp.delete() }
	}

	/** Revision from the snapshot header (`{"revision":N,"loading":...}`); -1 when absent. */
	internal fun revisionOf(body: String): Long {
		val marker = "\"revision\":"
		val start = body.indexOf(marker)
		if(start < 0) return -1L
		var index = start + marker.length
		var value = 0L
		var any = false
		while(index < body.length && body[index].isDigit()) {
			value = value * 10 + (body[index] - '0')
			index++
			any = true
		}
		return if(any) value else -1L
	}

	private fun loadingOf(body: String): Boolean? {
		val marker = "\"loading\":"
		val start = body.indexOf(marker)
		if(start < 0) return null
		return when {
			body.startsWith("true", start + marker.length) -> true
			body.startsWith("false", start + marker.length) -> false
			else -> null
		}
	}

	suspend fun load(): LobbySnapshot = withContext(Dispatchers.IO) {
		if(SpectatorNative.serverBrowserRefresh() != 0) throw IOException("无法启动服务器列表刷新")
		val deadline = System.nanoTime() + 30_000_000_000L
		while(System.nanoTime() < deadline) {
			val body = SpectatorNative.serverBrowserSnapshot()
			if(body == null) {
				// 原生快照在刷新瞬间可能短暂为空：继续轮询到截止时间，不直接判定失败。
				delay(150)
				continue
			}
			// Header scan first: avoids a full JSONObject parse of the
			// (large) list on every 150ms poll while loading.
			var root: JSONObject? = null
			var loading = loadingOf(body)
			if(loading == null) {
				root = JSONObject(body)
				loading = root.optBoolean("loading", false)
			}
			if(!loading) {
				val revision = revisionOf(body)
				val previous = lastSnapshot
				if(revision >= 0 && revision == lastRevision && previous != null) {
					// Unchanged revision: keep the decoded snapshot and
					// skip the full decode.
					return@withContext previous
				}
				val snapshot = decode(root ?: JSONObject(body))
				if(snapshot.servers.isEmpty()) throw IOException("DDNet 主服务器未返回服务器列表")
				if(revision >= 0) {
					lastRevision = revision
					lastSnapshot = snapshot
				}
				return@withContext snapshot
			}
			delay(150)
		}
		throw IOException("DDNet 主服务器响应超时")
	}

	fun loadCachedSnapshot(): LobbySnapshot? {
		val body = SpectatorNative.serverBrowserSnapshot() ?: return null
		if(loadingOf(body) == true) return null
		return runCatching { decode(body) }.getOrNull()?.takeIf { it.servers.isNotEmpty() }
	}

	internal fun decode(body: String): LobbySnapshot =
		decode(JSONObject(body))

	private fun decode(root: JSONObject): LobbySnapshot {
		val communities = ArrayList<CommunityInfo>()
		val communityArray = root.optJSONArray("communities") ?: JSONArray()
		for(i in 0 until communityArray.length()) {
			val item = communityArray.optJSONObject(i) ?: continue
			val id = item.optString("id").trim()
			if(id.isEmpty()) continue
			communities += CommunityInfo(
				id = id,
				name = item.optString("name").trim().ifEmpty { id },
				serverCount = item.optInt("servers", 0).coerceAtLeast(0),
				onlinePlayers = item.optInt("players", 0).coerceAtLeast(0),
			)
		}

		val serverArray = root.optJSONArray("servers") ?: JSONArray()
		val servers = ArrayList<ServerInfo>(serverArray.length())
		for(i in 0 until serverArray.length()) {
			val item = serverArray.optJSONObject(i) ?: continue
			val name = item.optString("name").trim()
			val address = item.optString("address").trim()
			if(name.isEmpty() || address.isEmpty()) continue
			val clients = readClients(item.optJSONArray("clients"))
			val mapName = item.optString("map").trim()
			val communityId = item.optString("community").trim().ifEmpty { "other" }
			servers += ServerInfo(
				address = address,
				name = name,
				mapName = mapName,
				gameType = item.optString("game_type").trim(),
				communityId = communityId,
				location = item.optString("location").trim(),
				players = item.optInt("players", clients.size).coerceAtLeast(0),
				maxPlayers = item.optInt("max_players", 0).coerceAtLeast(0),
				clients = clients,
				connectAddress = item.optString("connect_address").trim().ifEmpty { address },
				mapDifficultyLabel = item.optString("map_difficulty").trim(),
				pingMs = item.optInt("ping_ms", -2),
				flags = item.optInt("flags", 0),
			)
		}

		return LobbySnapshot(communities, servers)
	}

	internal fun decodeView(body: String): LobbyView {
	val root = JSONObject(body)
	val snapshot = decode(root)
	val groups = ArrayList<LobbyFriendGroupView>()
	val groupArray = root.optJSONArray("friend_groups") ?: JSONArray()
	for(g in 0 until groupArray.length()) {
		val group = groupArray.optJSONObject(g) ?: continue
		val key = group.optString("key")
		if(key.isEmpty()) continue
		val friends = ArrayList<LobbyFriendView>()
		val friendArray = group.optJSONArray("friends") ?: JSONArray()
		for(f in 0 until friendArray.length()) {
			val item = friendArray.optJSONObject(f) ?: continue
			val servers = ArrayList<LobbyFriendServerView>()
			val serverArray = item.optJSONArray("servers") ?: JSONArray()
			for(s in 0 until serverArray.length()) {
				val entry = serverArray.optJSONObject(s) ?: continue
				val address = entry.optString("address").trim()
				if(address.isEmpty()) continue
				servers += LobbyFriendServerView(
					address = address,
					clientName = entry.optString("client_name").trim(),
					clientClan = entry.optString("client_clan").trim(),
					pingMs = entry.optInt("ping_ms", -2),
					clientSkin = entry.optString("client_skin").trim(),
					clientCountry = entry.optInt("client_country", -1),
					clientColorBody = if(entry.has("client_color_body") && !entry.isNull("client_color_body")) entry.optInt("client_color_body") else null,
					clientColorFeet = if(entry.has("client_color_feet") && !entry.isNull("client_color_feet")) entry.optInt("client_color_feet") else null,
				)
			}
			friends += LobbyFriendView(
				name = item.optString("name").trim(),
				clan = item.optString("clan").trim(),
				pinned = item.optInt("pinned", 0) != 0,
				online = item.optInt("online", 0) != 0,
				lastSeen = item.optString("last_seen").trim(),
				servers = Collections.unmodifiableList(servers),
			)
		}
		groups += LobbyFriendGroupView(key, Collections.unmodifiableList(friends))
	}
	return LobbyView(
		servers = snapshot.servers,
		friendGroups = Collections.unmodifiableList(groups),
		friendOnlineCount = root.optInt("friend_online_count", 0).coerceAtLeast(0),
		pingSortStale = root.optBoolean("ping_sort_stale", false),
	)
}

internal fun decodePingsJson(body: String): Pair<Long, Map<String, Int>> {
	val root = JSONObject(body)
	val revision = root.optLong("revision", 0L)
	val obj = root.optJSONObject("pings") ?: return revision to emptyMap()
	val map = HashMap<String, Int>(obj.length())
	val keys = obj.keys()
	while(keys.hasNext()) {
		val key = keys.next()
		map[key] = obj.optInt(key, -2)
	}
	return revision to map
}

internal fun buildLobbyQueryJson(
	serverSearch: String,
	serverCommunity: String,
	serverCountry: String = "",
	serverMode: String = "",
	onlyNonEmpty: Boolean,
	serverSort: String,
	serverReverse: Boolean,
	pings: Map<String, Int?>? = null,
	friendSearch: String,
	friendFilter: String,
	presenceKnown: Boolean,
	friendLastSeen: Map<String, String>,
	includeClients: Boolean = false,
): String {
	val lastSeenObject = JSONObject()
	for((name, date) in friendLastSeen) lastSeenObject.put(name, date)
	val root = JSONObject()
		.put("server_search", serverSearch)
		.put("server_community", serverCommunity)
		.put("server_country", serverCountry)
		.put("server_mode", serverMode)
		.put("only_non_empty", onlyNonEmpty)
		.put("include_clients", includeClients)
		.put("server_sort", serverSort)
		.put("server_reverse", serverReverse)
		.put("friend_search", friendSearch)
		.put("friend_filter", friendFilter)
		.put("presence_known", presenceKnown)
		.put("friend_last_seen", lastSeenObject)
	if(pings != null) {
		val pingObject = JSONObject()
		for((address, ping) in pings) {
			if(ping != null) pingObject.put(address, ping)
		}
		root.put("pings", pingObject)
	}
	return root.toString()
}
private fun readClients(clients: JSONArray?): List<ServerClient> {
		if(clients == null) return emptyList()
		val result = ArrayList<ServerClient>(clients.length())
		for(i in 0 until clients.length()) {
			val client = clients.optJSONObject(i) ?: continue
			val name = client.optString("name").trim()
			if(name.isEmpty()) continue
			result += ServerClient(
				name = name,
				clan = client.optString("clan").trim(),
				skinName = client.optString("skin").trim(),
				country = client.optInt("country", -1),
				afk = client.optBoolean("afk", false),
				score = client.optInt("score", 0),
				colorBody = if(client.has("color_body")) client.optInt("color_body") else null,
				colorFeet = if(client.has("color_feet")) client.optInt("color_feet") else null,
			)
		}
		return Collections.unmodifiableList(result)
	}
}

data class FriendProfile(
	val name: String,
	val lastSeen: String = "",
	val skinName: String = "",
	val clan: String = "",
	val country: Int = -1,
	val colorBody: Int? = null,
	val colorFeet: Int? = null,
	val fetchedAt: Long = 0L,
)

object DdStatsClient {
	// Thin shell adapter over SpectatorNative.fetchFriendProfile.
	// Status mapping (preserves the old fetch/lookup distinction):
	// - blank name: null without a native call (also guarded in SpectatorNative).
	// - OK: FriendProfile from the ABI payload.
	// - NOT_FOUND (3): null, matching the old HTTP 404 / no recent_player_info match.
	// - NETWORK_ERROR (7) / INTERNAL_ERROR (8) / UNSUPPORTED (2) / BUSY (4) /
	//   TIMEOUT (5) / CANCELLED (6) / INVALID_ARGUMENT (1) / unknown: IOException
	//   from lookup, which fetch swallows to null. Old HTTP non-2xx also threw
	//   IOException, so callers see the same two outcomes.
	// Cancellation: the native call is blocking and not cancellable; the
	// coroutine simply continues after it returns (same as lookupPlayer).

	suspend fun fetch(name: String): FriendProfile? = try {
		lookup(name)
	} catch(_: IOException) {
		null
	}

	suspend fun lookup(name: String): FriendProfile? {
		if(name.isBlank()) return null
		val payload = SpectatorNative.fetchFriendProfile(name)
			?: throw IOException("DDStats 档案获取失败")
		if(payload.isEmpty()) return null
		val root = try {
			JSONObject(payload.toString(Charsets.UTF_8))
		} catch(exception: org.json.JSONException) {
			throw IOException("DDStats 档案格式错误", exception)
		}
		return when(val status = root.optInt("status", SpectatorNative.STATUS_INTERNAL_ERROR)) {
			SpectatorNative.STATUS_OK -> {
				val flags = root.optInt("flags", 0)
				FriendProfile(
					name = name,
					lastSeen = root.optString("last_seen"),
					skinName = root.optString("skin_name").trim(),
					clan = root.optString("clan").trim(),
					country = root.optInt("country", -1),
					colorBody = if(flags and SpectatorNative.FRIEND_PROFILE_FLAG_HAS_COLOR_BODY != 0) root.optInt("color_body") else null,
					colorFeet = if(flags and SpectatorNative.FRIEND_PROFILE_FLAG_HAS_COLOR_FEET != 0) root.optInt("color_feet") else null,
					fetchedAt = System.currentTimeMillis(),
				)
			}
			SpectatorNative.STATUS_NOT_FOUND -> null
			else -> throw IOException("DDStats 状态码 $status")
		}
	}
}

class SkinAtlas(val image: ImageBitmap, val grayscale: ImageBitmap?)

internal enum class SkinSource { BUILTIN, USER }

internal data class LocalSkin(val name: String, val source: SkinSource)

object SkinRepository {
	private const val SKIN_URL = "https://skins.ddnet.org/skin/"
	private const val DDSTATS_SKIN_URL = "https://skins.ddstats.tw/"
	private const val SKIN_ASSET_DIR = "asset_integrity_files/data/skins/"
	private const val USER_SKIN_DIR = "user/skins"
	private const val MAX_IMPORT_BYTES = 2 * 1024 * 1024
	private const val SKIN_WIDTH = 256
	private const val SKIN_HEIGHT = 128
	private const val MAX_SKIN_NAME_LENGTH = 64
	private val PNG_SIGNATURE = byteArrayOf(
		0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
	)
	private val cache = android.util.LruCache<String, SkinAtlas>(96)
	private val missing = android.util.LruCache<String, Long>(256)
	private var defaultAtlas: SkinAtlas? = null
	private var bundledNames: Map<String, String>? = null

	private fun skinNameKey(name: String): String = name.lowercase(Locale.ROOT)

	@Synchronized
	private fun bundledSkinName(context: Context, name: String): String {
		val names = bundledNames ?: runCatching {
			context.assets.list(SKIN_ASSET_DIR).orEmpty()
				.filter { it.endsWith(".png") }
				.map { it.dropLast(4) }
				.sortedWith(compareBy<String> { it.none { char -> char in 'A'..'Z' } }.thenBy { it })
				.distinctBy(::skinNameKey).associateBy(::skinNameKey)
		}.getOrDefault(emptyMap()).also { bundledNames = it }
		return names[skinNameKey(name)] ?: name
	}

	@Synchronized
	internal fun placeholder(context: Context): SkinAtlas? {
		defaultAtlas?.let { return it }
		val bitmap = loadBundled(context, "default") ?: return null
		return SkinAtlas(bitmap.asImageBitmap(), toGrayscale(bitmap).asImageBitmap()).also { defaultAtlas = it }
	}

	suspend fun load(context: Context, skinName: String, needGrayscale: Boolean, offlineProfile: Boolean = false): SkinAtlas? {
		val name = sanitize(skinName) ?: return null
		val identity = skinNameKey(name)
		val key = if(offlineProfile) "ddstats:$identity" else identity
		cache.get(key)?.let { atlas ->
			if(!needGrayscale || atlas.grayscale != null) return atlas
		}
		return withContext(Dispatchers.IO) {
			val bitmap = loadUserSkin(context, name)
				?: loadBundled(context, bundledSkinName(context, name))
				?: loadRemote(context, name, if(offlineProfile) DDSTATS_SKIN_URL else SKIN_URL)
				?: if(offlineProfile) loadRemote(context, name, SKIN_URL) else null
			if(bitmap == null) return@withContext null
			SkinAtlas(
				image = bitmap.asImageBitmap(),
				grayscale = if(needGrayscale) toGrayscale(bitmap).asImageBitmap() else null,
			).also { cache.put(key, it) }
		}
	}

	internal suspend fun listLocalSkins(context: Context): List<LocalSkin> = withContext(Dispatchers.IO) {
		val skins = LinkedHashMap<String, LocalSkin>()
		userSkinDir(context)
			?.listFiles()
			.orEmpty()
			.asSequence()
			.mapNotNull { it.toLocalSkin(SkinSource.USER) }
			.sortedBy { it.name.lowercase(Locale.ROOT) }
			.forEach { skins.putIfAbsent(skinNameKey(it.name), it) }

		val bundled = try {
			context.assets.list(SKIN_ASSET_DIR).orEmpty()
		} catch(exception: Exception) {
			emptyArray()
		}
		bundled
			.asSequence()
			.mapNotNull { asset ->
				if(!asset.endsWith(".png", ignoreCase = true)) return@mapNotNull null
				val stem = asset.dropLast(4)
				val name = sanitize(stem) ?: return@mapNotNull null
				if(name != stem) return@mapNotNull null
				LocalSkin(name, SkinSource.BUILTIN)
			}
			.sortedBy { it.name.lowercase(Locale.ROOT) }
			.forEach { skin ->
				skins.putIfAbsent(skinNameKey(skin.name), skin)
			}

		skins.values.sortedWith(
			compareBy<LocalSkin> { it.source != SkinSource.USER }
				.thenBy { it.name.lowercase(Locale.ROOT) }
				.thenBy { it.name },
		)
	}

	internal suspend fun importUserSkin(context: Context, uri: Uri): Result<String> = withContext(Dispatchers.IO) {
		try {
			val displayName = context.contentResolver.query(
				uri,
				arrayOf(OpenableColumns.DISPLAY_NAME),
				null,
				null,
				null,
			)?.use { cursor ->
				if(cursor.moveToFirst()) cursor.getString(0) else null
			}
			val rawName = displayName
				?: uri.lastPathSegment
				?: throw IllegalArgumentException("无法读取皮肤文件名")
			val baseName = sanitize(rawName.substringBeforeLast('.'))
				?: throw IllegalArgumentException("皮肤文件名不合法")

			val bytes = readLimitedSkin(context, uri)
			validatePng(bytes)

			val folder = userSkinDir(context)
				?: throw IllegalStateException("无法访问用户皮肤目录")
			if(!folder.isDirectory && !folder.mkdirs()) {
				throw IllegalStateException("无法创建用户皮肤目录")
			}
			val importedName = uniqueSkinName(folder, baseName)
			val target = File(folder, "$importedName.png")
			val temporary = File.createTempFile(".skin-", ".tmp", folder)
			try {
				temporary.outputStream().use { output -> output.write(bytes) }
				if(!temporary.renameTo(target)) {
					throw IllegalStateException("无法保存皮肤文件")
				}
			} finally {
				temporary.delete()
			}
			cache.remove(skinNameKey(importedName))
			cache.remove("ddstats:${skinNameKey(importedName)}")
			Result.success(importedName)
		} catch(exception: CancellationException) {
			throw exception
		} catch(exception: Exception) {
			Result.failure(IllegalStateException(exception.message ?: "导入皮肤失败", exception))
		}
	}

	internal suspend fun deleteUserSkin(context: Context, name: String): Boolean = withContext(Dispatchers.IO) {
		val safeName = sanitize(name) ?: return@withContext false
		val folder = userSkinDir(context) ?: return@withContext false
		val root = folder.canonicalFile
		val target = File(root, "$safeName.png").canonicalFile
		if(target.parentFile != root || !target.isFile) return@withContext false
		val deleted = target.delete()
		if(deleted) {
			cache.remove(skinNameKey(safeName))
			cache.remove("ddstats:${skinNameKey(safeName)}")
		}
		deleted
	}

	private fun sanitize(skinName: String): String? {
		val filtered = buildString {
			var previousSpace = false
			for(raw in skinName.trim()) {
				if(raw == '/' || raw == '\\' || raw.isISOControl() ||
					raw in "|:*?<>\"") {
					continue
				}
				val character = if(raw.isWhitespace()) ' ' else raw
				if(character == ' ') {
					if(isNotEmpty() && !previousSpace) {
						append(character)
						previousSpace = true
					}
				} else {
					append(character)
					previousSpace = false
				}
			}
		}
		var cleaned = filtered.trim().trimEnd('.')
		while(cleaned.contains("..")) {
			cleaned = cleaned.replace("..", ".")
		}
		cleaned = cleaned.take(MAX_SKIN_NAME_LENGTH).trim().trimEnd('.')
		return cleaned.takeIf { it.isNotEmpty() && it != "." && it != ".." }
	}

	private fun loadBundled(context: Context, name: String): Bitmap? {
		return try {
			context.assets.open(SKIN_ASSET_DIR + name + ".png").use { stream ->
				BitmapFactory.decodeStream(stream)
			}
		} catch(exception: Exception) {
			null
		}
	}

	private fun loadUserSkin(context: Context, name: String): Bitmap? {
		val directory = userSkinDir(context) ?: return null
		val file = directory.resolve("$name.png").takeIf(File::isFile)
			?: directory.listFiles()?.asSequence()
				?.filter { it.isFile && it.extension.equals("png", ignoreCase = true) &&
					skinNameKey(it.nameWithoutExtension) == skinNameKey(name) }
				?.minWithOrNull(compareBy<File> { it.nameWithoutExtension.none { char -> char in 'A'..'Z' } }.thenBy { it.name })
			?: return null
		return try {
			file.inputStream().use { stream -> BitmapFactory.decodeStream(stream) }
		} catch(exception: Exception) {
			null
		}
	}

	private fun loadRemote(context: Context, name: String, base: String): Bitmap? {
		val key = "$base$name"
		if((missing.get(key) ?: 0L) > System.currentTimeMillis()) return null
		val encoded = URLEncoder.encode(name, "UTF-8").replace("+", "%20")
		val dir = context.cacheDir.resolve("skins")
		val digest = java.security.MessageDigest.getInstance("SHA-256").digest(key.toByteArray(Charsets.UTF_8))
		val file = dir.resolve(digest.joinToString("") { "%02x".format(it) } + ".png")
		if(file.isFile) {
			BitmapFactory.decodeFile(file.path)?.let { bitmap ->
				file.setLastModified(System.currentTimeMillis())
				return bitmap
			}
		}
		val connection = (URL(base + encoded + ".png").openConnection() as HttpURLConnection).apply {
			connectTimeout = 8_000
			readTimeout = 15_000
			requestMethod = "GET"
			setRequestProperty("User-Agent", "DDNet-Mobile-MVP/0.3")
		}
		return try {
			if(connection.responseCode !in 200..299) {
				if(connection.responseCode == 404) missing.put(key, System.currentTimeMillis() + 30 * 60_000)
				null
			} else {
				val bytes = connection.inputStream.use { stream ->
					val output = ByteArrayOutputStream()
					val buffer = ByteArray(16 * 1024)
					while(true) {
						val read = stream.read(buffer)
						if(read < 0) break
						if(output.size() + read > MAX_IMPORT_BYTES) return null
						output.write(buffer, 0, read)
					}
					output.toByteArray()
				}
				validatePng(bytes)
				BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.also {
					synchronized(this) {
						if(dir.isDirectory || dir.mkdirs()) {
							val temp = File.createTempFile("skin-", ".tmp", dir)
							try {
								temp.writeBytes(bytes)
								temp.renameTo(file)
							} finally {
								temp.delete()
							}
							var size = 0L
							dir.listFiles()?.filter { entry -> entry.extension == "png" }?.sortedByDescending { entry -> entry.lastModified() }
								?.forEach { entry ->
									size += entry.length()
									if(size > 32L * 1024 * 1024) entry.delete()
								}
						}
					}
				}
			}
		} catch(exception: Exception) {
			null
		} finally {
			connection.disconnect()
		}
	}

	private fun toGrayscale(source: Bitmap): Bitmap {
		val output = Bitmap.createBitmap(source.width, source.height, Bitmap.Config.ARGB_8888)
		val paint = Paint().apply {
			colorFilter = ColorMatrixColorFilter(ColorMatrix().apply { setSaturation(0f) })
		}
		Canvas(output).drawBitmap(source, 0f, 0f, paint)
		return output
	}

	private fun userSkinDir(context: Context): File? =
		context.getExternalFilesDir(null)?.resolve(USER_SKIN_DIR)

	private fun File.toLocalSkin(source: SkinSource): LocalSkin? {
		if(!isFile || !name.endsWith(".png", ignoreCase = true)) return null
		val stem = name.dropLast(4)
		val cleanName = sanitize(stem) ?: return null
		if(cleanName != stem) return null
		return LocalSkin(cleanName, source)
	}

	private fun readLimitedSkin(context: Context, uri: Uri): ByteArray {
		val input = context.contentResolver.openInputStream(uri)
			?: throw IllegalArgumentException("无法打开所选文件")
		return input.use { stream ->
			val output = ByteArrayOutputStream()
			val buffer = ByteArray(16 * 1024)
			var total = 0
			while(true) {
				val read = stream.read(buffer)
				if(read < 0) break
				total += read
				if(total > MAX_IMPORT_BYTES) {
					throw IllegalArgumentException("皮肤文件不能超过 2 MiB")
				}
				output.write(buffer, 0, read)
			}
			output.toByteArray()
		}
	}

	private fun validatePng(bytes: ByteArray) {
		if(bytes.size < 24 || !bytes.copyOfRange(0, PNG_SIGNATURE.size).contentEquals(PNG_SIGNATURE)) {
			throw IllegalArgumentException("请选择有效的 PNG 皮肤文件")
		}
		val headerLength = readBigEndianInt(bytes, 8)
		val headerType = String(bytes, 12, 4, Charsets.US_ASCII)
		if(headerLength != 13 || headerType != "IHDR") {
			throw IllegalArgumentException("PNG 文件缺少 IHDR 头")
		}
		val width = readBigEndianInt(bytes, 16)
		val height = readBigEndianInt(bytes, 20)
		if(width != SKIN_WIDTH || height != SKIN_HEIGHT) {
			throw IllegalArgumentException(
				"皮肤尺寸必须为 ${SKIN_WIDTH}×${SKIN_HEIGHT}（0.6），当前为 ${width}×${height}",
			)
		}
	}

	private fun readBigEndianInt(bytes: ByteArray, offset: Int): Int =
		((bytes[offset].toInt() and 0xFF) shl 24) or
			((bytes[offset + 1].toInt() and 0xFF) shl 16) or
			((bytes[offset + 2].toInt() and 0xFF) shl 8) or
			(bytes[offset + 3].toInt() and 0xFF)

	private fun uniqueSkinName(folder: File, baseName: String): String {
		var candidate = baseName
		var suffix = 2
		val existing = folder.listFiles().orEmpty().filter { it.extension.equals("png", ignoreCase = true) }
			.mapTo(HashSet()) { skinNameKey(it.nameWithoutExtension) }
		while(skinNameKey(candidate) in existing) {
			val stem = baseName.take(MAX_SKIN_NAME_LENGTH - 8).trim().trimEnd('.')
			candidate = "$stem ($suffix)"
			suffix++
		}
		return candidate
	}
}
