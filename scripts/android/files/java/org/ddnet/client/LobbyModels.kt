package org.ddnet.client

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.Paint
import android.hardware.display.DisplayManager
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.SocketTimeoutException
import java.net.URL
import java.net.URLEncoder
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.roundToInt

data class ServerClient(
	val name: String,
	val clan: String,
	val skinName: String,
	val country: Int,
	val afk: Boolean,
	val score: Int,
)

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
	data class Ready(val snapshot: LobbySnapshot) : LobbyState
}

object LobbyRepository {
	private const val MASTER_URL = "https://master1.ddnet.org/ddnet/15/servers.json"

	private val KNOWN_COMMUNITIES = mapOf(
		"ddnet" to "DDraceNetwork",
		"kog" to "King of Gores",
		"blockworlds" to "Blockworlds",
		"unique" to "Unique",
		"ntcn" to "新中文社区",
		"axiom" to "Axiom",
		"other" to "其他社区",
	)

	suspend fun load(): LobbySnapshot = withContext(Dispatchers.IO) {
		parse(fetch())
	}

	private fun fetch(): String {
		val connection = (URL(MASTER_URL).openConnection() as HttpURLConnection).apply {
			connectTimeout = 10_000
			readTimeout = 20_000
			requestMethod = "GET"
			setRequestProperty("Accept", "application/json")
			setRequestProperty("User-Agent", "DDNet-Mobile-MVP/0.2")
		}
		try {
			val code = connection.responseCode
			if(code !in 200..299) throw IOException("主服务器返回 HTTP $code")
			return connection.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
		} finally {
			connection.disconnect()
		}
	}

