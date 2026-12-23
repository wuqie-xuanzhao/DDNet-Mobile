package org.ddnet.client

import android.view.View
import android.view.ViewGroup
import androidx.activity.OnBackPressedDispatcher
import androidx.activity.OnBackPressedDispatcherOwner
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalOnBackPressedDispatcherOwner
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Build
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.ViewModelStore
import androidx.lifecycle.ViewModelStoreOwner
import androidx.lifecycle.findViewTreeLifecycleOwner
import androidx.lifecycle.setViewTreeLifecycleOwner
import androidx.lifecycle.setViewTreeViewModelStoreOwner
import androidx.savedstate.SavedStateRegistryController
import androidx.savedstate.SavedStateRegistryOwner
import androidx.savedstate.setViewTreeSavedStateRegistryOwner
import java.io.File
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

private const val ACTION_DISCONNECT = 2
private val ModalDecelerateEasing = CubicBezierEasing(0.05f, 0.7f, 0.1f, 1f)

internal class SpectatorOverlay(
	activity: ClientActivity,
	private val parent: ViewGroup,
	onDismiss: Runnable,
) : SavedStateRegistryOwner, ViewModelStoreOwner, OnBackPressedDispatcherOwner {
	override val lifecycle = LifecycleRegistry(this)
	override val viewModelStore = ViewModelStore()
	override val onBackPressedDispatcher = OnBackPressedDispatcher(onDismiss)
	private val savedState = SavedStateRegistryController.create(this)
	override val savedStateRegistry get() = savedState.savedStateRegistry
	private val view = ComposeView(activity)
	private val hostView: View = activity.window.decorView

	init {
		runCatching {
			val cacheDir = File(activity.filesDir, "lobby-cache").apply { mkdirs() }
			SpectatorNative.setCacheDir(cacheDir)
			activity.getExternalFilesDir(null)?.resolve("user")?.let { SpectatorNative.setUserRoot(it) }
		}
		savedState.performAttach()
		savedState.performRestore(null)
		lifecycle.currentState = Lifecycle.State.RESUMED
		hostView.setViewTreeLifecycleOwner(this)
		hostView.setViewTreeSavedStateRegistryOwner(this)
		hostView.setViewTreeViewModelStoreOwner(this)
		view.id = View.generateViewId()
		view.setViewTreeLifecycleOwner(this)
		view.setViewTreeSavedStateRegistryOwner(this)
		view.setViewTreeViewModelStoreOwner(this)
		view.isFocusableInTouchMode = true
		view.isClickable = true
		view.setContent {
			CompositionLocalProvider(LocalOnBackPressedDispatcherOwner provides this) {
				val intent = activity.intent
				DdnetLobbyTheme(
					themeMode = ThemeMode.entries.getOrElse(intent.getIntExtra(ClientSession.THEME_MODE, 0)) { ThemeMode.SYSTEM },
					dynamicColor = intent.getBooleanExtra(ClientSession.DYNAMIC_COLOR, true),
					accentColor = intent.getIntExtra(ClientSession.ACCENT_COLOR, 0).takeIf { intent.hasExtra(ClientSession.ACCENT_COLOR) },
					syncSystemBars = false,
				) {
					SpectatorMenuOverlay(
						adminToken = intent.getStringExtra(ClientSession.ADMIN_TOKEN),
						demo = intent.hasExtra(ClientSession.DEMO) && !intent.getStringExtra(ClientSession.DEMO).isNullOrBlank(),
						onDismiss = onDismiss::run,
						onDisconnect = {
							ClientActivity.nativeSpectatorMenuAction(ACTION_DISCONNECT)
							onDismiss.run()
						},
					)
				}
			}
		}
		parent.addView(view, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
		view.requestFocus()
	}

	fun close() {
		lifecycle.currentState = Lifecycle.State.DESTROYED
		view.disposeComposition()
		parent.removeView(view)
		viewModelStore.clear()
		if(hostView.findViewTreeLifecycleOwner() === this) {
			hostView.setViewTreeLifecycleOwner(null)
			hostView.setViewTreeSavedStateRegistryOwner(null)
			hostView.setViewTreeViewModelStoreOwner(null)
		}
	}

	fun onBackPressed() = onBackPressedDispatcher.onBackPressed()
}

private enum class SpectatorPage { Menu, Server, Settings, Resources, Admin }

private data class ParsedServerInfo(
	val serverName: String,
	val fields: List<Pair<String, String>>,
	val motd: String,
)

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun SpectatorMenuOverlay(
	adminToken: String?,
	demo: Boolean,
	onDismiss: () -> Unit,
	onDisconnect: () -> Unit,
) {
	var page by rememberSaveable { mutableStateOf(SpectatorPage.Menu) }
	var serverAddress by remember { mutableStateOf("") }
	var serverInfo by remember { mutableStateOf<ParsedServerInfo?>(null) }
	LaunchedEffect(Unit) {
		val snapshot = withContext(Dispatchers.IO) {
			ClientActivity.nativeSpectatorMenuSnapshot().toString(Charsets.UTF_8)
		}
		serverAddress = snapshot.lineSequence().firstOrNull().orEmpty().trim().substringAfter("://")
		val rawInfo = snapshot.substringAfter("\n").trim()
		if(rawInfo.isNotBlank()) {
			val fields = rawInfo.substringBefore("\n\nMOTD:\n").lines()
			serverInfo = ParsedServerInfo(
				serverName = fields.firstOrNull().orEmpty(),
				fields = fields.drop(1).map { line ->
					line.substringBefore(": ") to line.substringAfter(": ", "").substringAfter("://")
				},
				motd = rawInfo.substringAfter("\n\nMOTD:\n", "").trim(),
			)
		}
	}
	fun back() {
		if(page == SpectatorPage.Menu) onDismiss()
		else page = SpectatorPage.Menu
	}
	BackHandler(enabled = page != SpectatorPage.Admin && page != SpectatorPage.Resources) { back() }

	var shown by remember { mutableStateOf(false) }
	LaunchedEffect(Unit) { shown = true }

	val fullScreen = page == SpectatorPage.Resources || page == SpectatorPage.Admin
	Box(Modifier.fillMaxSize()) {
		// 固定黑色半透明遮罩：仅在浮层打开时淡入，切页时完全静止不动。
		AnimatedVisibility(
			visible = shown,
			enter = fadeIn(tween(180)),
		) {
			Box(
				Modifier
					.fillMaxSize()
					.background(Color.Black.copy(alpha = 0.52f))
					.clickable(
						interactionSource = remember { MutableInteractionSource() },
						indication = null,
						onClickLabel = "继续观战",
						onClick = { if(!fullScreen) onDismiss() },
					),
			)
		}

		// 全屏页与弹窗层切换采用独立的模态淡入缩放，不复用竖屏 Tab 的左右平移。
		AnimatedContent(
			targetState = fullScreen,
			transitionSpec = {
				(fadeIn(tween(180, delayMillis = 40, easing = ModalDecelerateEasing)) +
					scaleIn(tween(200, easing = ModalDecelerateEasing), initialScale = 0.96f)) togetherWith
					fadeOut(tween(100)) using SizeTransform(clip = false)
			},
			label = "spectatorLayer",
		) { isFullScreen ->
			if(isFullScreen) {
				when(page) {
					SpectatorPage.Resources -> Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.surface) {
						Box(Modifier.fillMaxSize().safeDrawingPadding()) {
							ResourceScreen(onBack = { page = SpectatorPage.Settings }, liveSession = true)
						}
					}
					SpectatorPage.Admin -> Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.surface) {
						Box(Modifier.fillMaxSize().safeDrawingPadding()) {
							when {
								adminToken.isNullOrEmpty() -> AdminWorkspace(onExit = ::back, initialAddress = serverAddress, liveGame = true)
								else -> LiveAdminWorkspace(adminToken, serverAddress, onExit = ::back)
							}
						}
					}
					else -> Unit
				}
			} else {
				Box(Modifier.fillMaxSize().safeDrawingPadding().padding(12.dp), contentAlignment = Alignment.Center) {
					AnimatedVisibility(
						visible = shown,
						enter = fadeIn(tween(160)) + scaleIn(MaterialTheme.motionScheme.fastSpatialSpec(), initialScale = 0.93f),
					) {
						val dialogMaxWidth = if(page == SpectatorPage.Server && serverInfo?.motd?.isNotBlank() == true) 720.dp else 520.dp
						Surface(
							modifier = Modifier.widthIn(max = dialogMaxWidth).fillMaxWidth(0.86f),
							shape = MaterialTheme.shapes.extraLarge,
							color = MaterialTheme.colorScheme.surfaceContainer,
						) {
							// 弹窗外框固定不动，仅内部页面做干净的 M3 模态 Fade-Through 切换。
							AnimatedContent(
								targetState = page,
								transitionSpec = {
									(fadeIn(tween(160, delayMillis = 45, easing = ModalDecelerateEasing)) +
										scaleIn(tween(160, delayMillis = 45, easing = ModalDecelerateEasing), initialScale = 0.97f)) togetherWith
										fadeOut(tween(80)) using SizeTransform(clip = false)
								},
								label = "spectatorDialogPage",
							) { currentPage ->
								SpectatorDialogContent(
									currentPage = currentPage,
									demo = demo,
									serverAddress = serverAddress,
									serverInfo = serverInfo,
									back = ::back,
									openPage = { page = it },
									onDismiss = onDismiss,
									onDisconnect = onDisconnect,
								)
							}
						}
					}
				}
			}
		}
	}
}

