package org.ddnet.client

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.os.Build
import android.view.Window
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.ContainedLoadingIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.ExposedDropdownMenuAnchorType
import androidx.compose.material3.ExposedDropdownMenuBox
import androidx.compose.material3.ExposedDropdownMenuDefaults
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialExpressiveTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MotionScheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.Shapes
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.view.WindowCompat
import kotlin.math.abs
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private val LobbyDarkColorScheme = darkColorScheme(
	primary = Color(0xFF8FB8DE),
	onPrimary = Color(0xFF0A2438),
	primaryContainer = Color(0xFF213D54),
	onPrimaryContainer = Color(0xFFD3E7FA),
	secondary = Color(0xFFB5C7D8),
	onSecondary = Color(0xFF203242),
	secondaryContainer = Color(0xFF2D3B48),
	onSecondaryContainer = Color(0xFFD6E4F2),
	tertiary = Color(0xFF8CD6B5),
	onTertiary = Color(0xFF083826),
	tertiaryContainer = Color(0xFF1A4F3A),
	onTertiaryContainer = Color(0xFFA8F2D0),
	background = Color(0xFF111317),
	onBackground = Color(0xFFE4E6EB),
	surface = Color(0xFF111317),
	onSurface = Color(0xFFE4E6EB),
	surfaceVariant = Color(0xFF232830),
	onSurfaceVariant = Color(0xFFA0A8B5),
	outline = Color(0xFF424A56),
	outlineVariant = Color(0xFF2C323C),
	error = Color(0xFFFFB4AB),
	onError = Color(0xFF690005),
	errorContainer = Color(0xFF93000A),
	onErrorContainer = Color(0xFFFFDAD6),
	surfaceContainerLowest = Color(0xFF0C0E12),
	surfaceContainerLow = Color(0xFF181C22),
	surfaceContainer = Color(0xFF1E232A),
	surfaceContainerHigh = Color(0xFF252B33),
	surfaceContainerHighest = Color(0xFF2E353F),
)

private val LobbyLightColorScheme = lightColorScheme(
	primary = Color(0xFF2D5F82),
	onPrimary = Color(0xFFFFFFFF),
	primaryContainer = Color(0xFFCDE5FA),
	onPrimaryContainer = Color(0xFF042033),
	secondary = Color(0xFF4E6172),
	onSecondary = Color(0xFFFFFFFF),
	secondaryContainer = Color(0xFFD4E4F4),
	onSecondaryContainer = Color(0xFF0B1E2D),
	tertiary = Color(0xFF226B4D),
	onTertiary = Color(0xFFFFFFFF),
	tertiaryContainer = Color(0xFFAAEED0),
	onTertiaryContainer = Color(0xFF032115),
	background = Color(0xFFF7F9FC),
	onBackground = Color(0xFF181C20),
	surface = Color(0xFFF7F9FC),
	onSurface = Color(0xFF181C20),
	surfaceVariant = Color(0xFFDDE3EB),
	onSurfaceVariant = Color(0xFF434952),
	outline = Color(0xFF727882),
	outlineVariant = Color(0xFFC3C9D2),
	error = Color(0xFFBA1A1A),
	onError = Color(0xFFFFFFFF),
	errorContainer = Color(0xFFFFDAD6),
	onErrorContainer = Color(0xFF410002),
	surfaceContainerLowest = Color(0xFFFFFFFF),
	surfaceContainerLow = Color(0xFFF0F3F8),
	surfaceContainer = Color(0xFFE9EDF3),
	surfaceContainerHigh = Color(0xFFE2E7EE),
	surfaceContainerHighest = Color(0xFFDCE1E9),
)

private val LobbyExpressiveShapes = Shapes(
	extraSmall = RoundedCornerShape(8.dp),
	small = RoundedCornerShape(12.dp),
	medium = RoundedCornerShape(18.dp),
	large = RoundedCornerShape(24.dp),
	extraLarge = RoundedCornerShape(32.dp),
)

// MiSans（小米，免费商用授权）：内置子集字体（GB2312 常用字 + 拉丁/符号，缺字自动回退系统字体）。
private val MisansFontFamily: FontFamily = FontFamily(
	Font(R.font.misans_regular, FontWeight.Normal, FontStyle.Normal),
	Font(R.font.misans_regular, FontWeight.Medium, FontStyle.Normal),
	Font(R.font.misans_semibold, FontWeight.SemiBold, FontStyle.Normal),
	Font(R.font.misans_semibold, FontWeight.Bold, FontStyle.Normal),
)

