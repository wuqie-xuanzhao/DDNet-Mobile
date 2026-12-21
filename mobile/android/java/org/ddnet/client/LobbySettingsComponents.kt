package org.ddnet.client

import android.app.Activity
import android.os.Build
import android.text.format.Formatter
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Build
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Face
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private data class SettingsEntryMeta(
	val title: String,
	val icon: ImageVector,
	val summary: String,
	val badge: String? = null,
)

private const val DEST_ROOT = "root"
private const val DEST_ABOUT = "about"
private const val DEST_RESOURCES = "resources"
private const val DEST_STORAGE = "storage"
private const val DEST_CAT_PREFIX = "cat:"

private val EmphasizedDecelerate = CubicBezierEasing(0.05f, 0.7f, 0.1f, 1f)
private val EmphasizedAccelerate = CubicBezierEasing(0.3f, 0f, 0.8f, 0.15f)
// Flutter FadeForwards 同款曲线（easeInOutCubicEmphasized）。
private val FadeForwardsCurve = CubicBezierEasing(0.2f, 0f, 0f, 1f)

@Composable
internal fun SettingsScreen(
	settings: LobbySettings,
	active: Boolean,
	aboutRequest: Int,
	availableUpdateVersion: String? = null,
	onConsumeAboutRequest: () -> Unit,
	onSettingsChange: (LobbySettings) -> Unit,
	onNotice: (String) -> Unit = {},
	onPreviewUpdateDialog: ((AndroidRelease) -> Unit)? = null,
	onClearPings: () -> Unit,
	onOpenDemos: () -> Unit = {},
) {
	var destinationKey by rememberSaveable { mutableStateOf(DEST_ROOT) }
	val rootListState = rememberSaveable(saver = LazyListState.Saver) { LazyListState() }
	LaunchedEffect(aboutRequest) {
		if(aboutRequest != 0) {
			destinationKey = DEST_ABOUT
			onConsumeAboutRequest()
		}
	}
	fun change(option: GamePreference, value: Int) {
		onSettingsChange(settings.copy(gameOptions = settings.gameOptions + (option to value)))
	}
	var lastRootSwipeAt by remember { mutableLongStateOf(0L) }
	val activityContext = LocalContext.current
	fun handleRootSwipeBack() {
		val now = System.currentTimeMillis()
		if(now - lastRootSwipeAt < 2500L) {
			(activityContext as? Activity)?.finish()
		} else {
			lastRootSwipeAt = now
			onNotice("再滑动一次退出应用")
		}
	}
	BackHandler(enabled = active && destinationKey.startsWith(DEST_CAT_PREFIX)) {
		destinationKey = DEST_ROOT
	}
	BackHandler(enabled = active && destinationKey == DEST_ROOT) {
		handleRootSwipeBack()
	}

	fun depthOf(key: String) = when {
		key == DEST_ROOT -> 0
		key.startsWith(DEST_CAT_PREFIX) -> 1
		else -> 2
	}

	// 严格按 AnimatedContent 传入的 key 渲染，避免返回时外层可变状态提前变回 root 造成动画跳帧；
	// 返回时让上层页保持在更高 Z 轴并向右平滑滑出。
	AnimatedContent(
		targetState = destinationKey,
		transitionSpec = {
			val forward = depthOf(targetState) >= depthOf(initialState)
			val spec = if(forward) {
				(slideInHorizontally(tween(220, easing = FadeForwardsCurve)) { it / 4 } +
					fadeIn(tween(160))) togetherWith
					(slideOutHorizontally(tween(220, easing = FadeForwardsCurve)) { -it / 4 } +
						fadeOut(tween(140)))
			} else {
				(slideInHorizontally(tween(220, easing = FadeForwardsCurve)) { -it / 4 } +
					fadeIn(tween(160))) togetherWith
					(slideOutHorizontally(tween(220, easing = FadeForwardsCurve)) { it / 4 } +
						fadeOut(tween(140)))
			}
			// 目标页始终在更高 Z 轴，返回时新页立即接收触摸，旧页退出不会挡住点击。
			spec.apply { targetContentZIndex = 1f } using SizeTransform(clip = false)
		},
		label = "settingsDestination",
	) { key ->
		Box(
			Modifier
				.fillMaxSize()
				// 全屏占位参与命中测试但不消费事件：旧页在下方时不会截获空白区域或动画中的点击。
				.pointerInput(Unit) {
					awaitPointerEventScope {
						while(true) {
							awaitPointerEvent()
						}
					}
				},
		) {
		when(key) {
			DEST_ABOUT -> AboutScreen(
				onBack = { destinationKey = DEST_ROOT },
				onPreviewUpdateDialog = onPreviewUpdateDialog,
				active = active,
			)
			DEST_RESOURCES -> ResourceScreen(onBack = { destinationKey = DEST_ROOT }, active = active)
			DEST_STORAGE -> StorageScreen(
				onBack = { destinationKey = DEST_ROOT },
				onNotice = onNotice,
				onClearPings = onClearPings,
				active = active,
			)
			else -> SettingsListBody(
				settings = settings,
				category = key.takeIf { it.startsWith(DEST_CAT_PREFIX) }?.removePrefix(DEST_CAT_PREFIX),
				availableUpdateVersion = availableUpdateVersion,
				onSettingsChange = onSettingsChange,
				change = { option, value -> change(option, value) },
				onSelectCategory = { destinationKey = "$DEST_CAT_PREFIX$it" },
				onBackToRoot = { destinationKey = DEST_ROOT },
				onOpenResources = { destinationKey = DEST_RESOURCES },
				onOpenStorage = { destinationKey = DEST_STORAGE },
				onOpenAbout = { destinationKey = DEST_ABOUT },
				active = active,
				onOpenDemos = onOpenDemos,
				onNotice = onNotice,
				onRootSwipeBack = { handleRootSwipeBack() },
				rootListState = rootListState,
			)
		}
		}
	}
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun SettingsListBody(
	settings: LobbySettings,
	category: String?,
	availableUpdateVersion: String?,
	onSettingsChange: (LobbySettings) -> Unit,
	change: (GamePreference, Int) -> Unit,
	onSelectCategory: (String) -> Unit,
	onBackToRoot: () -> Unit,
	onOpenResources: () -> Unit,
	onOpenStorage: () -> Unit,
	onOpenAbout: () -> Unit,
	active: Boolean = true,
	onOpenDemos: () -> Unit = {},
	onNotice: (String) -> Unit = {},
	onRootSwipeBack: () -> Unit = {},
	rootListState: LazyListState,
) {
	val context = LocalContext.current
	val languages by produceState<List<GameLanguageOption>>(emptyList(), context) {
		value = withContext(Dispatchers.IO) { gameLanguages(context) }
	}
	val categoryListState = rememberSaveable(category, saver = LazyListState.Saver) { LazyListState() }
	if(category == null) {
		val playerSummary = buildString {
			append(settings.playerName.ifBlank { "默认玩家名" })
			if(settings.playerClan.isNotBlank()) append(" · [${settings.playerClan}]")
		}
		val themeSummary = buildString {
			append(settings.themeMode.label)
			if(settings.dynamicColor && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) append(" · 动态取色")
			else if(settings.accentColor != null) append(" · 自定义强调色")
		}
		val languageSummary = languages.firstOrNull { it.file == settings.language }?.label
			?: if(settings.language == "system") "跟随系统" else "加载中…"
		val fpsValue = settings.gameOptions.gameValue(GamePreference.RenderFps)
		val fpsSummary = buildString {
			append(if(fpsValue == 0) "不限帧" else "$fpsValue FPS")
			append(" · ${settings.backend}")
			if(settings.vsync) append(" · VSync")
		}
		val volumeSummary = "主音量 ${settings.gameOptions.gameValue(GamePreference.MainVolume)}%"
		val autoDemo = settings.gameOptions.gameValue(GamePreference.AutoDemo) != 0
		val demoLimit = settings.gameOptions.gameValue(GamePreference.AutoDemoLimit)
		val demoSummary = if(autoDemo) "自动录制 · " + if(demoLimit == 0) "不限保留数量" else "最多保留 $demoLimit 个" else "已关闭自动录制"

		SwipeBackContainer(enabled = active, resetAfterCommit = true, onBack = onRootSwipeBack) {
			Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
				ScreenHeader("设置", "偏好、观战性能与资源")
			LazyColumn(
				state = rootListState,
				contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 24.dp),
				verticalArrangement = Arrangement.spacedBy(12.dp),
				modifier = Modifier.weight(1f),
			) {
				item { LobbySectionHeader("账号与外观") }
				item {
					SettingsGroup(
						listOf(
							SettingsEntryMeta("玩家", Icons.Filled.Person, playerSummary),
							SettingsEntryMeta("外观", Icons.Filled.Edit, themeSummary),
							SettingsEntryMeta("语言", Icons.Filled.Search, languageSummary),
							SettingsEntryMeta("他人皮肤", Icons.Filled.Face, settings.skinSource.label),
						),
					) { onSelectCategory(it) }
				}
				item { LobbySectionHeader("观战与性能") }
				item {
					SettingsGroup(
						listOf(
							SettingsEntryMeta("观战", Icons.Filled.PlayArrow, if(settings.hideHud) "已隐藏触控 HUD" else "显示触控 HUD"),
							SettingsEntryMeta("观战帧率", Icons.Filled.Settings, fpsSummary),
							SettingsEntryMeta("声音", Icons.Filled.Notifications, volumeSummary),
							SettingsEntryMeta("回放", Icons.Filled.Refresh, demoSummary),
						),
					) { onSelectCategory(it) }
				}
				item { LobbySectionHeader("资源与系统") }
				item {
					SettingsGroup(
						listOf(
							SettingsEntryMeta("资源与工坊", Icons.Filled.Build, "贴图工坊、自定义 PNG 与音效包"),
							SettingsEntryMeta("存储与缓存", Icons.Filled.Delete, "查看存储占用、清理缓存与诊断日志"),
							SettingsEntryMeta(
								title = "关于",
								icon = Icons.Filled.Info,
								summary = "版本检查、更新与开源许可证",
								badge = availableUpdateVersion?.let { "可更新 $it" },
							),
						),
					) {
						when(it) {
							"资源与工坊" -> onOpenResources()
							"存储与缓存" -> onOpenStorage()
							else -> onOpenAbout()
						}
					}
				}
			}
		}
		}
		return
	}

	SwipeBackContainer(onBack = onBackToRoot) {
		Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
			BackTitleHeader(category, onBackToRoot)
			LazyColumn(
				state = categoryListState,
				contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 24.dp),
				verticalArrangement = Arrangement.spacedBy(12.dp),
				modifier = Modifier.weight(1f),
			) {
				if(category == "观战") {
					item {
						SectionCard("画面元素") {
							SettingSwitch(
								title = "进服自动切自由视角",
								subtitle = "进入服务器或跟随好友时自动切到自由视角；关闭后保留普通旁观状态",
								checked = settings.autoSpectate,
								onCheckedChange = { onSettingsChange(settings.copy(autoSpectate = it)) },
							)
							SettingDivider()
							SettingSwitch(
								title = "隐藏观战触控 HUD",
								subtitle = "隐藏观战快捷按钮，保留菜单和视角状态",
								checked = settings.hideHud,
								onCheckedChange = { onSettingsChange(settings.copy(hideHud = it)) },
							)
							val spectatorOptionSubtitles = listOf(
								GamePreference.ShowMotd to "关闭后进入服务器不再弹出 MOTD 信息",
								GamePreference.Nameplates to "在角色上方显示玩家昵称",
								GamePreference.Clan to "在铭牌旁显示玩家所属战队",
								GamePreference.HookGuide to "显示钩索瞄准方向辅助线",
								GamePreference.Chat to "在左下角显示游戏内聊天消息",
								GamePreference.KillFeed to "在右上角显示击杀与终点完成播报",
								GamePreference.ShowScoreHud to "在观战画面右下角显示排名与用时",
								GamePreference.HighDetail to "启用高细节地图装饰图层渲染",
							)
							for((option, subtitle) in spectatorOptionSubtitles) {
								SettingDivider()
								SettingSwitch(
									title = option.label,
									subtitle = subtitle,
									checked = settings.gameOptions.gameValue(option) != 0,
								) { change(option, if(it) 1 else 0) }
							}
						}
					}
					item {
						SectionCard("队伍与自由视角") {
							SettingChoices(
								title = GamePreference.OtherTeams.label,
								subtitle = "控制如何显示其他 DDRace 队伍中的玩家",
								values = listOf("隐藏", "显示", "半透明"),
								selected = settings.gameOptions.gameValue(GamePreference.OtherTeams),
							) { change(GamePreference.OtherTeams, it) }
							SettingDivider()
							DragSmoothSetting(settings.gameOptions.gameValue(GamePreference.FreeViewSmooth)) {
								change(GamePreference.FreeViewSmooth, it)
							}
							SettingDivider()
							DragSpeedSetting(settings.gameOptions.gameValue(GamePreference.DragSpeed)) {
								change(GamePreference.DragSpeed, it)
							}
						}
					}
				}

				if(category == "玩家") item {
					SectionCard("玩家名片") {
						OutlinedTextField(
							value = settings.playerName,
							onValueChange = { onSettingsChange(settings.copy(playerName = fitGameUtf8(it, 15))) },
							modifier = Modifier.fillMaxWidth(),
							label = { Text("玩家名") },
							singleLine = true,
							keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
						)
						OutlinedTextField(
							value = settings.playerClan,
							onValueChange = { onSettingsChange(settings.copy(playerClan = fitGameUtf8(it, 11))) },
							modifier = Modifier.fillMaxWidth(),
							label = { Text("战队") },
							singleLine = true,
							keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
						)
					}
				}

				if(category == "语言") item {
					SectionCard("语言") {
						if(languages.isEmpty()) {
							Text("正在加载语言列表…", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
						} else {
							SettingChoices(
								title = "游戏语言",
								values = languages.map { it.label },
								selected = languages.indexOfFirst { it.file == settings.language },
							) {
								onSettingsChange(settings.copy(language = languages[it].file))
							}
						}
					}
				}

				if(category == "他人皮肤") item {
					val urlValid = settings.skinUrl.isBlank() || settings.skinUrl.trim().startsWith("https://", ignoreCase = true)
					SectionCard("他人皮肤来源") {
						SettingChoices(
							title = "下载来源",
							subtitle = "只控制其他玩家皮肤的下载来源，不改变你自己的皮肤",
							values = SkinSourceMode.entries.map { it.label },
							selected = SkinSourceMode.entries.indexOf(settings.skinSource),
						) { index ->
							onSettingsChange(settings.copy(skinSource = SkinSourceMode.entries[index]))
						}
						if(settings.skinSource == SkinSourceMode.CUSTOM) {
							OutlinedTextField(
								value = settings.skinUrl,
								onValueChange = { onSettingsChange(settings.copy(skinUrl = it.take(100))) },
								modifier = Modifier.fillMaxWidth(),
								label = { Text("皮肤站点 URL") },
								placeholder = { Text("https://example.com/skin/") },
								singleLine = true,
								isError = !urlValid,
								supportingText = if(!urlValid) ({ Text("URL 需以 https:// 开头") }) else null,
								keyboardOptions = KeyboardOptions(
									keyboardType = KeyboardType.Uri,
									imeAction = ImeAction.Done,
								),
							)
						}
					}
				}

				if(category == "外观") item {
					val supportsDynamic = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
					SectionCard("主题与配色") {
						SettingChoices(
							title = "主题模式",
							values = ThemeMode.entries.map { it.label },
							selected = ThemeMode.entries.indexOf(settings.themeMode),
						) { index ->
							onSettingsChange(settings.copy(themeMode = ThemeMode.entries[index]))
						}
						SettingDivider()
						SettingSwitch(
							title = "跟随系统取色",
							subtitle = if(supportsDynamic) "Android 12+ 使用壁纸动态配色" else "当前系统版本不支持动态取色（需 Android 12+）",
							checked = supportsDynamic && settings.dynamicColor,
							enabled = supportsDynamic,
							onCheckedChange = { if(supportsDynamic) onSettingsChange(settings.copy(dynamicColor = it)) },
						)
						SettingDivider()
						SettingSwitch(
							title = "OLED 纯黑",
							subtitle = "深色模式下使用纯黑背景，降低屏幕功耗",
							checked = settings.oledDark,
						) { onSettingsChange(settings.copy(oledDark = it)) }
						SettingDivider()
						SettingSwitch(
							title = "MiSans 字体",
							subtitle = "优先使用系统 MiSans 字体，无此字体时回退默认字体",
							checked = settings.useMisans,
						) { onSettingsChange(settings.copy(useMisans = it)) }
						SettingDivider()
						Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
							Text("主题强调色", style = MaterialTheme.typography.bodyLarge)
							FlowRow(
								modifier = Modifier.fillMaxWidth(),
								horizontalArrangement = Arrangement.spacedBy(8.dp),
								verticalArrangement = Arrangement.spacedBy(8.dp),
							) {
								val colors = listOf("蓝" to 0xFF527DA2, "绿" to 0xFF43805F, "橙" to 0xFFAB633C, "紫" to 0xFF8267A3, "粉" to 0xFFC2587A, "青" to 0xFF2A9D8F, "琥珀" to 0xFFB07D2B, "红" to 0xFFB44A48)
								for((name, hex) in colors) {
									val color = Color(hex)
									FilterChip(
										modifier = Modifier.width(80.dp),
										selected = (!supportsDynamic || !settings.dynamicColor) && settings.accentColor == color.toArgb(),
										onClick = { onSettingsChange(settings.copy(dynamicColor = false, accentColor = color.toArgb())) },
										leadingIcon = {
											Surface(color = color, shape = CircleShape, modifier = Modifier.size(12.dp)) {}
										},
										label = { Text(name, maxLines = 1) },
									)
								}
							}
						}
					}
				}

				if(category == "观战帧率") item {
					SectionCard("屏幕刷新与渲染") {
						RenderFpsSetting(settings.gameOptions.gameValue(GamePreference.RenderFps)) {
							change(GamePreference.RenderFps, it)
						}
						SettingDivider()
						SettingSwitch(
							title = "垂直同步",
							subtitle = "开垂直同步时按屏幕最高刷新率运行；关闭可降低输入延迟，但可能撕裂",
							checked = settings.vsync,
							onCheckedChange = { onSettingsChange(settings.copy(vsync = it)) },
						)
						SettingDivider()
						PanelOpacitySetting(settings.panelOpacity) {
							onSettingsChange(settings.copy(panelOpacity = it))
						}
						SettingDivider()
						SettingSwitch(
							title = GamePreference.Fps.label,
							subtitle = "在观战画面左上角显示实时 FPS",
							checked = settings.gameOptions.gameValue(GamePreference.Fps) != 0,
						) { change(GamePreference.Fps, if(it) 1 else 0) }
						SettingDivider()
						SettingSwitch(
							title = "调试模式",
							subtitle = "在大厅底部显示实时 FPS、P95 帧耗时与超预算帧",
							checked = settings.debugMode,
							onCheckedChange = { onSettingsChange(settings.copy(debugMode = it)) },
						)
						SettingDivider()
						val backends = listOf("GLES", "Vulkan")
						SettingChoices(
							title = "图形后端",
							subtitle = "更换后端将在下次进入观战时生效",
							values = backends,
							selected = backends.indexOf(settings.backend),
						) {
							if(it in backends.indices) onSettingsChange(settings.copy(backend = backends[it]))
						}
					}
				}

				if(category == "声音") {
					item {
						SectionCard("音量控制") {
							val options = listOf(
								GamePreference.MainVolume,
								GamePreference.AmbientVolume,
								GamePreference.EffectsVolume,
								GamePreference.UiVolume,
							)
							options.forEachIndexed { index, option ->
								if(index > 0) SettingDivider()
								GameVolume(option, settings.gameOptions.gameValue(option), onCommit = { change(option, it) })
							}
						}
					}
					item {
						SectionCard("音效包") {
							SoundPackSection()
						}
					}
				}

				if(category == "回放") {
					item {
						SectionCard("自动录制") {
							val autoDemoOn = settings.gameOptions.gameValue(GamePreference.AutoDemo) != 0
							SettingSwitch(
								title = GamePreference.AutoDemo.label,
								subtitle = "进入服务器观战时自动在后台录制回放",
								checked = autoDemoOn,
								onCheckedChange = { change(GamePreference.AutoDemo, if(it) 1 else 0) },
							)
							SettingDivider()
							DemoLimitSetting(
								value = settings.gameOptions.gameValue(GamePreference.AutoDemoLimit),
								enabled = autoDemoOn,
							) { change(GamePreference.AutoDemoLimit, it) }
						}
					}
					item {
						DemoFileManagementCard(onOpenDemos = onOpenDemos, onNotice = onNotice)
					}
				}
			}
		}
	}
}

