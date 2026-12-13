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

internal const val RCON_OK = 0
private const val MAX_LOG_LINES = 500


private val RCON_SESSION_LOCK = Mutex()


internal data class AdminLogLine(
	val id: Long,
	val text: String,
	val error: Boolean,
)

internal fun adminAddress(value: String): String? {
	val raw = value.trim()
	if(raw.length >= 256 || raw.isEmpty()) return null
	val endpoint = if(':' !in raw || raw.endsWith(']')) "$raw:8303" else raw
	return normalizeServerAddress(endpoint)?.takeIf { it.startsWith("tw-0.6+udp://") }
}

internal fun isAddressUsable(value: String): Boolean = adminAddress(value) != null

private fun sanitizeReason(raw: String): String =
	raw.replace('\r', ' ').replace('\n', ' ').replace('\t', ' ')
		.filterNot { it.isISOControl() }
		.trim()
		.replace(Regex("\\s+"), " ")
		.take(120)

internal fun encodeReason(raw: String): String =
	"\"" + sanitizeReason(raw).replace("\\", "\\\\").replace("\"", "\\\"") + "\""

internal fun List<SpectatorNative.RconPlayer>.containsPlayer(player: SpectatorNative.RconPlayer): Boolean =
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
		runCatching { SpectatorNative.rconAdminSnapshot()?.lastError }.getOrDefault(null).orEmpty(),
		secret,
	)
}