private fun Typography.withFontFamily(family: FontFamily) = Typography(
	displayLarge = displayLarge.copy(fontFamily = family),
	displayMedium = displayMedium.copy(fontFamily = family),
	displaySmall = displaySmall.copy(fontFamily = family),
	headlineLarge = headlineLarge.copy(fontFamily = family),
	headlineMedium = headlineMedium.copy(fontFamily = family),
	headlineSmall = headlineSmall.copy(fontFamily = family),
	titleLarge = titleLarge.copy(fontFamily = family),
	titleMedium = titleMedium.copy(fontFamily = family),
	titleSmall = titleSmall.copy(fontFamily = family),
	bodyLarge = bodyLarge.copy(fontFamily = family),
	bodyMedium = bodyMedium.copy(fontFamily = family),
	bodySmall = bodySmall.copy(fontFamily = family),
	labelLarge = labelLarge.copy(fontFamily = family),
	labelMedium = labelMedium.copy(fontFamily = family),
	labelSmall = labelSmall.copy(fontFamily = family),
)

private val LobbyExpressiveTypography = Typography(
	headlineMedium = TextStyle(
		fontSize = 28.sp,
		lineHeight = 36.sp,
		fontWeight = FontWeight.Bold,
		letterSpacing = (-0.25).sp,
	),
	headlineSmall = TextStyle(
		fontSize = 24.sp,
		lineHeight = 32.sp,
		fontWeight = FontWeight.SemiBold,
		letterSpacing = 0.sp,
	),
	titleLarge = TextStyle(
		fontSize = 22.sp,
		lineHeight = 28.sp,
		fontWeight = FontWeight.SemiBold,
		letterSpacing = 0.sp,
	),
	titleMedium = TextStyle(
		fontSize = 16.sp,
		lineHeight = 22.sp,
		fontWeight = FontWeight.SemiBold,
		letterSpacing = 0.1.sp,
	),
	titleSmall = TextStyle(
		fontSize = 14.sp,
		lineHeight = 20.sp,
		fontWeight = FontWeight.SemiBold,
		letterSpacing = 0.1.sp,
	),
	labelLarge = TextStyle(
		fontSize = 14.sp,
		lineHeight = 20.sp,
		fontWeight = FontWeight.SemiBold,
		letterSpacing = 0.1.sp,
	),
	labelMedium = TextStyle(
		fontSize = 12.sp,
		lineHeight = 16.sp,
		fontWeight = FontWeight.Medium,
		letterSpacing = 0.4.sp,
	),
)

