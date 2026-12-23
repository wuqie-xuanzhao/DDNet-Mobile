package org.ddnet.client

import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.max
import kotlin.math.min

class LobbyThemePaletteTest {
	private fun hueOf(color: Color): Float? {
		val r = color.red
		val g = color.green
		val b = color.blue
		val hi = maxOf(r, g, b)
		val lo = minOf(r, g, b)
		val chroma = hi - lo
		if(chroma < 0.04f) return null
		val hue = when(hi) {
			r -> 60f * (((g - b) / chroma) % 6f)
			g -> 60f * ((b - r) / chroma + 2f)
			else -> 60f * ((r - g) / chroma + 4f)
		}
		return (hue + 360f) % 360f
	}

	private fun roles(scheme: androidx.compose.material3.ColorScheme) = listOf(
		"primary" to scheme.primary,
		"onPrimary" to scheme.onPrimary,
		"primaryContainer" to scheme.primaryContainer,
		"onPrimaryContainer" to scheme.onPrimaryContainer,
		"secondary" to scheme.secondary,
		"onSecondary" to scheme.onSecondary,
		"secondaryContainer" to scheme.secondaryContainer,
		"onSecondaryContainer" to scheme.onSecondaryContainer,
		"tertiary" to scheme.tertiary,
		"onTertiary" to scheme.onTertiary,
		"tertiaryContainer" to scheme.tertiaryContainer,
		"onTertiaryContainer" to scheme.onTertiaryContainer,
		"background" to scheme.background,
		"onBackground" to scheme.onBackground,
		"surface" to scheme.surface,
		"onSurface" to scheme.onSurface,
		"surfaceVariant" to scheme.surfaceVariant,
		"onSurfaceVariant" to scheme.onSurfaceVariant,
		"outline" to scheme.outline,
		"outlineVariant" to scheme.outlineVariant,
		"surfaceContainerLowest" to scheme.surfaceContainerLowest,
		"surfaceContainerLow" to scheme.surfaceContainerLow,
		"surfaceContainer" to scheme.surfaceContainer,
		"surfaceContainerHigh" to scheme.surfaceContainerHigh,
		"surfaceContainerHighest" to scheme.surfaceContainerHighest,
		"surfaceDim" to scheme.surfaceDim,
		"surfaceBright" to scheme.surfaceBright,
	)

	@Test
	fun nonBlueSeedDoesNotKeepBlueBaseRoles() {
		val seeds = listOf(0xFF43805F, 0xFFAB633C, 0xFFC2587A, 0xFFB44A48, 0xFFB07D2B)
		for(dark in listOf(true, false)) {
			val base = if(dark) darkColorScheme() else lightColorScheme()
			for(seedHex in seeds) {
				val scheme = deriveThemeScheme(Color(seedHex), dark, base)
				assertNotEquals("surface retained base blue-gray", base.surfaceContainerLow, scheme.surfaceContainerLow)
				for((name, color) in roles(scheme)) {
					val hue = hueOf(color)
					val blueHue = hue != null && hue in 190f..265f
					assertTrue("${seedHex.toString(16)} $name is still blue: $color (hue=$hue)", !blueHue)
				}
			}
		}
	}

	private fun contrast(first: Color, second: Color): Float {
		val a = first.luminance()
		val b = second.luminance()
		val hi = max(a, b)
		val lo = min(a, b)
		return (hi + 0.05f) / (lo + 0.05f)
	}

	@Test
	fun derivedRoleInkMeetsContrast() {
		val seeds = listOf(0xFF5A9A96, 0xFFB08E5C, 0xFFC98C99, 0xFF6A8F6B,
			0xFF43805F, 0xFFAB633C, 0xFFC2587A, 0xFFB44A48, 0xFFB07D2B)
		for(dark in listOf(true, false)) {
			val base = if(dark) darkColorScheme() else lightColorScheme()
			for(seedHex in seeds) {
				val scheme = deriveThemeScheme(Color(seedHex), dark, base)
				val pairs = listOf(
					"onPrimary" to (scheme.onPrimary to scheme.primary),
					"onSecondary" to (scheme.onSecondary to scheme.secondary),
					"onTertiary" to (scheme.onTertiary to scheme.tertiary),
					"onPrimaryContainer" to (scheme.onPrimaryContainer to scheme.primaryContainer),
					"onSecondaryContainer" to (scheme.onSecondaryContainer to scheme.secondaryContainer),
					"onTertiaryContainer" to (scheme.onTertiaryContainer to scheme.tertiaryContainer),
				)
				for((name, pair) in pairs) {
					val ratio = contrast(pair.first, pair.second)
					assertTrue("${seedHex.toString(16)} dark=$dark $name contrast=$ratio", ratio >= 4.5f)
				}
			}
		}
	}
}
