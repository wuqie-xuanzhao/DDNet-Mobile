package org.ddnet.client

import android.app.WallpaperColors
import android.app.WallpaperManager
import android.content.Context
import android.graphics.Color as AndroidColor
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.compose.material3.ColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import kotlin.math.abs

/**
 * 用一个种子色生成完整的 M3 角色色板（深浅两套共用）。
 * 不能只从基础色板替换 primary 等少数角色：未替换的背景/卡片/描边仍是基础色板的蓝灰，
 * 选非蓝强调色或非蓝壁纸种子时整页仍会偏蓝。
 */
internal fun deriveThemeScheme(seed: Color, dark: Boolean, base: ColorScheme): ColorScheme {
	fun neutral(level: Float) = Color(level, level, level, 1f)
	fun tinted(level: Float, amount: Float) = lerp(neutral(level), seed, amount)
	fun inkFor(background: Color): Color {
		val lum = background.luminance()
		val darkContrast = (lum + 0.05f) / 0.05f
		val lightContrast = 1.05f / (lum + 0.05f)
		return if(darkContrast >= lightContrast) Color.Black else Color.White
	}

	val surfaceLowest = tinted(if(dark) 0.045f else 1.0f, if(dark) 0.04f else 0.02f)
	val surfaceLow = tinted(if(dark) 0.085f else 0.965f, if(dark) 0.05f else 0.03f)
	val surfaceContainer = tinted(if(dark) 0.115f else 0.94f, if(dark) 0.05f else 0.035f)
	val surfaceHigh = tinted(if(dark) 0.15f else 0.91f, if(dark) 0.055f else 0.04f)
	val surfaceHighest = tinted(if(dark) 0.185f else 0.87f, if(dark) 0.06f else 0.045f)
	val surface = tinted(if(dark) 0.075f else 0.975f, if(dark) 0.045f else 0.03f)
	val surfaceDim = tinted(if(dark) 0.06f else 0.90f, if(dark) 0.04f else 0.04f)
	val surfaceBright = tinted(if(dark) 0.25f else 1.0f, if(dark) 0.06f else 0.02f)
	val surfaceVariant = tinted(if(dark) 0.24f else 0.89f, if(dark) 0.10f else 0.08f)
	val onSurface = tinted(if(dark) 0.93f else 0.10f, 0.03f)
	val onSurfaceVariant = tinted(if(dark) 0.75f else 0.38f, 0.05f)
	val outline = tinted(if(dark) 0.58f else 0.50f, 0.08f)
	val outlineVariant = tinted(if(dark) 0.32f else 0.80f, 0.08f)

	val primary = if(dark) lerp(seed, Color.White, 0.34f) else lerp(seed, Color.Black, 0.18f)
	val primaryContainer = if(dark) lerp(neutral(0.10f), seed, 0.36f) else lerp(neutral(0.95f), seed, 0.24f)
	val secondary = lerp(seed, if(dark) neutral(0.80f) else neutral(0.30f), 0.42f)
	val secondaryContainer = if(dark) lerp(neutral(0.10f), secondary, 0.30f) else lerp(neutral(0.95f), secondary, 0.20f)
	val tertiary = lerp(seed, if(dark) Color(0xFF9ED8B8) else Color(0xFF28694E), 0.45f)
	val tertiaryContainer = if(dark) lerp(neutral(0.10f), tertiary, 0.30f) else lerp(neutral(0.95f), tertiary, 0.20f)
	val inverseSurface = tinted(if(dark) 0.92f else 0.20f, 0.04f)
	val inverseOnSurface = tinted(if(dark) 0.15f else 0.94f, 0.03f)
	val inversePrimary = if(dark) lerp(seed, Color.Black, 0.18f) else lerp(seed, Color.White, 0.34f)

	fun fixedSet(tone: Color): Array<Color> = arrayOf(
		lerp(tone, Color.White, 0.55f),
		lerp(tone, Color.White, 0.35f),
		neutral(0.08f),
		lerp(tone, Color.Black, 0.55f),
	)
	val primaryFixed = fixedSet(primary)
	val secondaryFixed = fixedSet(secondary)
	val tertiaryFixed = fixedSet(tertiary)

	return base.copy(
		primary = primary,
		onPrimary = inkFor(primary),
		primaryContainer = primaryContainer,
		onPrimaryContainer = inkFor(primaryContainer),
		inversePrimary = inversePrimary,
		secondary = secondary,
		onSecondary = inkFor(secondary),
		secondaryContainer = secondaryContainer,
		onSecondaryContainer = inkFor(secondaryContainer),
		tertiary = tertiary,
		onTertiary = inkFor(tertiary),
		tertiaryContainer = tertiaryContainer,
		onTertiaryContainer = inkFor(tertiaryContainer),
		background = surface,
		onBackground = onSurface,
		surface = surface,
		onSurface = onSurface,
		surfaceVariant = surfaceVariant,
		onSurfaceVariant = onSurfaceVariant,
		surfaceTint = primary,
		inverseSurface = inverseSurface,
		inverseOnSurface = inverseOnSurface,
		outline = outline,
		outlineVariant = outlineVariant,
		surfaceBright = surfaceBright,
		surfaceDim = surfaceDim,
		surfaceContainer = surfaceContainer,
		surfaceContainerHigh = surfaceHigh,
		surfaceContainerHighest = surfaceHighest,
		surfaceContainerLow = surfaceLow,
		surfaceContainerLowest = surfaceLowest,
		primaryFixed = primaryFixed[0],
		primaryFixedDim = primaryFixed[1],
		onPrimaryFixed = primaryFixed[2],
		onPrimaryFixedVariant = primaryFixed[3],
		secondaryFixed = secondaryFixed[0],
		secondaryFixedDim = secondaryFixed[1],
		onSecondaryFixed = secondaryFixed[2],
		onSecondaryFixedVariant = secondaryFixed[3],
		tertiaryFixed = tertiaryFixed[0],
		tertiaryFixedDim = tertiaryFixed[1],
		onTertiaryFixed = tertiaryFixed[2],
		onTertiaryFixedVariant = tertiaryFixed[3],
	)
}

