package org.ddnet.client

import android.view.ViewGroup
import android.view.View
import androidx.activity.OnBackPressedDispatcher
import androidx.activity.OnBackPressedDispatcherOwner
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalOnBackPressedDispatcherOwner
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Surface
import androidx.compose.material3.ListItem
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.ViewModelStore
import androidx.lifecycle.ViewModelStoreOwner
import androidx.lifecycle.findViewTreeLifecycleOwner
import androidx.lifecycle.findViewTreeViewModelStoreOwner
import androidx.lifecycle.setViewTreeLifecycleOwner
import androidx.lifecycle.setViewTreeViewModelStoreOwner
import androidx.savedstate.SavedStateRegistryController
import androidx.savedstate.SavedStateRegistryOwner
import androidx.savedstate.findViewTreeSavedStateRegistryOwner
import androidx.savedstate.setViewTreeSavedStateRegistryOwner

private const val ACTION_DISCONNECT = 2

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
					ThemeMode.entries.getOrElse(intent.getIntExtra(ClientSession.THEME_MODE, 0)) { ThemeMode.SYSTEM },
					intent.getBooleanExtra(ClientSession.DYNAMIC_COLOR, true),
					intent.getIntExtra(ClientSession.ACCENT_COLOR, 0).takeIf { intent.hasExtra(ClientSession.ACCENT_COLOR) },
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

@Composable
private fun SpectatorMenuOverlay(
	adminToken: String?,
	demo: Boolean,
	onDismiss: () -> Unit,
	onDisconnect: () -> Unit,
) {
	var page by rememberSaveable { mutableStateOf(SpectatorPage.Menu) }
	val serverAddress = remember {
		ClientActivity.nativeSpectatorMenuServerAddress().toString(Charsets.UTF_8).trim().substringAfter("://")
	}
	fun back() {
		if(page == SpectatorPage.Menu) onDismiss()
		else page = SpectatorPage.Menu
	}
	BackHandler(enabled = page != SpectatorPage.Admin && page != SpectatorPage.Resources) { back() }
	if(page == SpectatorPage.Resources) {
		Surface(Modifier.fillMaxSize()) {
			Box(Modifier.fillMaxSize().safeDrawingPadding()) {
				ResourceScreen(onBack = { page = SpectatorPage.Settings }, liveSession = true)
			}
		}
		return
	}
	if(page == SpectatorPage.Admin) {
		Surface(Modifier.fillMaxSize()) {
			Box(Modifier.fillMaxSize().safeDrawingPadding()) {
				when {
					adminToken.isNullOrEmpty() -> AdminWorkspace(onExit = ::back, initialAddress = serverAddress, liveGame = true)
					else -> LiveAdminWorkspace(adminToken, serverAddress, onExit = ::back)
				}
			}
		}
		return
	}
	Box(Modifier.fillMaxSize()) {
		Box(Modifier.matchParentSize().background(Color.Black.copy(alpha = 0.48f)).clickable(
			interactionSource = remember { MutableInteractionSource() }, indication = null, onClickLabel = "继续观战",
			onClick = onDismiss,
		))
		Box(Modifier.fillMaxSize().safeDrawingPadding().padding(12.dp), contentAlignment = Alignment.Center) {
			Surface(
				modifier = Modifier.widthIn(max = 460.dp).fillMaxWidth(0.85f),
				shape = MaterialTheme.shapes.extraLarge,
				color = MaterialTheme.colorScheme.surfaceContainer,
			) {
				Column(Modifier.padding(16.dp)) {
					val title = when(page) {
						SpectatorPage.Settings -> "观战设置"
						SpectatorPage.Server -> "服务器信息"
						else -> if(demo) "回放菜单" else "观战菜单"
					}
					SpectatorPageHeader(title, if(page == SpectatorPage.Menu) null else ::back)
					Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()),
						verticalArrangement = Arrangement.spacedBy(4.dp)) {
						when(page) {
							SpectatorPage.Settings -> {
								SpectatorMenuItem("资源与工坊") { page = SpectatorPage.Resources }
								SpectatorSettings()
							}
							SpectatorPage.Server -> SpectatorServerInfo()
							else -> {
								if(!demo) SpectatorMenuItem("服务器信息") { page = SpectatorPage.Server }
								SpectatorMenuItem("观战设置") { page = SpectatorPage.Settings }
								if(!demo && serverAddress.isNotEmpty()) SpectatorMenuItem("远程控制台") { page = SpectatorPage.Admin }
							}
						}
					}
					if(page == SpectatorPage.Menu) {
						HorizontalDivider()
						Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
							TextButton(onClick = onDisconnect) { Text("退出回大厅", color = MaterialTheme.colorScheme.error) }
							Button(onClick = onDismiss) { Text(if(demo) "继续回放" else "继续观战") }
						}
					}
				}
			}
		}
	}
}

