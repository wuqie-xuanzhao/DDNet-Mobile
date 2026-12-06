package org.ddnet.client

import android.content.Context

data class LobbySettings(
	val onlyNonEmpty: Boolean = true,
	val autoSpectate: Boolean = true,
	val hideHud: Boolean = true,
	val sortByPing: Boolean = false,
)

class LobbySettingsStore(context: Context) {
	private val prefs = context.applicationContext.getSharedPreferences("ddnet_lobby", Context.MODE_PRIVATE)

	fun load(): LobbySettings = LobbySettings(
		onlyNonEmpty = prefs.getBoolean("only_non_empty", true),
		autoSpectate = prefs.getBoolean("auto_spectate", true),
		hideHud = prefs.getBoolean("hide_hud", true),
		sortByPing = prefs.getBoolean("sort_by_ping", false),
	)

	fun save(settings: LobbySettings) {
		prefs.edit()
			.putBoolean("only_non_empty", settings.onlyNonEmpty)
			.putBoolean("auto_spectate", settings.autoSpectate)
			.putBoolean("hide_hud", settings.hideHud)
			.putBoolean("sort_by_ping", settings.sortByPing)
			.apply()
	}
}

class FriendsStore(context: Context) {
	private val prefs = context.applicationContext.getSharedPreferences("ddnet_lobby", Context.MODE_PRIVATE)

	fun load(): Set<String> = prefs.getStringSet("friends", emptySet()).orEmpty().toSet()

	fun save(friends: Set<String>) {
		prefs.edit().putStringSet("friends", friends).apply()
	}
}
