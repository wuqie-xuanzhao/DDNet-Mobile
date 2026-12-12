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
import android.util.AtomicFile
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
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
	val mapDifficulty: MapDifficulty? = null,
	val pingMs: Int = -2,
	// QM_SPECTATOR_SERVER_FLAG_PASSWORD (1u << 0) lives in this bit.
	val flags: Int = 0,
) {
	val hasPassword: Boolean get() = flags and 1 != 0
}

data class FriendPresence(
	val server: ServerInfo,
	val client: ServerClient,
)

data class CommunityInfo(
	val id: String,
	val name: String,
	val serverCount: Int,
	val onlinePlayers: Int,
)

data class LobbySnapshot(
	val communities: List<CommunityInfo>,
	val servers: List<ServerInfo>,
)

data class LobbyFriendServerView(
	val address: String,
	val clientName: String,
	val clientClan: String,
	val pingMs: Int,
)

data class LobbyFriendView(
	val name: String,
	val clan: String,
	val pinned: Boolean,
	val online: Boolean,
	val lastSeen: String,
	val servers: List<LobbyFriendServerView>,
)

data class LobbyFriendGroupView(
	val key: String,
	val friends: List<LobbyFriendView>,
)

data class LobbyView(
	val servers: List<ServerInfo>,
	val friendGroups: List<LobbyFriendGroupView>,
	val friendOnlineCount: Int,
)

sealed interface LobbyState {
	data object Loading : LobbyState
	data class Error(val message: String) : LobbyState
	data class Ready(val snapshot: LobbySnapshot, val cached: Boolean = false) : LobbyState
}

object LobbyRepository {
	private const val MAX_SNAPSHOT_BYTES = 32L * 1024 * 1024

	// Last live-decoded server snapshot, keyed by its JSON revision.
	// Only primed by load() in this process: a revision read back from
	// the offline cache file belongs to a previous process whose
	// revision counter restarted, so it must never short-circuit.
	@Volatile private var lastRevision: Long = -1L
	@Volatile private var lastSnapshot: LobbySnapshot? = null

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

	suspend fun load(context: Context): LobbySnapshot = withContext(Dispatchers.IO) {
		if(SpectatorNative.serverBrowserRefresh() != 0) throw IOException("无法启动服务器列表刷新")
		val difficulties = MapDifficultyCatalog.cached(context)
		val deadline = System.nanoTime() + 30_000_000_000L
		while(System.nanoTime() < deadline) {
			val body = SpectatorNative.serverBrowserSnapshot() ?: throw IOException("无法读取服务器列表快照")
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
					// skip both the full decode and the cache rewrite.
					return@withContext previous
				}
				val snapshot = decode(root ?: JSONObject(body), difficulties)
				if(snapshot.servers.isEmpty()) throw IOException("DDNet 主服务器未返回服务器列表")
				if(revision >= 0) {
					lastRevision = revision
					lastSnapshot = snapshot
				}
				val cache = snapshotFile(context)
				try {
					val output = cache.startWrite()
					try {
						output.write(body.toByteArray(Charsets.UTF_8))
						cache.finishWrite(output)
					} catch(exception: IOException) {
						cache.failWrite(output)
					}
				} catch(_: IOException) {
					// A cache write failure should not discard a fresh list.
				}
				return@withContext snapshot
			}
			delay(150)
		}
		throw IOException("DDNet 主服务器响应超时")
	}

	suspend fun loadCached(context: Context): LobbySnapshot? = withContext(Dispatchers.IO) {
		try {
			val body = snapshotFile(context).openRead().use { input ->
				if(input.channel.size() !in 1..MAX_SNAPSHOT_BYTES) return@withContext null
				input.readBytes()
			}
			decode(JSONObject(body.toString(Charsets.UTF_8)), MapDifficultyCatalog.cached(context))
		} catch(exception: CancellationException) {
			throw exception
		} catch(_: Exception) {
			null
		}
	}

	private fun snapshotFile(context: Context) = AtomicFile(context.cacheDir.resolve("last-server-snapshot.json"))

	internal fun decode(body: String, difficulties: MapDifficultyCatalog?): LobbySnapshot =
		decode(JSONObject(body), difficulties)

	private fun decode(root: JSONObject, difficulties: MapDifficultyCatalog?): LobbySnapshot {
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
				mapDifficulty = if(communityId == "ddnet") difficulties?.find(mapName, name) else null,
				pingMs = item.optInt("ping_ms", -2),
				flags = item.optInt("flags", 0),
			)
		}

		return LobbySnapshot(communities, servers)
	}

	internal fun decodeView(body: String, difficulties: MapDifficultyCatalog?): LobbyView {
	val root = JSONObject(body)
	val snapshot = decode(root, difficulties)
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
	return LobbyView(snapshot.servers, Collections.unmodifiableList(groups), root.optInt("friend_online_count", 0).coerceAtLeast(0))
}

