package org.ddnet.client

import android.content.pm.ActivityInfo
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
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
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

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

class SpectatorMenuActivity : ComponentActivity() {
	private var frameRate = 0

	override fun onCreate(savedInstanceState: Bundle?) {
		setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE)
		super.onCreate(savedInstanceState)
		frameRate = intent.getIntExtra(ClientSession.FRAME_RATE, 0)
		setContent {
			MaterialTheme(colorScheme = SpectatorMenuColorScheme) {
				SpectatorMenuOverlay(
					frameRate = frameRate,
					onDismiss = { finish() },
					onConsole = {
						ClientActivity.nativeSpectatorMenuAction(ACTION_TOGGLE_CONSOLE)
						finish()
					},
					onDisconnect = {
						ClientActivity.nativeSpectatorMenuAction(ACTION_DISCONNECT)
						finish()
					},
				)
			}
		}
	}
}

@Composable
private fun SpectatorMenuOverlay(
	frameRate: Int,
	onDismiss: () -> Unit,
	onConsole: () -> Unit,
	onDisconnect: () -> Unit,
) {
	var settingsOpen by rememberSaveable { mutableStateOf(false) }
	var adminOpen by rememberSaveable { mutableStateOf(false) }
	val serverAddress = remember {
		ClientActivity.nativeSpectatorMenuServerAddress()
			?.toString(Charsets.UTF_8)
			?.trim()
			.orEmpty()
	}

	BackHandler(enabled = !adminOpen) {
		if(settingsOpen) settingsOpen = false else onDismiss()
	}

	Box(
		modifier = Modifier
			.fillMaxSize()
			.background(Color.Black.copy(alpha = 0.34f)),
	) {
		if(adminOpen) {
			AdminWorkspace(
				onExit = { adminOpen = false },
				initialAddress = serverAddress,
			)
		} else {
			Box(
				modifier = Modifier
					.fillMaxSize()
					.systemBarsPadding(),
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
			Text(
				"游戏画面已暂停；关闭浮层后继续观战。",
				color = MaterialTheme.colorScheme.onSurfaceVariant,
				fontSize = 12.sp,
			)
			Spacer(Modifier.height(2.dp))
			MenuActionButton("继续观战", onDismiss, filled = true)
			MenuActionButton("F1 控制台", onConsole)
			MenuActionButton(
				label = "远程控制台",
				onClick = onRemoteConsole,
				enabled = serverAddress.isNotEmpty(),
				supportingText = if(serverAddress.isNotEmpty()) serverAddress else "回放或离线时没有可用的服务器地址",
			)
			MenuActionButton("观战设置", onOpenSettings)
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
