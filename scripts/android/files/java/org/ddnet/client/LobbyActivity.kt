package org.ddnet.client

import android.app.ActivityManager
import android.content.Intent
import android.os.Bundle
import android.os.Process
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Dns
import androidx.compose.material.icons.rounded.People
import androidx.compose.material.icons.rounded.Public
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.core.view.WindowCompat
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import java.util.Locale

private val LobbyColorScheme = darkColorScheme(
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
)

private enum class LobbyTab(val label: String, val icon: ImageVector) {
	Servers("服务器", Icons.Rounded.Dns),
	Friends("好友", Icons.Rounded.People),
	Community("社区", Icons.Rounded.Public),
	Settings("设置", Icons.Rounded.Tune),
}

class LobbyActivity : ComponentActivity() {
	private lateinit var settingsStore: LobbySettingsStore
	private lateinit var friendsStore: FriendsStore

	override fun onCreate(savedInstanceState: Bundle?) {
		super.onCreate(savedInstanceState)
		requestHighRefreshRate()
		settingsStore = LobbySettingsStore(this)
		friendsStore = FriendsStore(this)
		WindowCompat.setDecorFitsSystemWindows(window, false)
		setContent {
			DdnetLobbyTheme {
				LobbyApp(settingsStore, friendsStore, ::launchSpectate)
			}
		}
	}

	private fun requestHighRefreshRate() {
		val attributes = window.attributes
		attributes.preferredRefreshRate = 120f
		window.attributes = attributes
	}

	private fun launchSpectate(server: ServerInfo, settings: LobbySettings) {
		stopStaleClientProcess()
		val commands = arrayOf(
			"gfx_fullscreen 1",
			"cl_spectate_on_join ${if(settings.autoSpectate) 1 else 0}",
			"cl_spectate_hide_touch_controls ${if(settings.hideHud) 1 else 0}",
			"connect ${server.address}",
		)
		startActivity(
			Intent(this, ClientActivity::class.java).apply {
				putExtra("extra-commands", commands)
			},
		)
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
}

@Composable
private fun DdnetLobbyTheme(content: @Composable () -> Unit) {
	MaterialTheme(colorScheme = LobbyColorScheme, content = content)
}

@Composable
private fun LobbyApp(
	settingsStore: LobbySettingsStore,
	friendsStore: FriendsStore,
	onSpectate: (ServerInfo, LobbySettings) -> Unit,
) {
	var settings by remember { mutableStateOf(settingsStore.load()) }
	var friends by remember { mutableStateOf(friendsStore.load()) }
	var tabName by rememberSaveable { mutableStateOf(LobbyTab.Servers.name) }
	var query by rememberSaveable { mutableStateOf("") }
	var selectedCommunity by rememberSaveable { mutableStateOf("all") }
	var reloadToken by remember { mutableIntStateOf(0) }
	var state by remember { mutableStateOf<LobbyState>(LobbyState.Loading) }
	val pings = remember { mutableStateMapOf<String, Int?>() }

	LaunchedEffect(reloadToken) {
		state = LobbyState.Loading
		pings.clear()
		state = try {
			LobbyState.Ready(LobbyRepository.load())
		} catch(exception: Exception) {
			LobbyState.Error(exception.message ?: "无法连接 DDNet 主服务器")
		}
	}

	val currentTab = LobbyTab.valueOf(tabName)
	val snapshot = (state as? LobbyState.Ready)?.snapshot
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
	val pingSnapshot = pings.toMap()
	val displayed = if(settings.sortByPing) {
		filtered.sortedWith(
			compareBy<ServerInfo> { pingSnapshot[it.address] ?: Int.MAX_VALUE }
				.thenByDescending { it.players },
		)
	} else {
		filtered
	}

	LaunchedEffect(snapshot, query, selectedCommunity, settings.onlyNonEmpty) {
		val addresses = filtered.take(80).map { it.address }
		addresses.chunked(12).forEach { chunk ->
			coroutineScope {
				chunk.map { address ->
					async {
						if(!pings.containsKey(address)) {
							pings[address] = ServerPing.ping(address)
						}
					}
				}.awaitAll()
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

	val onlineMap = remember(snapshot) { buildOnlineMap(snapshot?.servers.orEmpty()) }

	Scaffold(
		containerColor = MaterialTheme.colorScheme.background,
		bottomBar = {
			NavigationBar(containerColor = MaterialTheme.colorScheme.surface) {
				LobbyTab.entries.forEach { tab ->
					NavigationBarItem(
						selected = currentTab == tab,
						onClick = { tabName = tab.name },
						icon = { Icon(tab.icon, contentDescription = tab.label) },
						label = { Text(tab.label) },
					)
				}
			}
		},
	) { innerPadding ->
		Box(
			modifier = Modifier
				.fillMaxSize()
				.padding(innerPadding),
		) {
			when(currentTab) {
				LobbyTab.Servers -> ServersScreen(
					state = state,
					servers = displayed,
					communities = snapshot?.communities.orEmpty(),
					query = query,
					onQueryChange = { query = it },
					selectedCommunity = selectedCommunity,
					onSelectCommunity = { selectedCommunity = it },
					onlyNonEmpty = settings.onlyNonEmpty,
					onToggleOnlyNonEmpty = {
						settings = settings.copy(onlyNonEmpty = !settings.onlyNonEmpty)
						settingsStore.save(settings)
					},
					pings = pingSnapshot,
					onRefresh = { reloadToken++ },
					onSpectate = { onSpectate(it, settings) },
				)

				LobbyTab.Friends -> FriendsScreen(
					friends = friends,
					onlineMap = onlineMap,
					onAddFriend = { name ->
						val trimmed = name.trim()
						if(trimmed.isNotEmpty()) {
							friends = friends + trimmed
							friendsStore.save(friends)
						}
					},
					onRemoveFriend = { name ->
						friends = friends - name
						friendsStore.save(friends)
					},
					onSpectate = { onSpectate(it, settings) },
				)

				LobbyTab.Community -> CommunityScreen(
					communities = snapshot?.communities.orEmpty(),
					onOpenCommunity = { id ->
						selectedCommunity = id
						tabName = LobbyTab.Servers.name
					},
				)

				LobbyTab.Settings -> SettingsScreen(
					settings = settings,
					friendCount = friends.size,
					onSettingsChange = {
						settings = it
						settingsStore.save(it)
					},
					onClearPings = { pings.clear() },
					onClearFriends = {
						friends = emptySet()
						friendsStore.save(friends)
					},
				)
			}
		}
	}
}

private fun buildOnlineMap(servers: List<ServerInfo>): Map<String, List<ServerInfo>> {
	val result = HashMap<String, MutableList<ServerInfo>>()
	for(server in servers) {
		for(name in server.clientNames.distinct()) {
			result.getOrPut(name.lowercase(Locale.ROOT)) { mutableListOf() }.add(server)
		}
	}
	return result
}
