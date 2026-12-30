package org.ddnet.client

import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Process
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.lifecycle.lifecycleScope
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.key
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.snapshots.Snapshot
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.layoutId
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.core.view.WindowCompat
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.Locale

private enum class LobbyTab(val label: String, val icon: ImageVector) {
	Servers("服务器", Ph.ListBullets),
	Friends("好友", Ph.Users),
	Demos("回放", Ph.PlayCircle),
	Admin("管理", Ph.Wrench),
	Settings("设置", Ph.GearSix),
}

private data class LobbyAdminRequest(val id: Long, val address: String?)

class LobbyActivity : ComponentActivity() {
	private lateinit var settingsStore: LobbySettingsStore
	private lateinit var friendsStore: FriendsStore
	private lateinit var profileStore: FriendProfileStore
	private var adminRequest by mutableStateOf<LobbyAdminRequest?>(null)
	private var adminRequestId = 0L
	private var openDemos by mutableIntStateOf(0)
	private var demoImportError by mutableStateOf<String?>(null)
	private var failedSession by mutableStateOf<Intent?>(null)
	private var crashPending by mutableStateOf(false)
	private var crashLocation by mutableStateOf("")
	private var crashPromptShown = false
	private var sessionStarting = false
	private var frameMetrics: LobbyFrameMetrics? = null
	private val clientSession = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
		sessionStarting = false
		if(result.resultCode == ClientActivity.RESULT_CONNECTION_FAILED) {
			failedSession = result.data
		}
	}

	// Android 15+ 的 ViewRootImpl 会给窗口打上 PRIVATE_FLAG_APP_PROGRESS_GENERATION_ALLOWED，
	// 系统从此不再派发预测式返回进度；ColorOS 等仍由系统拦截边缘手势，导致 onBackProgressed
	// 恒为 0。视图挂载后重设一次窗口属性可清掉该私有标记，恢复系统进度派发。
	private fun restoreSystemBackProgress() {
		if(Build.VERSION.SDK_INT < Build.VERSION_CODES.VANILLA_ICE_CREAM) return
		window.decorView.post {
			if(!isDestroyed) window.attributes = window.attributes
		}
	}

	override fun onCreate(savedInstanceState: Bundle?) {
		super.onCreate(savedInstanceState)
		CrashLogs.ensureLegacyStoragePermission(this)
		handleAdminIntent(intent)
		settingsStore = LobbySettingsStore(this)
		friendsStore = FriendsStore(this)
		profileStore = FriendProfileStore(this)
		handleDemoIntent(intent)
		WindowCompat.setDecorFitsSystemWindows(window, false)
		restoreSystemBackProgress()
		frameMetrics = LobbyFrameMetrics(window)
		setContent {
			LobbyApp(settingsStore, friendsStore, profileStore, adminRequest, openDemos, demoImportError,
				::launchSpectate, ::launchDemo, ::launchLiveAdmin, frameMetrics)
			failedSession?.let { failed ->
				AlertDialog(
					onDismissRequest = { failedSession = null },
					title = { Text("连接失败") },
					text = { Text(failed.getStringExtra(ClientActivity.CONNECTION_ERROR).orEmpty()) },
					confirmButton = { TextButton(onClick = {
						failedSession = null
						startSession(Intent(failed).apply { removeExtra(ClientActivity.CONNECTION_ERROR) })
					}) { Text("重试") } },
					dismissButton = { TextButton(onClick = { failedSession = null }) { Text("返回大厅") } },
				)
			}
			if(crashPending) {
				AlertDialog(
					onDismissRequest = {},
					title = { Text("检测到上次崩溃") },
					text = {
						Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
							Text("应用上次异常退出，可能是崩溃导致的。")
							Text("崩溃日志已自动保存到：")
							Text(crashLocation.ifEmpty { "下载/DDNetMobile" })
							Text("请将该日志发送给开发者以便定位问题。")
						}
					},
					confirmButton = { TextButton(onClick = { onCrashExportClick() }) { Text("分享日志") } },
					dismissButton = { TextButton(onClick = { onCrashDismissClick() }) { Text("进入大厅") } },
				)
			}
		}
	}

	override fun onResume() {
		super.onResume()
		if(crashPromptShown) return
		CrashLogs.collectApplicationExitsAsync(this) {
			if(crashPromptShown || isFinishing || isDestroyed) return@collectApplicationExitsAsync
			if(!CrashLogs.hasPendingCrash(this)) return@collectApplicationExitsAsync
			crashPromptShown = true
			crashLocation = CrashLogs.latestReportLocation(this)
			crashPending = true
		}
	}

	private fun onCrashExportClick() {
		crashPending = false
		crashPromptShown = false
		CrashLogs.clearPendingCrash(this)
		lifecycleScope.launch {
			val chooser = withContext(Dispatchers.IO) { CrashLogs.buildShareChooser(this@LobbyActivity) }
			if(chooser == null) {
				val location = withContext(Dispatchers.IO) { CrashLogs.latestReportLocation(this@LobbyActivity) }
				Toast.makeText(this@LobbyActivity, "未找到可分享的崩溃日志（保存位置：$location）", Toast.LENGTH_LONG).show()
				return@launch
			}
			try {
				startActivity(chooser)
			} catch(_: Throwable) {
				Toast.makeText(this@LobbyActivity, "无法打开分享面板", Toast.LENGTH_LONG).show()
			}
		}
	}

	private fun onCrashDismissClick() {
		CrashLogs.clearPendingCrash(this)
		crashPending = false
		crashPromptShown = false
	}

	override fun onDestroy() {
		frameMetrics?.close()
		super.onDestroy()
	}

	override fun onNewIntent(intent: Intent) {
		super.onNewIntent(intent)
		setIntent(intent)
		handleAdminIntent(intent)
		handleDemoIntent(intent)
	}

	private fun handleDemoIntent(request: Intent) {
		if(request.action != Intent.ACTION_VIEW) return
		val uri = request.data ?: return
		if(uri.scheme != "content" && uri.scheme != "file") return
		request.action = null
		request.data = null
		lifecycleScope.launch {
			demoImportError = null
			try {
				withContext(Dispatchers.IO) { importDemoFile(this@LobbyActivity, uri) }
			} catch(exception: CancellationException) {
				throw exception
			} catch(exception: Exception) {
				demoImportError = exception.message ?: "无法导入回放"
			} finally {
				openDemos++
			}
		}
	}
	private fun handleAdminIntent(intent: Intent?) {
		if(intent == null || !intent.getBooleanExtra(EXTRA_OPEN_ADMIN, false)) {
			return
		}
		adminRequest = LobbyAdminRequest(++adminRequestId, intent.getStringExtra(EXTRA_ADMIN_ADDRESS))
		intent.removeExtra(EXTRA_OPEN_ADMIN)
	}

	private fun launchSpectate(server: ServerInfo, target: ServerClient?, settings: LobbySettings) {
		launchSession(server.connectAddress, target, null, settings)
	}

	private fun launchDemo(demo: java.io.File, settings: LobbySettings) {
		launchSession(null, null, demo.absolutePath, settings)
	}

	private fun launchLiveAdmin(server: String, token: String, settings: LobbySettings) {
		val address = normalizeServerAddress(server) ?: return
		launchSession(address, null, null, settings, token)
	}

	private fun launchSession(server: String?, target: ServerClient?, demo: String?, settings: LobbySettings, adminToken: String? = null) {
		val spectator = SpectatorNative.settingsSnapshot()
		val skinUri = android.net.Uri.parse(settings.skinUrl.trim())
		val skinUrl = skinUri.takeIf {
			it.scheme == "https" && !it.host.isNullOrBlank() &&
				it.userInfo == null && it.query == null && it.fragment == null
		}?.toString()?.trimEnd('/')?.plus('/')
			?.takeIf { it.toByteArray(Charsets.UTF_8).size < 100 } ?: "https://skins.ddnet.org/skin/"
		val languageFile = resolveGameLanguage(settings.language, gameLanguages(this), resources.configuration.locales)
		startSession(ClientSession.intent(this, server, target?.name, target?.clan, demo,
			settings.autoSpectate, spectator.hideHud, fitGameUtf8(settings.playerName, 15), fitGameUtf8(settings.playerClan, 11),
			settings.skinSource.ordinal, skinUrl, spectator.vsync, languageFile, settings.backend,
			(settings.gameOptions + (GamePreference.RenderFps to spectator.frameRate.coerceIn(0, 1000))).encodeGameOptions(), settings.panelOpacity)
			.putExtra(ClientSession.ADMIN_TOKEN, adminToken)
			.putExtra(ClientSession.THEME_MODE, settings.themeMode.ordinal)
			.putExtra(ClientSession.DYNAMIC_COLOR, settings.dynamicColor)
			.apply { settings.accentColor?.let { putExtra(ClientSession.ACCENT_COLOR, it) } })
	}

	private fun startSession(intent: Intent) {
		if(sessionStarting) return
		sessionStarting = true
		stopStaleClientProcess()
		try {
			clientSession.launch(intent)
		} catch(exception: Exception) {
			sessionStarting = false
			throw exception
		}
	}

	private fun stopStaleClientProcess() {
		val activityManager = getSystemService(ActivityManager::class.java) ?: return
		val clientProcessName = "$packageName:client_process"
		for(process in activityManager.runningAppProcesses.orEmpty()) {
			if(process.processName == clientProcessName && process.pid != Process.myPid()) {
				Process.killProcess(process.pid)
			}
		}
	}

	companion object {
		const val EXTRA_OPEN_ADMIN = "lobby.openAdmin"
		const val EXTRA_ADMIN_ADDRESS = "lobby.adminAddress"
	}
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun LobbyApp(
	settingsStore: LobbySettingsStore,
	friendsStore: FriendsStore,
	profileStore: FriendProfileStore,
	adminRequest: LobbyAdminRequest?,
	openDemos: Int,
	demoImportError: String?,
	onSpectate: (ServerInfo, ServerClient?, LobbySettings) -> Unit,
	onPlayDemo: (java.io.File, LobbySettings) -> Unit,
	onViewLive: (String, String, LobbySettings) -> Unit,
	frameMetrics: LobbyFrameMetrics?,
) {
	var settings by remember { mutableStateOf(settingsStore.load()) }
	var friends by remember { mutableStateOf(friendsStore.load()) }
	var profiles by remember { mutableStateOf(profileStore.load()) }
	var tabName by rememberSaveable { mutableStateOf(LobbyTab.Servers.name) }
	var aboutRequest by rememberSaveable { mutableIntStateOf(0) }
	var adminAddress by rememberSaveable { mutableStateOf<String?>(null) }
	var query by rememberSaveable { mutableStateOf("") }
	var friendSearch by rememberSaveable { mutableStateOf("") }
	var friendFilterName by rememberSaveable { mutableStateOf("All") }
	var selectedCommunity by rememberSaveable { mutableStateOf("all") }
	var serverCountry by rememberSaveable { mutableStateOf("") }
	var serverMode by rememberSaveable { mutableStateOf("") }
	var reloadToken by remember { mutableIntStateOf(0) }
	var resortSeq by remember { mutableIntStateOf(0) }
	var state by remember { mutableStateOf<LobbyState>(LobbyState.Loading) }
	var refreshing by remember { mutableStateOf(false) }
	var refreshError by remember { mutableStateOf<String?>(null) }
	var firstResume by remember { mutableStateOf(true) }
	var syncedPingRevision by remember { mutableStateOf(0L) }
	var coldWaveSettled by remember { mutableStateOf(false) }
	val pings = remember { mutableStateMapOf<String, Int?>() }
	val serverListState = rememberLazyListState()
	suspend fun awaitServerListIdle() {
		if(serverListState.isScrollInProgress) {
			snapshotFlow { serverListState.isScrollInProgress }.first { !it }
		}
	}
	val context = LocalContext.current
	val bookmarks = remember(context) { ServerBookmarks(context) }
	val snackbars = remember { SnackbarHostState() }
	var availableUpdate by remember { mutableStateOf<AndroidRelease?>(null) }
	var showUpdateDialog by remember { mutableStateOf(false) }
	LaunchedEffect(context) {
		val update = checkStartupRelease(context) ?: return@LaunchedEffect
		availableUpdate = update
		showUpdateDialog = true
	}
	var favorites by remember { mutableStateOf(bookmarks.load("favorites")) }
	var recent by remember { mutableStateOf(bookmarks.load("recent")) }
	val scope = rememberCoroutineScope()
	val pageState = rememberSaveableStateHolder()
	var importResult by rememberSaveable { mutableStateOf("") }
	var importing by remember { mutableStateOf(false) }
	LaunchedEffect(adminRequest) {
		val request = adminRequest ?: return@LaunchedEffect
		adminAddress = request.address
		tabName = LobbyTab.Admin.name
	}
	LaunchedEffect(openDemos) {
		if(openDemos != 0) tabName = LobbyTab.Demos.name
	}
	val importFriends = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
		if(uri != null) scope.launch {
			importing = true
			try {
				val imported = withContext(Dispatchers.IO) {
					val input = context.contentResolver.openInputStream(uri) ?: error("无法打开文件")
					input.use(FriendConfig::read)
				}
				val existing = friends.mapTo(HashSet()) { it.key }
				val added = imported.filter { it.key !in existing }
				if(added.isNotEmpty()) {
					friends = friends + added
					friendsStore.save(friends)
				}
				importResult = if(imported.isEmpty()) "文件中没有好友记录" else "已导入 ${added.size} 位好友，跳过 ${imported.size - added.size} 位重复好友"
			} catch(exception: CancellationException) {
				throw exception
			} catch(exception: Exception) {
				importResult = "导入失败：${exception.message ?: "无法读取配置文件"}"
			} finally {
				importing = false
			}
		}
	}
	LaunchedEffect(reloadToken) {
		refreshing = true
		refreshError = null
		if(state is LobbyState.Error) state = LobbyState.Loading
		try {
			val (initialPingBody, cachedSnapshot) = withContext(Dispatchers.IO) {
				val cacheDir = context.filesDir.resolve("lobby-cache").apply { mkdirs() }
				LobbyRepository.seedMapDifficultyCache(context.applicationContext, cacheDir)
				SpectatorNative.setCacheDir(cacheDir)
				context.getExternalFilesDir(null)?.resolve("user")?.let { SpectatorNative.setUserRoot(it) }
				val pingsBody = SpectatorNative.serverBrowserPings()
				val cached = if(state is LobbyState.Loading) LobbyRepository.loadCachedSnapshot() else null
				pingsBody to cached
			}
			if(initialPingBody != null) {
				val (rev, map) = withContext(Dispatchers.Default) { LobbyRepository.decodePingsJson(initialPingBody) }
				syncedPingRevision = rev
				if(map.isNotEmpty()) {
					Snapshot.withMutableSnapshot { pings.putAll(map) }
				}
			}
			if(state is LobbyState.Loading && cachedSnapshot != null) {
				state = LobbyState.Ready(cachedSnapshot, cached = true)
			}
			val loaded = LobbyRepository.load()
			awaitServerListIdle()
			state = LobbyState.Ready(loaded)
		} catch(exception: CancellationException) {
			throw exception
		} catch(exception: Exception) {
			val message = exception.message ?: "无法连接 DDNet 主服务器"
			val previous = state as? LobbyState.Ready
			if(previous != null) {
				awaitServerListIdle()
				state = previous.copy(cached = true)
				refreshError = message
			} else state = LobbyState.Error(message)
		} finally {
			refreshing = false
		}
	}

	val currentTab = LobbyTab.entries.firstOrNull { it.name == tabName } ?: LobbyTab.Servers
	var lastTabBackAt by remember { mutableLongStateOf(0L) }
	// 五个主页面统一双返回退出：第一次提示，2.5 秒内第二次正常 finish（不强杀进程）。
	// 子页面自身的返回处理（搜索关闭、设置/关于等预测式返回、管理退出）注册更晚，会先被调用，不受影响。
	BackHandler(enabled = currentTab != LobbyTab.Admin) {
		val now = System.currentTimeMillis()
		if(now - lastTabBackAt < 2500L) {
			(context as? Activity)?.finish()
		} else {
			lastTabBackAt = now
			scope.launch { snackbars.showSnackbar("再按一次返回退出应用", duration = SnackbarDuration.Short) }
		}
	}
	val focusManager = LocalFocusManager.current
	LaunchedEffect(settings.debugMode) { frameMetrics?.setEnabled(settings.debugMode) }
	LaunchedEffect(currentTab) { frameMetrics?.startTab(currentTab.label) }
	val snapshot = (state as? LobbyState.Ready)?.snapshot
	val liveSnapshot = (state as? LobbyState.Ready)?.takeUnless { it.cached }?.snapshot
	val communitiesById = remember(snapshot) { snapshot?.communities.orEmpty().associateBy { it.id } }
	var populationSort by rememberSaveable { mutableStateOf(!settings.sortByPing) }
