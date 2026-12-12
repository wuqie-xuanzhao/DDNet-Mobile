package org.ddnet.client

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.List
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.RadioButton
import androidx.compose.material3.SmallFloatingActionButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.runtime.rememberCoroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Star
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.structuralEqualityPolicy
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.platform.LocalContext
import android.content.ClipData
import android.content.ClipboardManager
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import java.util.Locale
import kotlin.math.roundToInt

private val PingGood = Color(0xFF6BBF8A)


@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ServersScreen(
	state: LobbyState,
	frameMetrics: LobbyFrameMetrics?,
	active: Boolean,
	listState: LazyListState,
	refreshing: Boolean,
	refreshError: String?,
	servers: List<ServerInfo>,
	allServers: List<ServerInfo>,
	populationSort: Boolean,
	reverseSort: Boolean,
	communities: Map<String, CommunityInfo>,
	query: String,
	onQueryChange: (String) -> Unit,
	selectedCommunity: String,
	onSelectCommunity: (String) -> Unit,
	onlyNonEmpty: Boolean,
	onToggleOnlyNonEmpty: () -> Unit,
	pings: Map<String, Int?>,
	onRefresh: () -> Unit,
	onSpectate: (ServerInfo) -> Unit,
	sortByPing: Boolean,
	onSort: (population: Boolean?, reverse: Boolean) -> Unit,
	favorites: List<ServerBookmark>,
	recent: List<ServerBookmark>,
	onBookmark: (ServerBookmark) -> Unit,
	onFavorite: (ServerInfo) -> Unit,
	onRemoveFavorite: (ServerBookmark) -> Unit,
) {
	var direct by rememberSaveable { mutableStateOf(false) }
	var address by rememberSaveable { mutableStateOf("") }
	var shortcuts by rememberSaveable { mutableStateOf<String?>(null) }
	var filtersOpen by rememberSaveable { mutableStateOf(false) }
	var searching by rememberSaveable { mutableStateOf(false) }
	var sortMenuOpen by remember { mutableStateOf(false) }
	val showBackToTop by remember(listState) { derivedStateOf { listState.firstVisibleItemIndex >= 5 } }
	LaunchedEffect(listState, frameMetrics, active) {
		if(frameMetrics != null && active) {
			snapshotFlow { listState.isScrollInProgress }.collect(frameMetrics::setServerScrolling)
		}
	}
	val scope = rememberCoroutineScope()
	val favoritesByAddress = remember(favorites) { favorites.associateBy { it.key } }
	val serversByAddress = remember(allServers) { allServers.associateBy { it.address } }
	val bookmarks = when(shortcuts) {
		"收藏" -> favorites
		"最近观战" -> recent
		else -> null
	}
	val rows = remember(bookmarks, servers, serversByAddress, query) {
		bookmarks?.filter { bookmark ->
			// 收藏/最近是壳层本地列表：已在服务器列表中的条目随主列表筛选，
			// 不在列表中的本地书签仅按本地收藏名过滤（不复刻服务器搜索语义）。
			bookmark.name.contains(query.trim(), true) ||
				(serversByAddress[bookmark.key]?.mapName?.contains(query.trim(), true) == true)
		}?.map { bookmark ->
			serversByAddress[bookmark.key] ?: ServerInfo(
				address = bookmark.key, name = bookmark.name, mapName = "", gameType = "",
				communityId = "", location = "", players = 0, maxPlayers = 0,
				clients = emptyList(), connectAddress = bookmark.address,
			)
		} ?: servers
	}
	val totals = remember(allServers) { allServers.sumOf { it.players } to allServers.sumOf { it.maxPlayers } }
	BackHandler(enabled = active && searching) { searching = false; onQueryChange("") }
	LaunchedEffect(shortcuts) { listState.scrollToItem(0) }
	Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
		Column(Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp, top = 6.dp, bottom = 4.dp)) {
			Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
				Text("服务器", Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
				IconButton(onClick = { searching = !searching; if(!searching) onQueryChange("") }) {
					Icon(if(searching) Icons.Filled.Close else Icons.Filled.Search, if(searching) "关闭搜索" else "搜索")
				}
				IconButton(onClick = { direct = true }) { Icon(Icons.Filled.Add, "手动直连") }
				IconButton(onClick = onRefresh, enabled = !refreshing) { Icon(Icons.Filled.Refresh, "刷新") }
			}
			Text("${allServers.size} 个服务器 · ${totals.first}/${totals.second} 在线",
				style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
		}
		if(active && searching) {
			val focus = remember { FocusRequester() }
			val keyboard = LocalSoftwareKeyboardController.current
			LaunchedEffect(Unit) { focus.requestFocus(); keyboard?.show() }
			LobbySearchField(query, onQueryChange, "搜索服务器或地图", Modifier.focusRequester(focus))
		}
		Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
			Row(Modifier.weight(1f).horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
				for(label in listOf("收藏", "最近观战")) {
					FilterChip(shortcuts == label, { shortcuts = if(shortcuts == label) null else label }, { Text(label) })
				}
			}
			Box {
				val hasSort = shortcuts == null && (populationSort || sortByPing)
				val ascending = if(populationSort) reverseSort else !reverseSort
				TextButton(onClick = { sortMenuOpen = true }) {
					Text(when {
						!hasSort -> "排序"
						populationSort -> "人数与延迟"
						else -> "延迟"
					}, maxLines = 1, overflow = TextOverflow.Ellipsis)
					Icon(
						when {
							!hasSort -> Icons.Filled.ArrowDropDown
							ascending -> Icons.Filled.KeyboardArrowUp
							else -> Icons.Filled.KeyboardArrowDown
						},
						if(!hasSort) null else if(ascending) "升序" else "降序",
						Modifier.size(16.dp),
					)
				}
				DropdownMenu(active && sortMenuOpen, onDismissRequest = { sortMenuOpen = false }) {
					for((population, reverse, label) in listOf(
						Triple(null, false, "默认顺序"),
						Triple(false, false, "延迟从低到高"),
						Triple(false, true, "延迟从高到低"),
						Triple(true, false, "人数与延迟 · 低延迟优先，同档人数多优先"),
						Triple(true, true, "人数与延迟 · 反向排列"),
					)) {
						DropdownMenuItem(text = { Text(label) }, onClick = {
							sortMenuOpen = false
							shortcuts = null
							onSort(population, reverse)
							listState.requestScrollToItem(0)
						})
					}
				}
			}
			IconButton(onClick = { filtersOpen = true }) { Icon(Icons.Filled.List, "全部筛选") }
		}
		if(active && filtersOpen) {
			ModalBottomSheet(onDismissRequest = { filtersOpen = false }) {
				Text("全部筛选", Modifier.padding(horizontal = 20.dp), style = MaterialTheme.typography.titleLarge)
				ListItem(headlineContent = { Text("仅看有人") }, trailingContent = {
					Switch(onlyNonEmpty, onCheckedChange = { onToggleOnlyNonEmpty() })
				})
				HorizontalDivider()
				LazyColumn(Modifier.heightIn(max = 400.dp), contentPadding = PaddingValues(bottom = 16.dp)) {
					item { CommunityFilterRow("全部社区", selectedCommunity == "all") { onSelectCommunity("all"); shortcuts = null; filtersOpen = false } }
					items(communities.values.toList(), key = { it.id }) { community ->
						CommunityFilterRow(community.name, selectedCommunity == community.id) {
							onSelectCommunity(community.id); shortcuts = null; filtersOpen = false
						}
					}
				}
			}
		}
		if(active && direct) {
			val normalized = normalizeServerAddress(address)
			AlertDialog(
				onDismissRequest = { direct = false },
				title = { Text("手动直连") },
				text = {
					OutlinedTextField(address, { address = it.take(512) }, label = { Text("IP 或域名:端口") }, singleLine = true)
				},
				confirmButton = {
					TextButton(enabled = normalized != null, onClick = {
						val endpoint = normalized ?: return@TextButton
						direct = false
						onBookmark(ServerBookmark(endpoint, endpoint.substringAfter("://")))
					}) { Text("连接") }
				},
				dismissButton = { TextButton(onClick = { direct = false }) { Text("取消") } },
			)
		}
		if(state is LobbyState.Ready) {
			Box(Modifier.fillMaxWidth().height(4.dp)) {
				if(refreshing) LinearProgressIndicator(Modifier.fillMaxWidth())
			}
			if(refreshError != null) {
				Text("显示上次服务器列表 · $refreshError", Modifier.padding(horizontal = 20.dp, vertical = 4.dp),
					style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
			} else if(state.cached) {
				Text("显示上次服务器列表", Modifier.padding(horizontal = 20.dp, vertical = 4.dp),
					style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
			}
		}
		Box(Modifier.weight(1f)) {
			when {
				bookmarks == null && state is LobbyState.Loading -> LoadingState()
				bookmarks == null && state is LobbyState.Error -> ErrorState(state.message, onRefresh)
				rows.isEmpty() -> EmptyState(shortcuts?.let { "暂无${it}记录" } ?: "没有符合条件的服务器", "")
				else -> LazyColumn(
					state = listState,
					contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 24.dp),
					verticalArrangement = Arrangement.spacedBy(6.dp),
					modifier = Modifier.fillMaxSize(),
				) {
					items(rows, key = { it.address }, contentType = { "server" }) { server ->
						val stored = favoritesByAddress[server.address]
						ServerCard(server,
							onSpectate = { onSpectate(server) }, favorite = stored != null,
							onFavorite = { if(stored != null) onRemoveFavorite(stored) else onFavorite(server) })
					}
				}
			}
			if(showBackToTop) {
				SmallFloatingActionButton(onClick = { scope.launch { listState.scrollToItem(0) } },
					modifier = Modifier.align(Alignment.BottomEnd).padding(16.dp)) {
					Icon(Icons.Filled.KeyboardArrowUp, "回到顶部")
				}
			}
		}
	}
}