internal data class WallpaperThemeSeed(val seed: Color, val candidates: List<Color>)

private fun hsvOf(color: Color): FloatArray {
	val hsv = FloatArray(3)
	AndroidColor.colorToHSV(color.toArgb(), hsv)
	return hsv
}

/**
 * 系统壁纸提取出的主/次/三色中选种子：主色彩度足够就用主色，否则用彩度最高的候选，
 * 避免灰白壁纸把整套配色压成无彩度。
 */
internal fun wallpaperThemeSeed(colors: WallpaperColors?): WallpaperThemeSeed? {
	if(colors == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.O_MR1) return null
	val candidates = listOfNotNull(colors.primaryColor, colors.secondaryColor, colors.tertiaryColor)
		.map { Color(it.toArgb()) }
	if(candidates.isEmpty()) return null
	val primary = candidates.first()
	val primaryHsv = hsvOf(primary)
	val seed = if(primaryHsv[1] >= 0.18f) {
		primary
	} else {
		candidates.maxByOrNull { color ->
			val hsv = hsvOf(color)
			hsv[1] * (0.4f + 0.6f * hsv[2])
		} ?: primary
	}
	return WallpaperThemeSeed(seed, candidates)
}

/** 系统动态色板主色是否落在壁纸候选色相附近；色相差异大说明 ROM 没有真正跟随壁纸。 */
internal fun matchesWallpaperHue(color: Color, wallpaper: WallpaperThemeSeed, tolerance: Float = 45f): Boolean {
	val target = hsvOf(color)
	if(target[1] < 0.15f) return true
	return wallpaper.candidates.any { candidate ->
		val hsv = hsvOf(candidate)
		if(hsv[1] < 0.15f) return@any true
		val delta = abs(target[0] - hsv[0])
		minOf(delta, 360f - delta) <= tolerance
	}
}

private fun readWallpaperSeed(context: Context): WallpaperThemeSeed? {
	if(Build.VERSION.SDK_INT < Build.VERSION_CODES.O_MR1) return null
	return runCatching {
		val manager = WallpaperManager.getInstance(context)
		wallpaperThemeSeed(manager.getWallpaperColors(WallpaperManager.FLAG_SYSTEM))
	}.getOrNull()
}

/** 动态取色：壁纸颜色变化时刷新种子（不依赖系统是否提供 Material You 动态色板）。 */
@Composable
internal fun rememberWallpaperThemeSeed(): WallpaperThemeSeed? {
	val context = LocalContext.current
	if(Build.VERSION.SDK_INT < Build.VERSION_CODES.O_MR1) return null
	var seed by remember(context) { mutableStateOf(readWallpaperSeed(context)) }
	DisposableEffect(context) {
		if(Build.VERSION.SDK_INT < Build.VERSION_CODES.O_MR1) return@DisposableEffect onDispose {}
		val manager = runCatching { WallpaperManager.getInstance(context) }.getOrNull()
		val listener = object : WallpaperManager.OnColorsChangedListener {
			override fun onColorsChanged(colors: WallpaperColors?, which: Int) {
				if(which and WallpaperManager.FLAG_SYSTEM == 0) return
				val next = wallpaperThemeSeed(colors)
				if(next != null) seed = next
			}
		}
		if(manager != null) {
			runCatching { manager.addOnColorsChangedListener(listener, Handler(Looper.getMainLooper())) }
		}
		onDispose {
			if(manager != null) runCatching { manager.removeOnColorsChangedListener(listener) }
		}
	}
	return seed
}

internal fun dynamicColorSupported(): Boolean = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1
