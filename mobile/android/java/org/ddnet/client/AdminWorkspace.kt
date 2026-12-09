@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package org.ddnet.client

import android.os.SystemClock
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

private const val RCON_OK = 0
private const val MAX_LOG_LINES = 500

private val ADMIN_COMMAND_HINTS = listOf(
	"status", "say ", "kick ", "ban ", "muteid ", "unmuteid ", "set_team ", "reload", "map ",
)

private val RCON_SESSION_LOCK = Mutex()

private enum class AdminPhase(val label: String) {
	Setup("未连接"),
	Connecting("连接中"),
	Joining("加入中"),
	Authenticating("等待鉴权"),
	Connected("已连接"),
	AuthFailed("鉴权失败"),
	Failed("连接失败"),
	Timeout("超时"),
	Disconnected("已断开"),
}

private val AdminPhase.inProgress: Boolean
	get() = this == AdminPhase.Connecting || this == AdminPhase.Joining || this == AdminPhase.Authenticating

internal data class AdminLogLine(
	val id: Long,
	val text: String,
	val error: Boolean,
)

private fun adminAddress(value: String): String? {
	val raw = value.trim()
	if(raw.length >= 256 || raw.isEmpty()) return null
	val endpoint = if(':' !in raw || raw.endsWith(']')) "$raw:8303" else raw
	return normalizeServerAddress(endpoint)?.takeIf { it.startsWith("tw-0.6+udp://") }
}

private fun isAddressUsable(value: String): Boolean = adminAddress(value) != null

private fun sanitizeReason(raw: String): String =
	raw.replace('\r', ' ').replace('\n', ' ').replace('\t', ' ')
		.filterNot { it.isISOControl() }
		.trim()
		.replace(Regex("\\s+"), " ")
		.take(120)

private fun encodeReason(raw: String): String =
	"\"" + sanitizeReason(raw).replace("\\", "\\\\").replace("\"", "\\\"") + "\""

private fun List<SpectatorNative.RconPlayer>.containsPlayer(player: SpectatorNative.RconPlayer): Boolean =
	any { it.id == player.id && it.name == player.name && it.address == player.address && it.client == player.client }

private fun sanitizeRconError(raw: String, secret: String): String {
	var value = raw.replace('\r', ' ').replace('\n', ' ').trim()
	if(value.isEmpty()) return ""
	if(secret.isNotEmpty()) value = value.replace(secret, "***")
	value = Regex("(?i)(password|passwd|pwd)\\s*[:=]\\s*\\S+").replace(value) { match ->
		match.groupValues[1] + "=***"
	}
	return value.take(300)
}

private suspend fun readRconError(secret: String): String = withContext(Dispatchers.IO) {
	sanitizeRconError(
		runCatching { SpectatorNative.rconLastError() }.getOrDefault(""),
		secret,
	)
}

private fun rconResultLabel(status: Int): String = when(status) {
	RCON_OK -> "成功"
	1 -> "参数无效"
	2 -> "当前版本不支持"
	3 -> "未找到目标"
	4 -> "命令队列繁忙，请稍后重试"
	5 -> "超时"
	6 -> "已取消"
	7 -> "网络错误"
	8 -> "内部错误"
	-1 -> "本地调用异常"
	else -> "未知错误（$status）"
}

private fun isStatusOutputLine(line: String): Boolean =
	("id=" in line) && line.contains(" addr=<{")

private fun isErrorLogLine(line: String): Boolean {
	val lower = line.lowercase()
	return lower.startsWith("wrong password") ||
		lower.startsWith("error") ||
		lower.startsWith("failed") ||
		lower.startsWith("ban error") ||
		lower.startsWith("unknown command") ||
		lower.startsWith("permission denied") ||
		("access for command " in lower && " denied" in lower) ||
		lower.contains("authentication failed") ||
		lower.contains("not authorized") ||
		lower.contains("invalid client id") ||
		lower.contains("client id not found")
}

private fun phaseDescription(phase: AdminPhase): String = when(phase) {
	AdminPhase.Setup -> "尚未连接服务器。"
	AdminPhase.Connecting -> "正在建立 UDP 连接…"
	AdminPhase.Joining -> "已建立连接，正在加入服务器…"
	AdminPhase.Authenticating -> "正在等待服务器确认管理员身份…"
	AdminPhase.Connected -> "已获得 RCON 管理权限。"
	AdminPhase.AuthFailed -> "服务器拒绝了管理员密码。"
	AdminPhase.Failed -> "无法建立 RCON 会话。"
	AdminPhase.Timeout -> "服务器没有在预期时间内响应。"
	AdminPhase.Disconnected -> "RCON 会话已结束。"
}

