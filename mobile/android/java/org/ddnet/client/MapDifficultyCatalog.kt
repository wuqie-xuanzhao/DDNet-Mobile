package org.ddnet.client

import android.content.Context
import android.util.AtomicFile
import androidx.compose.runtime.Immutable
import org.json.JSONArray
import java.io.File
import java.net.HttpURLConnection
import java.net.URI

private val difficultyCategories = linkedMapOf(
	"DDmaX Pro" to "古典专业", "DDmaX Next" to "古典进阶", "DDmaX Easy" to "古典简单", "DDmaX Nut" to "古典极难",
	"Novice" to "简单", "Moderate" to "中阶", "Brutal" to "高阶", "Insane" to "疯狂",
	"Dummy" to "分身", "Solo" to "单人", "Oldschool" to "经典", "Race" to "竞速", "Fun" to "娱乐", "Event" to "活动",
)

@Immutable
data class MapDifficulty(val category: String, val stars: Int) {
	val label: String = "${difficultyCategories[category] ?: category} ${"★".repeat(stars)}${"☆".repeat(5 - stars)}"
}

internal class MapDifficultyCatalog private constructor(private val byMap: Map<String, List<MapDifficulty>>) {
	fun find(mapName: String, serverName: String): MapDifficulty? {
		val entries = byMap[mapName] ?: return null
		val name = serverName.replace("DDmaX.", "DDmaX ", ignoreCase = true)
		val hint = difficultyCategories.keys.firstOrNull { category ->
			name.contains(" $category ", ignoreCase = true) || name.endsWith(" $category", ignoreCase = true)
		}
		return if(hint != null) entries.firstOrNull { it.category == hint } else entries.singleOrNull()
	}

	companion object {
		private const val MAX_BYTES = 4 * 1024 * 1024
		private const val CACHE_AGE_MS = 24 * 60 * 60 * 1000L
		private const val ASSET = "asset_integrity_files/data/ddnet-map-difficulty.json"

		private fun loadBundled(context: Context): MapDifficultyCatalog = runCatching {
			context.assets.open(ASSET).use { parse(it.bufferedReader(Charsets.UTF_8).readText()) }
		}.getOrElse { MapDifficultyCatalog(emptyMap()) }

		fun cached(context: Context): MapDifficultyCatalog = runCatching {
			val file = context.cacheDir.resolve("map-difficulty/ddnet.json")
			parse(AtomicFile(file).readFully().toString(Charsets.UTF_8))
		}.getOrElse { loadBundled(context) }

		fun refresh(context: Context): MapDifficultyCatalog {
			val folder = context.cacheDir.resolve("map-difficulty")
			val file = File(folder, "ddnet.json")
			val cache = AtomicFile(file)
			val previous = cached(context)
			if(System.currentTimeMillis() - file.lastModified() in 0 until CACHE_AGE_MS) return previous

			return runCatching {
				val connection = URI("https://ddnet.org/releases/maps.json").toURL().openConnection() as HttpURLConnection
				val bytes = try {
					connection.connectTimeout = 4_000
					connection.readTimeout = 6_000
					connection.inputStream.use { input ->
						val data = java.io.ByteArrayOutputStream()
						val buffer = ByteArray(16 * 1024)
						while(true) {
							val count = input.read(buffer)
							if(count < 0) break
							require(data.size() + count <= MAX_BYTES)
							data.write(buffer, 0, count)
						}
						data.toByteArray()
					}
				} finally {
					connection.disconnect()
				}
				val catalog = parse(bytes.toString(Charsets.UTF_8))
				folder.mkdirs()
				val output = cache.startWrite()
				try {
					output.write(bytes)
					cache.finishWrite(output)
				} catch(error: Exception) {
					cache.failWrite(output)
					throw error
				}
				catalog
			}.getOrDefault(previous)
		}

		private fun parse(body: String): MapDifficultyCatalog {
			val maps = JSONArray(body)
			val entries = mutableMapOf<String, MutableList<MapDifficulty>>()
			for(index in 0 until maps.length()) {
				val map = maps.optJSONObject(index) ?: continue
				val name = map.optString("name")
				val type = map.optString("type").replace("DDmaX.", "DDmaX ")
				val stars = map.optInt("difficulty", -1)
				if(name.isNotBlank() && type in difficultyCategories && stars in 0..5) {
					val entry = MapDifficulty(type, stars)
					val difficulties = entries.getOrPut(name) { mutableListOf() }
					if(entry !in difficulties) difficulties.add(entry)
				}
			}
			require(entries.isNotEmpty())
			return MapDifficultyCatalog(entries)
		}
	}
}
