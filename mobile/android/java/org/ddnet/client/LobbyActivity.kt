package org.ddnet.client

import android.app.ActivityManager
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Process
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.List
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MaterialExpressiveTheme
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.MotionScheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Shapes
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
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
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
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
	Community("社区", Icons.Filled.Info),
	Demos("回放", Icons.Filled.PlayArrow),
	Settings("设置", Icons.Filled.Settings),
}

private data class LobbyAdminRequest(val id: Long, val address: String?)

class LobbyActivity : ComponentActivity() {
	private lateinit var settingsStore: LobbySettingsStore
	private lateinit var friendsStore: FriendsStore
	private lateinit var profileStore: FriendProfileStore
	private var adminRequest by mutableStateOf<LobbyAdminRequest?>(null)
	private var adminRequestId = 0L

	override fun onCreate(savedInstanceState: Bundle?) {
		super.onCreate(savedInstanceState)
		handleAdminIntent(intent)
		settingsStore = LobbySettingsStore(this)
		friendsStore = FriendsStore(this)
		profileStore = FriendProfileStore(this)
		WindowCompat.setDecorFitsSystemWindows(window, false)
		setContent {
			LobbyApp(settingsStore, friendsStore, profileStore, adminRequest, ::launchSpectate, ::launchDemo)
		}
	}