@Composable
private fun SpectatorDialogContent(
	currentPage: SpectatorPage,
	demo: Boolean,
	serverAddress: String,
	serverInfo: ParsedServerInfo?,
	back: () -> Unit,
	openPage: (SpectatorPage) -> Unit,
	onDismiss: () -> Unit,
	onDisconnect: () -> Unit,
) {
	Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
		val title = when(currentPage) {
			SpectatorPage.Settings -> "观战设置"
			SpectatorPage.Server -> "服务器信息"
			else -> if(demo) "回放菜单" else "观战菜单"
		}
		SpectatorPageHeader(title, if(currentPage == SpectatorPage.Menu) null else back)
		when(currentPage) {
			SpectatorPage.Server -> Box(Modifier.weight(1f, fill = false)) {
				SpectatorServerInfo(serverInfo)
			}
			SpectatorPage.Settings -> Box(Modifier.weight(1f, fill = false)) {
				SpectatorSettings { openPage(SpectatorPage.Resources) }
			}
			else -> {
				val entries = buildList {
					if(!demo) add(Triple("服务器信息", Icons.Filled.Info) { openPage(SpectatorPage.Server) })
					add(Triple("观战设置", Icons.Filled.Settings) { openPage(SpectatorPage.Settings) })
					if(!demo && serverAddress.isNotEmpty()) {
						add(Triple("远程控制台", Icons.Filled.Build) { openPage(SpectatorPage.Admin) })
					}
				}
				Surface(
					shape = MaterialTheme.shapes.large,
					color = MaterialTheme.colorScheme.surfaceContainerLow,
				) {
					Column {
						entries.forEachIndexed { index, (label, icon, action) ->
							if(index > 0) {
								HorizontalDivider(
									modifier = Modifier.padding(horizontal = 16.dp),
									color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.55f),
								)
							}
							SpectatorMenuItem(label, icon, action)
						}
					}
				}
				HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.55f))
				Row(
					modifier = Modifier.fillMaxWidth(),
					horizontalArrangement = Arrangement.SpaceBetween,
					verticalAlignment = Alignment.CenterVertically,
				) {
					TextButton(onClick = onDisconnect) {
						Text("退出回大厅", color = MaterialTheme.colorScheme.error)
					}
					Button(onClick = onDismiss) {
						Text(if(demo) "继续回放" else "继续观战")
					}
				}
			}
		}
	}
}