internal fun rconResultLabel(status: Int): String = when(status) {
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


@Composable
internal fun AdminWorkspace(
	onExit: () -> Unit,
	initialAddress: String? = null,
	onViewLive: ((String, String) -> Unit)? = null,
	liveGame: Boolean = false,
	active: Boolean = true,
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
	// 玩家列表手动刷新计数：会话线程按秒自动刷新，这里只在用户点刷新/执行命令后递增一次。
	var playersVersion by remember { mutableIntStateOf(0) }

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
		playersVersion = 0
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
		// 玩家列表由会话线程按秒自动刷新，这里只需触发一次重读。
		if(phase == AdminPhase.Connected) playersVersion++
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
					// 目标是否仍在列表以当前已渲染的 players 为准（同一状态源）。
					if(!players.containsPlayer(target)) 3
					else SpectatorNative.rconExecute(commandText)
				}.getOrDefault(-1)
			}
			if(result == RCON_OK) {
				playersVersion++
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

	BackHandler(enabled = active) { exitWorkspace() }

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
					runCatching { SpectatorNative.rconConnect(target, 5_000, "", secret) }.getOrDefault(-1)
				}
				if(connectResult != RCON_OK) {
					phase = AdminPhase.Failed
					errorText = "无法发起连接：${rconResultLabel(connectResult)}"
					statusDetail = ""
					return@withLock
				}

				// 单循环：连接、鉴权（连接时已带密码，会话线程自动完成）与已连接刷新
				// 共用一段状态处理；底层超时（15 秒）由会话线程自己判定，这里不再数时。
				var authDone = false
				var snapshotFailures = 0
				while(isActive && !cancelRequested) {
					val snapshot = withContext(Dispatchers.IO) {
						runCatching { SpectatorNative.rconAdminSnapshot() }.getOrNull()
					}
					if(snapshot == null) {
						snapshotFailures++
						if(snapshotFailures >= 20) {
							phase = AdminPhase.Failed
							errorText = "无法读取 RCON 会话状态。"
							statusDetail = ""
							return@withLock
						}
						delay(if(authDone) 250 else 100)
						continue
					}
					snapshotFailures = 0
					when(snapshot.state) {
						SpectatorNative.RCON_STATE_CONNECTING -> {
							phase = AdminPhase.Connecting
							statusDetail = if(authDone) "连接状态恢复中…" else "正在向 $target 发起 UDP 连接…"
						}
						SpectatorNative.RCON_STATE_JOINING -> {
							phase = AdminPhase.Joining
							statusDetail = if(authDone) "连接状态恢复中…" else "连接已建立，正在加入服务器…"
						}
						SpectatorNative.RCON_STATE_READY,
						SpectatorNative.RCON_STATE_AUTHENTICATING -> {
							phase = AdminPhase.Authenticating
							statusDetail = if(authDone) "服务器正在重新鉴权，命令暂不可用…" else "等待服务器返回鉴权结果…"
						}
						SpectatorNative.RCON_STATE_AUTHENTICATED -> {
							if(!authDone) {
								authDone = true
								secret = ""
								password = ""
								authorized = true
								connectedAddress = snapshot.serverAddress.ifBlank { target }
							}
							phase = AdminPhase.Connected
							statusDetail = ""
							playersVersion
							val visiblePlayers = snapshot.players
								.filterNot { it.client.equals("connecting", ignoreCase = true) }
								.sortedBy { it.id }
							if(visiblePlayers != players) players = visiblePlayers
							if(snapshot.playersComplete != playersComplete) playersComplete = snapshot.playersComplete
							val chunk = withContext(Dispatchers.IO) {
								runCatching { SpectatorNative.rconPollLog(8_192) }.getOrDefault("")
							}
							appendLog(chunk)
						}
						SpectatorNative.RCON_STATE_AUTH_FAILED -> {
							failSession(AdminPhase.AuthFailed, if(authDone) "服务器重新鉴权失败。" else "管理员鉴权被服务器拒绝。")
							return@withLock
						}
						SpectatorNative.RCON_STATE_FAILED -> {
							failSession(AdminPhase.Failed, if(authDone) "RCON 连接失败。" else "无法连接服务器。")
							return@withLock
						}
						SpectatorNative.RCON_STATE_TIMEOUT -> {
							failSession(AdminPhase.Timeout, if(authDone) "服务器响应超时。" else "等待服务器加入超时。")
							return@withLock
						}
						SpectatorNative.RCON_STATE_DISCONNECTED,
						SpectatorNative.RCON_STATE_IDLE -> {
							if(!cancelRequested) {
								failSession(AdminPhase.Disconnected, if(authDone) "与服务器的连接已断开。" else "连接已被服务器关闭。")
							} else {
								phase = AdminPhase.Disconnected
								statusDetail = if(authDone) "已断开连接。" else "已取消连接。"
							}
							return@withLock
						}
					}
					delay(if(authDone) 250 else 100)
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

	val topBarNeeded = liveGame || consoleVisible
	Scaffold(
		containerColor = MaterialTheme.colorScheme.surface,
		topBar = {
			if(topBarNeeded) {
				TopAppBar(
					windowInsets = WindowInsets(0),
					title = { Text(if(consoleVisible) "RCON 控制台" else "RCON 管理") },
					navigationIcon = {
						IconButton(onClick = {
							if(consoleVisible && !liveGame) cancelSession() else exitWorkspace()
						}) {
							Icon(
								Icons.AutoMirrored.Filled.ArrowBack,
								contentDescription = if(liveGame) "返回观战菜单" else "断开连接",
							)
						}
					},
					actions = {
						if(sessionRunning && consoleVisible) {
							if(onViewLive != null && phase == AdminPhase.Connected) {
								TextButton(onClick = {
									val token = liveToken ?: LiveAdminSession.open().also { liveToken = it }
									LiveAdminSession.publish(token, logLines)
									onViewLive(connectedAddress, token)
								}) { Text("查看实时画面") }
							}
							TextButton(onClick = { cancelSession() }) { Text("断开") }
						}
					},
				)
			}
		},
		snackbarHost = { SnackbarHost(snackbarHostState) },
	) { padding ->
		Column(Modifier.fillMaxSize().padding(padding)) {
			if(!topBarNeeded) {
				ScreenHeader("管理", "RCON 远程控制台")
			}
			Box(Modifier.weight(1f).fillMaxWidth()) {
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
	}
	if(saveOpen) {
		AlertDialog(
			onDismissRequest = { saveOpen = false },
			title = { Text("保存管理服务器") },
			text = {
				Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
					OutlinedTextField(
						value = alias,
						onValueChange = { alias = it.take(48) },
						label = { Text("别名") },
						singleLine = true,
						modifier = Modifier.fillMaxWidth(),
					)
					Row(verticalAlignment = Alignment.CenterVertically) {
						Text("加密保存密码", Modifier.weight(1f))
						Switch(checked = savePassword, onCheckedChange = { savePassword = it }, enabled = password.isNotEmpty())
					}
				}
			},
			confirmButton = {
				Button(enabled = isAddressUsable(address) && !updatingSaved, onClick = {
					val target = adminAddress(address) ?: return@Button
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
