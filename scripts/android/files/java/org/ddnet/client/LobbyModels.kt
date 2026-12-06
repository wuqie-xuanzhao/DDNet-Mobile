package org.ddnet.client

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
import java.util.Locale

data class ServerInfo(
	val address: String,
	val name: String,
	val mapName: String,
	val gameType: String,
	val communityId: String,
	val location: String,
	val players: Int,
	val maxPlayers: Int,
	val clientNames: List<String>,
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
			val players = if(info.has("num_players")) info.optInt("num_players", 0) else clientsCount(info)
			val maxPlayers = info.optInt("max_players", info.optInt("max_clients", 0))
			val clientNames = readClientNames(info)
			servers += ServerInfo(
				address = address,
				name = name,
				mapName = info.optJSONObject("map")?.optString("name")?.trim().orEmpty(),
				gameType = info.optString("game_type").trim(),
				communityId = communityId,
				location = item.optString("location").trim(),
				players = players.coerceAtLeast(0),
				maxPlayers = maxPlayers.coerceAtLeast(0),
				clientNames = clientNames,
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

	private fun readClientNames(info: JSONObject): List<String> {
		val clients = info.optJSONArray("clients") ?: return emptyList()
		val result = ArrayList<String>(clients.length())
		for(i in 0 until clients.length()) {
			val client = clients.optJSONObject(i) ?: continue
			val name = client.optString("name").trim()
			if(name.isNotEmpty()) result += name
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
