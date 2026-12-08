package org.ddnet.client

import android.view.ViewGroup
import android.view.View
import androidx.activity.OnBackPressedDispatcher
import androidx.activity.OnBackPressedDispatcherOwner
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalOnBackPressedDispatcherOwner
import androidx.compose.foundation.background
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.darkColorScheme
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.ViewModelStore
import androidx.lifecycle.ViewModelStoreOwner
import androidx.lifecycle.setViewTreeLifecycleOwner
import androidx.lifecycle.setViewTreeViewModelStoreOwner
import androidx.savedstate.SavedStateRegistryController
import androidx.savedstate.SavedStateRegistryOwner
import androidx.savedstate.setViewTreeSavedStateRegistryOwner

private const val ACTION_TOGGLE_CONSOLE = 1
private const val ACTION_DISCONNECT = 2
private const val ACTION_TOGGLE_HIDE_HUD = 3
private const val ACTION_TOGGLE_VSYNC = 4

private val SpectatorMenuColorScheme = darkColorScheme(
	primary = Color(0xFF8FB8DA),
	onPrimary = Color(0xFF0E1B26),
	surface = Color(0xE6181B20),
	onSurface = Color(0xFFE6E8EC),
	surfaceVariant = Color(0xFF22262E),
	onSurfaceVariant = Color(0xFF9AA1AE),
	outline = Color(0xFF3C444F),
	error = Color(0xFFFFB4AB),
	onError = Color(0xFF690005),
)