@Composable
internal fun DemoLimitSetting(value: Int, enabled: Boolean, onChange: (Int) -> Unit) {
	var preview by remember(value) { mutableStateOf(value.toFloat()) }
	var editing by rememberSaveable { mutableStateOf(false) }
	var custom by rememberSaveable { mutableStateOf("") }
	val presets = listOf(0, 20, 50, 100)
	SettingChoices(
		title = "保留回放数",
		subtitle = "超出上限时自动清理最早的自动录制",
		values = listOf("无限", "20 个", "50 个", "100 个"),
		selected = presets.indexOf(value),
	) { if(enabled) onChange(presets[it]) }
	SettingDivider()
	LabeledSliderRow(
		title = "精细调整",
		valueText = if(preview.roundToInt() == 0) "无限" else "${preview.roundToInt()} 个",
		subtitle = "拖到最左为无限保留，最右为 1000 个",
		value = preview,
		valueRange = 0f..1000f,
		enabled = enabled,
		onValueChange = { preview = it },
		onValueChangeFinished = { onChange(preview.roundToInt().coerceIn(0, 1000)) },
	)
	TextButton(
		onClick = {
			custom = if(value == 0) "" else value.toString()
			editing = true
		},
		enabled = enabled,
	) { Text("自定义数量…") }
	if(editing) {
		val limit = custom.toIntOrNull()?.takeIf { it in 0..1000 }
		val focus = remember { FocusRequester() }
		LaunchedEffect(Unit) { focus.requestFocus() }
		val submit = {
			if(limit != null) {
				onChange(limit)
				editing = false
			}
		}
		AlertDialog(
			onDismissRequest = { editing = false },
			title = { Text("自定义保留回放数") },
			text = {
				OutlinedTextField(
					value = custom,
					onValueChange = { custom = it.filter(Char::isDigit).take(4) },
					label = { Text("0–1000（0 = 无限）") },
					singleLine = true,
					isError = custom.isNotEmpty() && limit == null,
					keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number, imeAction = ImeAction.Done),
					keyboardActions = KeyboardActions(onDone = { submit() }),
					modifier = Modifier.fillMaxWidth().focusRequester(focus),
				)
			},
			confirmButton = { Button(enabled = limit != null, onClick = submit) { Text("确定") } },
			dismissButton = { TextButton(onClick = { editing = false }) { Text("取消") } },
		)
	}
}