@Composable
private fun CommunityFilterRow(title: String, selected: Boolean, onClick: () -> Unit) {
	ListItem(headlineContent = { Text(title) }, modifier = Modifier.selectable(selected, role = Role.RadioButton, onClick = onClick),
		trailingContent = { RadioButton(selected, onClick = null) })
}

@Composable
internal fun ScreenHeader(title: String, subtitle: String? = null, action: (@Composable () -> Unit)? = null) {
	Row(
		modifier = Modifier
			.fillMaxWidth()
			.padding(start = 20.dp, end = 12.dp, top = 12.dp, bottom = 10.dp),
		verticalAlignment = Alignment.CenterVertically,
	) {
		Column(modifier = Modifier.weight(1f)) {
			Text(title, style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.SemiBold)
			if(subtitle != null) {
				Spacer(Modifier.height(2.dp))
				Text(subtitle, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
			}
		}
		action?.invoke()
	}
}

// 二级页统一顶栏：左上角返回箭头 + 页面标题（M3 TopAppBar 简化形）。
@Composable
internal fun BackTitleHeader(title: String, onBack: () -> Unit) {
	Row(
		modifier = Modifier.fillMaxWidth().padding(horizontal = 8.dp).heightIn(min = 56.dp),
		verticalAlignment = Alignment.CenterVertically,
	) {
		IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回") }
		Text(title, style = MaterialTheme.typography.titleLarge)
	}
}

@Composable
private fun LobbySearchField(query: String, onQueryChange: (String) -> Unit, label: String, modifier: Modifier = Modifier) {
	OutlinedTextField(
		value = query,
		onValueChange = onQueryChange,
		label = { Text(label) },
		leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null) },
		trailingIcon = {
			if(query.isNotEmpty()) {
				IconButton(onClick = { onQueryChange("") }) {
					Icon(Icons.Filled.Close, contentDescription = "清空搜索")
				}
			}
		},
		singleLine = true,
		shape = RoundedCornerShape(28.dp),
		keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
		modifier = modifier
			.fillMaxWidth()
			.padding(horizontal = 16.dp, vertical = 8.dp),
	)
}