@Composable
internal fun AdminWorkspace(
	onExit: () -> Unit,
	initialAddress: String? = null,
	onViewLive: ((String, String) -> Unit)? = null,
	liveGame: Boolean = false,
) {
	val context = LocalContext.current
	val savedStore = remember(context) { SavedAdminServers(context) }
	var savedServers by remember { mutableStateOf(savedStore.load()) }
	var saveOpen by rememberSaveable { mutableStateOf(false) }
	var alias by rememberSaveable { mutableStateOf("") }
	var savePassword by remember { mutableStateOf(false) }
	var updatingSaved by remember { mutableStateOf(false) }
	var address by rememberSaveable(initialAddress) { mutableStateOf(initialAddress.orEmpty().trim()) }
	var password by remember { mutableStateOf("") }

	var phase by remember { mutableStateOf(AdminPhase.Setup) }
	var statusDetail by remember { mutableStateOf("") }
	var errorText by remember { mutableStateOf("") }
	var authorized by remember { mutableStateOf(false) }
	var sessionRunning by remember { mutableStateOf(false) }
	var cancelRequested by remember { mutableStateOf(false) }
	var sessionId by remember { mutableIntStateOf(0) }
	var connectedAddress by remember { mutableStateOf("") }
	var lastStatusRequestAt by remember { mutableLongStateOf(0L) }

	var players by remember { mutableStateOf<List<SpectatorNative.RconPlayer>>(emptyList()) }
	var playersComplete by remember { mutableStateOf(false) }
	var logLines by remember { mutableStateOf<List<AdminLogLine>>(emptyList()) }
	var logSequence by remember { mutableLongStateOf(0L) }
	var showStatusLog by rememberSaveable { mutableStateOf(false) }

	var command by rememberSaveable { mutableStateOf("") }
	var selectedPlayer by remember { mutableStateOf<SpectatorNative.RconPlayer?>(null) }
	var actionBusy by remember { mutableStateOf(false) }
	var actionError by remember { mutableStateOf("") }
	var exiting by remember { mutableStateOf(false) }
	var liveToken by remember { mutableStateOf<String?>(null) }

	val snackbarHostState = remember { SnackbarHostState() }
	val scope = rememberCoroutineScope()
	val commandFocus = remember { FocusRequester() }
	val focusManager = LocalFocusManager.current

	fun appendLog(chunk: String) {
		if(chunk.isEmpty()) return
		val additions = ArrayList<AdminLogLine>()
		for(rawLine in chunk.split('\n')) {
			val line = rawLine.trimEnd('\r')
			if(line.isEmpty()) continue
			if(!showStatusLog && isStatusOutputLine(line)) continue
			additions += AdminLogLine(logSequence++, line, isErrorLogLine(line))
		}
		if(additions.isEmpty()) return
		logLines = (logLines + additions).takeLast(MAX_LOG_LINES)
	}

	fun startSession(raw: String = address) {
		val target = adminAddress(raw)?.substringAfter("://") ?: return
		if(sessionRunning) return
		LiveAdminSession.close(liveToken)
		liveToken = null
		address = target
		errorText = ""
		statusDetail = ""
		cancelRequested = false
		authorized = false
		connectedAddress = target
		players = emptyList()
		playersComplete = false
		logLines = emptyList()
		command = ""
		selectedPlayer = null
		actionBusy = false
		actionError = ""
		lastStatusRequestAt = 0
		phase = AdminPhase.Connecting
		sessionRunning = true
		sessionId++
	}

	fun cancelSession() {
		if(!sessionRunning) return
		cancelRequested = true
		LiveAdminSession.close(liveToken)
		liveToken = null
		scope.launch {
			withContext(Dispatchers.IO) {
				runCatching { SpectatorNative.rconDisconnect() }
			}
		}
	}

	fun useSavedServer(server: SavedAdminServer) {
		if(sessionRunning || updatingSaved) return
		updatingSaved = true
		scope.launch {
			address = server.address.substringAfter("://")
			password = ""
			try {
				if(server.encrypted != null) {
					password = withContext(Dispatchers.IO) { savedStore.decrypt(server) }
					startSession(server.address)
				}
			} catch(exception: CancellationException) {
				throw exception
			} catch(exception: Exception) {
				snackbarHostState.showSnackbar("已保存的密码无法读取，请重新输入")
			} finally {
				updatingSaved = false
			}
		}
	}

	fun requestStatusNow() {
		if(phase != AdminPhase.Connected) return
		lastStatusRequestAt = SystemClock.elapsedRealtime()
		scope.launch {
			withContext(Dispatchers.IO) {
				runCatching { SpectatorNative.rconStatus() }
			}
		}
	}

	fun sendCommand() {
		val text = command.trim()
		if(text.isEmpty() || phase != AdminPhase.Connected || !sessionRunning) return
		scope.launch {
			val result = withContext(Dispatchers.IO) {
				runCatching { SpectatorNative.rconExecute(text) }.getOrDefault(-1)
			}
			if(result == RCON_OK) {
				command = ""
				focusManager.clearFocus()
			} else {
				snackbarHostState.showSnackbar("发送失败：${rconResultLabel(result)}")
			}
		}
	}

	fun fillCommand(text: String) {
		command = text
		commandFocus.requestFocus()
	}

	fun runPlayerAction(commandText: String, successMessage: String) {
		if(actionBusy) return
		val target = selectedPlayer ?: return
		if(phase != AdminPhase.Connected || !players.containsPlayer(target)) {
			actionError = "玩家列表已变更，请返回列表重新选择。"
			return
		}
		actionBusy = true
		actionError = ""
		scope.launch {
			val result = withContext(Dispatchers.IO) {
				runCatching {
					if(!SpectatorNative.rconPlayers().containsPlayer(target)) 3
					else SpectatorNative.rconExecute(commandText)
				}.getOrDefault(-1)
			}
			if(result == RCON_OK) {
				lastStatusRequestAt = SystemClock.elapsedRealtime()
				withContext(Dispatchers.IO) {
					runCatching { SpectatorNative.rconStatus() }
				}
				actionBusy = false
				selectedPlayer = null
				snackbarHostState.showSnackbar(successMessage)
			} else {
				actionBusy = false
				actionError = "发送失败：${rconResultLabel(result)}"
			}
		}
	}

	fun kickSelected(reason: String) {
		val player = selectedPlayer ?: return
		val cleanReason = sanitizeReason(reason).ifBlank { "管理员移出" }
		runPlayerAction("kick ${player.id} ${encodeReason(cleanReason)}", "已发送踢出命令：${player.name}")
	}

	fun banSelected(minutesText: String, reason: String) {
		val player = selectedPlayer ?: return
		val minutes = minutesText.toIntOrNull()
		if(minutes == null || minutes !in 0..525600) {
			actionError = "封禁时长需为 0–525600 分钟（0 表示永久）。"
			return
		}
		val cleanReason = sanitizeReason(reason).ifBlank { "违反服务器规则" }
		runPlayerAction("ban ${player.id} $minutes ${encodeReason(cleanReason)}", "已发送封禁命令：${player.name}")
	}

	fun muteSelected(secondsText: String, reason: String) {
		val player = selectedPlayer ?: return
		val seconds = secondsText.toIntOrNull()
		if(seconds == null || seconds !in 1..86400) {
			actionError = "禁言时长需为 1–86400 秒。"
			return
		}
		val cleanReason = sanitizeReason(reason).ifBlank { "违反服务器规则" }
		runPlayerAction("muteid ${player.id} $seconds ${encodeReason(cleanReason)}", "已发送禁言命令：${player.name}")
	}

	fun moveSelectedToSpectate() {
		val player = selectedPlayer ?: return
		runPlayerAction("set_team ${player.id} -1", "已发送移入观战命令：${player.name}")
	}

	fun unmuteSelected() {
		val player = selectedPlayer ?: return
		runPlayerAction("unmuteid ${player.id}", "已发送解除禁言命令：${player.name}")
	}

	fun exitWorkspace() {
		if(exiting) return
		exiting = true
		cancelRequested = true
		scope.launch {
			withContext(Dispatchers.IO + NonCancellable) {
				runCatching { SpectatorNative.rconDisconnect() }
			}
			onExit()
		}
	}

	BackHandler { exitWorkspace() }

	DisposableEffect(Unit) {
		onDispose {
			LiveAdminSession.close(liveToken)
			runCatching { SpectatorNative.rconDisconnect() }
		}
	}
	SideEffect { LiveAdminSession.publish(liveToken, logLines) }

	LaunchedEffect(phase) {
		if(phase == AdminPhase.Disconnected || phase == AdminPhase.Failed || phase == AdminPhase.Timeout) {
			LiveAdminSession.close(liveToken)
			liveToken = null
		}
		if(phase != AdminPhase.Connected && selectedPlayer != null) {
			selectedPlayer = null
			actionBusy = false
			actionError = ""
		}
	}

	LaunchedEffect(sessionId) {
		if(sessionId == 0) return@LaunchedEffect
		val target = address.trim()
		var secret = password

		suspend fun failSession(next: AdminPhase, fallback: String) {
			val detail = readRconError(secret)
			errorText = if(detail.isBlank()) fallback else "$fallback\n服务器返回：$detail"
			phase = next
			statusDetail = ""
		}

		RCON_SESSION_LOCK.withLock {
			try {
				withContext(Dispatchers.IO) {
					runCatching { SpectatorNative.rconDisconnect() }
				}
				phase = AdminPhase.Connecting
				statusDetail = "正在连接 $target…"

				val connectResult = withContext(Dispatchers.IO) {
					runCatching { SpectatorNative.rconConnect(target, 5_000) }.getOrDefault(-1)
				}
				if(connectResult != RCON_OK) {
					phase = AdminPhase.Failed
					errorText = "无法发起连接：${rconResultLabel(connectResult)}"
					statusDetail = ""
					return@withLock
				}

				val joinDeadline = SystemClock.elapsedRealtime() + 15_000
				var ready = false
				var snapshotFailures = 0
				while(isActive && !cancelRequested) {
					val snapshot = withContext(Dispatchers.IO) {
						runCatching { SpectatorNative.rconSnapshot() }.getOrNull()
					}
					if(snapshot == null) {
						snapshotFailures++
						if(snapshotFailures >= 20) {
							phase = AdminPhase.Failed
							errorText = "无法读取 RCON 会话状态。"
							statusDetail = ""
							return@withLock
						}
						delay(100)
						continue
					}
					snapshotFailures = 0
					when(snapshot.state) {
						SpectatorNative.RCON_STATE_CONNECTING -> {
							phase = AdminPhase.Connecting
							statusDetail = "正在向 $target 发起 UDP 连接…"
						}
						SpectatorNative.RCON_STATE_JOINING -> {
							phase = AdminPhase.Joining
							statusDetail = "连接已建立，正在加入服务器…"
						}
						SpectatorNative.RCON_STATE_READY,
						SpectatorNative.RCON_STATE_AUTHENTICATED -> {
							ready = true
						}
						SpectatorNative.RCON_STATE_AUTH_FAILED -> {
							failSession(AdminPhase.AuthFailed, "服务器拒绝了管理员凭据。")
							return@withLock
						}
						SpectatorNative.RCON_STATE_FAILED -> {
							failSession(AdminPhase.Failed, "无法连接服务器。")
							return@withLock
						}
						SpectatorNative.RCON_STATE_TIMEOUT -> {
							failSession(AdminPhase.Timeout, "服务器连接超时。")
							return@withLock
						}
						SpectatorNative.RCON_STATE_DISCONNECTED,
						SpectatorNative.RCON_STATE_IDLE -> {
							if(!cancelRequested) {
								failSession(AdminPhase.Disconnected, "连接已被服务器关闭。")
							} else {
								phase = AdminPhase.Disconnected
								statusDetail = "已取消连接。"
							}
							return@withLock
						}
					}
					if(ready) break
					if(SystemClock.elapsedRealtime() >= joinDeadline) {
						failSession(AdminPhase.Timeout, "等待服务器加入超时（15 秒）。")
						return@withLock
					}
					delay(100)
				}
				if(!ready) {
					if(cancelRequested) {
						phase = AdminPhase.Disconnected
						statusDetail = "已取消连接。"
					} else {
						failSession(AdminPhase.Timeout, "等待服务器加入超时。")
					}
					return@withLock
				}
				if(cancelRequested) return@withLock

				phase = AdminPhase.Authenticating
				statusDetail = "正在提交管理员凭据…"
				val authResult = withContext(Dispatchers.IO) {
					runCatching { SpectatorNative.rconAuth("", secret) }.getOrDefault(-1)
				}
				if(authResult != RCON_OK) {
					phase = AdminPhase.Failed
					errorText = "无法提交鉴权：${rconResultLabel(authResult)}"
					statusDetail = ""
					return@withLock
				}

				val authDeadline = SystemClock.elapsedRealtime() + 15_000
				var authenticated = false
				snapshotFailures = 0
				while(isActive && !cancelRequested) {
					val snapshot = withContext(Dispatchers.IO) {
						runCatching { SpectatorNative.rconSnapshot() }.getOrNull()
					}
					if(snapshot == null) {
						snapshotFailures++
						if(snapshotFailures >= 20) {
							phase = AdminPhase.Failed
							errorText = "无法读取 RCON 鉴权状态。"
							statusDetail = ""
							return@withLock
						}
						delay(100)
						continue
					}
					snapshotFailures = 0
					when(snapshot.state) {
						SpectatorNative.RCON_STATE_AUTHENTICATED -> {
							authenticated = true
						}
						SpectatorNative.RCON_STATE_AUTH_FAILED -> {
							failSession(AdminPhase.AuthFailed, "管理员鉴权被服务器拒绝。")
							return@withLock
						}
						SpectatorNative.RCON_STATE_FAILED -> {
							failSession(AdminPhase.Failed, "鉴权过程中连接失败。")
							return@withLock
						}
						SpectatorNative.RCON_STATE_TIMEOUT -> {
							failSession(AdminPhase.Timeout, "等待鉴权结果超时。")
							return@withLock
						}
						SpectatorNative.RCON_STATE_DISCONNECTED,
						SpectatorNative.RCON_STATE_IDLE -> {
							if(!cancelRequested) {
								failSession(AdminPhase.Disconnected, "鉴权前连接已断开。")
							} else {
								phase = AdminPhase.Disconnected
								statusDetail = "已取消鉴权。"
							}
							return@withLock
						}
						SpectatorNative.RCON_STATE_READY,
						SpectatorNative.RCON_STATE_AUTHENTICATING -> {
							phase = AdminPhase.Authenticating
							statusDetail = "等待服务器返回鉴权结果…"
						}
						SpectatorNative.RCON_STATE_CONNECTING,
						SpectatorNative.RCON_STATE_JOINING -> {
							phase = AdminPhase.Joining
							statusDetail = "连接正在重新建立…"
						}
					}
					if(authenticated) break
					if(SystemClock.elapsedRealtime() >= authDeadline) {
						failSession(AdminPhase.Timeout, "等待鉴权结果超时（15 秒）。")
						return@withLock
					}
					delay(100)
				}
				if(!authenticated) {
					if(cancelRequested) {
						phase = AdminPhase.Disconnected
						statusDetail = "已取消鉴权。"
					} else {
						failSession(AdminPhase.Timeout, "等待鉴权结果超时。")
					}
					return@withLock
				}
				if(cancelRequested) return@withLock

				secret = ""
				password = ""
				authorized = true
				phase = AdminPhase.Connected
				statusDetail = ""
				connectedAddress = withContext(Dispatchers.IO) {
					runCatching { SpectatorNative.rconServerAddress() }.getOrDefault("")
				}.ifBlank { target }

				snapshotFailures = 0
				while(isActive && !cancelRequested) {
					val snapshot = withContext(Dispatchers.IO) {
						runCatching { SpectatorNative.rconSnapshot() }.getOrNull()
					}
					if(snapshot == null) {
						snapshotFailures++
						if(snapshotFailures >= 20) {
							phase = AdminPhase.Failed
							errorText = "无法读取 RCON 会话状态。"
							statusDetail = ""
							return@withLock
						}
						delay(250)
						continue
					}
					snapshotFailures = 0
					when(snapshot.state) {
						SpectatorNative.RCON_STATE_AUTHENTICATED -> {
							if(phase != AdminPhase.Connected) {
								phase = AdminPhase.Connected
								statusDetail = ""
							}
							val now = SystemClock.elapsedRealtime()
							if(now - lastStatusRequestAt >= 1_000) {
								lastStatusRequestAt = now
								withContext(Dispatchers.IO) {
									runCatching { SpectatorNative.rconStatus() }
								}
							}
							val latestPlayers = withContext(Dispatchers.IO) {
								runCatching { SpectatorNative.rconPlayers() }.getOrDefault(emptyList())
							}
							val complete = withContext(Dispatchers.IO) {
								runCatching { SpectatorNative.rconPlayersComplete() }.getOrDefault(false)
							}
							val visiblePlayers = latestPlayers
								.filterNot { it.client.equals("connecting", ignoreCase = true) }
								.sortedBy { it.id }
							if(visiblePlayers != players) players = visiblePlayers
							if(complete != playersComplete) playersComplete = complete
							val chunk = withContext(Dispatchers.IO) {
								runCatching { SpectatorNative.rconPollLog(8_192) }.getOrDefault("")
							}
							appendLog(chunk)
						}
						SpectatorNative.RCON_STATE_READY,
						SpectatorNative.RCON_STATE_AUTHENTICATING -> {
							phase = AdminPhase.Authenticating
							statusDetail = "服务器正在重新鉴权，命令暂不可用…"
						}
						SpectatorNative.RCON_STATE_CONNECTING,
						SpectatorNative.RCON_STATE_JOINING -> {
							phase = AdminPhase.Joining
							statusDetail = "连接状态恢复中…"
						}
						SpectatorNative.RCON_STATE_AUTH_FAILED -> {
							failSession(AdminPhase.AuthFailed, "服务器重新鉴权失败。")
							return@withLock
						}
						SpectatorNative.RCON_STATE_FAILED -> {
							failSession(AdminPhase.Failed, "RCON 连接失败。")
							return@withLock
						}
						SpectatorNative.RCON_STATE_TIMEOUT -> {
							failSession(AdminPhase.Timeout, "服务器响应超时。")
							return@withLock
						}
						SpectatorNative.RCON_STATE_DISCONNECTED,
						SpectatorNative.RCON_STATE_IDLE -> {
							if(!cancelRequested) {
								failSession(AdminPhase.Disconnected, "与服务器的连接已断开。")
							}
							return@withLock
						}
					}
					delay(250)
				}
				if(cancelRequested) {
					phase = AdminPhase.Disconnected
					statusDetail = "已断开连接。"
					errorText = ""
				}
			} catch(exception: CancellationException) {
				throw exception
			} catch(exception: Throwable) {
				phase = AdminPhase.Failed
				errorText = sanitizeRconError(
					"本地异常：${exception.message ?: exception.javaClass.simpleName}",
					secret,
				)
				statusDetail = ""
			} finally {
				withContext(Dispatchers.IO + NonCancellable) {
					runCatching { SpectatorNative.rconDisconnect() }
				}
				secret = ""
				if(phase.inProgress || phase == AdminPhase.Connected) {
					phase = AdminPhase.Disconnected
					if(errorText.isBlank()) {
						statusDetail = if(cancelRequested) "已断开连接。" else "连接已结束。"
					}
				}
				if(phase == AdminPhase.Disconnected && errorText.isBlank() && statusDetail.isBlank()) {
					statusDetail = "已断开连接。"
				}
				authorized = false
				sessionRunning = false
			}
		}
	}

	val consoleVisible = authorized && (phase == AdminPhase.Connected || phase == AdminPhase.Authenticating ||
		phase == AdminPhase.Joining || phase == AdminPhase.Connecting)
	val savedPasswordServer = savedServers.firstOrNull {
		it.encrypted != null && adminAddress(it.address) == adminAddress(address)
	}?.takeUnless { phase == AdminPhase.AuthFailed }
	val canConnect = !sessionRunning && !updatingSaved && isAddressUsable(address.trim())

	Scaffold(
		topBar = {
			TopAppBar(
				title = { Text(if(consoleVisible) "RCON 控制台" else "RCON 管理") },
				navigationIcon = {
					IconButton(onClick = { exitWorkspace() }) {
						Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回大厅")
					}
				},
				actions = {
					if(sessionRunning && consoleVisible) {
						if(onViewLive != null && phase == AdminPhase.Connected)
							TextButton(onClick = {
								val token = liveToken ?: LiveAdminSession.open().also { liveToken = it }
								LiveAdminSession.publish(token, logLines)
								onViewLive(connectedAddress, token)
							}) { Text("查看实时画面") }
						TextButton(onClick = { cancelSession() }) { Text("断开") }
					}
				},
			)
		},
		snackbarHost = { SnackbarHost(snackbarHostState) },
	) { padding ->
		Box(Modifier.fillMaxSize().padding(padding)) {
			if(consoleVisible) {
				AdminConsoleScreen(
					address = connectedAddress.ifBlank { address.trim() },
					phase = phase,
					players = if(liveGame) rememberLiveTeams(connectedAddress, players) else players,
					playersComplete = playersComplete,
					logLines = logLines,
					showStatusLog = showStatusLog,
					command = command,
					commandFocus = commandFocus,
					onCommandChange = { command = it },
					onSend = { sendCommand() },
					onFillCommand = { fillCommand(it) },
					onRefresh = { requestStatusNow() },
					onClearLog = { logLines = emptyList() },
					onToggleStatusLog = { showStatusLog = !showStatusLog },
					onPlayerClick = {
						if(phase == AdminPhase.Connected) {
							selectedPlayer = it
							actionError = ""
						}
					},
				)
			} else {
				AdminConnectScreen(
					phase = phase,
					address = address,
					password = password,
					statusDetail = statusDetail,
					errorText = errorText,
					sessionRunning = sessionRunning,
					canConnect = canConnect,
					savedPasswordAvailable = savedPasswordServer != null,
					onAddressChange = { address = it },
					onPasswordChange = { password = it },
					onConnect = {
						if(password.isEmpty() && savedPasswordServer != null)
							useSavedServer(savedPasswordServer)
						else startSession()
					},
					onCancel = { cancelSession() },
					savedServers = savedServers,
					saving = updatingSaved,
					onSaveServer = {
						alias = ""
						savePassword = false
						saveOpen = true
					},
					onLoadServer = ::useSavedServer,
					onDeleteServer = { server ->
						scope.launch {
							updatingSaved = true
							try {
								val updated = savedServers.filterNot { it.address == server.address }
								withContext(Dispatchers.IO) { savedStore.save(updated) }
								savedServers = updated
							} catch(exception: CancellationException) {
								throw exception
							} catch(exception: Exception) {
								snackbarHostState.showSnackbar("无法删除已保存服务器")
							} finally {
								updatingSaved = false
							}
						}
					},
				)
			}
		}
	}
	if(saveOpen) {
		AlertDialog(
			onDismissRequest = { saveOpen = false },
			title = { Text("保存管理服务器") },
			text = {
				Column {
					OutlinedTextField(alias, { alias = it.take(48) }, label = { Text("别名") }, singleLine = true)
					Row(verticalAlignment = Alignment.CenterVertically) {
						Text("加密保存密码", Modifier.weight(1f))
						Switch(checked = savePassword, onCheckedChange = { savePassword = it }, enabled = password.isNotEmpty())
					}
				}
			},
			confirmButton = {
				TextButton(enabled = isAddressUsable(address) && !updatingSaved, onClick = {
					val target = adminAddress(address) ?: return@TextButton
					val label = alias.trim().ifEmpty { target.substringAfter("://") }
					val secret = password.takeIf { savePassword }
					saveOpen = false
					scope.launch {
						updatingSaved = true
						try {
							savedServers = withContext(Dispatchers.IO) {
								val encrypted = secret?.let { savedStore.encrypt(target, it) }
								val updated = listOf(SavedAdminServer(label, target, encrypted)) +
									savedServers.filterNot { it.address == target }
								savedStore.save(updated)
								updated
							}
						} catch(exception: CancellationException) {
							throw exception
						} catch(exception: Exception) {
							snackbarHostState.showSnackbar("保存失败")
						} finally {
							updatingSaved = false
						}
					}
				}) { Text("保存") }
			},
			dismissButton = { TextButton(onClick = { saveOpen = false }) { Text("取消") } },
		)
	}

	val player = selectedPlayer
	if(player != null) {
		ModalBottomSheet(
			onDismissRequest = {
				if(!actionBusy) {
					selectedPlayer = null
					actionError = ""
				}
			},
			sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
		) {
			AdminPlayerSheet(
				player = player,
				busy = actionBusy,
				error = actionError,
				onKick = { reason -> kickSelected(reason) },
				onBan = { minutes, reason -> banSelected(minutes, reason) },
				onMute = { seconds, reason -> muteSelected(seconds, reason) },
				onSetTeam = { moveSelectedToSpectate() },
				onUnmute = { unmuteSelected() },
			)
		}
	}
}