private tailrec fun Context.findWindow(): Window? = when(this) {
	is Activity -> window
	is ContextWrapper -> baseContext.findWindow()
	else -> null
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun DdnetLobbyTheme(
	themeMode: ThemeMode,
	dynamicColor: Boolean,
	accentColor: Int?,
	oledDark: Boolean = false,
	useMisans: Boolean = true,
	syncSystemBars: Boolean = true,
	content: @Composable () -> Unit,
) {
	val context = LocalContext.current
	val dark = when(themeMode) {
		ThemeMode.SYSTEM -> isSystemInDarkTheme()
		ThemeMode.LIGHT -> false
		ThemeMode.DARK -> true
	}
	val baseScheme = when {
		dynamicColor && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S ->
			if(dark) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
		dark -> LobbyDarkColorScheme
		else -> LobbyLightColorScheme
	}
	val colorScheme = if(!dynamicColor && accentColor != null) {
		val accent = Color(accentColor)
		val primary = lerp(accent, if(dark) Color.White else Color.Black, if(dark) 0.34f else 0.18f)
		val primaryContainer = lerp(baseScheme.surface, accent, if(dark) 0.36f else 0.24f)
		val secondary = lerp(accent, baseScheme.onSurfaceVariant, 0.35f)
		val secondaryContainer = lerp(baseScheme.surface, accent, if(dark) 0.24f else 0.16f)
		val tertiary = lerp(accent, if(dark) Color(0xFF9ED8B8) else Color(0xFF28694E), 0.45f)
		val tertiaryContainer = lerp(baseScheme.surface, tertiary, if(dark) 0.30f else 0.20f)
		fun onColor(background: Color, darkInk: Color, lightInk: Color): Color =
			if(background.luminance() > 0.22f) darkInk else lightInk
		baseScheme.copy(
			primary = primary,
			onPrimary = onColor(primary, Color(0xFF0A141E), Color.White),
			primaryContainer = primaryContainer,
			onPrimaryContainer = onColor(primaryContainer, Color(0xFF081926), Color(0xFFEAF3FC)),
			secondary = secondary,
			onSecondary = onColor(secondary, Color(0xFF101820), Color.White),
			secondaryContainer = secondaryContainer,
			onSecondaryContainer = onColor(secondaryContainer, Color(0xFF101C27), Color(0xFFE3ECF5)),
			tertiary = tertiary,
			onTertiary = onColor(tertiary, Color(0xFF081F15), Color.White),
			tertiaryContainer = tertiaryContainer,
			onTertiaryContainer = onColor(tertiaryContainer, Color(0xFF072116), Color(0xFFDDF5E9)),
			inversePrimary = lerp(accent, if(dark) Color.Black else Color.White, 0.32f),
			surfaceTint = primary,
		)
	} else {
		baseScheme
	}

	val themedScheme = if(oledDark && dark) {
		colorScheme.copy(
			background = Color.Black,
			surface = Color.Black,
			surfaceVariant = Color(0xFF141414),
			surfaceContainerLowest = Color.Black,
			surfaceContainerLow = Color(0xFF0A0A0A),
			surfaceContainer = Color(0xFF101010),
			surfaceContainerHigh = Color(0xFF171717),
			surfaceContainerHighest = Color(0xFF1F1F1F),
			outlineVariant = Color(0xFF2A2A2A),
		)
	} else {
		colorScheme
	}

	if(syncSystemBars) {
		val view = LocalView.current
		if(!view.isInEditMode) {
			SideEffect {
				val window = view.context.findWindow() ?: return@SideEffect
				val controller = WindowCompat.getInsetsController(window, view)
				controller.isAppearanceLightStatusBars = !dark
				controller.isAppearanceLightNavigationBars = !dark
			}
		}
	}

	MaterialExpressiveTheme(
		colorScheme = themedScheme,
		typography = if(useMisans) LobbyExpressiveTypography.withFontFamily(MisansFontFamily) else LobbyExpressiveTypography,
		shapes = LobbyExpressiveShapes,
		motionScheme = MotionScheme.expressive(),
		content = content,
	)
}

@Composable
internal fun transparentListItemColors() = ListItemDefaults.colors(containerColor = Color.Transparent)

@Composable
internal fun ScreenHeader(
	title: String,
	subtitle: String? = null,
	action: (@Composable RowScope.() -> Unit)? = null,
) {
	Column(
		modifier = Modifier
			.fillMaxWidth()
			.padding(start = 20.dp, end = 12.dp, top = 12.dp, bottom = 8.dp),
	) {
		Row(
			modifier = Modifier.fillMaxWidth(),
			verticalAlignment = Alignment.CenterVertically,
		) {
			Text(
				text = title,
				style = MaterialTheme.typography.headlineMedium,
				maxLines = 1,
				overflow = TextOverflow.Ellipsis,
				modifier = Modifier.weight(1f),
			)
			if(action != null) {
				Row(verticalAlignment = Alignment.CenterVertically, content = action)
			}
		}
		if(!subtitle.isNullOrBlank()) {
			Spacer(Modifier.height(2.dp))
			Text(
				text = subtitle,
				style = MaterialTheme.typography.bodyMedium,
				color = MaterialTheme.colorScheme.onSurfaceVariant,
				maxLines = 1,
				overflow = TextOverflow.Ellipsis,
				modifier = Modifier.padding(end = 8.dp),
			)
		}
	}
}

@Composable
internal fun BackTitleHeader(
	title: String,
	onBack: () -> Unit,
	actions: (@Composable RowScope.() -> Unit)? = null,
) {
	Row(
		modifier = Modifier
			.fillMaxWidth()
			.padding(horizontal = 12.dp, vertical = 8.dp)
			.heightIn(min = 60.dp),
		verticalAlignment = Alignment.CenterVertically,
	) {
		Surface(
			shape = CircleShape,
			color = MaterialTheme.colorScheme.surfaceContainerHigh,
			modifier = Modifier.size(40.dp).clickable(onClick = onBack),
		) {
			Box(contentAlignment = Alignment.Center) {
				Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回")
			}
		}
		Spacer(Modifier.width(12.dp))
		Text(
			text = title,
			style = MaterialTheme.typography.titleLarge,
			fontWeight = FontWeight.SemiBold,
			modifier = Modifier.weight(1f),
			maxLines = 1,
			overflow = TextOverflow.Ellipsis,
		)
		if(actions != null) {
			Row(verticalAlignment = Alignment.CenterVertically, content = actions)
		}
	}
}

@Composable
internal fun LobbySearchField(
	query: String,
	onQueryChange: (String) -> Unit,
	placeholder: String,
	modifier: Modifier = Modifier,
	onSearch: (() -> Unit)? = null,
) {
	TextField(
		value = query,
		onValueChange = onQueryChange,
		placeholder = {
			Text(
				text = placeholder,
				maxLines = 1,
				overflow = TextOverflow.Ellipsis,
			)
		},
		leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null) },
		trailingIcon = {
			if(query.isNotEmpty()) {
				IconButton(onClick = { onQueryChange("") }) {
					Icon(Icons.Filled.Close, contentDescription = "清空搜索")
				}
			}
		},
		singleLine = true,
		shape = CircleShape,
		colors = TextFieldDefaults.colors(
			focusedContainerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
			unfocusedContainerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
			disabledContainerColor = MaterialTheme.colorScheme.surfaceContainerLow,
			focusedIndicatorColor = Color.Transparent,
			unfocusedIndicatorColor = Color.Transparent,
			disabledIndicatorColor = Color.Transparent,
		),
		keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
		keyboardActions = KeyboardActions(onSearch = { onSearch?.invoke() }),
		modifier = modifier
			.fillMaxWidth()
			.padding(horizontal = 16.dp, vertical = 6.dp),
	)
}