@Composable
private fun DemoFileManagementCard(onOpenDemos: () -> Unit, onNotice: (String) -> Unit) {
	val context = LocalContext.current
	val scope = rememberCoroutineScope()
	var revision by remember { mutableIntStateOf(0) }
	var confirmClear by remember { mutableStateOf(false) }
	var clearing by remember { mutableStateOf(false) }
	val stats by produceState<List<Triple<String, Int, Long>>>(emptyList(), context, revision) {
		value = withContext(Dispatchers.IO) {
			val root = context.getExternalFilesDir(null)?.resolve("user/demos")
			DemoStatsFolder.entries.map { folder ->
				val directory = root?.resolve(folder.path)
				val files = directory?.listFiles { file -> file.isFile && file.extension.equals("demo", ignoreCase = true) }.orEmpty()
				Triple(folder.label, files.size, files.sumOf { it.length() })
			}
		}
	}
	val totalCount = stats.sumOf { it.second }
	val totalBytes = stats.sumOf { it.third }
	val autoCount = stats.firstOrNull { it.first == "自动录制" }?.second ?: 0
	SectionCard("回放文件") {
		Text(
			text = if(stats.isEmpty()) "正在统计…" else "共 $totalCount 个回放 · 占用 ${Formatter.formatShortFileSize(context, totalBytes)}",
			style = MaterialTheme.typography.bodyLarge,
		)
		stats.forEachIndexed { index, (label, count, bytes) ->
			if(index > 0) SettingDivider()
			Row(
				modifier = Modifier.fillMaxWidth().padding(vertical = 6.dp),
				verticalAlignment = Alignment.CenterVertically,
				horizontalArrangement = Arrangement.spacedBy(8.dp),
			) {
				Text(label, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
				Text(
					text = "$count 个 · ${Formatter.formatShortFileSize(context, bytes)}",
					style = MaterialTheme.typography.bodySmall,
					color = MaterialTheme.colorScheme.onSurfaceVariant,
				)
			}
		}
		Row(
			modifier = Modifier.fillMaxWidth(),
			verticalAlignment = Alignment.CenterVertically,
		) {
			TextButton(onClick = onOpenDemos) { Text("打开回放列表") }
			Spacer(Modifier.weight(1f))
			TextButton(
				onClick = { confirmClear = true },
				enabled = autoCount > 0 && !clearing,
			) { Text(if(clearing) "清理中…" else "清理自动录制", color = MaterialTheme.colorScheme.error) }
		}
	}
	if(confirmClear) {
		AlertDialog(
			onDismissRequest = { confirmClear = false },
			title = { Text("清理自动录制回放？") },
			text = { Text("将删除全部自动录制的 Demo 文件，此操作无法恢复。手动录制与精彩回放不受影响。") },
			confirmButton = {
				Button(onClick = {
					confirmClear = false
					clearing = true
					scope.launch {
						withContext(Dispatchers.IO) {
							val autoDir = context.getExternalFilesDir(null)?.resolve("user/demos/auto")
							autoDir?.listFiles()?.forEach { it.delete() }
						}
						clearing = false
						revision++
						onNotice("已清理自动录制回放")
					}
				}) { Text("确认清理") }
			},
			dismissButton = { TextButton(onClick = { confirmClear = false }) { Text("取消") } },
		)
	}
}

private enum class DemoStatsFolder(val path: String, val label: String) {
	Recordings("", "手动录制与导入"),
	Automatic("auto", "自动录制"),
	Replays("replays", "精彩回放"),
}

@Composable
internal fun RenderFpsSetting(value: Int, onChange: (Int) -> Unit) {
	val presets = listOf(0, 60, 90, 120, 144, 165, 240, 300)
	var editing by rememberSaveable { mutableStateOf(false) }
	var custom by rememberSaveable { mutableStateOf("") }
	val values = if(value in presets) presets else presets + value
	val labels = values.map { if(it == 0) "不限帧" else "$it FPS" } + "自定义…"
	SettingsDropdown("渲染帧率上限", labels, values.indexOf(value)) { index ->
		if(index == values.size) {
			custom = value.takeIf { it > 0 }?.toString().orEmpty()
			editing = true
		} else {
			onChange(values[index])
		}
	}
	if(editing) {
		val fps = custom.toIntOrNull()?.takeIf { it in 1..1000 }
		val focus = remember { FocusRequester() }
		LaunchedEffect(Unit) { focus.requestFocus() }
		val submit = {
			if(fps != null) {
				onChange(fps)
				editing = false
			}
		}
		AlertDialog(
			onDismissRequest = { editing = false },
			title = { Text("自定义帧率上限") },
			text = {
				OutlinedTextField(
					value = custom,
					onValueChange = { custom = it.filter(Char::isDigit).take(4) },
					label = { Text("1–1000 FPS") },
					singleLine = true,
					isError = custom.isNotEmpty() && fps == null,
					keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number, imeAction = ImeAction.Done),
					keyboardActions = KeyboardActions(onDone = { submit() }),
					modifier = Modifier.fillMaxWidth().focusRequester(focus),
				)
			},
			confirmButton = { Button(enabled = fps != null, onClick = submit) { Text("确定") } },
			dismissButton = { TextButton(onClick = { editing = false }) { Text("取消") } },
		)
	}
}