@Composable
private fun AdminConnectScreen(
	phase: AdminPhase,
	address: String,
	password: String,
	statusDetail: String,
	errorText: String,
	sessionRunning: Boolean,
	canConnect: Boolean,
	savedPasswordAvailable: Boolean,
	onAddressChange: (String) -> Unit,
	onPasswordChange: (String) -> Unit,
	onConnect: () -> Unit,
	onCancel: () -> Unit,
	savedServers: List<SavedAdminServer>,
	saving: Boolean,
	onSaveServer: () -> Unit,
	onLoadServer: (SavedAdminServer) -> Unit,
	onDeleteServer: (SavedAdminServer) -> Unit,
) {
	Column(
		Modifier
			.fillMaxSize()
			.verticalScroll(rememberScrollState())
			.imePadding()
			.padding(horizontal = 16.dp, vertical = 14.dp),
		verticalArrangement = Arrangement.spacedBy(12.dp),
	) {
		if(savedServers.isNotEmpty()) {
			Text("常用服务器", style = MaterialTheme.typography.titleMedium)
			savedServers.forEach { server ->
				ListItem(
					headlineContent = { Text(server.alias) },
					supportingContent = { Text(server.address.substringAfter("://")) },
					trailingContent = {
						Row {
							TextButton(onClick = { onLoadServer(server) }, enabled = !sessionRunning && !saving) {
								Text(if(server.encrypted != null) "登录" else "选用")
							}
							TextButton(onClick = { onDeleteServer(server) }, enabled = !sessionRunning && !saving) { Text("移除") }
						}
					},
				)
			}
		}

		OutlinedTextField(
			value = address,
			onValueChange = onAddressChange,
			modifier = Modifier.fillMaxWidth(),
			label = { Text("服务器地址") },
			placeholder = { Text("127.0.0.1:8303") },
			singleLine = true,
			enabled = !sessionRunning && !saving,
			keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Next),
			supportingText = { Text("格式为 IP:端口；省略端口时使用 8303") },
		)
		OutlinedTextField(
			value = password,
			onValueChange = onPasswordChange,
			modifier = Modifier.fillMaxWidth(),
			label = { Text("管理员密码") },
			singleLine = true,
			enabled = !sessionRunning && !saving,
			visualTransformation = PasswordVisualTransformation(),
			keyboardOptions = KeyboardOptions(
				keyboardType = KeyboardType.Password,
				imeAction = ImeAction.Done,
			),
			keyboardActions = KeyboardActions(onDone = { if(canConnect) onConnect() }),
			supportingText = {
				Text(
					when {
						password.isEmpty() && savedPasswordAvailable -> "连接时使用本机保存的密码"
						password.isEmpty() && phase in setOf(AdminPhase.Disconnected, AdminPhase.Failed, AdminPhase.Timeout) -> "重试时请输入密码"
						else -> "可为常用服务器加密保存密码"
					},
				)
			},
		)
		TextButton(onClick = onSaveServer, enabled = !sessionRunning && !saving && isAddressUsable(address)) {
			Text("保存服务器")
		}

		if(phase != AdminPhase.Setup) {
			AdminConnectionStatusCard(phase = phase, detail = statusDetail, error = errorText)
		}

		Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
			Button(
				onClick = onConnect,
				enabled = canConnect,
				modifier = Modifier.weight(1f),
			) {
				Text(
					when {
						sessionRunning -> "连接中…"
						phase == AdminPhase.Failed || phase == AdminPhase.Timeout ||
							phase == AdminPhase.AuthFailed || phase == AdminPhase.Disconnected -> "重试"
						else -> "连接"
					},
				)
			}
			if(sessionRunning) {
				OutlinedButton(onClick = onCancel, modifier = Modifier.weight(1f)) {
					Text("取消")
				}
			}
		}

		HorizontalDivider(Modifier.padding(vertical = 2.dp))
		Text("连接流程", style = MaterialTheme.typography.titleMedium)
		Text(
			"1. 连接服务器并等待加入完成。\n" +
				"2. 自动提交管理员密码（官方服务器不需要用户名）。\n" +
				"3. 鉴权通过后进入玩家与命令控制台。",
			style = MaterialTheme.typography.bodySmall,
			color = MaterialTheme.colorScheme.onSurfaceVariant,
		)
	}
}