	override fun onNewIntent(intent: Intent) {
		super.onNewIntent(intent)
		setIntent(intent)
		handleAdminIntent(intent)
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

	private fun launchSession(server: String?, target: ServerClient?, demo: String?, settings: LobbySettings) {
		stopStaleClientProcess()
		val spectator = SpectatorNative.settingsSnapshot()
		val frameRate = spectator.frameRate.takeIf { it > 0 } ?: supportedRefreshRates(this).first()
		val skinUrl = settings.skinUrl.takeIf {
			settings.skinSource != SkinSourceMode.CUSTOM ||
				it.startsWith("https://") || it.startsWith("http://")
		} ?: "https://skins.ddnet.org/skin/"
		val languageFile = settings.language.languageFile()
		startActivity(ClientSession.intent(this, server, target?.name, target?.clan, demo, frameRate,
			spectator.autoSpectate, spectator.hideHud, settings.playerName, settings.playerClan,
			settings.skinSource.ordinal, skinUrl, spectator.vsync, languageFile))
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
private fun DdnetLobbyTheme(
	themeMode: ThemeMode,
	dynamicColor: Boolean,
	content: @Composable () -> Unit,
) {
	val context = LocalContext.current
	val dark = when(themeMode) {
		ThemeMode.SYSTEM -> isSystemInDarkTheme()
		ThemeMode.LIGHT -> false
		ThemeMode.DARK -> true
	}
	val colorScheme = when {
		dynamicColor && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S ->
			if(dark) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
		dark -> LobbyDarkColorScheme
		else -> LobbyLightColorScheme
	}
	MaterialExpressiveTheme(colorScheme = colorScheme, shapes = LobbyExpressiveShapes, motionScheme = MotionScheme.expressive(), content = content)
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun LobbyApp(
	settingsStore: LobbySettingsStore,
	friendsStore: FriendsStore,
	profileStore: FriendProfileStore,
	adminRequest: LobbyAdminRequest?,
	onSpectate: (ServerInfo, ServerClient?, LobbySettings) -> Unit,
	onPlayDemo: (java.io.File, LobbySettings) -> Unit,
) {
	var settings by remember { mutableStateOf(settingsStore.load()) }
	var friends by remember { mutableStateOf(friendsStore.load()) }
	var profiles by remember { mutableStateOf(profileStore.load()) }
	var tabName by rememberSaveable { mutableStateOf(LobbyTab.Servers.name) }
	var adminOpen by rememberSaveable { mutableStateOf(false) }
	var adminAddress by rememberSaveable { mutableStateOf<String?>(null) }
	var query by rememberSaveable { mutableStateOf("") }
	var selectedCommunity by rememberSaveable { mutableStateOf("all") }
	var reloadToken by remember { mutableIntStateOf(0) }
	var state by remember { mutableStateOf<LobbyState>(LobbyState.Loading) }
	var refreshing by remember { mutableStateOf(false) }
	var refreshError by remember { mutableStateOf<String?>(null) }
	var pingGeneration by remember { mutableIntStateOf(0) }
	val pings = remember { mutableStateMapOf<String, Int?>() }
	val context = LocalContext.current
	val scope = rememberCoroutineScope()
	val pageState = rememberSaveableStateHolder()
	var importResult by rememberSaveable { mutableStateOf("") }
	var importing by remember { mutableStateOf(false) }
	LaunchedEffect(adminRequest) {
		val request = adminRequest ?: return@LaunchedEffect
		adminAddress = request.address
		adminOpen = true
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
	val refreshRates = remember(context) { supportedRefreshRates(context) }
	val frameRate = settings.frameRate.takeIf { it in refreshRates } ?: refreshRates.first()

	LaunchedEffect(frameRate) {
		if(settings.frameRate != frameRate) {
			val updated = commitSpectatorSettings(settings.copy(frameRate = frameRate))
			settings = updated
			settingsStore.save(updated)
		}
	}

	LaunchedEffect(reloadToken) {
		refreshing = true
		refreshError = null
		if(state is LobbyState.Error) state = LobbyState.Loading
		try {
			state = LobbyState.Ready(LobbyRepository.load())
		} catch(exception: CancellationException) {
			throw exception
		} catch(exception: Exception) {
			val message = exception.message ?: "无法连接 DDNet 主服务器"
			if(state is LobbyState.Ready) refreshError = message else state = LobbyState.Error(message)
		} finally {
			refreshing = false
		}
	}

	val currentTab = LobbyTab.valueOf(tabName)
	val snapshot = (state as? LobbyState.Ready)?.snapshot
	val communitiesById = remember(snapshot) { snapshot?.communities.orEmpty().associateBy { it.id } }
	val filtered = remember(snapshot, query, selectedCommunity, settings.onlyNonEmpty) {
		val normalizedQuery = query.trim().lowercase(Locale.ROOT)
		snapshot?.servers.orEmpty().filter { server ->
			(!settings.onlyNonEmpty || server.players > 0) &&
				(selectedCommunity == "all" || server.communityId == selectedCommunity) &&
				(
					normalizedQuery.isEmpty() ||
						server.name.lowercase(Locale.ROOT).contains(normalizedQuery) ||
						server.mapName.lowercase(Locale.ROOT).contains(normalizedQuery)
					)
		}
	}
	val displayed by remember(filtered, settings.sortByPing) {
		derivedStateOf {
			if(settings.sortByPing) {
				filtered.sortedWith(
					compareBy<ServerInfo> { pings[it.address] ?: Int.MAX_VALUE }
						.thenByDescending { it.players },
				)
			} else {
				filtered
			}
		}
	}

	LaunchedEffect(snapshot) {
		if(snapshot != null && selectedCommunity != "all" &&
			snapshot.communities.none { it.id == selectedCommunity }
		) {
			selectedCommunity = "all"
		}
	}

	val presenceMap = remember(snapshot, friends) { buildPresenceMap(snapshot?.servers.orEmpty(), friends) }
	val pingAddresses = remember(currentTab, presenceMap, filtered) {
		when(currentTab) {
			LobbyTab.Servers -> filtered.take(80).map { it.address }
			LobbyTab.Friends -> presenceMap.values.flatten().map { it.server.address }.distinct()
			else -> emptyList()
		}
	}

	LaunchedEffect(pingAddresses, pingGeneration) {
		pingAddresses.filterNot(pings::containsKey).chunked(12).forEach { chunk ->
			coroutineScope {
				chunk.map { address -> async { address to ServerPing.ping(address) } }.awaitAll()
			}.forEach { (address, ping) -> pings[address] = ping }
		}
	}

	val lifecycle = LocalLifecycleOwner.current.lifecycle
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
						val profile = DdStatsClient.fetch(name)
							?: FriendProfile(
								name,
								fetchedAt = System.currentTimeMillis() - PROFILE_TTL_MS + PROFILE_RETRY_MS,
							)
						name.lowercase(Locale.ROOT) to profile
					}
				}.awaitAll()
			}.forEach { (key, profile) -> updates[key] = profile }
		}
		if(updates.isNotEmpty()) {
			profiles = profiles + updates
			profileStore.save(profiles)
		}
	}