@Composable
internal fun LobbySectionHeader(title: String, count: Int? = null) {
	Row(
		modifier = Modifier
			.fillMaxWidth()
			.padding(top = 6.dp, bottom = 2.dp),
		verticalAlignment = Alignment.CenterVertically,
		horizontalArrangement = Arrangement.spacedBy(8.dp),
	) {
		Text(
			text = title,
			style = MaterialTheme.typography.titleSmall,
			color = MaterialTheme.colorScheme.onSurfaceVariant,
		)
		if(count != null) {
			Surface(
				shape = CircleShape,
				color = MaterialTheme.colorScheme.secondaryContainer,
				contentColor = MaterialTheme.colorScheme.onSecondaryContainer,
			) {
				Text(
					text = "$count",
					modifier = Modifier.padding(horizontal = 8.dp, vertical = 2.dp),
					style = MaterialTheme.typography.labelSmall,
				)
			}
		}
	}
}

@Composable
internal fun SectionCard(
	title: String? = null,
	modifier: Modifier = Modifier,
	content: @Composable ColumnScope.() -> Unit,
) {
	Surface(
		shape = MaterialTheme.shapes.extraLarge,
		color = MaterialTheme.colorScheme.surfaceContainerLow,
		modifier = modifier.fillMaxWidth(),
	) {
		Column(
			modifier = Modifier.padding(18.dp),
			verticalArrangement = Arrangement.spacedBy(12.dp),
		) {
			if(!title.isNullOrBlank()) {
				Text(
					text = title,
					style = MaterialTheme.typography.titleMedium,
					color = MaterialTheme.colorScheme.onSurface,
				)
			}
			content()
		}
	}
}