@Composable
internal fun DragSmoothSetting(value: Int, onChange: (Int) -> Unit) {
	var smooth by remember(value) { mutableStateOf(value.toFloat()) }
	LabeledSliderRow(
		title = "自由视角拖拽平滑",
		valueText = "${smooth.roundToInt()}%",
		subtitle = "0% 立即跟手；数值越大拖动越顺滑，松手后带惯性滑行。",
		value = smooth,
		valueRange = 0f..100f,
		onValueChange = { smooth = it },
		onValueChangeFinished = { onChange(smooth.roundToInt()) },
	)
}

@Composable
internal fun DragSpeedSetting(value: Int, onChange: (Int) -> Unit) {
	var speed by remember(value) { mutableStateOf(value.toFloat()) }
	val rounded = speed.roundToInt()
	LabeledSliderRow(
		title = "自由视角拖动速度",
		valueText = "$rounded% (${String.format(java.util.Locale.US, "%.1fx", rounded / 100f)})",
		subtitle = "单指拖动取景时的移动倍率，100% 为 1:1 跟手。",
		value = speed,
		valueRange = 50f..300f,
		steps = 24,
		onValueChange = { speed = it },
		onValueChangeFinished = { onChange(speed.roundToInt()) },
	)
}

@Composable
internal fun PanelOpacitySetting(value: Int, onChange: (Int) -> Unit) {
	var opacity by remember(value) { mutableStateOf(value.toFloat()) }
	LabeledSliderRow(
		title = "面板不透明度",
		valueText = "${opacity.roundToInt()}%",
		value = opacity,
		valueRange = 30f..100f,
		steps = 13,
		onValueChange = { opacity = it },
		onValueChangeFinished = { onChange(opacity.roundToInt()) },
	)
}

