package org.ddnet.client

import androidx.compose.runtime.Immutable
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.Paint
import android.hardware.display.DisplayManager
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
import kotlin.math.roundToInt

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
)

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

fun supportedRefreshRates(context: Context): List<Int> {
	val display = context.getSystemService(DisplayManager::class.java)?.displays?.firstOrNull()
		?: return listOf(60)
	val rates = display.supportedModes
		.map { it.refreshRate.roundToInt() }
		.filter { it >= 30 }
		.distinct()
		.sortedDescending()
	return rates.ifEmpty { listOf(60) }
}

sealed interface LobbyState {
	data object Loading : LobbyState
	data class Error(val message: String) : LobbyState
	data class Ready(val snapshot: LobbySnapshot, val cached: Boolean = false) : LobbyState
}

object LobbyRepository {
	private const val MAX_SNAPSHOT_BYTES = 32L * 1024 * 1024
	private val KNOWN_COMMUNITIES = mapOf(
		"ddnet" to "DDraceNetwork",
		"kog" to "King of Gores",
		"blockworlds" to "Blockworlds",
		"unique" to "Unique",
		"ntcn" to "新中文社区",
		"axiom" to "Axiom",
		"other" to "其他社区",
	)

	suspend fun load(context: Context): LobbySnapshot = withContext(Dispatchers.IO) {
		val body = SpectatorNative.fetchServerList() ?: throw IOException("无法连接 DDNet 主服务器")
		val snapshot = parse(body.toString(Charsets.UTF_8), MapDifficultyCatalog.cached(context))
		val cache = snapshotFile(context)
		try {
			val output = cache.startWrite()
			try {
				output.write(body)
				cache.finishWrite(output)
			} catch(exception: IOException) {
				cache.failWrite(output)
			}
		} catch(_: IOException) {
			// A cache write failure should not discard a fresh list.
		}
		snapshot
	}

	suspend fun loadCached(context: Context): LobbySnapshot? = withContext(Dispatchers.IO) {
		try {
			val body = snapshotFile(context).openRead().use { input ->
				if(input.channel.size() !in 1..MAX_SNAPSHOT_BYTES) return@withContext null
				input.readBytes()
			}
			parse(body.toString(Charsets.UTF_8), MapDifficultyCatalog.cached(context))
		} catch(exception: CancellationException) {
			throw exception
		} catch(_: Exception) {
			null
		}
	}

	private fun snapshotFile(context: Context) = AtomicFile(context.cacheDir.resolve("last-server-list.json"))

	private fun parse(body: String, difficulties: MapDifficultyCatalog): LobbySnapshot {
		val root = JSONObject(body)
		val names = LinkedHashMap<String, String>()
		val communityArray = root.optJSONArray("communities") ?: JSONArray()
		for(i in 0 until communityArray.length()) {
			val item = communityArray.optJSONObject(i) ?: continue
			val id = item.optString("id").trim()
			if(id.isEmpty()) continue
			names[id] = item.optString("name").trim().ifEmpty { id }
		}
		for((id, name) in KNOWN_COMMUNITIES) {
			if(!names.containsKey(id)) names[id] = name
		}

		val counts = HashMap<String, Int>()
		val online = HashMap<String, Int>()
		val serverArray = root.getJSONArray("servers")
		val servers = ArrayList<ServerInfo>(serverArray.length())
		for(i in 0 until serverArray.length()) {
			val item = serverArray.optJSONObject(i) ?: continue
			val info = item.optJSONObject("info") ?: continue
			val name = info.optString("name").trim()
			if(name.isEmpty()) continue
			val endpoint = pickAddress(item.optJSONArray("addresses")) ?: continue
			val address = endpoint.address
			val reportedCommunity = item.optString("community").trim()
			val communityId = reportedCommunity.ifEmpty {
				inferCommunity(name, info.optString("game_type"))
			}
			val players = if(info.isNull("num_players")) clientsCount(info) else info.optInt("num_players", 0)
			val maxPlayers = info.optInt("max_players", info.optInt("max_clients", 0))
			val clients = readClients(info)
			val mapName = info.optJSONObject("map")?.optString("name")?.trim().orEmpty()
			servers += ServerInfo(
				address = address,
				name = name,
				mapName = mapName,
				gameType = info.optString("game_type").trim(),
				communityId = communityId,
				location = item.optString("location").trim(),
				players = players.coerceAtLeast(0),
				maxPlayers = maxPlayers.coerceAtLeast(0),
				clients = clients,
				connectAddress = endpoint.connectAddress,
				mapDifficulty = if(reportedCommunity == "ddnet") difficulties.find(mapName, name) else null,
			)
			counts[communityId] = (counts[communityId] ?: 0) + 1
			online[communityId] = (online[communityId] ?: 0) + players.coerceAtLeast(0)
		}

		val communities = counts.entries
			.sortedWith(compareByDescending<Map.Entry<String, Int>> { it.value }.thenBy { names[it.key] ?: it.key })
			.map { (id, count) -> CommunityInfo(id, names[id] ?: id, count, online[id] ?: 0) }

		servers.sortWith(compareByDescending<ServerInfo> { it.players }.thenBy { it.name.lowercase(Locale.ROOT) })
		return LobbySnapshot(communities, servers)
	}

