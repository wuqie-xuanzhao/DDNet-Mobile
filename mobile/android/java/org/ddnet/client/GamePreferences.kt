package org.ddnet.client

import android.content.Context
import android.os.LocaleList
import java.util.Locale

internal data class GameLanguageOption(val file: String, val label: String, val tags: List<String> = emptyList())

@Volatile private var cachedGameLanguages: List<GameLanguageOption>? = null

internal fun gameLanguages(context: Context): List<GameLanguageOption> {
	cachedGameLanguages?.let { return it }
	val entries = runCatching {
		context.assets.open("asset_integrity_files/data/languages/index.txt").bufferedReader().useLines { lines ->
			lines.map(String::trim).filter { it.isNotEmpty() && !it.startsWith('#') }
				.chunked(4).filter { it.size == 4 }.map {
					GameLanguageOption("languages/${it[0]}.txt", it[1].removePrefix("== "),
						it[3].removePrefix("== ").split(';'))
				}.toList()
		}
	}.getOrDefault(emptyList())
	return (listOf(GameLanguageOption("system", "跟随系统"), GameLanguageOption("", "English")) + entries)
		.also { if(entries.isNotEmpty()) cachedGameLanguages = it }
}

internal fun resolveGameLanguage(selected: String, languages: List<GameLanguageOption>, locales: LocaleList): String {
	if(selected != "system") return languages.firstOrNull { it.file == selected }?.file.orEmpty()
	for(index in 0 until locales.size()) {
		val locale = locales[index]
		if(locale.language == Locale.ENGLISH.language) return ""
		val chineseScript = if(locale.language == "zh" && locale.script.isEmpty()) {
			if(locale.country in setOf("TW", "HK", "MO")) "zh-Hant" else "zh-Hans"
		} else ""
		val candidates = listOf(locale.toLanguageTag(), "${locale.language}-${locale.script}",
			"${locale.language}-${locale.country}", chineseScript, locale.language).filter(String::isNotEmpty)
		for(tag in candidates) {
			languages.firstOrNull { option -> option.tags.any { it.equals(tag, ignoreCase = true) } }?.let { return it.file }
		}
	}
	return ""
}

internal fun fitGameUtf8(text: String, capacity: Int): String {
	var end = 0
	var bytes = 0
	while(end < text.length) {
		val codePoint = text.codePointAt(end)
		if(codePoint == 0 || codePoint in 0xD800..0xDFFF) break
		val nextBytes = when {
			codePoint <= 0x7F -> 1
			codePoint <= 0x7FF -> 2
			codePoint <= 0xFFFF -> 3
			else -> 4
		}
		if(bytes + nextBytes > capacity) break
		bytes += nextBytes
		end += Character.charCount(codePoint)
	}
	return text.substring(0, end)
}

enum class GamePreference(val wireId: Int, val label: String, val default: Int, val range: IntRange) {
	Fps(1, "显示 FPS", 0, 0..1),
	Nameplates(2, "显示昵称", 1, 0..1),
	Clan(3, "显示战队", 0, 0..1),
	HookGuide(4, "他人钩索辅助线", 1, 0..1),
	OtherTeams(5, "非同队玩家", 1, 0..2),
	Chat(6, "聊天框", 1, 0..1),
	KillFeed(7, "击杀提示", 1, 0..1),
	HighDetail(8, "地图高细节", 1, 0..1),
	AutoDemo(9, "自动录制", 1, 0..1),
	AutoDemoLimit(10, "保留回放数", 20, 0..1000),
	MainVolume(11, "主音量", 30, 0..100),
	AmbientVolume(12, "环境音量", 100, 0..100),
	EffectsVolume(13, "音效音量", 100, 0..100),
	UiVolume(14, "界面音量", 100, 0..100),
	ShowMotd(15, "显示服务器 MOTD", 1, 0..1),
	RenderFps(16, "渲染帧率上限", 0, 0..1000),
	FreeViewSmooth(17, "自由视角拖拽平滑", 60, 0..100),
	DragSpeed(18, "自由视角拖动速度", 100, 50..300),
	ShowScoreHud(20, "显示分数 HUD", 0, 0..1),
}

internal fun Map<GamePreference, Int>.gameValue(option: GamePreference): Int =
	(get(option) ?: option.default).coerceIn(option.range)

internal fun Map<GamePreference, Int>.encodeGameOptions(): IntArray = buildList {
	add(1) // Android session options wire version.
	for(option in GamePreference.entries) {
		add(option.wireId)
		add(gameValue(option))
	}
}.toIntArray()
