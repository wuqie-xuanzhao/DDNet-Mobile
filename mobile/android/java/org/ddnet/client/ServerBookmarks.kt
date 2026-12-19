package org.ddnet.client

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

internal data class ServerBookmark(val address: String, val name: String) {
	val key get() = address.substringAfter("://")
}

internal class ServerBookmarks(context: Context) {
	private val prefs = context.getSharedPreferences("server_bookmarks", Context.MODE_PRIVATE)

	fun load(key: String): List<ServerBookmark> {
		val items = runCatching { JSONArray(prefs.getString(key, "[]")) }.getOrElse { JSONArray() }
		return (0 until items.length()).mapNotNull { index ->
			val item = items.optJSONObject(index) ?: return@mapNotNull null
			val address = normalizeServerAddress(item.optString("address")) ?: return@mapNotNull null
			ServerBookmark(address, item.optString("name").ifBlank { address })
		}
	}

	fun save(key: String, bookmarks: List<ServerBookmark>) {
		val items = JSONArray()
		bookmarks.forEach { items.put(JSONObject().put("address", it.address).put("name", it.name)) }
		prefs.edit().putString(key, items.toString()).apply()
	}
}

internal fun normalizeServerAddress(input: String): String? = SpectatorNative.normalizeServerAddress(input)