var reverseSort by rememberSaveable { mutableStateOf(false) }
var lobbyView by remember { mutableStateOf<LobbyView?>(null) }
var lastLobbyViewKey by remember { mutableStateOf<String?>(null) }
suspend fun refreshLobbyView() {
	val currentSnapshot = (state as? LobbyState.Ready)?.snapshot
	val presenceKnown = (state as? LobbyState.Ready)?.takeUnless { it.cached } != null
	val serverSort = when {
		populationSort -> "population_latency"
		settings.sortByPing -> "ping"
		else -> "players"
	}
	val lastSeen = profiles.mapValues { it.value.lastSeen }.filterValues { it.isNotEmpty() }
	val queryJson = LobbyRepository.buildLobbyQueryJson(
		serverSearch = query,
		serverCommunity = selectedCommunity,
		serverCountry = serverCountry,
		serverMode = serverMode,
		onlyNonEmpty = settings.onlyNonEmpty,
		serverSort = serverSort,
		serverReverse = reverseSort,
		friendSearch = friendSearch,
		friendFilter = friendFilterName.lowercase(Locale.ROOT),
		presenceKnown = presenceKnown,
		friendLastSeen = lastSeen,
	)
	val body = withContext(Dispatchers.IO) {
		SpectatorNative.replaceFriends(friends)
		if(SpectatorNative.setLobbyQuery(queryJson) != 0) return@withContext null
		SpectatorNative.lobbyView()
	} ?: return
	val friendPingPart = if(currentTab == LobbyTab.Friends) syncedPingRevision else 0L
	val viewKey = "${LobbyRepository.revisionOf(body)}|$resortSeq|$friendPingPart|$queryJson"
	if(viewKey == lastLobbyViewKey && lobbyView != null) return
	lastLobbyViewKey = viewKey
	val decoded = withContext(Dispatchers.Default) { LobbyRepository.decodeView(body) }
	lobbyView = decoded
	if(currentSnapshot != null && selectedCommunity != "all" &&
		currentSnapshot.communities.none { it.id == selectedCommunity }
	) {
		selectedCommunity = "all"
		refreshLobbyView()
	}
}
LaunchedEffect(state, query, selectedCommunity, serverCountry, serverMode, settings.onlyNonEmpty, settings.sortByPing, populationSort, reverseSort, resortSeq, profiles, friends, friendSearch, friendFilterName) {
	if((state as? LobbyState.Ready)?.snapshot == null) return@LaunchedEffect
	refreshLobbyView()
}
LaunchedEffect(snapshot) {
		if(snapshot != null && selectedCommunity != "all" &&
			snapshot.communities.none { it.id == selectedCommunity }
		) {
			selectedCommunity = "all"
		}
	}

	// 在线服务器列表由 C++ 好友分组给出；此处仅按地址富化为完整服务器对象供渲染，
	// 不再做匹配/分组/排序。
	val presenceMap = remember(lobbyView, (state as? LobbyState.Ready)?.snapshot) {
		val allServers = (state as? LobbyState.Ready)?.snapshot?.servers.orEmpty()
		val byAddress = allServers.associateBy { it.address }
		val result = LinkedHashMap<String, MutableList<FriendPresence>>()
		for(group in lobbyView?.friendGroups.orEmpty()) {
			for(friend in group.friends) {
				val key = FriendEntry(name = friend.name, clan = friend.clan).key
				for(entry in friend.servers) {
					val server = byAddress[entry.address] ?: continue
					val client = if(entry.clientSkin.isNotEmpty() || entry.clientColorBody != null || entry.clientColorFeet != null || entry.clientCountry != -1) {
						ServerClient(
							name = entry.clientName,
							clan = entry.clientClan,
							skinName = entry.clientSkin,
							country = entry.clientCountry,
							afk = false,
							score = 0,
							colorBody = entry.clientColorBody,
							colorFeet = entry.clientColorFeet,
						)
					} else {
						server.clients.firstOrNull {
							it.name.equals(entry.clientName, ignoreCase = true) && it.clan.equals(entry.clientClan, ignoreCase = true)
						} ?: server.clients.firstOrNull { it.name.equals(entry.clientName, ignoreCase = true) }
							?: ServerClient(entry.clientName, entry.clientClan, "", -1, false, 0)
					}
					result.getOrPut(key) { ArrayList() } += FriendPresence(server.copy(pingMs = entry.pingMs), client)
				}
			}
		}
		result
	}
	val serversByAddress = remember(snapshot) { snapshot?.servers.orEmpty().associateBy { it.address } }
	fun join(server: ServerInfo, target: ServerClient? = null) {
		val bookmark = ServerBookmark(server.connectAddress, server.name)
		recent = (listOf(bookmark) + recent.filterNot { it.key == bookmark.key }).take(20)
		bookmarks.save("recent", recent)
		onSpectate(server, target, settings)
	}
	fun joinBookmark(bookmark: ServerBookmark) {
		join(serversByAddress[bookmark.key] ?: ServerInfo(
			address = bookmark.key, name = bookmark.name, mapName = "", gameType = "",
			communityId = "", location = "", players = 0, maxPlayers = 0,
			clients = emptyList(), connectAddress = bookmark.address,
		))
	}
	LaunchedEffect(currentTab, presenceMap, lobbyView, favorites, recent, settings.sortByPing, populationSort, serverListState, serversByAddress) {
		snapshotFlow {
			val nearby = if(currentTab == LobbyTab.Servers && !serverListState.isScrollInProgress) {
				serverListState.layoutInfo.visibleItemsInfo.mapNotNull { it.key as? String }
			} else emptyList()
			when(currentTab) {
				LobbyTab.Servers -> (nearby + favorites.map { it.key } + recent.map { it.key } +
					lobbyView?.servers.orEmpty().take(80).map { it.address }).distinct()
				LobbyTab.Friends -> presenceMap.values.flatten().map { it.server.address }.distinct()
				else -> emptyList()
			}
		}.distinctUntilChanged().collect { keys ->
			if(keys.isEmpty()) return@collect
			val bookmarkEndpoints = (recent + favorites).associate { it.key to it.address }
			val endpoints = keys.map { key -> serversByAddress[key]?.connectAddress ?: bookmarkEndpoints[key] ?: key }
			withContext(Dispatchers.IO) {
				SpectatorNative.setPingTargets(endpoints)
			}
		}
	}
	val lifecycle = LocalLifecycleOwner.current.lifecycle
	LaunchedEffect(lifecycle) {
		lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
			if(firstResume) firstResume = false else if(!refreshing) reloadToken++
			awaitCancellation()
		}
	}
	LaunchedEffect(currentTab, lifecycle) {
		if(currentTab != LobbyTab.Servers && currentTab != LobbyTab.Friends) return@LaunchedEffect
		lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
			while(true) {
				val rev = withContext(Dispatchers.IO) { SpectatorNative.lobbyRevision() }
				if(rev != null && rev.pingRevision != syncedPingRevision) {
					if(serverListState.isScrollInProgress) {
						delay(200)
						continue
					}
					val raw = withContext(Dispatchers.IO) { SpectatorNative.serverBrowserPings() }
					if(raw != null) {
						val (decodedRev, map) = withContext(Dispatchers.Default) { LobbyRepository.decodePingsJson(raw) }
						if(serverListState.isScrollInProgress) {
							delay(200)
							continue
						}
						syncedPingRevision = decodedRev
						Snapshot.withMutableSnapshot {
							pings.clear()
							pings.putAll(map)
						}
						if(currentTab == LobbyTab.Friends) {
							refreshLobbyView()
						} else if(!coldWaveSettled && (settings.sortByPing || populationSort) && map.size >= 12) {
							coldWaveSettled = true
							resortSeq++
						}
					}
				}
				delay(450)
			}
		}
	}
	LaunchedEffect(currentTab, lifecycle) {
		if(currentTab != LobbyTab.Friends) return@LaunchedEffect
		lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
			while(true) {
				if(!refreshing) reloadToken++
				delay(60_000)
			}
		}
	}

	LaunchedEffect(friends, presenceMap) {
		val now = System.currentTimeMillis()
		val seen = profiles.toMutableMap()
		presenceMap.values.flatten().distinctBy { it.client.name.lowercase(Locale.ROOT) }.forEach { (_, client) ->
			val key = client.name.lowercase(Locale.ROOT)
			val old = seen[key] ?: FriendProfile(client.name)
			seen[key] = old.copy(
				skinName = client.skinName.ifBlank { old.skinName },
				clan = client.clan,
				country = client.country,
				colorBody = if(client.skinName.isNotBlank()) client.colorBody else old.colorBody,
				colorFeet = if(client.skinName.isNotBlank()) client.colorFeet else old.colorFeet,
			)
		}
		if(seen != profiles) {
			profiles = seen
			profileStore.save(seen)
		}
		val pending = friends
			.filter { it.name.isNotEmpty() && presenceMap[it.key].isNullOrEmpty() }
			.map { it.name }
			.distinctBy { it.lowercase(Locale.ROOT) }
			.filter { name ->
			val profile = profiles[name.lowercase(Locale.ROOT)]
			profile == null || now - profile.fetchedAt > PROFILE_TTL_MS
		}
		if(pending.isEmpty()) return@LaunchedEffect
		val updates = HashMap<String, FriendProfile>()
		pending.chunked(4).forEach { chunk ->
			coroutineScope {
				chunk.map { name ->
					async {
						val key = name.lowercase(Locale.ROOT)
						val cached = seen[key] ?: FriendProfile(name)
						val profile = DdStatsClient.fetch(name)
						key to if(profile == null) {
							cached.copy(fetchedAt = System.currentTimeMillis() - PROFILE_TTL_MS + PROFILE_RETRY_MS)
						} else if(cached.skinName.isNotBlank()) {
							cached.copy(lastSeen = profile.lastSeen, fetchedAt = profile.fetchedAt)
						} else profile
					}
				}.awaitAll()
			}.forEach { (key, profile) -> updates[key] = profile }
		}
		if(updates.isNotEmpty()) {
			profiles = profiles + updates
			profileStore.save(profiles)
		}
	}

	DdnetLobbyTheme(settings.themeMode, settings.dynamicColor, settings.accentColor, oledDark = settings.oledDark, useMisans = settings.useMisans) {
		if(showUpdateDialog) {
			availableUpdate?.let { update ->
				UpdateAvailableDialog(
					release = update,
					onViewUpdate = {
						showUpdateDialog = false
						tabName = LobbyTab.Settings.name
						aboutRequest++
					},
					onLater = { showUpdateDialog = false },
					onIgnore = {
						showUpdateDialog = false
						availableUpdate = null
						ignoreStartupRelease(context, update.version)
					},
				)
			}
		}
		val density = LocalDensity.current
		val imeBottom = with(density) { WindowInsets.ime.getBottom(this).toDp() }
		Scaffold(
		containerColor = MaterialTheme.colorScheme.surface,
		snackbarHost = { SnackbarHost(snackbars) },
		bottomBar = {
			NavigationBar(containerColor = MaterialTheme.colorScheme.surfaceContainer) {
				LobbyTab.entries.forEach { tab ->
					NavigationBarItem(
						selected = currentTab == tab,
						onClick = {
							if(currentTab != tab) focusManager.clearFocus()
							tabName = tab.name
						},
						icon = {
							if(tab == LobbyTab.Settings && availableUpdate != null) {
								BadgedBox(badge = { Badge() }) {
									Icon(tab.icon, contentDescription = null)
								}
							} else {
								Icon(tab.icon, contentDescription = null)
							}
						},
						label = { Text(tab.label, maxLines = 1) },
					)
				}
			}
		},
	) { innerPadding ->
		// 键盘动画期间底部栏保持在底层被 IME 覆盖，不在首帧隐藏；
		// 内容底部只补足 IME 超过底部栏高度的部分，避免内容先下探再回弹。
		val keyboardExtra = (imeBottom - innerPadding.calculateBottomPadding()).coerceAtLeast(0.dp)
		// 保活已访问过的 Tab（避免切回服务器/设置页时整页重建掉帧）；切页动画按固定物理顺序
		// 做左右平行分页平移与交叉淡入淡出（仅 GPU graphicsLayer），非当前/非退出中的 Tab 不参与测量与绘制。
		Box(Modifier.fillMaxSize()) {
		WarmTabHost(
			currentTab = currentTab,
			modifier = Modifier
				.fillMaxSize()
				.padding(innerPadding)
				.padding(bottom = keyboardExtra)
				.consumeWindowInsets(innerPadding),
		) { tab ->
			pageState.SaveableStateProvider(tab.name) {
			Box(Modifier.fillMaxSize()) {
			when(tab) {
				LobbyTab.Servers -> ServersScreen(
					state = state,
					frameMetrics = frameMetrics,
					active = currentTab == tab,
					listState = serverListState,
					refreshing = refreshing,
					refreshError = refreshError,
					servers = lobbyView?.servers.orEmpty(),
					allServers = snapshot?.servers.orEmpty(),
					countryOptions = lobbyView?.countryOptions.orEmpty(),
					modeOptions = lobbyView?.modeOptions.orEmpty(),
					populationSort = populationSort,
					reverseSort = reverseSort,
					communities = communitiesById,
					query = query,
					onQueryChange = { query = it },
					selectedCommunity = selectedCommunity,
					onSelectCommunity = { selectedCommunity = it },
					selectedCountry = serverCountry,
					onSelectCountry = { serverCountry = it },
					selectedMode = serverMode,
					onSelectMode = { serverMode = it },
					onlyNonEmpty = settings.onlyNonEmpty,
					onToggleOnlyNonEmpty = {
						settings = settings.copy(onlyNonEmpty = !settings.onlyNonEmpty)
						settingsStore.save(settings)
					},
					pings = pings,
					onRefresh = {
						coldWaveSettled = false
						reloadToken++
					},
					sortByPing = settings.sortByPing,
					onSort = { population, reverse ->
						populationSort = population == true
						reverseSort = reverse
						val byPing = population == false
						if(settings.sortByPing != byPing) {
							settings = settings.copy(sortByPing = byPing)
							settingsStore.save(settings)
						}
						scope.launch {
							withContext(Dispatchers.IO) { SpectatorNative.resortServers() }
							resortSeq++
						}
					},
					favorites = favorites,
					recent = recent,
					onBookmark = ::joinBookmark,
					onSpectate = { join(it) },
					onFavorite = { server ->
						val bookmark = ServerBookmark(server.connectAddress, server.name)
						favorites = if(favorites.any { it.key == bookmark.key }) {
							favorites.filterNot { it.key == bookmark.key }
						} else favorites + bookmark
						bookmarks.save("favorites", favorites)
					},
					onRemoveFavorite = { bookmark ->
						favorites = favorites.filterNot { it.key == bookmark.key }
						bookmarks.save("favorites", favorites)
					},
				)

				LobbyTab.Friends -> FriendsScreen(
					refreshing = refreshing,
					onRefresh = {
						if(!refreshing) reloadToken++
					},
					friends = friends,
					importing = importing,
					importResult = importResult,
					onClearImportResult = { importResult = "" },
					onImport = { importFriends.launch(arrayOf("*/*")) },
					presenceMap = presenceMap,
					presenceKnown = liveSnapshot != null,
					friendGroups = lobbyView?.friendGroups.orEmpty(),
					friendSearch = friendSearch,
					onFriendSearchChange = { friendSearch = it },
					friendFilterName = friendFilterName,
					onFriendFilterChange = { friendFilterName = it },
					onlineCount = lobbyView?.friendOnlineCount ?: 0,
					profiles = profiles,
					pings = pings,
					onAddFriend = { name ->
						val trimmed = name.trim()
						if(trimmed.isNotEmpty() && friends.none { it.key == FriendEntry(trimmed).key }) {
							friends = friends + FriendEntry(trimmed)
							friendsStore.save(friends)
						}
					},
					onRemoveFriend = { key ->
						friends = friends.filterNot { it.key == key }
						friendsStore.save(friends)
					},
					onTogglePin = { key ->
						friends = friends.map {
							if(it.key == key) it.copy(pinned = !it.pinned) else it
						}
						friendsStore.save(friends)
					},
					servers = liveSnapshot?.servers.orEmpty(),
					onClearFriends = {
						friends = emptyList()
						friendsStore.save(friends)
					},
					onNotice = { message -> scope.launch { snackbars.showSnackbar(message, duration = SnackbarDuration.Short) } },
					onSpectate = { server, target -> join(server, target) },
				)

				LobbyTab.Admin -> androidx.compose.runtime.key(adminRequest?.id) {
					AdminWorkspace(
						onExit = { tabName = LobbyTab.Servers.name },
						initialAddress = adminAddress,
						onViewLive = { address, token -> onViewLive(address, token, settings) },
						active = currentTab == tab,
					)
				}

				LobbyTab.Demos -> androidx.compose.runtime.key(openDemos) {
					DemoScreen(
						externalImportError = demoImportError,
						active = currentTab == tab,
						onNotice = { message -> scope.launch { snackbars.showSnackbar(message, duration = SnackbarDuration.Short) } },
						onPlay = { onPlayDemo(it, settings) },
					)
				}

				LobbyTab.Settings -> SettingsScreen(
					settings = settings,
					active = currentTab == tab,
					aboutRequest = aboutRequest,
					availableUpdateVersion = availableUpdate?.version,
					onConsumeAboutRequest = { aboutRequest = 0 },
					onSettingsChange = {
						val updated = commitSpectatorSettings(it)
						settings = updated
						settingsStore.save(updated)
					},
					onNotice = { message -> scope.launch { snackbars.showSnackbar(message, duration = SnackbarDuration.Short) } },
					onPreviewUpdateDialog = { preview ->
						availableUpdate = preview
						showUpdateDialog = true
					},
					onOpenDemos = { tabName = LobbyTab.Demos.name },
						onClearPings = {
						scope.launch {
							withContext(Dispatchers.IO) { SpectatorNative.clearPings() }
							Snapshot.withMutableSnapshot { pings.clear() }
							syncedPingRevision = 0L
							coldWaveSettled = false
							resortSeq++
						}
					},
				)
			}
			}
			}
		}
		// 性能悬浮层：只覆盖显示，不占用布局空间，也不拦截底层点击（不能用 Surface，它会消费触摸）。
		if(settings.debugMode) {
			frameMetrics?.let { metrics ->
				Box(
					modifier = Modifier
						.align(Alignment.TopEnd)
						.padding(top = innerPadding.calculateTopPadding() + 8.dp, end = 12.dp)
						.clip(CircleShape)
						.background(MaterialTheme.colorScheme.surfaceContainerHighest.copy(alpha = 0.72f)),
				) {
					Row(
						modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp),
						verticalAlignment = Alignment.CenterVertically,
						horizontalArrangement = Arrangement.spacedBy(8.dp),
					) {
						Text(
							text = metrics.report,
							style = MaterialTheme.typography.labelSmall,
							color = MaterialTheme.colorScheme.onSurfaceVariant,
							maxLines = 1,
						)
						FpsCurve(
							samples = metrics.history,
							color = MaterialTheme.colorScheme.primary,
							modifier = Modifier.width(84.dp).height(20.dp),
						)
					}
				}
			}
		}
		}
		}
	}
}