@Composable
private fun AdminConnectionStatusCard(phase: AdminPhase, detail: String, error: String) {
	val container = when(phase) {
		AdminPhase.Connected -> MaterialTheme.colorScheme.primaryContainer
		AdminPhase.AuthFailed, AdminPhase.Failed, AdminPhase.Timeout -> MaterialTheme.colorScheme.errorContainer
		else -> MaterialTheme.colorScheme.secondaryContainer
	}
	val errorColor = when(phase) {
		AdminPhase.AuthFailed, AdminPhase.Failed, AdminPhase.Timeout -> MaterialTheme.colorScheme.onErrorContainer
		else -> MaterialTheme.colorScheme.error
	}
	Surface(
		modifier = Modifier.fillMaxWidth(),
		shape = MaterialTheme.shapes.medium,
		color = container,
	) {
		Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
			Row(
				verticalAlignment = Alignment.CenterVertically,
				horizontalArrangement = Arrangement.spacedBy(10.dp),
			) {
				AdminStatusPill(phase)
				Text(phaseDescription(phase), style = MaterialTheme.typography.bodyMedium)
			}
			if(phase.inProgress) {
				LinearProgressIndicator(Modifier.fillMaxWidth())
			}
			if(detail.isNotBlank()) {
				Text(detail, style = MaterialTheme.typography.bodySmall)
			}
			if(error.isNotBlank()) {
				Text(
					error,
					style = MaterialTheme.typography.bodySmall,
					color = errorColor,
				)
			}
		}
	}
}

