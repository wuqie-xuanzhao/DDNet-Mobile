package org.ddnet.client

import android.content.Context
import android.content.pm.ApplicationInfo
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale

enum class ThemeMode(val label: String) {
	SYSTEM("跟随系统"),
	LIGHT("浅色"),
	DARK("深色"),
}

enum class SkinSourceMode(val label: String) {
	OFFICIAL("官方"),
	COMMUNITY("社区"),
	OFF("不下载"),
	CUSTOM("自定义 URL"),
	DDSTATS("DDStats"),
}

data class LobbySettings(
	val onlyNonEmpty: Boolean = true,
	val autoSpectate: Boolean = true,
	val hideHud: Boolean = false,
	val sortByPing: Boolean = false,
	val vsync: Boolean = true,
	val panelOpacity: Int = 70,
	val themeMode: ThemeMode = ThemeMode.SYSTEM,
	val dynamicColor: Boolean = true,
	val oledDark: Boolean = false,
	val useMisans: Boolean = true,
	val playerName: String = "",
	val playerClan: String = "",
	val skinSource: SkinSourceMode = SkinSourceMode.OFFICIAL,
	val skinUrl: String = "https://skins.ddnet.org/skin/",
	val language: String = "system",
	val backend: String = "Vulkan",
	val accentColor: Int? = null,
	val debugMode: Boolean = false,
	val gameOptions: Map<GamePreference, Int> = emptyMap(),
)

class LobbySettingsStore(context: Context) {
	private val prefs = context.applicationContext.getSharedPreferences("ddnet_lobby", Context.MODE_PRIVATE)
	private val debuggable = (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0

	fun load(): LobbySettings {
		val persisted = LobbySettings(
			onlyNonEmpty = prefs.getBoolean("only_non_empty", true),
			autoSpectate = prefs.getBoolean("auto_spectate", true),
			hideHud = prefs.getBoolean("hide_spectator_icons", false),
			sortByPing = prefs.getBoolean("sort_by_ping", false),
			vsync = prefs.getBoolean("vsync", true),
			panelOpacity = prefs.getInt("panel_opacity", 70),
			themeMode = ThemeMode.entries.getOrElse(prefs.getInt("theme_mode", 0)) { ThemeMode.SYSTEM },
			dynamicColor = prefs.getBoolean("dynamic_color", true),
			oledDark = prefs.getBoolean("oled_dark", false),
			useMisans = prefs.getBoolean("use_misans", true),
			playerName = prefs.getString("player_name", "") ?: "",
			playerClan = prefs.getString("player_clan", "") ?: "",
			skinSource = SkinSourceMode.entries.getOrElse(prefs.getInt("skin_source", 0)) { SkinSourceMode.OFFICIAL },
			skinUrl = prefs.getString("skin_url", "https://skins.ddnet.org/skin/")
				?: "https://skins.ddnet.org/skin/",
			language = prefs.getString("language_file", null) ?: listOf("system",
				"languages/simplified_chinese.txt", "languages/traditional_chinese.txt", "",
				"languages/japanese.txt", "languages/korean.txt").getOrElse(prefs.getInt("language", 0)) { "system" },
			backend = prefs.getString("gfx_backend", "Vulkan") ?: "Vulkan",
			accentColor = if(prefs.contains("accent_color")) prefs.getInt("accent_color", 0) else null,
			debugMode = prefs.getBoolean("debug_mode", debuggable),
			gameOptions = GamePreference.entries.associateWith { option ->
				prefs.getInt("game_${option.name}", option.default).coerceIn(option.range)
			},
		)
		// ABI settings snapshot 是设置真值：SharedPreferences 只在进程首次经
		// initializeSettings 播种一次（玩家名/战队/皮肤/语言/后端/GameOptions
		// 全量），之后 save() 只把 ABI 同步过的值镜像回盘，不反向覆盖真值。
		// language 存的是选择值（"system"/文件路径），播种时原样进快照，
		// 进服时由 resolveGameLanguage 在壳层解析为实际语言文件。
		val spectator = SpectatorNative.initializeSettings(
			frameRate = persisted.gameOptions.gameValue(GamePreference.RenderFps),
			autoSpectate = persisted.autoSpectate,
			hideHud = persisted.hideHud,
			vsync = persisted.vsync,
			playerName = persisted.playerName,
			playerClan = persisted.playerClan,
			skinSource = persisted.skinSource.ordinal,
			skinUrl = persisted.skinUrl,
			languageFile = persisted.language,
			backend = persisted.backend,
			gameOptions = persisted.gameOptions.encodeGameOptions(),
		)
		return persisted.copy(
			autoSpectate = spectator.autoSpectate,
			hideHud = spectator.hideHud,
			vsync = spectator.vsync,
			gameOptions = persisted.gameOptions + (GamePreference.RenderFps to spectator.frameRate.coerceIn(0, 1000)),
		)
	}

	fun save(settings: LobbySettings) {
		val editor = prefs.edit()
			.putBoolean("only_non_empty", settings.onlyNonEmpty)
			.putBoolean("auto_spectate", settings.autoSpectate)
			.putBoolean("hide_spectator_icons", settings.hideHud)
			.putBoolean("sort_by_ping", settings.sortByPing)
			.putBoolean("vsync", settings.vsync)
			.putInt("panel_opacity", settings.panelOpacity)
			.putInt("theme_mode", settings.themeMode.ordinal)
			.putBoolean("dynamic_color", settings.dynamicColor)
			.putBoolean("oled_dark", settings.oledDark)
			.putBoolean("use_misans", settings.useMisans)
			.putString("player_name", settings.playerName)
			.putString("player_clan", settings.playerClan)
			.putInt("skin_source", settings.skinSource.ordinal)
			.putString("skin_url", settings.skinUrl)
			.putString("language_file", settings.language)
			.remove("language")
			.putString("gfx_backend", settings.backend)
			.putBoolean("debug_mode", settings.debugMode)
		if(settings.accentColor == null) editor.remove("accent_color")
		else editor.putInt("accent_color", settings.accentColor)
		for(option in GamePreference.entries) editor.putInt("game_${option.name}", settings.gameOptions.gameValue(option))
		editor.apply()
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