private val TabTransitionEasing = CubicBezierEasing(0.2f, 0f, 0f, 1f)

// 原始逐帧 FPS 折线，不做平滑，直接反映高低波动。
@Composable
private fun FpsCurve(samples: List<Float>, color: Color, modifier: Modifier = Modifier) {
	Canvas(modifier) {
		if(samples.size < 2) return@Canvas
		val maxFps = maxOf(60f, samples.maxOrNull() ?: 60f)
		val stepX = size.width / (samples.size - 1)
		val path = Path()
		samples.forEachIndexed { index, fps ->
			val x = index * stepX
			val y = size.height * (1f - (fps / maxFps).coerceIn(0f, 1f))
			if(index == 0) path.moveTo(x, y) else path.lineTo(x, y)
		}
		drawPath(
			path = path,
			color = color,
			style = Stroke(width = 1.5.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round),
		)
	}
}

@Composable
private fun WarmTabHost(
	currentTab: LobbyTab,
	modifier: Modifier = Modifier,
	content: @Composable (LobbyTab) -> Unit,
) {
	val visited = remember { mutableStateMapOf<LobbyTab, Boolean>() }
	if(visited[currentTab] != true) visited[currentTab] = true
	var settledTab by remember { mutableStateOf(currentTab) }
	var exitingTab by remember { mutableStateOf<LobbyTab?>(null) }
	val progress = remember { Animatable(1f) }
	var forward by remember { mutableStateOf(true) }

	LaunchedEffect(currentTab) {
		if(currentTab != settledTab) {
			forward = currentTab.ordinal >= settledTab.ordinal
			exitingTab = settledTab
			settledTab = currentTab
			progress.snapTo(0f)
			progress.animateTo(1f, tween(durationMillis = 300, easing = TabTransitionEasing))
			exitingTab = null
		}
	}

	Layout(
		modifier = modifier,
		content = {
			for(tab in LobbyTab.entries) {
				if(visited[tab] == true) {
					key(tab) {
						Box(
							Modifier
								.layoutId(tab)
								.fillMaxSize()
								.graphicsLayer {
									val p = progress.value
									val isCurrent = tab == settledTab
									val isExiting = tab == exitingTab && p < 1f
									// 固定物理顺序：服务器(0) 在左，设置(4) 在右。
									// 切到更高序号的页面向左平移，切回更低序号的页面向右平移；
									// 新旧两页并排平行移动并交叉淡入淡出，不层叠。
									val offset = size.width * p
									translationX = when {
										isCurrent -> (if(forward) size.width - offset else offset - size.width)
										isExiting -> (if(forward) -offset else offset)
										else -> 0f
									}
									// 进场前 35% 内淡入，退场只在后 35% 淡出，中段保持实心避免透底发灰。
									val fadeIn = (p / 0.35f).coerceIn(0f, 1f)
									val fadeOut = 1f - ((p - 0.65f) / 0.35f).coerceIn(0f, 1f)
									alpha = when {
										isCurrent -> fadeIn
										isExiting -> fadeOut
										else -> 0f
									}
								},
						) {
							content(tab)
							if(exitingTab != null) {
								Box(
									Modifier.fillMaxSize().pointerInput(Unit) {
										awaitPointerEventScope {
											while(true) {
												awaitPointerEvent().changes.forEach { it.consume() }
											}
										}
									},
								)
							}
						}
					}
				}
			}
		},
	) { measurables, constraints ->
		val placeables = measurables.mapNotNull { measurable ->
			val tab = measurable.layoutId as? LobbyTab ?: return@mapNotNull null
			if(tab == settledTab || tab == exitingTab) {
				tab to measurable.measure(constraints)
			} else null
		}
		layout(constraints.maxWidth, constraints.maxHeight) {
			for((tab, placeable) in placeables) {
				if(tab != settledTab) placeable.placeRelative(0, 0)
			}
			for((tab, placeable) in placeables) {
				if(tab == settledTab) placeable.placeRelative(0, 0)
			}
		}
	}
}