@Composable
internal fun SwipeBackContainer(
	enabled: Boolean = true,
	resetAfterCommit: Boolean = false,
	onBack: () -> Unit,
	modifier: Modifier = Modifier,
	content: @Composable () -> Unit,
) {
	val scope = rememberCoroutineScope()
	val offsetX = remember { Animatable(0f) }
	BoxWithConstraints(
		modifier = modifier
			.fillMaxSize()
			.pointerInput(enabled, resetAfterCommit, onBack) {
				if(!enabled) return@pointerInput
				val touchSlop = viewConfiguration.touchSlop
				val triggerDistance = 96.dp.toPx()
				val commitVelocity = 650.dp.toPx()
				val edgeWidth = 48.dp.toPx()
				while(true) {
					awaitEachGesture {
						val down = awaitFirstDown(requireUnconsumed = false)
						val startedRightEdge = down.position.x >= size.width - edgeWidth
						var dragging = false
						var cancelled = false
						var dragPx = 0f
						var totalDx = 0f
						var totalDy = 0f
						val velocityTracker = VelocityTracker()
						while(true) {
							val event = awaitPointerEvent()
							val change = event.changes.firstOrNull { it.id == down.id } ?: break
							if(!change.pressed) {
								if(dragging) {
									val vx = velocityTracker.calculateVelocity().x
									val width = size.width.toFloat().coerceAtLeast(1f)
									val velocityCommits = if(dragPx >= 0f) vx >= commitVelocity else vx <= -commitVelocity
									val shouldPop = abs(dragPx) >= minOf(triggerDistance, width * 0.25f) || velocityCommits
									if(shouldPop) {
										onBack()
										if(resetAfterCommit) {
											scope.launch {
												offsetX.animateTo(
													targetValue = 0f,
													animationSpec = spring(
														dampingRatio = Spring.DampingRatioNoBouncy,
														stiffness = Spring.StiffnessMedium,
													),
												)
											}
										}
									} else {
										scope.launch {
											offsetX.animateTo(
												targetValue = 0f,
												animationSpec = spring(
													dampingRatio = Spring.DampingRatioNoBouncy,
													stiffness = Spring.StiffnessMedium,
												),
											)
										}
									}
								}
								break
							}
							if(change.isConsumed) {
								cancelled = true
								break
							}
							val delta = change.positionChange()
							totalDx += delta.x
							totalDy += delta.y
							if(!dragging) {
								if(abs(totalDy) > touchSlop && abs(totalDy) >= abs(totalDx)) {
									cancelled = true
									break
								}
								val dominantRight = totalDx > touchSlop && abs(totalDx) > abs(totalDy) * 1.25f
								val dominantLeft = totalDx < -touchSlop && abs(totalDx) > abs(totalDy) * 1.25f
								if(dominantRight || (dominantLeft && startedRightEdge)) {
									dragging = true
									velocityTracker.resetTracking()
								} else if(dominantLeft) {
									cancelled = true
									break
								}
							}
							if(dragging) {
								change.consume()
								velocityTracker.addPosition(change.uptimeMillis, change.position)
								dragPx = (dragPx + delta.x).coerceIn(-size.width.toFloat(), size.width.toFloat())
								scope.launch { offsetX.snapTo(dragPx) }
							}
						}
						if(cancelled && dragPx != 0f) {
							scope.launch {
								offsetX.animateTo(
									targetValue = 0f,
									animationSpec = spring(stiffness = Spring.StiffnessMedium),
								)
							}
						}
					}
				}
			},
	) {
		val progress = (abs(offsetX.value) / constraints.maxWidth.coerceAtLeast(1).toFloat()).coerceIn(0f, 1f)
		Box(
			modifier = Modifier
				.fillMaxSize()
				.graphicsLayer {
					translationX = offsetX.value
					alpha = 1f - progress * 0.18f
					// M3 Expressive 预测式返回：页面随进度缩小、圆角增大并浮起阴影。
					val shrink = 1f - progress * 0.08f
					scaleX = shrink
					scaleY = shrink
					shape = RoundedCornerShape((progress * 24f).dp)
					clip = true
					shadowElevation = progress * 10f.dp.toPx()
				},
		) {
			content()
		}
	}
}

@Composable
internal fun Modifier.pointRippleClickable(
	enabled: Boolean = true,
	clickDelayMs: Long = 0L,
	role: Role = Role.Button,
	onClick: () -> Unit,
): Modifier {
	val colors = MaterialTheme.colorScheme
	val scope = rememberCoroutineScope()
	val interactionSource = remember { MutableInteractionSource() }
	var navigated by remember { mutableStateOf(false) }
	var rippleCenter by remember { mutableStateOf(Offset.Unspecified) }
	var rippleActive by remember { mutableStateOf(false) }
	val rippleProgress = remember { Animatable(0f) }
	return this
		.clipToBounds()
		.drawWithContent {
			drawContent()
			if(rippleActive && rippleCenter != Offset.Unspecified) {
				val reveal = rippleProgress.value
				drawCircle(
					color = colors.onSurface.copy(alpha = 0.28f * (1f - reveal)),
					radius = 46.dp.toPx() * reveal,
					center = rippleCenter,
				)
			}
		}
		.pointerInput(enabled) {
			if(!enabled) return@pointerInput
			awaitEachGesture {
				val down = awaitFirstDown(requireUnconsumed = false)
				rippleCenter = down.position
				rippleActive = true
				scope.launch {
					rippleProgress.snapTo(0f)
					rippleProgress.animateTo(1f, tween(300, easing = LinearOutSlowInEasing))
					rippleActive = false
				}
			}
		}
		.clickable(
			enabled = enabled,
			interactionSource = interactionSource,
			indication = null,
			role = role,
			onClick = {
				if(navigated) return@clickable
				navigated = true
				scope.launch {
					if(clickDelayMs > 0L) delay(clickDelayMs)
					navigated = false
					onClick()
				}
			},
		)
}