@Composable
private fun SettingsGroup(entries: List<SettingsEntryMeta>, onSelect: (String) -> Unit) {
	Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainerLow) {
		Column {
			entries.forEachIndexed { index, entry ->
				if(index > 0) {
					HorizontalDivider(
						modifier = Modifier.padding(horizontal = 16.dp),
						color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.55f),
					)
				}
				SettingsGroupRow(entry, onClick = { onSelect(entry.title) })
			}
		}
	}
}

@Composable
private fun SettingsGroupRow(entry: SettingsEntryMeta, onClick: () -> Unit) {
	val colors = MaterialTheme.colorScheme
	val interactionSource = remember { MutableInteractionSource() }
	val pressed by interactionSource.collectIsPressedAsState()
	val scope = rememberCoroutineScope()
	var navigated by remember { mutableStateOf(false) }
	// 快速点击时页面立刻开始切换；让按下的底色至少保留一小段，避免反馈一闪即逝。
	var flash by remember { mutableStateOf(false) }
	LaunchedEffect(flash) {
		if(flash) {
			delay(160L)
			flash = false
		}
	}
	// 自定义点按波纹：以手指实际 DOWN 坐标为中心扩散，避免 Material ripple 固定落在行中心。
	var rippleCenter by remember { mutableStateOf(Offset.Unspecified) }
	var rippleActive by remember { mutableStateOf(false) }
	val rippleProgress = remember { Animatable(0f) }
	Surface(
		color = Color.Transparent,
		contentColor = colors.onSurface,
		modifier = Modifier.fillMaxWidth(),
	) {
		Box(
			Modifier
				.fillMaxWidth()
				.clipToBounds()
				.background(if(pressed || flash) colors.primary.copy(alpha = 0.14f) else Color.Transparent)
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
				.pointerInput(Unit) {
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
					interactionSource = interactionSource,
					indication = null,
					role = Role.Button,
					onClick = {
						if(navigated) return@clickable
						navigated = true
						flash = true
						// 给点按反馈一个可见帧，再启动页面切换；不阻塞新页面的点击。
						scope.launch {
							delay(90L)
							onClick()
						}
					},
				),
		) {
			ListItem(
				colors = transparentListItemColors(),
			headlineContent = { Text(entry.title) },
			supportingContent = {
				Text(
					text = entry.summary,
					maxLines = 1,
					overflow = TextOverflow.Ellipsis,
				)
			},
			leadingContent = {
				Surface(
					shape = CircleShape,
					color = colors.secondaryContainer,
					contentColor = colors.onSecondaryContainer,
					modifier = Modifier.size(36.dp),
				) {
					Icon(entry.icon, contentDescription = null, modifier = Modifier.padding(8.dp))
				}
			},
			trailingContent = {
				Row(
					verticalAlignment = Alignment.CenterVertically,
					horizontalArrangement = Arrangement.spacedBy(6.dp),
				) {
					if(entry.badge != null) {
						Surface(
							shape = CircleShape,
							color = colors.primaryContainer,
							contentColor = colors.onPrimaryContainer,
						) {
							Text(
								text = entry.badge,
								modifier = Modifier.padding(horizontal = 8.dp, vertical = 2.dp),
								style = MaterialTheme.typography.labelSmall,
								maxLines = 1,
							)
						}
					}
					Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null)
				}
			},
		)
	}
	}
}

@Composable
internal fun GameVolume(option: GamePreference, value: Int, onCommit: (Int) -> Unit) {
	var preview by remember(value) { mutableStateOf(value.toFloat()) }
	LabeledSliderRow(
		title = option.label,
		valueText = "${preview.roundToInt()}%",
		value = preview,
		valueRange = 0f..100f,
		onValueChange = { preview = it },
		onValueChangeFinished = { onCommit(preview.roundToInt()) },
	)
}
