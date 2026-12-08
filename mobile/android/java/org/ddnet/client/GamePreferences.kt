package org.ddnet.client

import android.content.Context
import java.util.Locale

internal data class GameLanguageOption(val file: String, val label: String, val tags: List<String> = emptyList())

internal fun gameLanguages(context: Context): List<GameLanguageOption> {
	val entries = runCatching {
		context.assets.open("asset_integrity_files/data/languages/index.txt").bufferedReader().useLines { lines ->
			lines.map(String::trim).filter { it.isNotEmpty() && !it.startsWith('#') }
				.chunked(4).filter { it.size == 4 }.map {
					GameLanguageOption("languages/${it[0]}.txt", it[1].removePrefix("== "),
						it[3].removePrefix("== ").split(';'))
				}.toList()
		}
	}.getOrDefault(emptyList())
	return listOf(GameLanguageOption("system", "跟随系统"), GameLanguageOption("", "English")) + entries
}

internal fun resolveGameLanguage(selected: String, languages: List<GameLanguageOption>, locale: Locale): String {
	if(selected != "system") return languages.firstOrNull { it.file == selected }?.file.orEmpty()
	val candidates = listOf(locale.toLanguageTag(), "${locale.language}-${locale.script}",
		"${locale.language}-${locale.country}", locale.language)
	for(tag in candidates) {
		languages.firstOrNull { option -> option.tags.any { it.equals(tag, ignoreCase = true) } }?.let { return it.file }
	}
	return ""
}

enum class GamePreference(val label: String, val default: Int, val range: IntRange) {
	Fps("显示 FPS", 0, 0..1),
	Nameplates("显示昵称", 1, 0..1),
	Clan("显示战队", 0, 0..1),
	HookGuide("他人钩索辅助线", 1, 0..1),
	OtherTeams("非同队玩家", 1, 0..2),
	Chat("聊天框", 1, 0..1),
	KillFeed("击杀提示", 1, 0..1),
	HighDetail("地图高细节", 1, 0..1),
	AutoDemo("自动录制", 1, 0..1),
	AutoDemoLimit("保留回放数", 20, 1..1000),
	MainVolume("主音量", 30, 0..100),
	AmbientVolume("环境音量", 100, 0..100),
	EffectsVolume("音效音量", 100, 0..100),
	UiVolume("界面音量", 100, 0..100),
	ShowMotd("显示服务器 MOTD", 1, 0..1),
	RenderFps("渲染帧率上限", 0, 0..1000),
}

internal fun Map<GamePreference, Int>.gameValue(option: GamePreference): Int =
	(get(option) ?: option.default).coerceIn(option.range)