@Composable
internal fun SettingSwitch(
	title: String,
	subtitle: String,
	checked: Boolean,
	enabled: Boolean = true,
	onCheckedChange: (Boolean) -> Unit,
) {
	Row(
		modifier = Modifier
			.fillMaxWidth()
			.clip(MaterialTheme.shapes.small)
			.toggleable(
				value = checked,
				enabled = enabled,
				role = Role.Switch,
				onValueChange = onCheckedChange,
			)
			.heightIn(min = 48.dp)
			.padding(horizontal = 4.dp, vertical = 4.dp),
		verticalAlignment = Alignment.CenterVertically,
		horizontalArrangement = Arrangement.spacedBy(12.dp),
	) {
		Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
			Text(
				text = title,
				style = MaterialTheme.typography.bodyLarge,
				color = if(enabled) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurface.copy(alpha = 0.5f),
			)
			if(subtitle.isNotEmpty()) {
				Text(
					text = subtitle,
					style = MaterialTheme.typography.bodySmall,
					color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = if(enabled) 1f else 0.55f),
				)
			}
		}
		Switch(checked = checked, onCheckedChange = null, enabled = enabled)
	}
}

@Composable
internal fun SettingDivider() {
	HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.45f))
}

@Composable
internal fun LabeledSliderRow(
	title: String,
	valueText: String,
	subtitle: String = "",
	value: Float,
	valueRange: ClosedFloatingPointRange<Float>,
	steps: Int = 0,
	enabled: Boolean = true,
	onValueChange: (Float) -> Unit,
	onValueChangeFinished: (() -> Unit)? = null,
) {
	Column(modifier = Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
		Row(
			modifier = Modifier.fillMaxWidth(),
			verticalAlignment = Alignment.CenterVertically,
			horizontalArrangement = Arrangement.SpaceBetween,
		) {
			Text(title, style = MaterialTheme.typography.bodyLarge)
			Surface(
				shape = CircleShape,
				color = MaterialTheme.colorScheme.secondaryContainer,
				contentColor = MaterialTheme.colorScheme.onSecondaryContainer,
			) {
				Text(
					text = valueText,
					modifier = Modifier.padding(horizontal = 10.dp, vertical = 2.dp),
					style = MaterialTheme.typography.labelMedium,
				)
			}
		}
		if(subtitle.isNotBlank()) {
			Text(
				text = subtitle,
				style = MaterialTheme.typography.bodySmall,
				color = MaterialTheme.colorScheme.onSurfaceVariant,
			)
		}
		Slider(
			value = value,
			onValueChange = onValueChange,
			onValueChangeFinished = onValueChangeFinished,
			valueRange = valueRange,
			steps = steps,
			enabled = enabled,
		)
	}
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SettingsDropdown(title: String, options: List<String>, selected: Int, onSelect: (Int) -> Unit) {
	var expanded by remember { mutableStateOf(false) }
	ExposedDropdownMenuBox(expanded, onExpandedChange = { expanded = it }) {
		OutlinedTextField(
			value = options.getOrNull(selected) ?: options.firstOrNull().orEmpty(),
			onValueChange = {},
			modifier = Modifier
				.menuAnchor(ExposedDropdownMenuAnchorType.PrimaryNotEditable)
				.fillMaxWidth(),
			readOnly = true,
			singleLine = true,
			shape = MaterialTheme.shapes.small,
			label = { Text(title) },
			trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(expanded) },
		)
		DropdownMenu(
			expanded = expanded,
			onDismissRequest = { expanded = false },
			modifier = Modifier
				.exposedDropdownSize()
				.heightIn(max = 320.dp),
		) {
			options.forEachIndexed { index, name ->
				DropdownMenuItem(
					text = { Text(name) },
					onClick = {
						expanded = false
						onSelect(index)
					},
				)
			}
		}
	}
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SettingChoices(
	title: String,
	values: List<String>,
	selected: Int,
	subtitle: String = "",
	onSelect: (Int) -> Unit,
) {
	Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
		Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
			Text(title, style = MaterialTheme.typography.bodyLarge)
			if(subtitle.isNotEmpty()) {
				Text(
					text = subtitle,
					style = MaterialTheme.typography.bodySmall,
					color = MaterialTheme.colorScheme.onSurfaceVariant,
				)
			}
		}
		if(values.size in 2..4) {
			SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
				values.forEachIndexed { index, value ->
					SegmentedButton(
						selected = selected == index,
						onClick = { onSelect(index) },
						shape = SegmentedButtonDefaults.itemShape(index = index, count = values.size),
						label = { Text(value, maxLines = 1, overflow = TextOverflow.Ellipsis) },
					)
				}
			}
		} else {
			Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
				values.forEachIndexed { index, value ->
					val isSelected = selected == index
					val containerColor by animateColorAsState(
						if(isSelected) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceContainerHigh,
						label = "choiceContainer",
					)
					val contentColor by animateColorAsState(
						if(isSelected) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.onSurface,
						label = "choiceContent",
					)
					Surface(
						shape = MaterialTheme.shapes.extraLarge,
						color = containerColor,
						contentColor = contentColor,
						modifier = Modifier
							.fillMaxWidth()
							.clip(MaterialTheme.shapes.extraLarge)
							.selectable(isSelected, role = Role.RadioButton) { onSelect(index) },
					) {
						Row(
							modifier = Modifier
								.fillMaxWidth()
								.padding(horizontal = 18.dp, vertical = 14.dp),
							verticalAlignment = Alignment.CenterVertically,
							horizontalArrangement = Arrangement.spacedBy(12.dp),
						) {
							Text(
								text = value,
								style = MaterialTheme.typography.bodyLarge,
								fontWeight = if(isSelected) FontWeight.SemiBold else FontWeight.Normal,
								maxLines = 2,
								overflow = TextOverflow.Ellipsis,
								modifier = Modifier.weight(1f),
							)
							if(isSelected) {
								Icon(Icons.Filled.Check, contentDescription = null)
							}
						}
					}
				}
			}
		}
	}
}

