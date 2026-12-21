@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package org.ddnet.client

import androidx.activity.compose.BackHandler
import androidx.annotation.StringRes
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
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal enum class AdminPhase(val label: String) {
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

internal val AdminPhase.inProgress: Boolean
	get() = this == AdminPhase.Connecting || this == AdminPhase.Joining || this == AdminPhase.Authenticating

internal data class RconCommandHint(
	val command: String,
	val insert: String,
	@StringRes val hint: Int,
)

internal val ADMIN_COMMAND_HINTS = listOf(
	RconCommandHint("status", "status", R.string.rcon_hint_status),
	RconCommandHint("say", "say ", R.string.rcon_hint_say),
	RconCommandHint("kick", "kick ", R.string.rcon_hint_kick),
	RconCommandHint("ban", "ban ", R.string.rcon_hint_ban),
	RconCommandHint("muteid", "muteid ", R.string.rcon_hint_muteid),
	RconCommandHint("unmuteid", "unmuteid ", R.string.rcon_hint_unmuteid),
	RconCommandHint("set_team", "set_team ", R.string.rcon_hint_set_team),
	RconCommandHint("reload", "reload", R.string.rcon_hint_reload),
	RconCommandHint("map", "map ", R.string.rcon_hint_map),
	RconCommandHint("restart", "restart ", R.string.rcon_hint_restart),
)

internal fun phaseDescription(phase: AdminPhase): String = when(phase) {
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
internal fun AdminConnectScreen(
	phase: AdminPhase,
	address: String,
	username: String,
	password: String,
	statusDetail: String,
	errorText: String,
	sessionRunning: Boolean,
	canConnect: Boolean,
	savedPasswordAvailable: Boolean,
	onAddressChange: (String) -> Unit,
	onUsernameChange: (String) -> Unit,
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
			.padding(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 24.dp),
		verticalArrangement = Arrangement.spacedBy(12.dp),
	) {
		if(savedServers.isNotEmpty()) {
			SectionCard("常用服务器") {
				savedServers.forEachIndexed { index, server ->
					if(index > 0) {
						HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.55f))
					}
					ListItem(
						colors = transparentListItemColors(),
						headlineContent = { Text(server.alias, maxLines = 1, overflow = TextOverflow.Ellipsis) },
						supportingContent = {
							Text(
								listOf(
									server.address.substringAfter("://"),
									server.username.takeIf { it.isNotBlank() }?.let { "用户名 $it" },
								).filterNotNull().joinToString(" · "),
								maxLines = 1,
								overflow = TextOverflow.Ellipsis,
							)
						},
						trailingContent = {
							Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
								FilledTonalButton(
									onClick = { onLoadServer(server) },
									enabled = !sessionRunning && !saving,
									contentPadding = PaddingValues(horizontal = 12.dp, vertical = 0.dp),
								) {
									Text(if(server.encrypted != null) "登录" else "选用")
								}
								IconButton(
									onClick = { onDeleteServer(server) },
									enabled = !sessionRunning && !saving,
								) {
									Icon(Icons.Filled.Delete, contentDescription = "移除")
								}
							}
						},
					)
				}
			}
		}

		SectionCard("服务器连接") {
			OutlinedTextField(
				value = address,
				onValueChange = onAddressChange,
				modifier = Modifier.fillMaxWidth(),
				label = { Text("服务器地址") },
				placeholder = { Text("127.0.0.1:8303") },
				singleLine = true,
				enabled = !sessionRunning && !saving,
				isError = address.isNotBlank() && !isAddressUsable(address),
				keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Next),
				supportingText = { Text("格式为 IP:端口；省略端口时默认使用 8303") },
			)
			OutlinedTextField(
				value = username,
				onValueChange = onUsernameChange,
				modifier = Modifier.fillMaxWidth(),
				label = { Text("用户名") },
				placeholder = { Text("官方服务器填 admin / mod / helper；社区通常留空") },
				singleLine = true,
				enabled = !sessionRunning && !saving,
				keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
				supportingText = { Text("官方 DDNet 服务器需要用户名；社区服务器通常只需密码") },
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
			Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
				OutlinedButton(
					onClick = onSaveServer,
					enabled = !sessionRunning && !saving && isAddressUsable(address),
				) {
					Text("保存")
				}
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
					OutlinedButton(onClick = onCancel) { Text("取消") }
				}
			}
		}

		if(phase != AdminPhase.Setup) {
			AdminConnectionStatusCard(phase = phase, detail = statusDetail, error = errorText)
		}

		SectionCard("连接说明") {
			Text(
				text = "1. 连接服务器并等待加入完成。\n" +
					"2. 自动提交用户名与管理员密码（官方服务器需要用户名，社区服务器通常留空）。\n" +
					"3. 鉴权通过后进入玩家与命令控制台。",
				style = MaterialTheme.typography.bodySmall,
				color = MaterialTheme.colorScheme.onSurfaceVariant,
			)
		}
	}
}

