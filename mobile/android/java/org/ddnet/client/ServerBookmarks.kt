package org.ddnet.client

import android.content.Context
import java.net.URI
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

internal fun normalizeServerAddress(input: String): String? {
	val raw = input.trim()
	val scheme = raw.substringBefore("://", "tw-0.6+udp")
	if(scheme != "tw-0.6+udp" && scheme != "tw-0.7+udp") return null
	val uri = runCatching { URI("$scheme://${raw.substringAfter("://")}") }.getOrNull() ?: return null
	if(uri.host == null || uri.port !in 1..65535 || uri.userInfo != null ||
		!uri.path.isNullOrEmpty() || uri.query != null || uri.fragment != null
	) return null
	return "$scheme://${uri.host.lowercase()}:${uri.port}"
}