internal class SpectatorOverlay(
	activity: ClientActivity,
	private val parent: ViewGroup,
	frameRate: Int,
	onDismiss: Runnable,
) : SavedStateRegistryOwner, ViewModelStoreOwner, OnBackPressedDispatcherOwner {
	override val lifecycle = LifecycleRegistry(this)
	override val viewModelStore = ViewModelStore()
	override val onBackPressedDispatcher = OnBackPressedDispatcher(onDismiss)
	private val savedState = SavedStateRegistryController.create(this)
	override val savedStateRegistry get() = savedState.savedStateRegistry
	private val view = ComposeView(activity)

	init {
		savedState.performAttach()
		savedState.performRestore(null)
		lifecycle.currentState = Lifecycle.State.RESUMED
		view.id = View.generateViewId()
		view.setViewTreeLifecycleOwner(this)
		view.setViewTreeSavedStateRegistryOwner(this)
		view.setViewTreeViewModelStoreOwner(this)
		view.isFocusableInTouchMode = true
		view.isClickable = true
		view.setContent {
			CompositionLocalProvider(LocalOnBackPressedDispatcherOwner provides this) {
				MaterialTheme(colorScheme = SpectatorMenuColorScheme) {
					SpectatorMenuOverlay(
						frameRate = frameRate,
						adminToken = activity.intent.getStringExtra(ClientSession.ADMIN_TOKEN),
						onDismiss = onDismiss::run,
						onConsole = {
							ClientActivity.nativeSpectatorMenuAction(ACTION_TOGGLE_CONSOLE)
							onDismiss.run()
						},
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
	}

	fun onBackPressed() = onBackPressedDispatcher.onBackPressed()
}

@Composable
private fun SpectatorMenuOverlay(
	frameRate: Int,
	adminToken: String?,
	onDismiss: () -> Unit,
	onConsole: () -> Unit,
	onDisconnect: () -> Unit,
) {
	var settingsOpen by rememberSaveable { mutableStateOf(false) }
	var adminOpen by rememberSaveable { mutableStateOf(false) }
	var chatOpen by rememberSaveable { mutableStateOf(false) }
	var aboutOpen by rememberSaveable { mutableStateOf(false) }
	val serverAddress = remember {
		ClientActivity.nativeSpectatorMenuServerAddress()
			?.toString(Charsets.UTF_8)
			?.trim()
			.orEmpty()
	}

	BackHandler(enabled = !adminOpen && !aboutOpen) {
		when {
			chatOpen -> chatOpen = false
			settingsOpen -> settingsOpen = false
			else -> onDismiss()
		}
	}

	Box(
		modifier = Modifier
			.fillMaxSize()
			.background(Color.Black.copy(alpha = 0.60f)),
	) {
		if(adminOpen) {
			Box(Modifier.fillMaxSize().safeDrawingPadding()) {
				if(adminToken.isNullOrEmpty()) {
					AdminWorkspace(onExit = { adminOpen = false }, initialAddress = serverAddress)
				} else {
					LiveAdminWorkspace(adminToken, serverAddress, onExit = { adminOpen = false })
				}
			}
		} else if(chatOpen || aboutOpen) {
			Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface).safeDrawingPadding()) {
				if(chatOpen) SpectatorChatScreen(onBack = { chatOpen = false })
				else AboutScreen(onBack = { aboutOpen = false })
			}
		} else {
			Box(
				modifier = Modifier
					.fillMaxSize()
					.safeDrawingPadding(),
				contentAlignment = Alignment.Center,
			) {
				if(settingsOpen) {
					SpectatorSettingsCard(
						frameRate = frameRate,
						onBack = { settingsOpen = false },
					)
				} else {
					SpectatorMenuCard(
						serverAddress = serverAddress,
						onDismiss = onDismiss,
						onConsole = onConsole,
						onRemoteConsole = { if(serverAddress.isNotEmpty()) adminOpen = true },
						onOpenChat = { chatOpen = true },
						onAbout = { aboutOpen = true },
						onOpenSettings = { settingsOpen = true },
						onDisconnect = onDisconnect,
					)
				}
			}
		}
	}
}

@Composable
private fun SpectatorMenuCard(
	serverAddress: String,
	onDismiss: () -> Unit,
	onConsole: () -> Unit,
	onRemoteConsole: () -> Unit,
	onOpenChat: () -> Unit,
	onAbout: () -> Unit,
	onOpenSettings: () -> Unit,
	onDisconnect: () -> Unit,
) {
	Column(
		modifier = Modifier
			.fillMaxWidth(0.54f)
			.widthIn(max = 520.dp)
			.heightIn(max = (LocalConfiguration.current.screenHeightDp * 0.9f).dp)
			.clip(RoundedCornerShape(26.dp))
			.background(Color(0xE6181B20))
			.padding(horizontal = 22.dp, vertical = 20.dp),
		verticalArrangement = Arrangement.spacedBy(9.dp),
	) {
		Column(
			modifier = Modifier
				.weight(1f, fill = false)
				.verticalScroll(rememberScrollState()),
			verticalArrangement = Arrangement.spacedBy(9.dp),
		) {
			Text("观战菜单", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold)
			Spacer(Modifier.height(2.dp))
			MenuActionButton("继续观战", onDismiss, filled = true)
			MenuActionButton("F1 控制台", onConsole)
			MenuActionButton("聊天台", onOpenChat)
			if(serverAddress.isNotEmpty()) MenuActionButton(
				label = "远程控制台",
				onClick = onRemoteConsole,
				supportingText = serverAddress,
			)
			MenuActionButton("观战设置", onOpenSettings)
			MenuActionButton("关于", onAbout)
		}
		Spacer(Modifier.height(2.dp))
		Button(
			onClick = onDisconnect,
			modifier = Modifier
				.fillMaxWidth()
				.height(48.dp),
			colors = ButtonDefaults.buttonColors(
				containerColor = Color(0xFF5A2527),
				contentColor = Color(0xFFFFDAD6),
			),
		) {
			Text("断开连接 / 退出", fontWeight = FontWeight.SemiBold)
		}
	}
}

@Composable
private fun SpectatorSettingsCard(
	frameRate: Int,
	onBack: () -> Unit,
) {
	var hideHud by remember { mutableStateOf(ClientActivity.nativeSpectatorMenuHideHud()) }
	var vsync by remember { mutableStateOf(ClientActivity.nativeSpectatorMenuVsync()) }
	var quick by remember { mutableStateOf(ClientActivity.nativeQuickSettings()) }
	Column(
		modifier = Modifier
			.fillMaxWidth(0.54f)
			.widthIn(max = 520.dp)
			.heightIn(max = (LocalConfiguration.current.screenHeightDp * 0.9f).dp)
			.clip(RoundedCornerShape(26.dp))
			.background(Color(0xE6181B20))
			.verticalScroll(rememberScrollState())
			.padding(horizontal = 22.dp, vertical = 20.dp),
		verticalArrangement = Arrangement.spacedBy(10.dp),
	) {
		Row(verticalAlignment = Alignment.CenterVertically) {
			Text("观战设置", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold)
			Spacer(Modifier.weight(1f))
			TextButton(onClick = onBack) { Text("关闭") }
		}
		Row(verticalAlignment = Alignment.CenterVertically) {
			Text("当前帧率", modifier = Modifier.weight(1f))
			Text(
				if(frameRate > 0) "$frameRate Hz" else "未知",
				color = MaterialTheme.colorScheme.onSurfaceVariant,
			)
		}
		Text(
			"帧率来自本次会话配置，只读显示。",
			color = MaterialTheme.colorScheme.onSurfaceVariant,
			fontSize = 12.sp,
		)
		HorizontalDivider(color = MaterialTheme.colorScheme.outline.copy(alpha = 0.45f))
		listOf("显示 FPS", "静音", "显示聊天框", "禅模式").forEachIndexed { index, label ->
			val bit = 1 shl index
			Row(verticalAlignment = Alignment.CenterVertically) {
				Text(label, Modifier.weight(1f))
				Switch(checked = quick and bit != 0, onCheckedChange = {
					quick = quick xor bit
					ClientActivity.nativeSpectatorMenuAction(5 + index)
				})
			}
		}
		Row(verticalAlignment = Alignment.CenterVertically) {
			Column(modifier = Modifier.weight(1f)) {
				Text("隐藏触控 HUD")
				Text(
					"对应 cl_spectate_hide_touch_controls；只隐藏触控按钮层，关闭浮层后生效。",
					color = MaterialTheme.colorScheme.onSurfaceVariant,
					fontSize = 12.sp,
				)
			}
			Switch(
				checked = hideHud,
				onCheckedChange = { checked ->
					hideHud = checked
					ClientActivity.nativeSpectatorMenuAction(ACTION_TOGGLE_HIDE_HUD)
				},
			)
		}
		HorizontalDivider(color = MaterialTheme.colorScheme.outline.copy(alpha = 0.45f))
		Row(verticalAlignment = Alignment.CenterVertically) {
			Column(modifier = Modifier.weight(1f)) {
				Text("垂直同步")
				Text(
					"开启后由显示刷新与 GPU 呈现节奏限制帧输出；关闭可降低输入延迟，但可能撕裂。立即生效。",
					color = MaterialTheme.colorScheme.onSurfaceVariant,
					fontSize = 12.sp,
				)
			}
			Switch(
				checked = vsync,
				onCheckedChange = { checked ->
					vsync = checked
					ClientActivity.nativeSpectatorMenuAction(ACTION_TOGGLE_VSYNC)
				},
			)
		}
		Text(
			"不会打开桌面菜单或编辑器。",
			color = MaterialTheme.colorScheme.onSurfaceVariant,
			fontSize = 12.sp,
		)
		OutlinedButton(
			onClick = onBack,
			modifier = Modifier
				.fillMaxWidth()
				.height(48.dp),
		) {
			Text("返回")
		}
	}
}

@Composable
private fun SpectatorChatScreen(onBack: () -> Unit) {
	val list = rememberLazyListState()
	var history by remember { mutableStateOf(emptyList<String>()) }
	var draft by rememberSaveable { mutableStateOf("") }
	var error by remember { mutableStateOf("") }
	var online by remember { mutableStateOf(false) }
	LaunchedEffect(Unit) {
		while(true) {
			val text = ClientActivity.nativeChatHistory().toString(Charsets.UTF_8)
			history = text.lineSequence().filter(String::isNotBlank).toList().asReversed()
			online = ClientActivity.nativeSpectatorMenuServerAddress().isNotEmpty()
			delay(350)
		}
	}
	Column(Modifier.fillMaxSize().imePadding().padding(horizontal = 16.dp)) {
		ScreenHeader("聊天台") { TextButton(onClick = onBack) { Text("返回") } }
		LazyColumn(Modifier.weight(1f).fillMaxWidth(), state = list, reverseLayout = true) {
			items(history) { line -> Text(line, Modifier.fillMaxWidth().padding(vertical = 6.dp)) }
			if(history.isEmpty()) item { Text("暂无聊天消息", Modifier.padding(vertical = 8.dp)) }
		}
		if(online) {
			Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
				OutlinedTextField(draft, { draft = it.take(160); error = "" },
					Modifier.weight(1f), label = { Text("发送到全服") }, singleLine = true)
				Button(enabled = draft.isNotBlank(), onClick = {
					if(ClientActivity.nativeSendChat(draft.trim().toByteArray(Charsets.UTF_8))) draft = ""
					else error = "发送失败，请稍后重试"
				}) { Text("发送") }
			}
			if(error.isNotEmpty()) Text(error, color = MaterialTheme.colorScheme.error)
		}
		Spacer(Modifier.height(8.dp))
	}
}

@Composable
private fun MenuActionButton(
	label: String,
	onClick: () -> Unit,
	enabled: Boolean = true,
	filled: Boolean = false,
	supportingText: String? = null,
) {
	Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
		if(filled) {
			Button(
				onClick = onClick,
				enabled = enabled,
				modifier = Modifier
					.fillMaxWidth()
					.height(48.dp),
			) {
				Text(label, fontWeight = FontWeight.SemiBold)
			}
		} else {
			OutlinedButton(
				onClick = onClick,
				enabled = enabled,
				modifier = Modifier
					.fillMaxWidth()
					.height(48.dp),
			) {
				Text(label)
			}
		}
		if(supportingText != null) {
			Text(
				supportingText,
				color = MaterialTheme.colorScheme.onSurfaceVariant,
				fontSize = 11.sp,
				modifier = Modifier.padding(horizontal = 4.dp),
			)
		}
	}
}