@Composable
private fun SpectatorPageHeader(title: String, onBack: (() -> Unit)?) {
	Row(Modifier.fillMaxWidth().heightIn(min = 44.dp), verticalAlignment = Alignment.CenterVertically) {
		if(onBack != null) {
			IconButton(onClick = onBack) {
				Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回")
			}
		}
		Text(title, style = MaterialTheme.typography.titleLarge)
	}
}

@Composable
private fun SpectatorMenuItem(title: String, icon: ImageVector, onClick: () -> Unit) {
	ListItem(
		colors = transparentListItemColors(),
		headlineContent = { Text(title) },
		leadingContent = { Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary) },
		trailingContent = { Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null) },
		modifier = Modifier.clickable(onClick = onClick),
	)
}

@Composable
private fun SpectatorServerInfo(info: ParsedServerInfo?) {
	if(info == null) {
		EmptyState("尚未收到服务器信息", "正在等待服务器响应…")
		return
	}
	val sideBySide = LocalConfiguration.current.screenWidthDp >= 620 && info.motd.isNotBlank()
	if(sideBySide) {
		Row(
			modifier = Modifier.fillMaxWidth().heightIn(max = 280.dp),
			horizontalArrangement = Arrangement.spacedBy(10.dp),
		) {
			LazyColumn(
				modifier = Modifier.weight(1f).fillMaxHeight(),
				verticalArrangement = Arrangement.spacedBy(8.dp),
			) {
				item(key = "fields") { ServerFieldsCard(info) }
			}
			LazyColumn(
				modifier = Modifier.weight(1f).fillMaxHeight(),
				verticalArrangement = Arrangement.spacedBy(8.dp),
			) {
				item(key = "motd") {
					SectionCard("服务器公告") {
						Text(
							text = info.motd,
							style = MaterialTheme.typography.bodySmall.copy(
								fontFamily = FontFamily.Monospace,
								fontSize = 11.5.sp,
								lineHeight = 16.sp,
							),
							modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
						)
					}
				}
			}
		}
	} else {
		LazyColumn(
			modifier = Modifier.fillMaxWidth(),
			verticalArrangement = Arrangement.spacedBy(10.dp),
		) {
			item(key = "fields") { ServerFieldsCard(info) }
			if(info.motd.isNotBlank()) {
				item(key = "motd") {
					SectionCard("服务器公告") {
						Text(
							text = info.motd,
							style = MaterialTheme.typography.bodySmall.copy(
								fontFamily = FontFamily.Monospace,
								fontSize = 11.5.sp,
								lineHeight = 16.sp,
							),
							modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
						)
					}
				}
			}
		}
	}
}