@Composable
private fun UpdateAvailableDialog(
	release: AndroidRelease,
	onViewUpdate: () -> Unit,
	onLater: () -> Unit,
	onIgnore: () -> Unit,
) {
	val context = LocalContext.current
	val preferences = remember(context) { context.getSharedPreferences(UPDATE_PREFS, Context.MODE_PRIVATE) }
	val initialSource = remember(preferences) { loadMirrorConfig(preferences) }
	var mirrorChannel by remember { mutableStateOf(initialSource.first) }
	val customMirror = initialSource.second
	var sourceMenuExpanded by remember { mutableStateOf(false) }
	fun selectSource(channel: UpdateMirrorChannel) {
		val resolved = if(channel == UpdateMirrorChannel.CUSTOM && customMirror.trim().isEmpty()) {
			UpdateMirrorChannel.GH_PROXY
		} else channel
		mirrorChannel = resolved
		preferences.edit()
			.putString("mirror_channel", resolved.storageKey)
			.putString("mirror", customMirror)
			.apply()
	}
	Dialog(onDismissRequest = onLater) {
		Surface(
			shape = MaterialTheme.shapes.extraLarge,
			color = MaterialTheme.colorScheme.surfaceContainerHigh,
			tonalElevation = 6.dp,
			modifier = Modifier.fillMaxWidth(),
		) {
			Column(
				modifier = Modifier.padding(24.dp),
				horizontalAlignment = Alignment.CenterHorizontally,
				verticalArrangement = Arrangement.spacedBy(12.dp),
			) {
				Surface(
					shape = CircleShape,
					color = MaterialTheme.colorScheme.primaryContainer,
					contentColor = MaterialTheme.colorScheme.onPrimaryContainer,
					modifier = Modifier.size(48.dp),
				) {
					Box(contentAlignment = Alignment.Center) {
						Icon(Ph.Bell, contentDescription = null)
					}
				}
				Text("发现新版本", style = MaterialTheme.typography.headlineSmall)
				Surface(
					shape = CircleShape,
					color = MaterialTheme.colorScheme.secondaryContainer,
					contentColor = MaterialTheme.colorScheme.onSecondaryContainer,
				) {
					Text(
						text = "${release.version} · ${if(release.prerelease) "预览版" else "正式版"}",
						modifier = Modifier.padding(horizontal = 12.dp, vertical = 3.dp),
						style = MaterialTheme.typography.labelMedium,
					)
				}
				Surface(
					shape = MaterialTheme.shapes.medium,
					color = MaterialTheme.colorScheme.surfaceContainerLow,
					modifier = Modifier.fillMaxWidth().heightIn(max = 200.dp),
				) {
					val rawNotes = release.notes.ifBlank { "包含界面与交互优化、性能改进及问题修复。" }
					MarkdownContent(
						markdown = rawNotes,
						modifier = Modifier.verticalScroll(rememberScrollState()).padding(12.dp),
					)
				}
				Row(
					modifier = Modifier.fillMaxWidth(),
					verticalAlignment = Alignment.CenterVertically,
					horizontalArrangement = Arrangement.spacedBy(10.dp),
				) {
					Text("下载源", style = MaterialTheme.typography.bodyMedium)
					Spacer(Modifier.weight(1f))
					Box {
						Row(
							modifier = Modifier
								.clip(MaterialTheme.shapes.small)
								.clickable { sourceMenuExpanded = true }
								.padding(start = 8.dp, end = 4.dp, top = 4.dp, bottom = 4.dp),
							verticalAlignment = Alignment.CenterVertically,
							horizontalArrangement = Arrangement.spacedBy(4.dp),
						) {
							Text(
								text = resolveMirrorChannelDisplay(mirrorChannel, customMirror),
								style = MaterialTheme.typography.bodySmall,
								maxLines = 1,
								overflow = TextOverflow.Ellipsis,
								modifier = Modifier.widthIn(max = 112.dp),
							)
							Icon(
								imageVector = Ph.CaretDown,
								contentDescription = null,
								tint = MaterialTheme.colorScheme.onSurfaceVariant,
								modifier = Modifier.size(14.dp),
							)
						}
						DropdownMenu(
							expanded = sourceMenuExpanded,
							onDismissRequest = { sourceMenuExpanded = false },
							modifier = Modifier.widthIn(min = 152.dp).heightIn(max = 320.dp),
						) {
							for(option in UpdateMirrorChannel.entries) {
								val selected = option == mirrorChannel
								DropdownMenuItem(
									text = {
										Text(
											text = option.label,
											style = MaterialTheme.typography.bodySmall,
											fontWeight = if(selected) FontWeight.SemiBold else FontWeight.Normal,
										)
									},
									trailingIcon = if(selected) {
										{ Icon(Ph.Check, contentDescription = null, modifier = Modifier.size(14.dp)) }
									} else null,
									contentPadding = PaddingValues(horizontal = 12.dp, vertical = 0.dp),
									modifier = Modifier.height(38.dp),
									onClick = {
										sourceMenuExpanded = false
										selectSource(option)
									},
								)
							}
						}
					}
				}
				Row(
					modifier = Modifier.fillMaxWidth().padding(top = 4.dp),
					verticalAlignment = Alignment.CenterVertically,
				) {
					TextButton(onClick = onIgnore) { Text("忽略") }
					Box(Modifier.weight(1f))
					TextButton(onClick = onLater) { Text("稍后") }
					Button(onClick = onViewUpdate) { Text("立即查看") }
				}
			}
		}
	}
}

private const val PROFILE_TTL_MS = 24L * 60L * 60L * 1000L
private const val PROFILE_RETRY_MS = 30L * 60L * 1000L

private fun commitSpectatorSettings(settings: LobbySettings): LobbySettings {
	// ABI settings are the single truth; the returned snapshot feeds back
	// into LobbySettings (incl. gameOptions[RenderFps] for the settings
	// page and session launch) so no caller keeps a divergent copy.
	val spectator = SpectatorNative.commitSettings(
		settings.gameOptions.gameValue(GamePreference.RenderFps),
		settings.autoSpectate,
		settings.hideHud,
		settings.vsync,
	)
	return settings.copy(
		autoSpectate = spectator.autoSpectate,
		hideHud = spectator.hideHud,
		vsync = spectator.vsync,
		gameOptions = settings.gameOptions + (GamePreference.RenderFps to spectator.frameRate.coerceIn(0, 1000)),
	)
}