@Composable
private fun AdminStatusPill(phase: AdminPhase) {
	val container = when(phase) {
		AdminPhase.Connected -> MaterialTheme.colorScheme.primary
		AdminPhase.AuthFailed, AdminPhase.Failed, AdminPhase.Timeout -> MaterialTheme.colorScheme.error
		AdminPhase.Connecting, AdminPhase.Joining, AdminPhase.Authenticating -> MaterialTheme.colorScheme.secondary
		else -> MaterialTheme.colorScheme.surfaceContainerHighest
	}
	val content = when(phase) {
		AdminPhase.Connected -> MaterialTheme.colorScheme.onPrimary
		AdminPhase.AuthFailed, AdminPhase.Failed, AdminPhase.Timeout -> MaterialTheme.colorScheme.onError
		AdminPhase.Connecting, AdminPhase.Joining, AdminPhase.Authenticating -> MaterialTheme.colorScheme.onSecondary
		else -> MaterialTheme.colorScheme.onSurfaceVariant
	}
	Surface(shape = CircleShape, color = container, contentColor = content) {
		Text(
			phase.label,
			modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp),
			style = MaterialTheme.typography.labelMedium,
		)
	}
}

@Composable
internal fun LiveAdminWorkspace(token: String, address: String, onExit: () -> Unit) {
	val context = LocalContext.current
	val bridge = remember(context, token) { LiveAdminClient(context, token) }
	val scope = rememberCoroutineScope()
	val commandFocus = remember { FocusRequester() }
	val snackbars = remember { SnackbarHostState() }
	var state by remember { mutableStateOf<LiveAdminClient.State?>(null) }
	var command by rememberSaveable { mutableStateOf("") }
	var hiddenLogThrough by remember { mutableLongStateOf(-1L) }
	var busy by remember { mutableStateOf(false) }
	var selected by remember { mutableStateOf<SpectatorNative.RconPlayer?>(null) }
	var actionError by remember { mutableStateOf("") }

	fun send(text: String, target: SpectatorNative.RconPlayer? = null, onSuccess: () -> Unit) {
		if(busy || text.isBlank() || state?.connected != true) return
		busy = true
		scope.launch {
			try {
				val result = withContext(Dispatchers.IO) {
					if(target != null && !bridge.snapshot().players.containsPlayer(target)) 3
					else bridge.execute(text)
				}
				if(result == RCON_OK) onSuccess()
				else if(selected != null) actionError = rconResultLabel(result)
				else snackbars.showSnackbar("发送失败 · ${rconResultLabel(result)}")
			} catch(exception: CancellationException) {
				throw exception
			} catch(exception: Exception) {
				snackbars.showSnackbar("无法访问大厅管理连接")
			} finally {
				busy = false
			}
		}
	}

	fun manage(text: String) {
		val player = selected ?: return
		if(state?.players?.containsPlayer(player) != true || state?.connected != true) {
			actionError = "玩家列表已变更，请返回列表重新选择。"
			return
		}
		send(text, player) {
			selected = null
			actionError = ""
		}
	}

	LaunchedEffect(bridge) {
		while(isActive) {
			state = withContext(Dispatchers.IO) { runCatching { bridge.snapshot() }.getOrNull() }
				?: LiveAdminClient.State()
			if(state?.connected != true) selected = null
			delay(650)
		}
	}
	BackHandler(onBack = onExit)
	Scaffold(
		topBar = {
			TopAppBar(title = { Text("RCON 管理") }, navigationIcon = {
				IconButton(onClick = onExit) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回观战菜单") }
			})
		},
		snackbarHost = { SnackbarHost(snackbars) },
	) { padding ->
		Box(Modifier.fillMaxSize().padding(padding)) {
			val snapshot = state
			when {
				snapshot == null -> LinearProgressIndicator(Modifier.fillMaxWidth())
				!snapshot.connected -> EmptyState("管理连接已断开", "返回大厅管理页重新连接")
				else -> AdminConsoleScreen(
					address = address,
					phase = AdminPhase.Connected,
					players = rememberLiveTeams(address, snapshot.players),
					playersComplete = snapshot.complete,
					logLines = snapshot.log.filter { it.id > hiddenLogThrough },
					showStatusLog = false,
					command = command,
					commandFocus = commandFocus,
					onCommandChange = { command = it.take(1024) },
					onSend = { send(command) { command = "" } },
					onFillCommand = { command = it },
					onRefresh = { scope.launch(Dispatchers.IO) { runCatching { bridge.refresh() } } },
					onClearLog = { hiddenLogThrough = snapshot.log.lastOrNull()?.id ?: -1L },
					onToggleStatusLog = {},
					onPlayerClick = { selected = it; actionError = "" },
					allowStatusLogToggle = false,
				)
			}
		}
	}

	selected?.let { player ->
		ModalBottomSheet(onDismissRequest = { if(!busy) selected = null }) {
			AdminPlayerSheet(
				player, busy, actionError,
				onKick = { reason -> manage("kick ${player.id} ${encodeReason(reason)}") },
				onBan = { minutes, reason ->
					val duration = minutes.toIntOrNull()
					if(duration == null || duration !in 0..525600) actionError = "封禁时长需为 0–525600 分钟"
					else manage("ban ${player.id} $duration ${encodeReason(reason)}")
				},
				onMute = { seconds, reason ->
					val duration = seconds.toIntOrNull()
					if(duration == null || duration !in 1..86400) actionError = "禁言时长需为 1–86400 秒"
					else manage("muteid ${player.id} $duration ${encodeReason(reason)}")
				},
				onSetTeam = { manage("set_team ${player.id} -1") },
				onUnmute = { manage("unmuteid ${player.id}") },
			)
		}
	}
}