@Composable
private fun ServerFieldsCard(info: ParsedServerInfo) {
	SectionCard(info.serverName) {
		info.fields.forEachIndexed { index, (label, value) ->
			if(index > 0) {
				HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.45f))
			}
			Row(Modifier.fillMaxWidth().padding(vertical = 2.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
				Text(label, Modifier.weight(0.32f), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
				Text(value, Modifier.weight(0.68f), style = MaterialTheme.typography.bodyMedium)
			}
		}
	}
}

private enum class QuickSetting(val flag: Int, val label: String) {
	Fps(1 shl 0, "显示 FPS"),
	Mute(1 shl 1, "静音"),
	Chat(1 shl 2, "显示聊天框"),
	Zen(1 shl 3, "禅模式"),
	HideHud(1 shl 4, "隐藏触控 HUD"),
	Crosshair(1 shl 6, "中央准星"),
	Vsync(1 shl 5, "垂直同步"),
	ScoreHud(1 shl 7, "显示分数 HUD"),
}

@Composable
private fun SpectatorSettings(onOpenResources: () -> Unit) {
	var quick by remember { mutableIntStateOf(ClientActivity.nativeQuickSettings()) }
	var renderFps by remember { mutableIntStateOf(ClientActivity.nativeRenderFps()) }
	var panelOpacity by remember { mutableFloatStateOf(ClientActivity.nativePanelOpacity().toFloat()) }
	var dragSmooth by remember { mutableFloatStateOf(ClientActivity.nativeDragSmooth().toFloat()) }
	var dragSpeed by remember { mutableFloatStateOf(ClientActivity.nativeDragSpeed().toFloat()) }
	var draggingOpacity by remember { mutableStateOf(false) }
	var draggingSmooth by remember { mutableStateOf(false) }
	var draggingSpeed by remember { mutableStateOf(false) }
	LaunchedEffect(Unit) {
		while(true) {
			quick = ClientActivity.nativeQuickSettings()
			renderFps = ClientActivity.nativeRenderFps()
			if(!draggingOpacity) panelOpacity = ClientActivity.nativePanelOpacity().toFloat()
			if(!draggingSmooth) dragSmooth = ClientActivity.nativeDragSmooth().toFloat()
			if(!draggingSpeed) dragSpeed = ClientActivity.nativeDragSpeed().toFloat()
			delay(150)
		}
	}

	LazyColumn(
		modifier = Modifier.fillMaxWidth(),
		contentPadding = PaddingValues(bottom = 4.dp),
		verticalArrangement = Arrangement.spacedBy(10.dp),
	) {
		item(key = "resources") {
			Surface(
				shape = MaterialTheme.shapes.large,
				color = MaterialTheme.colorScheme.surfaceContainerLow,
			) {
				SpectatorMenuItem("资源与工坊", Icons.Filled.Build, onOpenResources)
			}
		}
		item(key = "display") {
			SectionCard("画面与显示") {
				val zenActive = quick and QuickSetting.Zen.flag != 0
				for(setting in listOf(QuickSetting.Fps, QuickSetting.Mute, QuickSetting.Chat, QuickSetting.ScoreHud, QuickSetting.Zen, QuickSetting.HideHud, QuickSetting.Crosshair)) {
					val scoreHiddenByZen = setting == QuickSetting.ScoreHud && zenActive
					SpectatorSwitch(
						label = setting.label,
						checked = if(scoreHiddenByZen) false else quick and setting.flag != 0,
						enabled = !scoreHiddenByZen,
					) {
						ClientActivity.nativeSetQuickSetting(setting.flag, it)
						quick = ClientActivity.nativeQuickSettings()
					}
				}
			}
		}
		item(key = "fps") {
			SectionCard("帧率与同步") {
				RenderFpsSetting(renderFps, ClientActivity::nativeSetRenderFps)
				SpectatorSwitch(QuickSetting.Vsync.label, quick and QuickSetting.Vsync.flag != 0) {
					ClientActivity.nativeSetQuickSetting(QuickSetting.Vsync.flag, it)
					quick = ClientActivity.nativeQuickSettings()
				}
			}
		}
		item(key = "touch") {
			SectionCard("触控与面板") {
				LabeledSliderRow(
					title = "面板不透明度",
					valueText = "${panelOpacity.roundToInt()}%",
					value = panelOpacity,
					valueRange = 30f..100f,
					steps = 13,
					onValueChange = {
						draggingOpacity = true
						panelOpacity = it
						ClientActivity.nativeSetPanelOpacity(it.roundToInt())
					},
					onValueChangeFinished = { draggingOpacity = false },
				)
				LabeledSliderRow(
					title = "自由视角拖拽平滑",
					valueText = "${dragSmooth.roundToInt()}%",
					value = dragSmooth,
					valueRange = 0f..100f,
					onValueChange = {
						draggingSmooth = true
						dragSmooth = it
						ClientActivity.nativeSetDragSmooth(it.roundToInt())
					},
					onValueChangeFinished = { draggingSmooth = false },
				)
				val speedRounded = dragSpeed.roundToInt()
				LabeledSliderRow(
					title = "自由视角拖动速度",
					valueText = "$speedRounded% (${String.format(java.util.Locale.US, "%.1fx", speedRounded / 100f)})",
					value = dragSpeed,
					valueRange = 50f..300f,
					steps = 24,
					onValueChange = {
						draggingSpeed = true
						dragSpeed = it
						ClientActivity.nativeSetDragSpeed(it.roundToInt())
					},
					onValueChangeFinished = { draggingSpeed = false },
				)
			}
		}
		item(key = "sound") {
			SectionCard("音效包") {
				SoundPackSection(liveSession = true)
			}
		}
	}
}

@Composable
private fun SpectatorSwitch(label: String, checked: Boolean, enabled: Boolean = true, onChange: (Boolean) -> Unit) {
	ListItem(
		colors = transparentListItemColors(),
		headlineContent = { Text(label) },
		trailingContent = { Switch(checked, onChange, enabled = enabled) },
	)
}
