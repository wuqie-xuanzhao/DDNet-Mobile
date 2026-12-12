package org.ddnet.client

import android.app.ActivityManager
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.os.Process
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.lifecycle.lifecycleScope
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.List
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.Icon
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.TextButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MaterialExpressiveTheme
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.MotionScheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.SnackbarResult
import androidx.compose.material3.Shapes
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.produceState
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.snapshots.Snapshot
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.first
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.core.view.WindowCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.Locale

private val LobbyDarkColorScheme = darkColorScheme(
	primary = Color(0xFF7FA6C9),
	onPrimary = Color(0xFF0E1B26),
	primaryContainer = Color(0xFF233445),
	onPrimaryContainer = Color(0xFFD5E6F7),
	background = Color(0xFF111316),
	onBackground = Color(0xFFE6E8EC),
	surface = Color(0xFF181B20),
	onSurface = Color(0xFFE6E8EC),
	surfaceVariant = Color(0xFF22262E),
	onSurfaceVariant = Color(0xFF9AA1AE),
	outline = Color(0xFF3C444F),
	outlineVariant = Color(0xFF2A2F38),
	error = Color(0xFFFFB4AB),
	onError = Color(0xFF690005),
	surfaceContainer = Color(0xFF1D2025),
	surfaceContainerHigh = Color(0xFF242830),
	surfaceContainerHighest = Color(0xFF2B303A),
	surfaceContainerLow = Color(0xFF171A1F),
	surfaceContainerLowest = Color(0xFF0F1114),
)

private val LobbyLightColorScheme = lightColorScheme(
	primary = Color(0xFF3F6378),
	onPrimary = Color(0xFFFFFFFF),
	primaryContainer = Color(0xFFC3E7FF),
	onPrimaryContainer = Color(0xFF001E2C),
	background = Color(0xFFF8F9FC),
	onBackground = Color(0xFF191C20),
	surface = Color(0xFFF8F9FC),
	onSurface = Color(0xFF191C20),
	surfaceVariant = Color(0xFFDDE3EA),
	onSurfaceVariant = Color(0xFF41474D),
	outline = Color(0xFF71787E),
	outlineVariant = Color(0xFFC1C7CE),
	error = Color(0xFFBA1A1A),
	onError = Color(0xFFFFFFFF),
	surfaceContainer = Color(0xFFECEEF2),
	surfaceContainerHigh = Color(0xFFE6E8EC),
	surfaceContainerHighest = Color(0xFFE0E2E6),
	surfaceContainerLow = Color(0xFFF2F4F8),
	surfaceContainerLowest = Color(0xFFFFFFFF),
)

private val LobbyExpressiveShapes = Shapes(
	extraSmall = RoundedCornerShape(8.dp),
	small = RoundedCornerShape(12.dp),
	medium = RoundedCornerShape(18.dp),
	large = RoundedCornerShape(28.dp),
	extraLarge = RoundedCornerShape(36.dp),
)