@Composable
internal fun StatusNoticeBanner(
	message: String,
	modifier: Modifier = Modifier,
	isError: Boolean = false,
	actionLabel: String? = null,
	onAction: (() -> Unit)? = null,
	onDismiss: (() -> Unit)? = null,
) {
	val container = if(isError) MaterialTheme.colorScheme.errorContainer else MaterialTheme.colorScheme.secondaryContainer
	val content = if(isError) MaterialTheme.colorScheme.onErrorContainer else MaterialTheme.colorScheme.onSecondaryContainer
	Surface(
		shape = MaterialTheme.shapes.medium,
		color = container,
		contentColor = content,
		modifier = modifier.fillMaxWidth(),
	) {
		Row(
			modifier = Modifier.padding(start = 12.dp, end = if(onDismiss != null || actionLabel != null) 4.dp else 12.dp, top = 8.dp, bottom = 8.dp),
			verticalAlignment = Alignment.CenterVertically,
			horizontalArrangement = Arrangement.spacedBy(8.dp),
		) {
			Icon(
				imageVector = if(isError) Icons.Filled.Warning else Icons.Filled.Info,
				contentDescription = null,
				modifier = Modifier.size(18.dp),
			)
			Text(
				text = message,
				style = MaterialTheme.typography.bodySmall,
				modifier = Modifier.weight(1f),
			)
			if(actionLabel != null && onAction != null) {
				TextButton(onClick = onAction) { Text(actionLabel, color = content) }
			}
			if(onDismiss != null) {
				IconButton(onClick = onDismiss, modifier = Modifier.size(32.dp)) {
					Icon(Icons.Filled.Close, contentDescription = "关闭提示", modifier = Modifier.size(16.dp))
				}
			}
		}
	}
}

@Composable
internal fun PingStatusPill(pingMs: Int, modifier: Modifier = Modifier) {
	val dark = MaterialTheme.colorScheme.surface.red < 0.5f
	val (container, content, label) = when {
		pingMs in 0..79 -> Triple(
			if(dark) Color(0xFF1B3C2B) else Color(0xFFD2F0DF),
			if(dark) Color(0xFF8BE0B0) else Color(0xFF105532),
			"$pingMs ms",
		)
		pingMs in 80..159 -> Triple(
			MaterialTheme.colorScheme.secondaryContainer,
			MaterialTheme.colorScheme.onSecondaryContainer,
			"$pingMs ms",
		)
		pingMs >= 160 -> Triple(
			if(dark) Color(0xFF473116) else Color(0xFFFBE3C4),
			if(dark) Color(0xFFF5BD78) else Color(0xFF6B3E07),
			"$pingMs ms",
		)
		pingMs == -1 -> Triple(
			MaterialTheme.colorScheme.errorContainer,
			MaterialTheme.colorScheme.onErrorContainer,
			"无响应",
		)
		else -> Triple(
			MaterialTheme.colorScheme.surfaceContainerHigh,
			MaterialTheme.colorScheme.onSurfaceVariant,
			"— ms",
		)
	}
	Text(
		text = label,
		color = content,
		modifier = modifier
			.background(container, CircleShape)
			.padding(horizontal = 8.dp, vertical = 2.dp),
		style = MaterialTheme.typography.labelMedium,
		maxLines = 1,
	)
}