@Composable
private fun AdminConsoleScreen(
	address: String,
	phase: AdminPhase,
	players: List<SpectatorNative.RconPlayer>,
	playersComplete: Boolean,
	logLines: List<AdminLogLine>,
	showStatusLog: Boolean,
	command: String,
	commandFocus: FocusRequester,
	onCommandChange: (String) -> Unit,
	onSend: () -> Unit,
	onFillCommand: (String) -> Unit,
	onRefresh: () -> Unit,
	onClearLog: () -> Unit,
	onToggleStatusLog: () -> Unit,
	onPlayerClick: (SpectatorNative.RconPlayer) -> Unit,
	allowStatusLogToggle: Boolean = true,
) {
	val connected = phase == AdminPhase.Connected
	val logListState = rememberLazyListState()
	LaunchedEffect(logLines.lastOrNull()?.id) {
		if(logLines.isNotEmpty()) logListState.animateScrollToItem(logLines.lastIndex)
	}

	Column(
		Modifier
			.fillMaxSize()
			.imePadding()
			.padding(horizontal = 16.dp, vertical = 12.dp),
		verticalArrangement = Arrangement.spacedBy(8.dp),
	) {
		Surface(
			modifier = Modifier.fillMaxWidth(),
			shape = MaterialTheme.shapes.large,
			color = MaterialTheme.colorScheme.primaryContainer,
		) {
			Row(
				Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
				verticalAlignment = Alignment.CenterVertically,
				horizontalArrangement = Arrangement.spacedBy(10.dp),
			) {
				Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
					Text(
						address,
						style = MaterialTheme.typography.titleMedium.copy(fontFamily = FontFamily.Monospace),
						maxLines = 1,
						overflow = TextOverflow.Ellipsis,
					)
					Text(
						"${players.size} 名在线玩家 · RCON 会话保持中",
						style = MaterialTheme.typography.bodySmall,
						color = MaterialTheme.colorScheme.onPrimaryContainer,
					)
				}
				AdminStatusPill(phase)
			}
		}

		if(!connected) {
			Surface(
				modifier = Modifier.fillMaxWidth(),
				shape = MaterialTheme.shapes.small,
				color = MaterialTheme.colorScheme.secondaryContainer,
			) {
				Column(Modifier.padding(horizontal = 12.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
					LinearProgressIndicator(Modifier.fillMaxWidth())
					Text(
						"服务器正在重新鉴权，玩家列表与命令暂不可用。",
						style = MaterialTheme.typography.bodySmall,
					)
				}
			}
		}

		Row(verticalAlignment = Alignment.CenterVertically) {
			Text("在线玩家", style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
			TextButton(onClick = onRefresh, enabled = connected) { Text("刷新") }
		}
		Surface(
			modifier = Modifier.fillMaxWidth().weight(1.1f),
			shape = MaterialTheme.shapes.large,
			color = MaterialTheme.colorScheme.surfaceContainerLow,
		) {
			when {
				players.isEmpty() && !playersComplete -> {
					Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
						Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
							CircularProgressIndicator()
							Text("正在读取在线玩家…", style = MaterialTheme.typography.bodySmall)
						}
					}
				}
				players.isEmpty() -> {
					Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
						Text(
							"服务器当前没有在线玩家。",
							style = MaterialTheme.typography.bodyMedium,
							color = MaterialTheme.colorScheme.onSurfaceVariant,
						)
					}
				}
				else -> {
					LazyColumn(
						modifier = Modifier.fillMaxSize(),
						contentPadding = PaddingValues(8.dp),
						verticalArrangement = Arrangement.spacedBy(6.dp),
					) {
						items(players, key = { it.id }) { player ->
							AdminPlayerRow(player, onClick = { onPlayerClick(player) })
						}
					}
				}
			}
		}

		LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
			items(ADMIN_COMMAND_HINTS) { hint ->
				AssistChip(
					onClick = { onFillCommand(hint) },
					label = { Text(hint.trimEnd()) },
					enabled = connected,
				)
			}
		}

		Row(
			modifier = Modifier.fillMaxWidth(),
			verticalAlignment = Alignment.CenterVertically,
			horizontalArrangement = Arrangement.spacedBy(8.dp),
		) {
			OutlinedTextField(
				value = command,
				onValueChange = onCommandChange,
				modifier = Modifier.weight(1f).focusRequester(commandFocus),
				placeholder = { Text("输入 RCON 命令") },
				singleLine = true,
				enabled = connected,
				textStyle = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
				keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
				keyboardActions = KeyboardActions(onSend = { onSend() }),
			)
			Button(
				onClick = onSend,
				enabled = connected && command.isNotBlank(),
			) {
				Text("发送")
			}
		}

		Row(verticalAlignment = Alignment.CenterVertically) {
			Text("服务器日志", style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
			if(allowStatusLogToggle) TextButton(onClick = onToggleStatusLog) {
				Text(if(showStatusLog) "隐藏 status 行" else "显示 status 行")
			}
			TextButton(onClick = onClearLog) { Text("清空") }
		}
		Surface(
			modifier = Modifier.fillMaxWidth().weight(0.9f),
			shape = MaterialTheme.shapes.large,
			color = MaterialTheme.colorScheme.surfaceContainerLow,
		) {
			if(logLines.isEmpty()) {
				Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
					Text(
						"暂无 RCON 输出。发送命令或点击刷新后会显示服务器返回。",
						modifier = Modifier.padding(16.dp),
						style = MaterialTheme.typography.bodySmall,
						color = MaterialTheme.colorScheme.onSurfaceVariant,
						textAlign = TextAlign.Center,
					)
				}
			} else {
				LazyColumn(
					state = logListState,
					modifier = Modifier.fillMaxSize(),
					contentPadding = PaddingValues(10.dp),
					verticalArrangement = Arrangement.spacedBy(2.dp),
				) {
					items(logLines, key = { it.id }) { line ->
						Text(
							line.text,
							style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
							color = if(line.error) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
						)
					}
				}
			}
		}
	}
}