private enum class LobbyTab(val label: String, val icon: ImageVector) {
	Servers("服务器", Icons.Filled.List),
	Friends("好友", Icons.Filled.Person),
	Demos("回放", Icons.Filled.PlayArrow),
	Admin("管理", Icons.Filled.Info),
	Settings("设置", Icons.Filled.Settings),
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
	private var sessionStarting = false
	private var frameMetrics: LobbyFrameMetrics? = null
	private val clientSession = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
		sessionStarting = false
		if(result.resultCode == ClientActivity.RESULT_CONNECTION_FAILED) {
			failedSession = result.data
		}
	}

	override fun onCreate(savedInstanceState: Bundle?) {
		super.onCreate(savedInstanceState)
		handleAdminIntent(intent)
		settingsStore = LobbySettingsStore(this)
		friendsStore = FriendsStore(this)
		profileStore = FriendProfileStore(this)
		handleDemoIntent(intent)
		WindowCompat.setDecorFitsSystemWindows(window, false)
		if(applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0) {
			frameMetrics = LobbyFrameMetrics(window)
		}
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
		}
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
			true, spectator.hideHud, fitGameUtf8(settings.playerName, 15), fitGameUtf8(settings.playerClan, 11),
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
		clientSession.launch(intent)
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
internal fun DdnetLobbyTheme(
	themeMode: ThemeMode,
	dynamicColor: Boolean,
	accentColor: Int?,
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
		val primary = lerp(accent, if(dark) Color.White else Color.Black, if(dark) 0.28f else 0.25f)
		val container = lerp(baseScheme.surface, accent, if(dark) 0.28f else 0.22f)
		val secondaryContainer = lerp(baseScheme.surface, accent, 0.14f)
		fun foreground(background: Color): Color =
			if(background.luminance() > 0.179f) Color.Black else Color.White
		baseScheme.copy(primary = primary, onPrimary = foreground(primary),
			primaryContainer = container, onPrimaryContainer = foreground(container),
			secondaryContainer = secondaryContainer, onSecondaryContainer = foreground(secondaryContainer),
			surfaceTint = primary)
	} else baseScheme
	MaterialExpressiveTheme(colorScheme = colorScheme, shapes = LobbyExpressiveShapes, motionScheme = MotionScheme.expressive(), content = content)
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
	var reloadToken by remember { mutableIntStateOf(0) }
	var state by remember { mutableStateOf<LobbyState>(LobbyState.Loading) }
	var refreshing by remember { mutableStateOf(false) }
	var refreshError by remember { mutableStateOf<String?>(null) }
	var pingGeneration by remember { mutableIntStateOf(0) }
	val pings = remember { mutableStateMapOf<String, Int?>() }
	val pendingPings = remember { mutableMapOf<String, Int?>() }
	val pingExpiry = remember { mutableMapOf<String, Long>() }
	val measuredEndpoints = remember { mutableMapOf<String, String>() }
	val serverListState = rememberLazyListState()
	var nearbyServers by remember { mutableStateOf<List<String>>(emptyList()) }
	suspend fun awaitServerListIdle() {
		if(serverListState.isScrollInProgress) {
			snapshotFlow { serverListState.isScrollInProgress }.first { !it }
		}
	}
	val context = LocalContext.current
	val bookmarks = remember(context) { ServerBookmarks(context) }
	val snackbars = remember { SnackbarHostState() }
	LaunchedEffect(context) {
		val update = checkStartupRelease(context) ?: return@LaunchedEffect
		if(snackbars.showSnackbar("DDNet Mobile ${update.version} 可更新", "查看", withDismissAction = true) == SnackbarResult.ActionPerformed) {
			tabName = LobbyTab.Settings.name
			aboutRequest++
		}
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
			if(state is LobbyState.Loading) {
				LobbyRepository.loadCached(context)?.let { state = LobbyState.Ready(it, cached = true) }
			}
			val loaded = LobbyRepository.load(context)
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
	val focusManager = LocalFocusManager.current
	LaunchedEffect(currentTab) { frameMetrics?.startTab(currentTab.label) }
	val snapshot = (state as? LobbyState.Ready)?.snapshot
	val liveSnapshot = (state as? LobbyState.Ready)?.takeUnless { it.cached }?.snapshot
	LaunchedEffect(Unit) {
		withContext(Dispatchers.IO) { MapDifficultyCatalog.refresh(context.applicationContext) }
	}
	val communitiesById = remember(snapshot) { snapshot?.communities.orEmpty().associateBy { it.id } }
	var populationSort by rememberSaveable { mutableStateOf(false) }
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
		onlyNonEmpty = settings.onlyNonEmpty,
		serverSort = serverSort,
		serverReverse = reverseSort,
		pings = pings.toMap(),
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
	// Revision short-circuit: lobbyView JSON depends on the server/friend
	// revision plus the query just sent (search/filter/pings/last-seen),
	// so key on both. Unchanged means the previous decoded view stands;
	// still skip replaceFriends/setLobbyQuery above so C++ state is fresh.
	val difficulties = MapDifficultyCatalog.cached(context)
	val viewKey = "${LobbyRepository.revisionOf(body)}|$queryJson"
	if(viewKey == lastLobbyViewKey && lobbyView != null) return
	lastLobbyViewKey = viewKey
	val decoded = withContext(Dispatchers.Default) { LobbyRepository.decodeView(body, difficulties) }
	lobbyView = decoded
	if(currentSnapshot != null && selectedCommunity != "all" &&
		currentSnapshot.communities.none { it.id == selectedCommunity }
	) {
		selectedCommunity = "all"
		refreshLobbyView()
	}
}
LaunchedEffect(state, query, selectedCommunity, settings.onlyNonEmpty, settings.sortByPing, populationSort, reverseSort, pings.toMap(), profiles, friends, friendSearch, friendFilterName) {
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
					val client = server.clients.firstOrNull {
						it.name.equals(entry.clientName, ignoreCase = true) && it.clan.equals(entry.clientClan, ignoreCase = true)
					} ?: server.clients.firstOrNull { it.name.equals(entry.clientName, ignoreCase = true) }
						?: ServerClient(entry.clientName, entry.clientClan, "", -1, false, 0)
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
	val pingAddresses = remember(currentTab, presenceMap, lobbyView, nearbyServers, favorites, recent, settings.sortByPing, populationSort) {
		when(currentTab) {
			LobbyTab.Servers -> (nearbyServers + favorites.map { it.key } + recent.map { it.key } +
				(if(settings.sortByPing || populationSort) lobbyView?.servers.orEmpty() else lobbyView?.servers.orEmpty().take(80)).map { it.address }).distinct()
			LobbyTab.Friends -> presenceMap.values.flatten().map { it.server.address }.distinct()
			else -> emptyList()
		}
	}
	val pingTargets = remember(pingAddresses, serversByAddress, favorites, recent) {
		val bookmarkEndpoints = (recent + favorites).associate { it.key to it.address }
		pingAddresses.map { key -> key to (serversByAddress[key]?.connectAddress ?: bookmarkEndpoints[key] ?: key) }
	}

	fun publishPings() {
		if(pendingPings.isEmpty()) return
		Snapshot.withMutableSnapshot { pings.putAll(pendingPings) }
		pendingPings.clear()
	}
	LaunchedEffect(serverListState) {
		snapshotFlow {
			if(serverListState.isScrollInProgress) null
			else serverListState.layoutInfo.visibleItemsInfo.mapNotNull { it.key as? String }
		}.collect { addresses ->
			if(addresses != null) {
				publishPings()
				nearbyServers = addresses
			}
		}
	}
	val lifecycle = LocalLifecycleOwner.current.lifecycle
	LaunchedEffect(pingTargets, pingGeneration, lifecycle) {
		if(pingTargets.isEmpty()) return@LaunchedEffect
		lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
			for((key, endpoint) in pingTargets) {
				if(measuredEndpoints.put(key, endpoint) != endpoint) {
					pingExpiry.remove(key)
					if(key in pings || key in pendingPings) pendingPings[key] = null
				}
			}
			var lastPublish = 0L
			while(true) {
				val now = SystemClock.elapsedRealtime()
				pingTargets.filter { (pingExpiry[it.first] ?: 0L) <= now }.chunked(12).forEach { chunk ->
					for((key) in chunk) {
						if(pings[key] != null || pendingPings[key] != null) pendingPings[key] = null
					}
					if(!serverListState.isScrollInProgress) publishPings()
					// 整块交给 C++ 批量测量（内部限并发 12），不再在壳里逐个 async。
					val measured = ServerPing.pingBatch(chunk.map { (_, endpoint) -> endpoint })
					val results = chunk.indices.map { index -> chunk[index].first to measured[index] }
					pendingPings.putAll(results)
					val completedAt = SystemClock.elapsedRealtime()
					for((key, value) in results) pingExpiry[key] = completedAt + if(value == null) 30_000L else 180_000L
					if(!serverListState.isScrollInProgress && completedAt - lastPublish >= 500) {
						publishPings()
						lastPublish = completedAt
					}
				}
				if(!serverListState.isScrollInProgress) publishPings()
				val nextExpiry = pingTargets.minOf { (key) -> pingExpiry[key] ?: 0L }
				delay((nextExpiry - SystemClock.elapsedRealtime()).coerceAtLeast(250L))
			}
		}
	}
	LaunchedEffect(currentTab, lifecycle) {
		if(currentTab != LobbyTab.Friends) return@LaunchedEffect
		lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
			while(true) {
				delay(60_000)
				if(!refreshing) reloadToken++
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

	DdnetLobbyTheme(settings.themeMode, settings.dynamicColor, settings.accentColor) {
		Scaffold(
		containerColor = MaterialTheme.colorScheme.background,
		snackbarHost = { SnackbarHost(snackbars) },
		bottomBar = {
			Column {
				frameMetrics?.let { metrics ->
					Text(metrics.report, Modifier.padding(horizontal = 12.dp, vertical = 2.dp),
						style = MaterialTheme.typography.labelSmall)
				}
				NavigationBar(containerColor = MaterialTheme.colorScheme.surfaceContainer) {
					LobbyTab.entries.forEach { tab ->
						NavigationBarItem(
							selected = currentTab == tab,
							onClick = {
								if(currentTab != tab) focusManager.clearFocus()
								tabName = tab.name
							},
							icon = { Icon(tab.icon, contentDescription = null) },
							label = { Text(tab.label) },
						)
					}
				}
			}
		},
	) { innerPadding ->
		// M3 Expressive 切页：按 Tab 顺序方向共享轴滑动 + 淡入淡出；状态由 SaveableStateProvider 按页保活。
		val scheme = MaterialTheme.motionScheme
		AnimatedContent(
			targetState = currentTab,
			transitionSpec = {
				val forward = targetState.ordinal > initialState.ordinal
								(slideInHorizontally(scheme.defaultSpatialSpec()) { offset -> if(forward) offset / 4 else -offset / 4 } +
					fadeIn(scheme.fastEffectsSpec())) togetherWith
					(slideOutHorizontally(scheme.defaultSpatialSpec()) { offset -> if(forward) -offset / 4 else offset / 4 } +
					fadeOut(scheme.fastEffectsSpec()))
			},
			modifier = Modifier.fillMaxSize().padding(innerPadding),
			label = "lobbyTab",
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
					populationSort = populationSort,
					reverseSort = reverseSort,
					communities = communitiesById,
					query = query,
					onQueryChange = { query = it },
					selectedCommunity = selectedCommunity,
					onSelectCommunity = { selectedCommunity = it },
					onlyNonEmpty = settings.onlyNonEmpty,
					onToggleOnlyNonEmpty = {
						settings = settings.copy(onlyNonEmpty = !settings.onlyNonEmpty)
						settingsStore.save(settings)
					},
					pings = pings,
					onRefresh = {
						pingExpiry.clear()
						pingGeneration++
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
					friends = friends,
					importing = importing,
					importResult = importResult,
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
					onSpectate = { server, target -> join(server, target) },
				)

				LobbyTab.Admin -> androidx.compose.runtime.key(adminRequest?.id) {
					AdminWorkspace(
						onExit = { tabName = LobbyTab.Servers.name },
						initialAddress = adminAddress,
						onViewLive = { address, token -> onViewLive(address, token, settings) },
					)
				}

				LobbyTab.Demos -> androidx.compose.runtime.key(openDemos) {
					DemoScreen(demoImportError) { onPlayDemo(it, settings) }
				}

				LobbyTab.Settings -> SettingsScreen(
					settings = settings,
					active = currentTab == tab,
					aboutRequest = aboutRequest,
					onConsumeAboutRequest = { aboutRequest = 0 },
					onSettingsChange = {
						val updated = commitSpectatorSettings(it)
						settings = updated
						settingsStore.save(updated)
					},
					onClearPings = {
						pendingPings.clear()
						pingExpiry.clear()
						measuredEndpoints.clear()
						pings.clear()
						pingGeneration++
					},
				)
			}
			}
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