@Composable
private fun SpectatorPageHeader(title: String, onBack: (() -> Unit)?) {
	Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
		if(onBack != null) IconButton(onClick = onBack) {
			Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回")
		}
		Text(title, style = MaterialTheme.typography.titleLarge)
	}
}

@Composable
private fun SpectatorMenuItem(title: String, onClick: () -> Unit) {
	ListItem(headlineContent = { Text(title) }, modifier = Modifier.clickable(onClick = onClick))
}

@Composable
private fun SpectatorServerInfo() {
	var info by remember { mutableStateOf("") }
	LaunchedEffect(Unit) {
		while(true) {
			info = ClientActivity.nativeSpectatorMenuServerInfo().toString(Charsets.UTF_8).trim()
			delay(500)
		}
	}
	if(info.isBlank()) {
		Text("尚未收到服务器信息")
		return
	}
	val fields = info.substringBefore("\n\nMOTD:\n").lines()
	Text(fields.first(), style = MaterialTheme.typography.titleMedium)
	fields.drop(1).forEach { line ->
		Row(Modifier.fillMaxWidth().padding(vertical = 4.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
			Text(line.substringBefore(": "), Modifier.weight(0.35f), color = MaterialTheme.colorScheme.onSurfaceVariant)
			Text(line.substringAfter(": ", "").substringAfter("://"), Modifier.weight(0.65f))
		}
	}
	val motd = info.substringAfter("\n\nMOTD:\n", "")
	if(motd.isNotBlank()) {
		HorizontalDivider(Modifier.padding(vertical = 8.dp))
		Text("服务器公告", style = MaterialTheme.typography.titleSmall)
		Text(motd, style = MaterialTheme.typography.bodyMedium)
	}
}

private enum class QuickSetting(val flag: Int, val label: String) {
	Fps(1 shl 0, "显示 FPS"),
	Mute(1 shl 1, "静音"),
	Chat(1 shl 2, "显示聊天框"),
	Zen(1 shl 3, "禅模式"),
	HideHud(1 shl 4, "隐藏触控 HUD"),
	Vsync(1 shl 5, "垂直同步"),
}

@Composable
private fun SpectatorSettings() {
	var quick by remember { mutableStateOf(ClientActivity.nativeQuickSettings()) }
	var renderFps by remember { mutableStateOf(ClientActivity.nativeRenderFps()) }
	var panelOpacity by remember { mutableStateOf(ClientActivity.nativePanelOpacity()) }
	LaunchedEffect(Unit) {
		while(true) {
			quick = ClientActivity.nativeQuickSettings()
			renderFps = ClientActivity.nativeRenderFps()
			panelOpacity = ClientActivity.nativePanelOpacity()
			delay(100)
		}
	}
	for(setting in QuickSetting.entries) {
		if(setting == QuickSetting.Vsync) {
			RenderFpsSetting(renderFps, ClientActivity::nativeSetRenderFps)
		}
		SpectatorSwitch(setting.label, quick and setting.flag != 0) {
			ClientActivity.nativeSetQuickSetting(setting.flag, it)
		}
	}
	Text(
		text = "面板不透明度 · $panelOpacity%",
		style = MaterialTheme.typography.bodySmall,
		color = MaterialTheme.colorScheme.onSurfaceVariant,
	)
	Slider(
		value = panelOpacity.toFloat(),
		onValueChange = {
			panelOpacity = it.toInt()
			ClientActivity.nativeSetPanelOpacity(panelOpacity)
		},
		valueRange = 30f..100f,
		steps = 13,
	)
}

@Composable
private fun SpectatorSwitch(label: String, checked: Boolean, onChange: (Boolean) -> Unit) {
	ListItem(headlineContent = { Text(label) }, trailingContent = { Switch(checked, onChange) })
}