	private fun readClients(info: JSONObject): List<ServerClient> {
		val clients = info.optJSONArray("clients") ?: return emptyList()
		val result = ArrayList<ServerClient>(clients.length())
		for(i in 0 until clients.length()) {
			val client = clients.optJSONObject(i) ?: continue
			val name = client.optString("name").trim()
			if(name.isEmpty()) continue
			val skin = client.optJSONObject("skin")
			result += ServerClient(
				name = name,
				clan = client.optString("clan").trim(),
				skinName = skin?.optString("name")?.trim().orEmpty(),
				country = client.optInt("country", -1),
				afk = client.optBoolean("afk", false),
				score = client.optInt("score", 0),
				colorBody = skin?.takeIf { !it.isNull("color_body") }?.optInt("color_body"),
				colorFeet = skin?.takeIf { !it.isNull("color_feet") }?.optInt("color_feet"),
			)
		}
		return Collections.unmodifiableList(result)
	}

	private fun clientsCount(info: JSONObject): Int = info.optJSONArray("clients")?.length() ?: 0

	private data class ServerEndpoint(val address: String, val connectAddress: String)

	private fun pickAddress(addresses: JSONArray?): ServerEndpoint? {
		if(addresses == null || addresses.length() == 0) return null
		var fallback: ServerEndpoint? = null
		for(i in 0 until addresses.length()) {
			val raw = addresses.optString(i).trim()
			if(raw.isEmpty()) continue
			if(raw.startsWith("tw-0.6+udp://")) {
				return ServerEndpoint(raw.substringAfter("://"), raw)
			}
			if(fallback == null && raw.startsWith("tw-0.7+udp://")) {
				fallback = ServerEndpoint(raw.substringAfter("://"), raw)
			}
		}
		return fallback
	}

	private fun inferCommunity(name: String, gameType: String): String {
		if(name.startsWith("DDNet", ignoreCase = true)) return "ddnet"
		if(gameType.equals("Gores", ignoreCase = true)) return "kog"
		return "other"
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

internal data class SpectatorSettingsSnapshot(
	val frameRate: Int,
	val autoSpectate: Boolean,
	val hideHud: Boolean,
	val vsync: Boolean,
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

	private const val SETTINGS_COMMAND_SET_FRAME_RATE = 1
	private const val SETTINGS_COMMAND_SET_AUTO_SPECTATE = 2
	private const val SETTINGS_COMMAND_SET_HIDE_HUD = 3
	private const val SETTINGS_COMMAND_SET_VSYNC = 4
	private const val STATUS_OK = 0

	init {
		System.loadLibrary("DDNet")
	}

	private val handle: Long by lazy {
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

	fun fetchServerList(): ByteArray? = nativeFetchServerList()

	@Synchronized
	fun initializeSettings(frameRate: Int, autoSpectate: Boolean, hideHud: Boolean, vsync: Boolean): SpectatorSettingsSnapshot {
		if(!settingsInitialized) {
			check(
				nativeSpectatorSettingsInit(handle, frameRate, autoSpectate, hideHud, vsync) == STATUS_OK,
			) { "初始化 spectator 设置失败" }
			settingsInitialized = true
		}
		return settingsSnapshot()
	}

	@Synchronized
	fun commitSettings(frameRate: Int, autoSpectate: Boolean, hideHud: Boolean, vsync: Boolean): SpectatorSettingsSnapshot {
		check(nativeSpectatorSettingsCommand(handle, SETTINGS_COMMAND_SET_FRAME_RATE, frameRate) == STATUS_OK) {
			"设置帧率失败"
		}
		check(nativeSpectatorSettingsCommand(handle, SETTINGS_COMMAND_SET_AUTO_SPECTATE, if(autoSpectate) 1 else 0) == STATUS_OK) {
			"设置自动观战失败"
		}
		check(nativeSpectatorSettingsCommand(handle, SETTINGS_COMMAND_SET_HIDE_HUD, if(hideHud) 1 else 0) == STATUS_OK) {
			"设置 HUD 失败"
		}
		check(nativeSpectatorSettingsCommand(handle, SETTINGS_COMMAND_SET_VSYNC, if(vsync) 1 else 0) == STATUS_OK) {
			"设置垂直同步失败"
		}
		settingsInitialized = true
		return settingsSnapshot()
	}

	@Synchronized
	fun settingsSnapshot(): SpectatorSettingsSnapshot {
		val values = checkNotNull(nativeSpectatorSettingsSnapshot(handle)) { "读取 spectator 设置失败" }
		check(values.size >= 4) { "spectator 设置快照不完整" }
		return SpectatorSettingsSnapshot(
			frameRate = values[0],
			autoSpectate = values[1] != 0,
			hideHud = values[2] != 0,
			vsync = values[3] != 0,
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
	private external fun nativeSpectatorCreate(): Long
	private external fun nativeLookupPlayer(name: ByteArray): ByteArray?
	private external fun nativeFetchServerList(): ByteArray?
	private external fun nativeSpectatorDestroy(handle: Long)
	private external fun nativeSpectatorSettingsInit(
		handle: Long,
		frameRate: Int,
		autoSpectate: Boolean,
		hideHud: Boolean,
		vsync: Boolean,
	): Int
	private external fun nativeSpectatorSettingsCommand(handle: Long, command: Int, value: Int): Int
	private external fun nativeSpectatorSettingsSnapshot(handle: Long): IntArray?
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