	private fun parse(body: String): LobbySnapshot {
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
		val serverArray = root.optJSONArray("servers") ?: JSONArray()
		val servers = ArrayList<ServerInfo>(serverArray.length())
		for(i in 0 until serverArray.length()) {
			val item = serverArray.optJSONObject(i) ?: continue
			val info = item.optJSONObject("info") ?: continue
			val name = info.optString("name").trim()
			if(name.isEmpty()) continue
			val address = pickAddress(item.optJSONArray("addresses")) ?: continue
			val communityId = item.optString("community").trim().ifEmpty {
				inferCommunity(name, info.optString("game_type"))
			}
			val players = if(info.isNull("num_players")) clientsCount(info) else info.optInt("num_players", 0)
			val maxPlayers = info.optInt("max_players", info.optInt("max_clients", 0))
			val clients = readClients(info)
			servers += ServerInfo(
				address = address,
				name = name,
				mapName = info.optJSONObject("map")?.optString("name")?.trim().orEmpty(),
				gameType = info.optString("game_type").trim(),
				communityId = communityId,
				location = item.optString("location").trim(),
				players = players.coerceAtLeast(0),
				maxPlayers = maxPlayers.coerceAtLeast(0),
				clients = clients,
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
			result += ServerClient(
				name = name,
				clan = client.optString("clan").trim(),
				skinName = client.optJSONObject("skin")?.optString("name")?.trim().orEmpty(),
				country = client.optInt("country", -1),
				afk = client.optBoolean("afk", false),
				score = client.optInt("score", 0),
			)
		}
		return result
	}

	private fun clientsCount(info: JSONObject): Int = info.optJSONArray("clients")?.length() ?: 0

	private fun pickAddress(addresses: JSONArray?): String? {
		if(addresses == null || addresses.length() == 0) return null
		var fallback: String? = null
		for(i in 0 until addresses.length()) {
			val raw = addresses.optString(i).trim()
			if(raw.isEmpty()) continue
			if(raw.startsWith("tw-0.7+udp://")) return raw.substringAfter("://")
			if(fallback == null) fallback = raw.substringAfter("://")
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
	private const val DATE_PATTERN = "^\\d{4}-\\d{2}-\\d{2}$"

	suspend fun fetch(name: String): FriendProfile? = withContext(Dispatchers.IO) {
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
			if(code !in 200..299) return@withContext null
			val body = connection.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
			parseProfile(body, name)
		} catch(exception: Exception) {
			null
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
			val date = entry.optString("last_seen")
			if(!Regex(DATE_PATTERN).matches(date)) continue
			val seconds = entry.optLong("seconds_played", 0L)
			if(best == null || date > bestDate || (date == bestDate && seconds > bestSeconds)) {
				best = entry
				bestDate = date
				bestSeconds = seconds
			}
		}
		val selected = best ?: return FriendProfile(name, fetchedAt = System.currentTimeMillis())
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

object SkinRepository {
	private const val SKIN_URL = "https://skins.ddnet.org/skin/"
	private const val SKIN_ASSET_DIR = "asset_integrity_files/data/skins/"
	private val cache = ConcurrentHashMap<String, SkinAtlas>()
	private val missing = ConcurrentHashMap.newKeySet<String>()

	suspend fun load(context: Context, skinName: String, needGrayscale: Boolean): SkinAtlas? {
		val name = sanitize(skinName)
		cache[name]?.let { atlas ->
			if(!needGrayscale || atlas.grayscale != null) return atlas
		}
		return withContext(Dispatchers.IO) {
			val bitmap = loadBundled(context, name)
				?: loadRemote(name)
				?: if(name != "default") loadBundled(context, "default") else null
			if(bitmap == null) return@withContext cache[name]
			SkinAtlas(
				image = bitmap.asImageBitmap(),
				grayscale = if(needGrayscale) toGrayscale(bitmap).asImageBitmap() else null,
			).also { cache[name] = it }
		}
	}

	private fun sanitize(skinName: String): String {
		val cleaned = skinName.trim()
			.filter { it.isLetterOrDigit() || it == '_' || it == '-' || it == '.' }
			.take(64)
		return if(cleaned.isBlank() || cleaned == "." || cleaned == "..") "default" else cleaned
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

	private fun loadRemote(name: String): Bitmap? {
		if(missing.contains(name)) return null
		val encoded = URLEncoder.encode(name, "UTF-8")
		val connection = (URL(SKIN_URL + encoded + ".png").openConnection() as HttpURLConnection).apply {
			connectTimeout = 8_000
			readTimeout = 15_000
			requestMethod = "GET"
			setRequestProperty("User-Agent", "DDNet-Mobile-MVP/0.3")
		}
		return try {
			if(connection.responseCode !in 200..299) {
				missing += name
				null
			} else {
				connection.inputStream.use { BitmapFactory.decodeStream(it) }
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
}

object ServerPing {
	private val GET_INFO = byteArrayOf(
		0xFF.toByte(), 0xFF.toByte(), 0xFF.toByte(), 0xFF.toByte(),
		'g'.code.toByte(), 'i'.code.toByte(), 'e'.code.toByte(), '3'.code.toByte(),
	)

	suspend fun ping(address: String, timeoutMs: Int = 1_200): Int? = withContext(Dispatchers.IO) {
		val (host, port) = splitAddress(address) ?: return@withContext null
		val socket = if(host.contains(':')) {
			DatagramSocket()
		} else {
			DatagramSocket(0, InetAddress.getByName("0.0.0.0"))
		}
		try {
			socket.soTimeout = timeoutMs
			val token = (System.nanoTime() and 0xFF).toInt()
			val request = ByteArray(6) { 0xFF.toByte() } + GET_INFO + byteArrayOf(token.toByte())
			val target = InetSocketAddress(InetAddress.getByName(host), port)
			val start = System.nanoTime()
			socket.send(DatagramPacket(request, request.size, target))
			val buffer = ByteArray(2048)
			val response = DatagramPacket(buffer, buffer.size)
			val deadline = start + timeoutMs * 1_000_000L
			while(true) {
				val remaining = (deadline - System.nanoTime()) / 1_000_000L
				if(remaining <= 0) return@withContext null
				socket.soTimeout = remaining.coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
				response.setLength(buffer.size)
				socket.receive(response)
				if(response.length < 15) continue
				val data = response.data
				if(data[6] != 0xFF.toByte() || data[7] != 0xFF.toByte() ||
					data[8] != 0xFF.toByte() || data[9] != 0xFF.toByte() ||
					data[10] != 'i'.code.toByte() || data[11] != 'n'.code.toByte() ||
					data[12] != 'f'.code.toByte() || data[13] != '3'.code.toByte()) {
					continue
				}
				var end = 14
				while(end < response.length && data[end] != 0.toByte()) end++
				val receivedToken = String(data, 14, end - 14, Charsets.US_ASCII).toIntOrNull()
				if(receivedToken == token) {
					val elapsed = ((System.nanoTime() - start) / 1_000_000L).toInt()
					return@withContext elapsed
				}
			}
			@Suppress("UNREACHABLE_CODE")
			null
		} catch(exception: SocketTimeoutException) {
			null
		} catch(exception: Exception) {
			null
		} finally {
			socket.close()
		}
	}

	private fun splitAddress(address: String): Pair<String, Int>? {
		if(address.isBlank()) return null
		if(address.startsWith("[")) {
			val end = address.indexOf(']')
			if(end < 0) return null
			val host = address.substring(1, end)
			val port = address.substring(end + 1).removePrefix(":").toIntOrNull() ?: 8303
			return host to port
		}
		val first = address.indexOf(':')
		val last = address.lastIndexOf(':')
		if(last < 0) return address to 8303
		if(first in 1 until last) {
			return address to 8303
		}
		val host = address.substring(0, last)
		val port = address.substring(last + 1).toIntOrNull() ?: 8303
		return host to port
	}
}