@Composable
private fun rememberLiveTeams(address: String, players: List<SpectatorNative.RconPlayer>): List<SpectatorNative.RconPlayer> {
	val teams by produceState(emptyMap<Pair<Int, String>, Int>(), address) {
		value = emptyMap()
		val target = adminAddress(address)
		while(isActive && target != null) {
			val lines = ClientActivity.nativePlayerTeams().toString(Charsets.UTF_8).lines()
			value = if(adminAddress(lines.first()) == target) {
				lines.drop(1).mapNotNull { line ->
					val parts = line.split('\t', limit = 3)
					if(parts.size != 3) return@mapNotNull null
					val id = parts[0].toIntOrNull() ?: return@mapNotNull null
					val team = parts[1].toIntOrNull() ?: return@mapNotNull null
					(id to parts[2]) to team
				}.toMap()
			} else emptyMap()
			delay(650)
		}
	}
	return remember(players, teams) { players.map { it.copy(team = teams[it.id to it.name]) } }
}

@Composable
private fun AdminPlayerRow(player: SpectatorNative.RconPlayer, onClick: () -> Unit) {
	val profile by produceState<FriendProfile?>(null, player.name) { value = DdStatsClient.fetch(player.name) }
	Surface(
		onClick = onClick,
		modifier = Modifier.fillMaxWidth(),
		shape = MaterialTheme.shapes.medium,
		color = MaterialTheme.colorScheme.surfaceContainerLowest,
	) {
		Row(
			Modifier.padding(horizontal = 12.dp, vertical = 10.dp),
			verticalAlignment = Alignment.CenterVertically,
			horizontalArrangement = Arrangement.spacedBy(12.dp),
		) {
			TeeAvatar(profile?.skinName.orEmpty(), profile?.colorBody, profile?.colorFeet, 38.dp, offlineProfile = true)
			Surface(
				shape = CircleShape,
				color = MaterialTheme.colorScheme.primaryContainer,
				contentColor = MaterialTheme.colorScheme.onPrimaryContainer,
			) {
				Text(
					player.id.toString(),
					modifier = Modifier.widthIn(min = 34.dp).padding(horizontal = 8.dp, vertical = 6.dp),
					style = MaterialTheme.typography.labelLarge,
					textAlign = TextAlign.Center,
				)
			}
			Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
				Text(
					player.name.ifBlank { "(未命名玩家)" },
					style = MaterialTheme.typography.titleSmall,
					maxLines = 1,
					overflow = TextOverflow.Ellipsis,
				)
				Text(
					listOfNotNull(
						player.team?.let { if(it == -1) "旁观" else "队伍 $it" },
						player.address.ifBlank { "未知地址" },
						player.client,
					).joinToString(" · "),
					style = MaterialTheme.typography.bodySmall,
					color = MaterialTheme.colorScheme.onSurfaceVariant,
					maxLines = 1,
					overflow = TextOverflow.Ellipsis,
				)
			}
			Text("处置", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary)
		}
	}
}