	DdnetLobbyTheme(settings.themeMode, settings.dynamicColor) {
		if(adminOpen) {
			AdminWorkspace(
				onExit = {
					adminOpen = false
					adminAddress = null
				},
				initialAddress = adminAddress,
			)
			return@DdnetLobbyTheme
		}
		Scaffold(
		containerColor = MaterialTheme.colorScheme.background,
		bottomBar = {
			NavigationBar(containerColor = MaterialTheme.colorScheme.surfaceContainer) {
				LobbyTab.entries.forEach { tab ->
					NavigationBarItem(
						selected = currentTab == tab,
						onClick = { tabName = tab.name },
						icon = { Icon(tab.icon, contentDescription = null) },
						label = { Text(tab.label) },
					)
				}
			}
		},
	) { innerPadding ->
		val motion = MaterialTheme.motionScheme
		AnimatedContent(
			targetState = currentTab,
			transitionSpec = {
				val direction = if(targetState.ordinal > initialState.ordinal) 1 else -1
				(fadeIn(motion.defaultEffectsSpec()) +
					slideInHorizontally(motion.fastSpatialSpec()) { direction * (it / 10) }) togetherWith
					(fadeOut(motion.fastEffectsSpec()) +
						slideOutHorizontally(motion.fastSpatialSpec()) { -direction * (it / 14) })
			},
			label = "Lobby tab",
			modifier = Modifier
				.fillMaxSize()
				.padding(innerPadding)
				.clipToBounds(),
		) { tab ->
			pageState.SaveableStateProvider(tab.name) {
			when(tab) {
				LobbyTab.Servers -> ServersScreen(
					state = state,
					refreshing = refreshing,
					refreshError = refreshError,
					servers = displayed,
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
					onRefresh = { reloadToken++ },
					onSpectate = { onSpectate(it, null, settings) },
					onManage = { server ->
						adminAddress = server.address
						adminOpen = true
					},
				)

				LobbyTab.Friends -> FriendsScreen(
					friends = friends,
					importing = importing,
					importResult = importResult,
					onImport = { importFriends.launch(arrayOf("*/*")) },
					presenceMap = presenceMap,
					presenceKnown = snapshot != null,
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
					onSpectate = { server, target -> onSpectate(server, target, settings) },
				)

				LobbyTab.Community -> CommunityScreen(
					state = state,
					communities = snapshot?.communities.orEmpty(),
					onRetry = { reloadToken++ },
					onOpenCommunity = { id ->
						selectedCommunity = id
						query = ""
						tabName = LobbyTab.Servers.name
					},
				)

				LobbyTab.Demos -> DemoScreen { onPlayDemo(it, settings) }

				LobbyTab.Settings -> SettingsScreen(
					settings = settings,
					onOpenAdmin = {
						adminAddress = null
						adminOpen = true
					},
					friendCount = friends.size,
					refreshRates = refreshRates,
					frameRate = frameRate,
					onSettingsChange = {
						val updated = commitSpectatorSettings(it)
						settings = updated
						settingsStore.save(updated)
					},
					onClearPings = {
						pings.clear()
						pingGeneration++
					},
					onClearFriends = {
						friends = emptyList()
						friendsStore.save(friends)
					},
				)
			}
			}
		}
		}
	}
}

private const val PROFILE_TTL_MS = 24L * 60L * 60L * 1000L
private const val PROFILE_RETRY_MS = 30L * 60L * 1000L

private fun commitSpectatorSettings(settings: LobbySettings): LobbySettings {
	val spectator = SpectatorNative.commitSettings(
		settings.frameRate,
		settings.autoSpectate,
		settings.hideHud,
		settings.vsync,
	)
	return settings.copy(
		frameRate = spectator.frameRate,
		autoSpectate = spectator.autoSpectate,
		hideHud = spectator.hideHud,
		vsync = spectator.vsync,
	)
}

private fun buildPresenceMap(servers: List<ServerInfo>, friends: List<FriendEntry>): Map<String, List<FriendPresence>> {
	val byName = friends.filter { it.name.isNotEmpty() }.groupBy { it.name.lowercase(Locale.ROOT) }
	val byClan = friends.filter { it.name.isEmpty() }.groupBy { it.clan.lowercase(Locale.ROOT) }
	val result = HashMap<String, MutableList<FriendPresence>>()
	for(server in servers) {
		val seen = HashSet<String>()
		for(client in server.clients) {
			val name = client.name.lowercase(Locale.ROOT)
			val clan = client.clan.lowercase(Locale.ROOT)
			for(friend in byName[name].orEmpty() + byClan[clan].orEmpty()) {
				if(friend.matches(client) && seen.add("${friend.key}\u0000$name\u0000$clan")) {
					result.getOrPut(friend.key) { mutableListOf() }.add(FriendPresence(server, client))
				}
			}
		}
	}
	return result
}