private val ChinaServerName = Regex("""^DDNet\s+CHN\s*(\d+)\s+(.+?)\s+[-–—]\s+.+$""", RegexOption.IGNORE_CASE)

internal fun ServerInfo.displayName(): String {
	val match = name.takeIf { it.startsWith("DDNet CHN", ignoreCase = true) }
		?.let(ChinaServerName::matchEntire) ?: return name
	return "CHN ${match.groupValues[1]} ${match.groupValues[2]}"
}

@Composable
private fun ServerCard(
	server: ServerInfo,
	onSpectate: () -> Unit,
	favorite: Boolean,
	onFavorite: () -> Unit,
) {
		Row(
			Modifier.fillMaxWidth().clip(MaterialTheme.shapes.medium)
				.background(MaterialTheme.colorScheme.surfaceContainerLow).clickable(onClick = onSpectate)
				.padding(start = 14.dp, end = 10.dp, bottom = 10.dp),
			verticalAlignment = Alignment.CenterVertically,
		) {
			Column(Modifier.weight(1f)) {
				Text(remember(server.name) { server.displayName() }, style = MaterialTheme.typography.titleMedium,
					maxLines = 2, overflow = TextOverflow.Ellipsis)
				Row(Modifier.fillMaxWidth().padding(end = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
					Text(server.mapName.ifBlank { server.connectAddress.substringAfter("://") }, Modifier.weight(1f),
						style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
						maxLines = 1, overflow = TextOverflow.Ellipsis)
					server.mapDifficulty?.let { difficulty ->
						Text(difficulty.label, style = MaterialTheme.typography.labelMedium,
							color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
					}
				}
			}
			Column(horizontalAlignment = Alignment.End) {
				IconButton(onClick = onFavorite) {
					Icon(Icons.Filled.Star, if(favorite) "取消收藏" else "收藏",
						tint = if(favorite) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outline)
				}
				Text(if(server.pingMs >= 0) "${server.pingMs} ms" else if(server.pingMs == -1) "无响应" else "— ms",
					style = MaterialTheme.typography.labelMedium)
				Text(if(server.maxPlayers > 0) "${server.players}/${server.maxPlayers}" else "—",
					style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
			}
		}
}

@Composable
private fun PingBadge(pingMs: Int) {
	Text(if(pingMs >= 0) "$pingMs ms" else if(pingMs == -1) "无响应" else "— ms",
		style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

private enum class FriendFilter(val label: String) {
	All("全部"),
	Online("在线"),
	Offline("离线"),
}

@Composable
fun FriendsScreen(
	friendGroups: List<LobbyFriendGroupView>,
	friendSearch: String,
	onFriendSearchChange: (String) -> Unit,
	friendFilterName: String,
	onFriendFilterChange: (String) -> Unit,
	onlineCount: Int,
	friends: List<FriendEntry>,
	importing: Boolean,
	importResult: String,
	onImport: () -> Unit,
	presenceMap: Map<String, List<FriendPresence>>,
	presenceKnown: Boolean,
	profiles: Map<String, FriendProfile>,
	pings: Map<String, Int?>,
	onAddFriend: (String) -> Unit,
	onRemoveFriend: (String) -> Unit,
	onTogglePin: (String) -> Unit,
	onSpectate: (ServerInfo, ServerClient?) -> Unit,
	servers: List<ServerInfo>,
	onClearFriends: () -> Unit,
) {
	var newFriend by rememberSaveable { mutableStateOf("") }
	var addError by rememberSaveable { mutableStateOf("") }
	var adding by rememberSaveable { mutableStateOf(false) }
	var confirmClear by rememberSaveable { mutableStateOf(false) }
	val search = friendSearch
	val filterName = friendFilterName
	val filter = FriendFilter.valueOf(filterName)
	val query = search.trim()
	val matches by produceState(emptyList<FriendPresence>(), servers, query) {
		value = emptyList()
		if(query.isNotEmpty()) {
			value = withContext(Dispatchers.Default) {
				servers.asSequence().flatMap { server ->
					server.clients.asSequence().filter { it.name.contains(query, ignoreCase = true) }
						.map { FriendPresence(server, it) }
				}.distinctBy { it.server.address to it.client.name }.take(40).toList()
			}
		}
	}
	var profileSearching by remember(query) { mutableStateOf(query.isNotBlank()) }
	var profileMatch by remember(query) { mutableStateOf<FriendProfile?>(null) }
	var officialMatch by remember(query) { mutableStateOf<FriendProfile?>(null) }
	var officialLookupFailed by remember(query) { mutableStateOf(false) }
	var statsLookupFailed by remember(query) { mutableStateOf(false) }
	var lookupAttempt by remember(query) { mutableIntStateOf(0) }
	LaunchedEffect(query, lookupAttempt) {
		if(query.isBlank()) return@LaunchedEffect
		profileSearching = true
		officialLookupFailed = false
		statsLookupFailed = false
		try {
			delay(400)
			kotlinx.coroutines.coroutineScope {
				launch {
					try {
						SpectatorNative.lookupPlayer(query)?.let { officialMatch = FriendProfile(it) }
					} catch(exception: java.io.IOException) {
						officialLookupFailed = true
					}
				}
				try {
					profileMatch = DdStatsClient.lookup(query)
				} catch(exception: java.io.IOException) {
					statsLookupFailed = true
				}
			}
		} finally {
			profileSearching = false
		}
	}
	val offlineMatch = (profileMatch ?: officialMatch)?.takeUnless { profile -> matches.any { it.client.name.equals(profile.name, true) } }
	// 筛选、分组与组内排序全部由 C++ 大厅视图给出（friendGroups），此处只渲染。
	val groupEntries = friendGroups.map { group ->
		val title = when(group.key) {
			"pinned" -> "置顶"
			"online" -> "在线"
			"offline" -> "离线"
			else -> "待同步"
		}
		title to group.friends.map { FriendEntry(name = it.name, clan = it.clan, pinned = it.pinned) }
	}

	Column(
		modifier = Modifier
			.fillMaxSize()
			.background(MaterialTheme.colorScheme.background),
	) {
		val summary = if(presenceKnown) "$onlineCount 位在线" else "在线状态待同步"
		ScreenHeader("好友", "${friends.size} 位好友 · $summary") {
			TextButton(onClick = onImport, enabled = !importing) { Text(if(importing) "导入中" else "导入 CFG") }
			IconButton(onClick = { adding = true }) {
				Icon(Icons.Filled.Add, contentDescription = "添加好友")
			}
		}
		if(importResult.isNotEmpty()) {
			Text(importResult, modifier = Modifier.padding(horizontal = 16.dp), style = MaterialTheme.typography.bodySmall)
		}
		LobbySearchField(search, onFriendSearchChange, "搜索玩家名 / ID")
		if(friends.isNotEmpty()) {
			SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp)) {
				FriendFilter.entries.forEachIndexed { index, option ->
					SegmentedButton(
						selected = filter == option,
						onClick = { onFriendFilterChange(option.name) },
						enabled = presenceKnown || option == FriendFilter.All,
						shape = SegmentedButtonDefaults.itemShape(index, FriendFilter.entries.size),
						label = { Text(option.label, maxLines = 1, overflow = TextOverflow.Ellipsis) },
					)
				}
			}
			TextButton(onClick = { confirmClear = true }, modifier = Modifier.padding(horizontal = 16.dp)) { Text("清除好友") }
		}
		if(confirmClear) {
			AlertDialog(
				onDismissRequest = { confirmClear = false },
				title = { Text("清除全部好友？") },
				confirmButton = { TextButton(onClick = { confirmClear = false; onClearFriends() }) { Text("清除") } },
				dismissButton = { TextButton(onClick = { confirmClear = false }) { Text("取消") } },
			)
		}
		if(adding) {
			val dismiss = {
				adding = false
				newFriend = ""
				addError = ""
			}
			AlertDialog(
				onDismissRequest = dismiss,
				title = { Text("添加好友") },
				text = {
					OutlinedTextField(
						value = newFriend,
						onValueChange = {
							newFriend = it
							addError = ""
						},
						label = { Text("好友 ID") },
						singleLine = true,
						isError = addError.isNotEmpty(),
						supportingText = if(addError.isNotEmpty()) ({ Text(addError) }) else null,
						modifier = Modifier.fillMaxWidth(),
					)
				},
				confirmButton = {
					TextButton(enabled = newFriend.isNotBlank(), onClick = {
						val name = newFriend.trim()
						if(friends.any { it.key == FriendEntry(name).key }) {
							addError = "该好友已在列表中"
						} else {
							onAddFriend(name)
							dismiss()
						}
					}) { Text("添加") }
				},
				dismissButton = { TextButton(onClick = dismiss) { Text("取消") } },
			)
		}
		if(groupEntries.all { it.second.isEmpty() } && matches.isEmpty() && offlineMatch == null && profileSearching) {
			Box(modifier = Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
				Text("正在查询玩家…", color = MaterialTheme.colorScheme.onSurfaceVariant)
			}
		} else if(friends.isEmpty() && query.isBlank()) {
			Box(modifier = Modifier.weight(1f)) {
				EmptyState("还没有好友", "添加好友或导入 PC 上的 CFG 文件。")
			}
		} else if(groupEntries.all { it.second.isEmpty() } && matches.isEmpty() && offlineMatch == null) {
			Box(modifier = Modifier.weight(1f)) {
				if(officialLookupFailed || statsLookupFailed) ErrorState("部分玩家档案来源暂时不可用") { lookupAttempt++ }
				else EmptyState("没有匹配的好友", "换个关键词或状态筛选")
			}
		} else {
			LazyColumn(
				contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 24.dp),
				verticalArrangement = Arrangement.spacedBy(10.dp),
				modifier = Modifier.weight(1f),
			) {
				if(matches.isNotEmpty()) {
					item(key = "search-results") { LobbySectionHeader("在线玩家", matches.size) }
					items(matches, key = { "match:${it.server.address}:${it.client.name}" }) { match ->
						val added = friends.any { it.matches(match.client) }
						Row(verticalAlignment = Alignment.CenterVertically) {
							TeeAvatar(match.client.skinName, match.client.colorBody, match.client.colorFeet)
							Column(Modifier.weight(1f).padding(horizontal = 8.dp)) {
								CopyPlayerName(match.client.name)
								Text(match.server.name, maxLines = 1, overflow = TextOverflow.Ellipsis,
									style = MaterialTheme.typography.bodySmall)
							}
							TextButton(onClick = { onAddFriend(match.client.name) }, enabled = !added) {
								Text(if(added) "已添加" else "添加")
							}
							TextButton(onClick = { onSpectate(match.server, match.client) }) { Text("跟随") }
						}
					}
				}
				offlineMatch?.let { profile ->
					item(key = "offline-search-result") {
						val added = friends.any { it.name.equals(profile.name, true) && it.clan.isBlank() }
						Row(verticalAlignment = Alignment.CenterVertically) {
							TeeAvatar(profile.skinName, profile.colorBody, profile.colorFeet, offlineProfile = true)
							Column(Modifier.weight(1f).padding(horizontal = 8.dp)) {
								CopyPlayerName(profile.name)
								Text(if(profile.lastSeen.isBlank()) "已找到官方档案" else "最近在线 ${profile.lastSeen}",
									style = MaterialTheme.typography.bodySmall)
							}
							TextButton(onClick = { onAddFriend(profile.name) }, enabled = !added) {
								Text(if(added) "已添加" else "添加")
							}
						}
					}
				}
				val groups = groupEntries
				for((title, entries) in groups) {
					if(entries.isEmpty()) continue
					item(key = "header:$title") { LobbySectionHeader(title, entries.size) }
					items(entries, key = { "friend:${it.key}" }) { entry ->
						FriendCard(
							entry = entry,
							presences = presenceMap[entry.key].orEmpty(),
							presenceKnown = presenceKnown,
							profile = profiles[entry.name.lowercase(Locale.ROOT)],
							pings = pings,
							onTogglePin = { onTogglePin(entry.key) },
							onRemove = { onRemoveFriend(entry.key) },
							onSpectate = onSpectate,
						)
					}
				}
			}
		}
	}
}

@Composable
private fun CopyPlayerName(name: String, modifier: Modifier = Modifier) {
	val context = LocalContext.current
	Text(name, modifier = modifier.clickable(onClickLabel = "复制玩家 ID") {
		context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(ClipData.newPlainText("DDNet ID", name))
	}, maxLines = 1, overflow = TextOverflow.Ellipsis)
}

@Composable
internal fun LobbySectionHeader(title: String, count: Int) {
	Row(
		modifier = Modifier
			.fillMaxWidth()
			.padding(top = 6.dp, bottom = 2.dp),
		verticalAlignment = Alignment.CenterVertically,
	) {
		Text(
			text = title,
			style = MaterialTheme.typography.titleSmall,
			fontWeight = FontWeight.SemiBold,
			color = MaterialTheme.colorScheme.primary,
		)
		Spacer(Modifier.width(6.dp))
		Text(
			text = "$count",
			style = MaterialTheme.typography.labelMedium,
			color = MaterialTheme.colorScheme.onSurfaceVariant,
		)
	}
}

@Composable
private fun FriendCard(
	entry: FriendEntry,
	presences: List<FriendPresence>,
	presenceKnown: Boolean,
	profile: FriendProfile?,
	pings: Map<String, Int?>,
	onTogglePin: () -> Unit,
	onRemove: () -> Unit,
	onSpectate: (ServerInfo, ServerClient?) -> Unit,
) {
	val online = presences.isNotEmpty()
	val primary = presences.firstOrNull()
	val skinName = primary?.client?.skinName?.takeIf { it.isNotBlank() }
		?: profile?.skinName.orEmpty()
	val clan = primary?.client?.clan?.takeIf { it.isNotBlank() }
		?: profile?.clan.orEmpty()
	val lastSeen = profile?.lastSeen.orEmpty()
	val status = if(online) {
		"在线 · ${presences.size} 个服务器"
	} else if(!presenceKnown) {
		"在线状态待同步"
	} else if(lastSeen.isNotBlank()) {
		"离线 · 上次上线 $lastSeen"
	} else {
		"离线 · 暂无上线记录"
	}
	Surface(
		shape = MaterialTheme.shapes.medium,
		color = MaterialTheme.colorScheme.surfaceContainerLow,
		modifier = Modifier.fillMaxWidth(),
	) {
		Column(modifier = Modifier.padding(14.dp)) {
			Row(verticalAlignment = Alignment.CenterVertically) {
				TeeAvatar(
					skinName = skinName.ifBlank { "default" },
					colorBody = if(primary != null) primary.client.colorBody else profile?.colorBody,
					colorFeet = if(primary != null) primary.client.colorFeet else profile?.colorFeet,
					offlineProfile = !online,
				)
				Spacer(Modifier.width(10.dp))
				Column(modifier = Modifier.weight(1f)) {
					Row(verticalAlignment = Alignment.CenterVertically) {
						CopyPlayerName(entry.label, Modifier.weight(1f, fill = false))
						if(clan.isNotBlank()) {
							Spacer(Modifier.width(6.dp))
							ClanBadge(clan)
						}
					}
					Spacer(Modifier.height(2.dp))
					Text(
						text = status,
						style = MaterialTheme.typography.bodySmall,
						color = if(online) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
					)
				}
				IconButton(onClick = onTogglePin) {
					Icon(
						Icons.Filled.Star,
						contentDescription = if(entry.pinned) "取消置顶" else "置顶",
						tint = if(entry.pinned) MaterialTheme.colorScheme.primary
						else MaterialTheme.colorScheme.onSurfaceVariant,
					)
				}
				IconButton(onClick = onRemove) {
					Icon(Icons.Filled.Close, contentDescription = "移除好友")
				}
			}
			if(online) {
				// 服务器顺序由 C++ 视图按 Ping 给出，此处直接渲染。
				presences
					.forEach { presence ->
						PresenceRow(
							presence = presence,
							onSpectate = { onSpectate(presence.server, presence.client) },
						)
					}
			}
		}
	}
}

@Composable
private fun ClanBadge(clan: String) {
	Surface(color = MaterialTheme.colorScheme.primaryContainer, shape = RoundedCornerShape(6.dp)) {
		Text(
			text = "[$clan]",
			modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp),
			color = MaterialTheme.colorScheme.onPrimaryContainer,
			style = MaterialTheme.typography.labelSmall,
			maxLines = 1,
			overflow = TextOverflow.Ellipsis,
		)
	}
}

@Composable
private fun PresenceRow(
	presence: FriendPresence,
	onSpectate: () -> Unit,
) {
	Surface(
		color = MaterialTheme.colorScheme.surfaceContainerHigh,
		shape = RoundedCornerShape(12.dp),
		modifier = Modifier
			.fillMaxWidth()
			.padding(top = 6.dp),
	) {
		Row(
			modifier = Modifier.padding(start = 10.dp, end = 4.dp, top = 8.dp, bottom = 8.dp),
			verticalAlignment = Alignment.CenterVertically,
		) {
			Column(modifier = Modifier.weight(1f)) {
				Text(
					text = presence.server.name,
					style = MaterialTheme.typography.titleSmall,
					maxLines = 1,
					overflow = TextOverflow.Ellipsis,
				)
				Text(
					text = listOfNotNull(
						presence.server.mapName.ifBlank { "未知地图" },
						"${presence.server.players}/${presence.server.maxPlayers}",
						presence.client.skinName.takeIf { it.isNotBlank() }?.let { "皮肤 $it" },
						presence.client.clan.takeIf { it.isNotBlank() }?.let { "[$it]" },
						if(presence.client.afk) "AFK" else null,
					).joinToString(" · "),
					style = MaterialTheme.typography.bodySmall,
					color = MaterialTheme.colorScheme.onSurfaceVariant,
					maxLines = 1,
					overflow = TextOverflow.Ellipsis,
				)
			}
			Spacer(Modifier.width(6.dp))
			PingBadge(presence.server.pingMs)
			TextButton(
				onClick = onSpectate,
				contentPadding = PaddingValues(horizontal = 10.dp),
			) {
				Text("跟随")
			}
		}
	}
}

@Composable
internal fun TeeAvatar(
	skinName: String,
	colorBody: Int? = null,
	colorFeet: Int? = null,
	avatarSize: Dp = 46.dp,
	offlineProfile: Boolean = false,
) {
	val context = LocalContext.current
	val customColors = colorBody != null || colorFeet != null
	val placeholder = remember(context) { SkinRepository.placeholder(context) }
	val atlas by produceState(initialValue = placeholder, key1 = skinName, key2 = customColors, key3 = offlineProfile) {
		value = placeholder
		if(skinName.isNotBlank() && skinName != "default") {
			value = SkinRepository.load(context, skinName, customColors, offlineProfile) ?: placeholder
		}
	}
	val bodyTint = remember(colorBody, customColors) {
		if(customColors) skinColor(colorBody) ?: Color.White else null
	}
	val feetTint = remember(colorFeet, customColors) {
		if(customColors) skinColor(colorFeet) ?: Color.White else null
	}
	Box(
		modifier = Modifier.size(avatarSize),
		contentAlignment = Alignment.Center,
	) {
		val current = atlas
		if(current != null) {
			val bodyImage = if(customColors) current.grayscale ?: current.image else current.image
			val feetImage = if(customColors) current.grayscale ?: current.image else current.image
			Canvas(modifier = Modifier.fillMaxSize()) {
				val scale = size.width / TEE_CANVAS
				val originX = 32f
				val originY = 37.865f

				fun part(
					cx: Float,
					cy: Float,
					w: Float,
					h: Float,
					image: ImageBitmap,
					srcX: Int,
					srcY: Int,
					srcW: Int,
					srcH: Int,
					tint: Color?,
					flipX: Boolean = false,
				) {
					val left = ((originX + cx - w / 2f) * scale).roundToInt()
					val top = ((originY + cy - h / 2f) * scale).roundToInt()
					val width = (w * scale).roundToInt().coerceAtLeast(1)
					val height = (h * scale).roundToInt().coerceAtLeast(1)
					val filter = tint?.let { ColorFilter.tint(it, BlendMode.Modulate) }
					if(flipX) {
						withTransform({ scale(-1f, 1f, pivot = Offset.Zero) }) {
							drawImage(
								image = image,
								srcOffset = IntOffset(srcX, srcY),
								srcSize = IntSize(srcW, srcH),
								dstOffset = IntOffset(-(left + width), top),
								dstSize = IntSize(width, height),
								filterQuality = FilterQuality.Medium,
								colorFilter = filter,
							)
						}
					} else {
						drawImage(
							image = image,
							srcOffset = IntOffset(srcX, srcY),
							srcSize = IntSize(srcW, srcH),
							dstOffset = IntOffset(left, top),
							dstSize = IntSize(width, height),
							filterQuality = FilterQuality.Medium,
							colorFilter = filter,
						)
					}
				}

				part(-7f, 10f, 64f, 32f, feetImage, 192, 64, 64, 32, feetTint)
				part(0f, -4f, 64f, 64f, bodyImage, 96, 0, 96, 96, bodyTint)
				part(7f, 10f, 64f, 32f, feetImage, 192, 64, 64, 32, feetTint)

				part(-7f, 10f, 64f, 32f, feetImage, 192, 32, 64, 32, feetTint)
				part(0f, -4f, 64f, 64f, bodyImage, 0, 0, 96, 96, bodyTint)
				part(3.84f, -7.2f, 25.6f, 25.6f, bodyImage, 64, 96, 32, 32, bodyTint)
				part(12.16f, -7.2f, 25.6f, 25.6f, bodyImage, 64, 96, 32, 32, bodyTint, flipX = true)
				part(7f, 10f, 64f, 32f, feetImage, 192, 32, 64, 32, feetTint)
			}
		}
	}
}

private const val TEE_CANVAS = 64f

private fun skinColor(value: Int?): Color? {
	if(value == null) return null
	val hue = ((value shr 16) and 0xFF) / 255f
	val saturation = ((value shr 8) and 0xFF) / 255f
	val lightness = (value and 0xFF) / 255f
	return Color.hsl(
		hue = hue * 360f,
		saturation = saturation,
		lightness = 0.5f + lightness * 0.5f,
	)
}