@Composable
private fun AdminPlayerSheet(
	player: SpectatorNative.RconPlayer,
	busy: Boolean,
	error: String,
	onKick: (String) -> Unit,
	onBan: (String, String) -> Unit,
	onMute: (String, String) -> Unit,
	onSetTeam: () -> Unit,
	onUnmute: () -> Unit,
) {
	var reason by rememberSaveable(player.id) { mutableStateOf("违反服务器规则") }
	var minutes by rememberSaveable(player.id) { mutableStateOf("60") }
	var seconds by rememberSaveable(player.id) { mutableStateOf("300") }

	Column(
		Modifier
			.fillMaxWidth()
			.imePadding()
			.verticalScroll(rememberScrollState())
			.padding(horizontal = 20.dp)
			.padding(bottom = 28.dp),
		verticalArrangement = Arrangement.spacedBy(10.dp),
	) {
		Text("处置玩家", style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.SemiBold)
		Text(
			"#${player.id} · ${player.name.ifBlank { "(未命名玩家)" }} · ${player.address.ifBlank { "未知地址" }}",
			style = MaterialTheme.typography.bodyMedium,
			color = MaterialTheme.colorScheme.onSurfaceVariant,
		)
		OutlinedTextField(
			value = reason,
			onValueChange = { reason = it },
			modifier = Modifier.fillMaxWidth(),
			label = { Text("原因（踢出 / 封禁 / 禁言）") },
			singleLine = true,
			enabled = !busy,
			supportingText = { Text("会作为标准 RCON 命令的 reason 参数发送") },
		)
		Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
			OutlinedTextField(
				value = minutes,
				onValueChange = { value -> if(value.all { it.isDigit() }) minutes = value },
				modifier = Modifier.weight(1f),
				label = { Text("封禁分钟") },
				singleLine = true,
				enabled = !busy,
				keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
				supportingText = { Text("0 = 永久") },
			)
			OutlinedTextField(
				value = seconds,
				onValueChange = { value -> if(value.all { it.isDigit() }) seconds = value },
				modifier = Modifier.weight(1f),
				label = { Text("禁言秒数") },
				singleLine = true,
				enabled = !busy,
				keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
			)
		}
		if(error.isNotBlank()) {
			Text(error, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
		}
		Button(
			onClick = { onKick(reason) },
			enabled = !busy,
			modifier = Modifier.fillMaxWidth(),
		) {
			Text("踢出玩家")
		}
		Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
			Button(
				onClick = { onBan(minutes, reason) },
				enabled = !busy,
				modifier = Modifier.weight(1f),
			) {
				Text("封禁")
			}
			Button(
				onClick = { onMute(seconds, reason) },
				enabled = !busy,
				modifier = Modifier.weight(1f),
			) {
				Text("禁言")
			}
		}
		Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
			OutlinedButton(
				onClick = onSetTeam,
				enabled = !busy,
				modifier = Modifier.weight(1f),
			) {
				Text("移入观战")
			}
			OutlinedButton(
				onClick = onUnmute,
				enabled = !busy,
				modifier = Modifier.weight(1f),
			) {
				Text("解除禁言")
			}
		}
		if(busy) {
			LinearProgressIndicator(Modifier.fillMaxWidth())
		}
		Text(
			"命令会以当前管理员身份发送；服务器返回结果会追加到日志区。",
			style = MaterialTheme.typography.bodySmall,
			color = MaterialTheme.colorScheme.onSurfaceVariant,
		)
	}
}