@Composable
internal fun AdminConnectionStatusCard(phase: AdminPhase, detail: String, error: String) {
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
		shape = MaterialTheme.shapes.large,
		color = container,
	) {
		Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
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
internal fun AdminStatusPill(phase: AdminPhase) {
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

	fun send(text: String, onSuccess: () -> Unit) {
		if(busy || text.isBlank() || state?.connected != true) return
		busy = true
		scope.launch {
			try {
				val result = withContext(Dispatchers.IO) {
					runCatching { bridge.execute(text) }.getOrDefault(-1)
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

	fun manage(action: Int, duration: Int = 0, reason: String = "") {
		val player = selected ?: return
		if(state?.connected != true) {
			actionError = "管理连接已断开"
			return
		}
		if(busy) return
		busy = true
		actionError = ""
		scope.launch {
			try {
				val result = withContext(Dispatchers.IO) {
					runCatching { bridge.playerAction(player.id, player.name, action, duration, reason) }.getOrDefault(-1)
				}
				when(result) {
					RCON_OK -> {
						selected = null
						actionError = ""
					}
					SpectatorNative.STATUS_NOT_FOUND ->
						actionError = "玩家列表已变更，请返回列表重新选择。"
					else ->
						actionError = "发送失败：${rconResultLabel(result)}"
				}
			} catch(exception: CancellationException) {
				throw exception
			} catch(exception: Exception) {
				snackbars.showSnackbar("无法访问大厅管理连接")
			} finally {
				busy = false
			}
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
		containerColor = MaterialTheme.colorScheme.surface,
		topBar = {
			TopAppBar(
				windowInsets = WindowInsets(0),
				title = { Text("RCON 管理") },
				navigationIcon = {
					IconButton(onClick = onExit) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回观战菜单") }
				},
			)
		},
		snackbarHost = { SnackbarHost(snackbars) },
	) { padding ->
		Box(Modifier.fillMaxSize().padding(padding)) {
			val snapshot = state
			when {
				snapshot == null -> LoadingState("正在同步管理连接…")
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
				onKick = { reason -> manage(SpectatorNative.RCON_ACTION_KICK, 0, reason) },
				onBan = { minutes, reason ->
					val duration = minutes.toIntOrNull()
					if(duration == null) actionError = "封禁时长需为 0–525600 分钟"
					else manage(SpectatorNative.RCON_ACTION_BAN, duration, reason)
				},
				onMute = { seconds, reason ->
					val duration = seconds.toIntOrNull()
					if(duration == null) actionError = "禁言时长需为 1–86400 秒"
					else manage(SpectatorNative.RCON_ACTION_MUTE, duration, reason)
				},
				onSetTeam = { manage(SpectatorNative.RCON_ACTION_MOVE_SPECTATORS) },
				onUnmute = { manage(SpectatorNative.RCON_ACTION_UNMUTE) },
			)
		}
	}
}

private enum class ConsoleTab(val label: String) {
	Split("分屏"),
	Players("玩家"),
	Log("日志"),
}

@Composable
internal fun AdminConsoleScreen(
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
	applyImePadding: Boolean = true,
) {
	val connected = phase == AdminPhase.Connected
	val logListState = rememberLazyListState()
	val hintListState = rememberLazyListState()
	var selectedTab by rememberSaveable { mutableStateOf(ConsoleTab.Split) }
	val commandPrefix = command.trimStart().substringBefore(' ').lowercase()
	val matchingHints = if(commandPrefix.isEmpty()) ADMIN_COMMAND_HINTS
		else ADMIN_COMMAND_HINTS.filter { it.command.startsWith(commandPrefix) }
	val visibleHints = matchingHints.ifEmpty { ADMIN_COMMAND_HINTS }
	val activeHint = if(commandPrefix.isEmpty()) null
		else matchingHints.firstOrNull { it.command == commandPrefix } ?: matchingHints.firstOrNull()
	val hintText = stringResource(activeHint?.hint ?: R.string.rcon_command_hint_default)
	LaunchedEffect(commandPrefix) {
		hintListState.scrollToItem(0)
	}
	LaunchedEffect(logLines.lastOrNull()?.id) {
		if(logLines.isNotEmpty()) logListState.animateScrollToItem(logLines.lastIndex)
	}

	Column(
		Modifier
			.fillMaxSize()
			.then(if(applyImePadding) Modifier.imePadding() else Modifier)
			.padding(horizontal = 16.dp, vertical = 8.dp),
		verticalArrangement = Arrangement.spacedBy(8.dp),
	) {
		Surface(
			modifier = Modifier.fillMaxWidth(),
			shape = MaterialTheme.shapes.large,
			color = MaterialTheme.colorScheme.primaryContainer,
		) {
			Row(
				Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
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

		BoxWithConstraints(Modifier.weight(1f).fillMaxWidth()) {
			val wideLandscape = maxWidth >= 600.dp

			@Composable
			fun PlayersPane(modifier: Modifier) {
				Column(modifier, verticalArrangement = Arrangement.spacedBy(6.dp)) {
					Row(verticalAlignment = Alignment.CenterVertically) {
						Text("在线玩家 (${players.size})", style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f))
						TextButton(onClick = onRefresh, enabled = connected) { Text("刷新") }
					}
					Surface(
						modifier = Modifier.fillMaxWidth().weight(1f),
						shape = MaterialTheme.shapes.large,
						color = MaterialTheme.colorScheme.surfaceContainerLow,
					) {
						when {
							players.isEmpty() && !playersComplete -> LoadingState("正在读取在线玩家…")
							players.isEmpty() -> EmptyState("服务器当前没有在线玩家", "")
							else -> LazyColumn(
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
			}

			@Composable
			fun LogPane(modifier: Modifier) {
				Column(modifier, verticalArrangement = Arrangement.spacedBy(6.dp)) {
					Row(verticalAlignment = Alignment.CenterVertically) {
						Text("服务器日志", style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f))
						if(allowStatusLogToggle) {
							TextButton(onClick = onToggleStatusLog) {
								Text(if(showStatusLog) "隐藏 status" else "显示 status")
							}
						}
						TextButton(onClick = onClearLog) { Text("清空") }
					}
					Surface(
						modifier = Modifier.fillMaxWidth().weight(1f),
						shape = MaterialTheme.shapes.large,
						color = MaterialTheme.colorScheme.surfaceContainerLow,
					) {
						if(logLines.isEmpty()) {
							Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
								Text(
									"暂无 RCON 输出。发送命令或刷新后会显示服务器返回。",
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
								verticalArrangement = Arrangement.spacedBy(3.dp),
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

			if(wideLandscape) {
				Row(Modifier.fillMaxSize(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
					PlayersPane(Modifier.weight(1f).fillMaxHeight())
					LogPane(Modifier.weight(1f).fillMaxHeight())
				}
			} else {
				// 键盘开关只改变可用高度，不切换页签/内容，避免输入法动画时列表先下探再回弹。
				Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
					SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
						ConsoleTab.entries.forEachIndexed { index, tab ->
							val label = when(tab) {
								ConsoleTab.Split -> "分屏"
								ConsoleTab.Players -> "玩家 (${players.size})"
								ConsoleTab.Log -> "日志 (${logLines.size})"
							}
							SegmentedButton(
								selected = selectedTab == tab,
								onClick = { selectedTab = tab },
								shape = SegmentedButtonDefaults.itemShape(index, ConsoleTab.entries.size),
								label = { Text(label, maxLines = 1, overflow = TextOverflow.Ellipsis) },
							)
						}
					}
					when(selectedTab) {
						ConsoleTab.Split -> {
							PlayersPane(Modifier.fillMaxWidth().weight(1.1f))
							LogPane(Modifier.fillMaxWidth().weight(0.9f))
						}
						ConsoleTab.Players -> PlayersPane(Modifier.fillMaxWidth().weight(1f))
						ConsoleTab.Log -> LogPane(Modifier.fillMaxWidth().weight(1f))
					}
				}
			}
		}

		Text(
			hintText,
			modifier = Modifier.fillMaxWidth().heightIn(min = 18.dp),
			style = MaterialTheme.typography.labelSmall,
			color = MaterialTheme.colorScheme.onSurfaceVariant,
			maxLines = 1,
			overflow = TextOverflow.Ellipsis,
		)
		LazyRow(state = hintListState, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
			items(visibleHints, key = { it.command }) { hint ->
				AssistChip(
					onClick = {
						onFillCommand(hint.insert)
						commandFocus.requestFocus()
					},
					label = { Text(hint.command) },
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
				placeholder = { Text(stringResource(R.string.rcon_command_placeholder)) },
				singleLine = true,
				enabled = connected,
				textStyle = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
				trailingIcon = if(command.isNotEmpty() && connected) {
					{
						IconButton(onClick = { onCommandChange("") }) {
							Icon(Icons.Default.Clear, contentDescription = stringResource(R.string.rcon_command_clear))
						}
					}
				} else null,
				keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
				keyboardActions = KeyboardActions(onSend = { onSend() }),
			)
			FilledTonalIconButton(
				onClick = onSend,
				enabled = connected && command.isNotBlank(),
				modifier = Modifier.size(48.dp),
			) {
				Icon(Icons.AutoMirrored.Filled.Send, contentDescription = "发送命令")
			}
		}
	}
}

@Composable
internal fun rememberLiveTeams(address: String, players: List<SpectatorNative.RconPlayer>): List<SpectatorNative.RconPlayer> {
	val teams by produceState(emptyMap<Pair<Int, String>, Int>(), address) {
		value = emptyMap()
		val target = adminAddress(address)
		while(isActive && target != null) {
			val lines = ClientActivity.nativePlayerTeams().toString(Charsets.UTF_8).lines()
			value = if(adminAddress(lines.firstOrNull().orEmpty()) == target) {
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