internal fun buildLobbyQueryJson(
	serverSearch: String,
	serverCommunity: String,
	onlyNonEmpty: Boolean,
	serverSort: String,
	serverReverse: Boolean,
	pings: Map<String, Int?>,
	friendSearch: String,
	friendFilter: String,
	presenceKnown: Boolean,
	friendLastSeen: Map<String, String>,
): String {
	val pingObject = JSONObject()
	for((address, ping) in pings) pingObject.put(address, ping ?: -1)
	val lastSeenObject = JSONObject()
	for((name, date) in friendLastSeen) lastSeenObject.put(name, date)
	return JSONObject()
		.put("server_search", serverSearch)
		.put("server_community", serverCommunity)
		.put("only_non_empty", onlyNonEmpty)
		.put("server_sort", serverSort)
		.put("server_reverse", serverReverse)
		.put("pings", pingObject)
		.put("friend_search", friendSearch)
		.put("friend_filter", friendFilter)
		.put("presence_known", presenceKnown)
		.put("friend_last_seen", lastSeenObject)
		.toString()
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
	private const val PLAYER_URL = "https://ddstats.tw/player/json?player="
	private const val MAX_PROFILE_BYTES = 2 * 1024 * 1024
	private val LastSeenDate = Regex("^\\d{4}-\\d{2}-\\d{2}$")

	suspend fun fetch(name: String): FriendProfile? = try {
		lookup(name)
	} catch(_: IOException) {
		null
	}

	suspend fun lookup(name: String): FriendProfile? = withContext(Dispatchers.IO) {
		if(name.isBlank()) return@withContext null
		val encoded = URLEncoder.encode(name, "UTF-8").replace("+", "%20")
		val connection = (URL(PLAYER_URL + encoded).openConnection() as HttpURLConnection).apply {
			connectTimeout = 8_000
			readTimeout = 15_000
			requestMethod = "GET"
			setRequestProperty("Accept", "application/json")
			setRequestProperty("User-Agent", "DDNet-Mobile-MVP/0.3")
		}
		try {
			val code = connection.responseCode
			if(code == 404) return@withContext null
			if(code !in 200..299) throw IOException("DDStats HTTP $code")
			val body = connection.inputStream.use { input ->
				val output = ByteArrayOutputStream()
				val buffer = ByteArray(8192)
				while(true) {
					ensureActive()
					val count = input.read(buffer)
					if(count < 0) break
					if(output.size() + count > MAX_PROFILE_BYTES) throw IOException("DDStats 档案响应过大")
					output.write(buffer, 0, count)
				}
				output.toString(Charsets.UTF_8.name())
			}
			parseProfile(body, name)
		} catch(exception: org.json.JSONException) {
			throw IOException("DDStats 档案格式错误", exception)
		} finally {
			connection.disconnect()
		}
	}

	private fun parseProfile(body: String, name: String): FriendProfile? {
		val root = JSONObject(body)
		val info = root.optJSONArray("recent_player_info") ?: return null
		var best: JSONObject? = null
		var bestDate = ""
		var bestSeconds = -1L
		for(i in 0 until info.length()) {
			val entry = info.optJSONObject(i) ?: continue
			if(entry.optString("name") != name) continue
			val date = entry.optString("last_seen").takeIf(LastSeenDate::matches).orEmpty()
			val seconds = entry.optLong("seconds_played", 0L)
			if(best == null || date > bestDate || (date == bestDate && seconds > bestSeconds)) {
				best = entry
				bestDate = date
				bestSeconds = seconds
			}
		}
		val selected = best ?: return null
		return FriendProfile(
			name = name,
			lastSeen = bestDate,
			skinName = selected.optString("skin_name").trim(),
			clan = selected.optString("clan").trim(),
			country = selected.optInt("country", -1),
			colorBody = if(selected.isNull("skin_color_body")) null else selected.optInt("skin_color_body"),
			colorFeet = if(selected.isNull("skin_color_feet")) null else selected.optInt("skin_color_feet"),
			fetchedAt = System.currentTimeMillis(),
		)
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

object ServerPing {
	suspend fun ping(address: String, timeoutMs: Int = 1_200): Int? = withContext(Dispatchers.IO) {
		if(address.isBlank()) return@withContext null
		val request = SpectatorNative.pingStart(address, timeoutMs)
		if(request == 0L) return@withContext null
		try {
			while(true) {
				val snapshot = SpectatorNative.pingPoll(request)
				when(snapshot.state) {
					SpectatorNative.PING_STATE_READY -> return@withContext snapshot.latencyMs
					SpectatorNative.PING_STATE_PENDING -> delay(10)
					else -> return@withContext null
				}
			}
			@Suppress("UNREACHABLE_CODE")
			null
		} catch(exception: CancellationException) {
			throw exception
		} finally {
			SpectatorNative.pingCancel(request)
			SpectatorNative.pingDestroy(request)
		}
	}
}
