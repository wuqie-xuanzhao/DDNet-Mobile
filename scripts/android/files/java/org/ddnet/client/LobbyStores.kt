package org.ddnet.client

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale

enum class ThemeMode(val label: String) {
	SYSTEM("跟随系统"),
	LIGHT("浅色"),
	DARK("深色"),
}

data class LobbySettings(
	val onlyNonEmpty: Boolean = true,
	val autoSpectate: Boolean = true,
	val hideHud: Boolean = false,
	val sortByPing: Boolean = false,
	val frameRate: Int = 0,
	val themeMode: ThemeMode = ThemeMode.SYSTEM,
	val dynamicColor: Boolean = true,
)

class LobbySettingsStore(context: Context) {
	private val prefs = context.applicationContext.getSharedPreferences("ddnet_lobby", Context.MODE_PRIVATE)

	fun load(): LobbySettings = LobbySettings(
		onlyNonEmpty = prefs.getBoolean("only_non_empty", true),
		autoSpectate = prefs.getBoolean("auto_spectate", true),
		hideHud = prefs.getBoolean("hide_spectator_icons", false),
		sortByPing = prefs.getBoolean("sort_by_ping", false),
		frameRate = prefs.getInt("frame_rate", 0),
		themeMode = ThemeMode.entries.getOrElse(prefs.getInt("theme_mode", 0)) { ThemeMode.SYSTEM },
		dynamicColor = prefs.getBoolean("dynamic_color", true),
	)

	fun save(settings: LobbySettings) {
		prefs.edit()
			.putBoolean("only_non_empty", settings.onlyNonEmpty)
			.putBoolean("auto_spectate", settings.autoSpectate)
			.putBoolean("hide_spectator_icons", settings.hideHud)
			.putBoolean("sort_by_ping", settings.sortByPing)
			.putInt("frame_rate", settings.frameRate)
			.putInt("theme_mode", settings.themeMode.ordinal)
			.putBoolean("dynamic_color", settings.dynamicColor)
			.apply()
	}
}

data class FriendEntry(
	val name: String,
	val pinned: Boolean = false,
	val addedAt: Long = System.currentTimeMillis(),
	val clan: String = "",
	val category: String = "",
	val note: String = "",
) {
	val key: String get() = "${name.lowercase(Locale.ROOT)}\u0000${clan.lowercase(Locale.ROOT)}"
	val label: String get() = name.ifEmpty { clan }

	fun matches(client: ServerClient): Boolean =
		(name.isEmpty() || name.equals(client.name, ignoreCase = true)) &&
			(clan.isEmpty() || clan.equals(client.clan, ignoreCase = true))
}

class FriendsStore(context: Context) {
	private val prefs = context.applicationContext.getSharedPreferences("ddnet_lobby", Context.MODE_PRIVATE)

	fun load(): List<FriendEntry> {
		val stored = prefs.getString(KEY_ENTRIES, null)
		if(stored != null) {
			val result = ArrayList<FriendEntry>()
			try {
				val array = JSONArray(stored)
				for(i in 0 until array.length()) {
					val item = array.optJSONObject(i) ?: continue
					val name = item.optString("name").trim()
					val entry = FriendEntry(
						name = name,
						pinned = item.optBoolean("pinned", false),
						addedAt = item.optLong("added_at", 0L),
						clan = item.optString("clan").trim(),
						category = item.optString("category"),
						note = item.optString("note"),
					)
					if(entry.label.isNotEmpty() && result.none { it.key == entry.key }) result += entry
				}
			} catch(exception: Exception) {
				return emptyList()
			}
			return result
		}
		return migrateLegacy()
	}

	fun save(friends: List<FriendEntry>) {
		val array = JSONArray()
		for(friend in friends) {
			array.put(
				JSONObject()
					.put("name", friend.name)
					.put("pinned", friend.pinned)
					.put("added_at", friend.addedAt)
					.put("clan", friend.clan)
					.put("category", friend.category)
					.put("note", friend.note),
			)
		}
		prefs.edit().putString(KEY_ENTRIES, array.toString()).apply()
	}

	private fun migrateLegacy(): List<FriendEntry> {
		val legacy = prefs.getStringSet("friends", emptySet()).orEmpty()
		if(legacy.isEmpty()) return emptyList()
		val migrated = legacy
			.mapNotNull { it.trim().takeIf(String::isNotEmpty) }
			.distinctBy { it.lowercase(Locale.ROOT) }
			.sortedBy { it.lowercase(Locale.ROOT) }
			.map { FriendEntry(it) }
		save(migrated)
		prefs.edit().remove("friends").apply()
		return migrated
	}

	private companion object {
		const val KEY_ENTRIES = "friend_entries_v2"
	}
}

class FriendProfileStore(context: Context) {
	private val prefs = context.applicationContext.getSharedPreferences("ddnet_lobby", Context.MODE_PRIVATE)

	fun load(): Map<String, FriendProfile> {
		val stored = prefs.getString(KEY_PROFILES, null) ?: return emptyMap()
		val result = HashMap<String, FriendProfile>()
		try {
			val root = JSONObject(stored)
			val keys = root.keys()
			while(keys.hasNext()) {
				val key = keys.next()
				val item = root.optJSONObject(key) ?: continue
				val name = item.optString("name").trim()
				if(name.isEmpty()) continue
				result[key.lowercase(Locale.ROOT)] = FriendProfile(
					name = name,
					lastSeen = item.optString("last_seen"),
					skinName = item.optString("skin_name"),
					clan = item.optString("clan"),
					country = item.optInt("country", -1),
					colorBody = if(item.isNull("color_body")) null else item.optInt("color_body"),
					colorFeet = if(item.isNull("color_feet")) null else item.optInt("color_feet"),
					fetchedAt = item.optLong("fetched_at", 0L),
				)
			}
		} catch(exception: Exception) {
			return emptyMap()
		}
		return result
	}

	fun save(profiles: Map<String, FriendProfile>) {
		val root = JSONObject()
		for((key, profile) in profiles) {
			val item = JSONObject()
				.put("name", profile.name)
				.put("last_seen", profile.lastSeen)
				.put("skin_name", profile.skinName)
				.put("clan", profile.clan)
				.put("country", profile.country)
				.put("fetched_at", profile.fetchedAt)
			profile.colorBody?.let { item.put("color_body", it) }
			profile.colorFeet?.let { item.put("color_feet", it) }
			root.put(key, item)
		}
		prefs.edit().putString(KEY_PROFILES, root.toString()).apply()
	}

	private companion object {
		const val KEY_PROFILES = "friend_profiles_v1"
	}
}