@Composable
internal fun BackToTopButton(visible: () -> Boolean, onClick: () -> Unit, modifier: Modifier = Modifier) {
	// 可见性在按钮内部读取，列表滚动跨过阈值时只重组按钮，不重组整页。
	val show by remember { derivedStateOf { visible() } }
	AnimatedVisibility(
		visible = show,
		enter = scaleIn(tween(120)) + fadeIn(tween(120)),
		exit = scaleOut(tween(100)) + fadeOut(tween(100)),
		modifier = modifier,
	) {
		FloatingActionButton(
			onClick = onClick,
			shape = CircleShape,
			containerColor = MaterialTheme.colorScheme.secondaryContainer,
			contentColor = MaterialTheme.colorScheme.onSecondaryContainer,
			modifier = Modifier.size(52.dp),
		) {
			Icon(Icons.Filled.KeyboardArrowUp, contentDescription = "回到顶部")
		}
	}
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun LoadingState(label: String = "正在获取服务器列表…") {
	Column(
		modifier = Modifier
			.fillMaxSize()
			.padding(32.dp),
		horizontalAlignment = Alignment.CenterHorizontally,
		verticalArrangement = Arrangement.Center,
	) {
		ContainedLoadingIndicator()
		Spacer(Modifier.height(16.dp))
		Text(
			text = label,
			style = MaterialTheme.typography.bodyMedium,
			color = MaterialTheme.colorScheme.onSurfaceVariant,
		)
	}
}

@Composable
internal fun ErrorState(message: String, onRetry: () -> Unit) {
	Column(
		modifier = Modifier
			.fillMaxSize()
			.padding(32.dp),
		horizontalAlignment = Alignment.CenterHorizontally,
		verticalArrangement = Arrangement.Center,
	) {
		Surface(
			shape = CircleShape,
			color = MaterialTheme.colorScheme.errorContainer,
			contentColor = MaterialTheme.colorScheme.onErrorContainer,
			modifier = Modifier.size(56.dp),
		) {
			Box(contentAlignment = Alignment.Center) {
				Icon(Icons.Filled.Warning, contentDescription = null, modifier = Modifier.size(28.dp))
			}
		}
		Spacer(Modifier.height(14.dp))
		Text("加载失败", style = MaterialTheme.typography.titleMedium)
		Spacer(Modifier.height(6.dp))
		Text(
			text = message,
			style = MaterialTheme.typography.bodySmall,
			color = MaterialTheme.colorScheme.onSurfaceVariant,
			textAlign = TextAlign.Center,
		)
		Spacer(Modifier.height(16.dp))
		FilledTonalButton(onClick = onRetry) { Text("重试") }
	}
}

@Composable
internal fun EmptyState(
	title: String,
	subtitle: String,
	icon: ImageVector = Icons.Filled.Info,
) {
	Column(
		modifier = Modifier
			.fillMaxSize()
			.padding(32.dp),
		horizontalAlignment = Alignment.CenterHorizontally,
		verticalArrangement = Arrangement.Center,
	) {
		Surface(
			shape = CircleShape,
			color = MaterialTheme.colorScheme.surfaceContainerHigh,
			contentColor = MaterialTheme.colorScheme.onSurfaceVariant,
			modifier = Modifier.size(56.dp),
		) {
			Box(contentAlignment = Alignment.Center) {
				Icon(icon, contentDescription = null, modifier = Modifier.size(26.dp))
			}
		}
		Spacer(Modifier.height(14.dp))
		Text(title, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
		if(subtitle.isNotBlank()) {
			Spacer(Modifier.height(6.dp))
			Text(
				text = subtitle,
				style = MaterialTheme.typography.bodySmall,
				color = MaterialTheme.colorScheme.onSurfaceVariant,
				textAlign = TextAlign.Center,
			)
		}
	}
}
