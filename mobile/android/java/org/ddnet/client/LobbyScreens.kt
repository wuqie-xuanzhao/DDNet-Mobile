package org.ddnet.client

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Star
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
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
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.graphics.toArgb
import java.util.Locale
import kotlin.math.roundToInt

private val PingGood = Color(0xFF6BBF8A)
private val PingMedium = Color(0xFFD9A760)
private val PingBad = Color(0xFFC96B6B)

@Composable
internal fun ServersScreen(
	state: LobbyState,
	refreshing: Boolean,
	refreshError: String?,
	servers: List<ServerInfo>,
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
	onToggleSort: () -> Unit,
	favorites: List<ServerBookmark>,
	recent: List<ServerBookmark>,
	onBookmark: (ServerBookmark) -> Unit,
	onFavorite: (ServerInfo) -> Unit,
	onRemoveFavorite: (ServerBookmark) -> Unit,
) {
	var direct by rememberSaveable { mutableStateOf(false) }
	var address by rememberSaveable { mutableStateOf("") }
	var shortcuts by rememberSaveable { mutableStateOf<String?>(null) }
	Column(
		modifier = Modifier
			.fillMaxSize()
			.background(MaterialTheme.colorScheme.background),
	) {
		ScreenHeader(
			title = "DDNet 观战",
			subtitle = when(state) {
				LobbyState.Loading -> "正在同步 DDNet 主服务器…"
				is LobbyState.Error -> "主服务器连接失败"
				is LobbyState.Ready -> "${servers.size} 个服务器"
			},
			action = {
				IconButton(onClick = { direct = true }) {
					Icon(Icons.Filled.Add, contentDescription = "手动直连")
				}
				IconButton(onClick = onRefresh, enabled = !refreshing) {
					Icon(Icons.Filled.Refresh, contentDescription = "刷新")
				}
			},
		)
		LobbySearchField(query, onQueryChange, "搜索服务器或地图")
		CommunityFilters(
			communities = remember(communities) { communities.values.toList() },
			selectedCommunity = selectedCommunity,
			onlyNonEmpty = onlyNonEmpty,
			onSelectCommunity = onSelectCommunity,
			onToggleOnlyNonEmpty = onToggleOnlyNonEmpty,
			sortByPing = sortByPing,
			onToggleSort = onToggleSort,
		)
		Row(Modifier.padding(horizontal = 16.dp)) {
			TextButton(onClick = { shortcuts = "收藏" }) { Text("收藏") }
			TextButton(onClick = { shortcuts = "最近观战" }) { Text("最近观战") }
		}
		if(direct) {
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
		shortcuts?.let { title ->
			val isFavorites = title == "收藏"
			val bookmarks = if(isFavorites) favorites else recent
			AlertDialog(
				onDismissRequest = { shortcuts = null },
				title = { Text(title) },
				text = {
					if(bookmarks.isEmpty()) Text("暂无${title}记录")
					else LazyColumn(Modifier.fillMaxWidth().heightIn(max = 360.dp)) {
						items(bookmarks, key = { it.key }) { bookmark ->
							Row(verticalAlignment = Alignment.CenterVertically) {
								TextButton(modifier = Modifier.weight(1f), onClick = {
									shortcuts = null
									onBookmark(bookmark)
								}) { Text(bookmark.name, maxLines = 2, overflow = TextOverflow.Ellipsis) }
								if(isFavorites) IconButton(onClick = { onRemoveFavorite(bookmark) }) {
									Icon(Icons.Filled.Close, contentDescription = "取消收藏")
								}
							}
						}
					}
				},
				confirmButton = { TextButton(onClick = { shortcuts = null }) { Text("关闭") } },
			)
		}
		if(state is LobbyState.Ready) {
			Box(Modifier.fillMaxWidth().height(4.dp)) {
				if(refreshing) LinearProgressIndicator(Modifier.fillMaxWidth())
			}
			if(refreshError != null) {
				Text("刷新失败 · $refreshError", Modifier.padding(horizontal = 20.dp, vertical = 4.dp),
					style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
			}
		}
		Box(modifier = Modifier.weight(1f)) {
			when(state) {
				LobbyState.Loading -> LoadingState()
				is LobbyState.Error -> ErrorState(state.message, onRefresh)
				is LobbyState.Ready -> {
					if(servers.isEmpty()) {
						EmptyState("当前筛选下没有服务器", "试试关闭“仅看有人”或切换社区。")
					} else {
						LazyColumn(
							contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 24.dp),
							verticalArrangement = Arrangement.spacedBy(4.dp),
							modifier = Modifier.fillMaxSize(),
						) {
							items(servers, key = { it.address }) { server ->
								ServerCard(
									server = server,
									ping = pings[server.address],
									pingComplete = pings.containsKey(server.address),
									communityName = communities[server.communityId]?.name
										?: server.communityId,
									onSpectate = { onSpectate(server) },
									favorite = favorites.any { it.key == server.address },
									onFavorite = { onFavorite(server) },
								)
							}
						}
					}
				}
			}
		}
	}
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

@Composable
private fun LobbySearchField(query: String, onQueryChange: (String) -> Unit, label: String) {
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
		modifier = Modifier
			.fillMaxWidth()
			.padding(horizontal = 16.dp, vertical = 8.dp),
	)
}

@Composable
private fun CommunityFilters(
	communities: List<CommunityInfo>,
	selectedCommunity: String,
	onlyNonEmpty: Boolean,
	onSelectCommunity: (String) -> Unit,
	onToggleOnlyNonEmpty: () -> Unit,
	sortByPing: Boolean,
	onToggleSort: () -> Unit,
) {
	LazyRow(
		contentPadding = PaddingValues(horizontal = 16.dp),
		horizontalArrangement = Arrangement.spacedBy(8.dp),
		modifier = Modifier.padding(bottom = 8.dp),
	) {
		item {
			FilterChip(selected = sortByPing, onClick = onToggleSort, label = { Text("按 Ping 排序") })
		}
		item {
			FilterChip(
				selected = onlyNonEmpty,
				onClick = onToggleOnlyNonEmpty,
				label = { Text("仅看有人") },
			)
		}
		item {
			FilterChip(
				selected = selectedCommunity == "all",
				onClick = { onSelectCommunity("all") },
				label = { Text("全部社区") },
			)
		}
		items(communities, key = { it.id }) { community ->
			FilterChip(
				selected = selectedCommunity == community.id,
				onClick = { onSelectCommunity(community.id) },
				label = { Text("${community.name} ${community.serverCount}", maxLines = 1) },
			)
		}
	}
}

@Composable
private fun ServerCard(
	server: ServerInfo,
	ping: Int?,
	pingComplete: Boolean,
	communityName: String,
	onSpectate: () -> Unit,
	favorite: Boolean,
	onFavorite: () -> Unit,
) {
	Surface(
		onClick = onSpectate,
		shape = MaterialTheme.shapes.medium,
		color = MaterialTheme.colorScheme.surfaceContainerLow,
		modifier = Modifier.fillMaxWidth(),
	) {
		Column(modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp)) {
			Row(verticalAlignment = Alignment.CenterVertically) {
				Column(modifier = Modifier.weight(1f)) {
					Text(
						text = server.name,
						style = MaterialTheme.typography.titleMedium,
						fontWeight = FontWeight.SemiBold,
						maxLines = 1,
						overflow = TextOverflow.Ellipsis,
					)
					Spacer(Modifier.height(4.dp))
					Text(
						text = listOf(server.mapName.ifBlank { "未知地图" }, server.gameType)
							.filter { it.isNotBlank() }
							.joinToString(" · "),
						style = MaterialTheme.typography.bodySmall,
						color = MaterialTheme.colorScheme.onSurfaceVariant,
						maxLines = 1,
						overflow = TextOverflow.Ellipsis,
					)
				}
				Spacer(Modifier.width(10.dp))
				Column(horizontalAlignment = Alignment.End) {
					PlayerBadge(server.players, server.maxPlayers)
					Spacer(Modifier.height(4.dp))
					PingBadge(ping, pingComplete)
				}
			}
			Spacer(Modifier.height(4.dp))
			Row(verticalAlignment = Alignment.CenterVertically) {
				Text(
					text = listOf(communityName, locationLabel(server.location)).filter { it.isNotBlank() }.joinToString(" · "),
					style = MaterialTheme.typography.labelSmall,
					color = MaterialTheme.colorScheme.onSurfaceVariant,
					maxLines = 1,
					overflow = TextOverflow.Ellipsis,
					modifier = Modifier.weight(1f),
				)
				IconButton(onClick = onFavorite) {
					Icon(Icons.Filled.Star, contentDescription = if(favorite) "取消收藏" else "收藏",
						tint = if(favorite) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outline)
				}
			}
		}
	}
}

@Composable
private fun PlayerBadge(players: Int, maxPlayers: Int) {
	val active = players > 0
	val color = if(active) PingGood else MaterialTheme.colorScheme.onSurfaceVariant
	Surface(color = color.copy(alpha = 0.14f), shape = RoundedCornerShape(10.dp)) {
		Text(
			text = if(maxPlayers > 0) "$players/$maxPlayers" else "$players",
			modifier = Modifier.padding(horizontal = 9.dp, vertical = 4.dp),
			color = color,
			style = MaterialTheme.typography.labelSmall,
			fontWeight = FontWeight.SemiBold,
		)
	}
}

@Composable
private fun PingBadge(ping: Int?, complete: Boolean) {
	val color = when {
		ping == null -> MaterialTheme.colorScheme.onSurfaceVariant
		ping < 80 -> PingGood
		ping < 180 -> PingMedium
		else -> PingBad
	}
	Surface(color = color.copy(alpha = 0.14f), shape = RoundedCornerShape(10.dp)) {
		Text(
			text = ping?.let { "$it ms" } ?: if(complete) "无响应" else "— ms",
			modifier = Modifier.padding(horizontal = 9.dp, vertical = 4.dp),
			color = color,
			style = MaterialTheme.typography.labelSmall,
			fontWeight = FontWeight.SemiBold,
		)
	}
}

private enum class FriendFilter(val label: String) {
	All("全部"),
	Online("在线"),
	Offline("离线"),
}

@Composable
fun FriendsScreen(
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
	var search by rememberSaveable { mutableStateOf("") }
	var filterName by rememberSaveable { mutableStateOf(FriendFilter.All.name) }
	val filter = if(presenceKnown) FriendFilter.valueOf(filterName) else FriendFilter.All
	val onlineCount = friends.count { !presenceMap[it.key].isNullOrEmpty() }
	val matches = remember(servers, search) {
		val query = search.trim()
		if(query.isEmpty()) emptyList() else servers.asSequence().flatMap { server ->
			server.clients.asSequence().filter { it.name.contains(query, ignoreCase = true) }
				.map { FriendPresence(server, it) }
		}.distinctBy { it.server.address to it.client.name }.take(40).toList()
	}
	val visible = remember(friends, presenceMap, search, filter) {
		val query = search.trim()
		friends.filter { friend ->
			val isOnline = !presenceMap[friend.key].isNullOrEmpty()
			(filter == FriendFilter.All || isOnline == (filter == FriendFilter.Online)) &&
				listOf(friend.name, friend.clan, friend.note, friend.category).any { it.contains(query, ignoreCase = true) }
		}
	}

	val pinned = visible
		.filter { it.pinned }
		.sortedWith(
			compareByDescending<FriendEntry> {
				!presenceMap[it.key].isNullOrEmpty()
			}.thenBy { it.name.lowercase(Locale.ROOT) },
		)
	val online = visible
		.filter { !it.pinned && !presenceMap[it.key].isNullOrEmpty() }
		.sortedBy { it.name.lowercase(Locale.ROOT) }
	val offline = visible
		.filter { !it.pinned && presenceMap[it.key].isNullOrEmpty() }
		.sortedWith(
			compareByDescending<FriendEntry> {
				profiles[it.name.lowercase(Locale.ROOT)]?.lastSeen.orEmpty()
			}.thenBy { it.name.lowercase(Locale.ROOT) },
		)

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
		LobbySearchField(search, { search = it }, "搜索玩家名 / ID")
		if(friends.isNotEmpty()) {
			SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp)) {
				FriendFilter.entries.forEachIndexed { index, option ->
					SegmentedButton(
						selected = filter == option,
						onClick = { filterName = option.name },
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
		if(friends.isEmpty() && matches.isEmpty()) {
			Box(modifier = Modifier.weight(1f)) {
				EmptyState("还没有好友", "添加好友或导入 PC 上的 CFG 文件。")
			}
		} else if(visible.isEmpty() && matches.isEmpty()) {
			Box(modifier = Modifier.weight(1f)) { EmptyState("没有匹配的好友", "换个关键词或状态筛选") }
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
						}
					}
				}
				val groups = listOf("置顶" to pinned, "在线" to online, (if(presenceKnown) "离线" else "待同步") to offline)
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
						color = if(online) PingGood else MaterialTheme.colorScheme.onSurfaceVariant,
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
				presences
					.sortedWith(
						compareBy<FriendPresence> { pings[it.server.address] ?: Int.MAX_VALUE }
							.thenBy { it.server.name.lowercase(Locale.ROOT) },
					)
					.forEach { presence ->
						PresenceRow(
							presence = presence,
							ping = pings[presence.server.address],
							pingComplete = pings.containsKey(presence.server.address),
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
	ping: Int?,
	pingComplete: Boolean,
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
			PingBadge(ping, pingComplete)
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

@Composable
fun SettingsScreen(
	settings: LobbySettings,
	aboutRequest: Int,
	onConsumeAboutRequest: () -> Unit,
	refreshRates: List<Int>,
	frameRate: Int,
	onSettingsChange: (LobbySettings) -> Unit,
	onClearPings: () -> Unit,
) {
	val context = LocalContext.current
	val languages = remember(context) { gameLanguages(context) }
	var languageOpen by rememberSaveable { mutableStateOf(false) }
	var aboutOpen by rememberSaveable { mutableStateOf(false) }
	var resourcesOpen by rememberSaveable { mutableStateOf(false) }
	var storageOpen by rememberSaveable { mutableStateOf(false) }
	LaunchedEffect(aboutRequest) {
		if(aboutRequest != 0) {
			aboutOpen = true
			onConsumeAboutRequest()
		}
	}
	fun change(option: GamePreference, value: Int) {
		onSettingsChange(settings.copy(gameOptions = settings.gameOptions + (option to value)))
	}
	if(aboutOpen) {
		AboutScreen(onBack = { aboutOpen = false })
		return
	}
	if(resourcesOpen) {
		ResourceScreen(onBack = { resourcesOpen = false })
		return
	}
	if(storageOpen) {
		StorageScreen(onBack = { storageOpen = false })
		return
	}
	Column(
		modifier = Modifier
			.fillMaxSize()
			.background(MaterialTheme.colorScheme.background),
	) {
		ScreenHeader("设置")
		LazyColumn(
			contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 24.dp),
			verticalArrangement = Arrangement.spacedBy(10.dp),
			modifier = Modifier.weight(1f),
		) {
			item {
				SectionCard("观战") {
					SettingSwitch(
						title = "隐藏观战触控 HUD",
						subtitle = "隐藏观战快捷按钮，保留菜单和视角状态",
						checked = settings.hideHud,
						onCheckedChange = { onSettingsChange(settings.copy(hideHud = it)) },
					)
					for(option in listOf(GamePreference.Nameplates, GamePreference.Clan, GamePreference.HookGuide,
						GamePreference.Chat, GamePreference.KillFeed, GamePreference.HighDetail)) {
						SettingSwitch(option.label, "", settings.gameOptions.gameValue(option) != 0) {
							change(option, if(it) 1 else 0)
						}
					}
					SettingChoices(GamePreference.OtherTeams.label, listOf("隐藏", "显示", "半透明"),
						settings.gameOptions.gameValue(GamePreference.OtherTeams)) { change(GamePreference.OtherTeams, it) }
				}
			}
			item {
				SectionCard("玩家") {
					OutlinedTextField(
						value = settings.playerName,
						onValueChange = { onSettingsChange(settings.copy(playerName = it.take(16))) },
						modifier = Modifier.fillMaxWidth(),
						label = { Text("玩家名") },
						singleLine = true,
						keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
					)
					OutlinedTextField(
						value = settings.playerClan,
						onValueChange = { onSettingsChange(settings.copy(playerClan = it.take(12))) },
						modifier = Modifier.fillMaxWidth(),
						label = { Text("战队") },
						singleLine = true,
						keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
					)
					Text(
						"对应 DDNet 的 player_name / player_clan，进入观战后生效。",
						style = MaterialTheme.typography.bodySmall,
						color = MaterialTheme.colorScheme.onSurfaceVariant,
					)
				}
			}
			item {
				SectionCard("语言") {
					TextButton(onClick = { languageOpen = true }) {
						Text(languages.firstOrNull { it.file == settings.language }?.label ?: "跟随系统")
					}
					if(languageOpen) AlertDialog(
						onDismissRequest = { languageOpen = false },
						title = { Text("游戏语言") },
						text = {
							LazyColumn(Modifier.fillMaxWidth().heightIn(max = 380.dp)) {
								items(languages, key = { it.file }) { language ->
									Row(Modifier.fillMaxWidth().clickable {
										onSettingsChange(settings.copy(language = language.file))
										languageOpen = false
									}.padding(vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
										Text(language.label, Modifier.weight(1f))
										if(language.file == settings.language) Text("当前")
									}
								}
							}
						},
						confirmButton = { TextButton(onClick = { languageOpen = false }) { Text("关闭") } },
					)
				}
			}
			item {
				SectionCard("他人皮肤") {
					Text(
						"只控制其他玩家皮肤的下载来源，不改变你自己的皮肤。",
						style = MaterialTheme.typography.bodySmall,
						color = MaterialTheme.colorScheme.onSurfaceVariant,
					)
					Row(
						modifier = Modifier
							.fillMaxWidth()
							.horizontalScroll(rememberScrollState())
							.padding(top = 8.dp),
						horizontalArrangement = Arrangement.spacedBy(8.dp),
					) {
						SkinSourceMode.entries.forEach { mode ->
							FilterChip(
								selected = settings.skinSource == mode,
								onClick = { onSettingsChange(settings.copy(skinSource = mode)) },
								label = { Text(mode.label) },
							)
						}
					}
					if(settings.skinSource == SkinSourceMode.CUSTOM) {
						OutlinedTextField(
							value = settings.skinUrl,
							onValueChange = { onSettingsChange(settings.copy(skinUrl = it.take(100))) },
							modifier = Modifier.fillMaxWidth(),
							label = { Text("皮肤站点 URL") },
							placeholder = { Text("https://example.com/skin/") },
							singleLine = true,
							keyboardOptions = KeyboardOptions(
								keyboardType = KeyboardType.Uri,
								imeAction = ImeAction.Done,
							),
						)
					}
					Text(
						when(settings.skinSource) {
							SkinSourceMode.OFFICIAL -> "使用官方 skins.ddnet.org 皮肤库。"
							SkinSourceMode.COMMUNITY -> "允许下载社区皮肤；未命中时回退官方皮肤。"
							SkinSourceMode.OFF -> "不下载他人皮肤，只显示内置或服务器已提供的皮肤。"
							SkinSourceMode.CUSTOM -> "使用自定义皮肤站点，URL 需以 http:// 或 https:// 开头。"
							SkinSourceMode.DDSTATS -> "使用 DDStats 皮肤库。"
						},
						style = MaterialTheme.typography.bodySmall,
						color = MaterialTheme.colorScheme.onSurfaceVariant,
					)
				}
			}
			item {
				SectionCard("外观") {
					Text(
						text = "主题",
						style = MaterialTheme.typography.bodySmall,
						color = MaterialTheme.colorScheme.onSurfaceVariant,
					)
					Row(
						modifier = Modifier
							.fillMaxWidth()
							.horizontalScroll(rememberScrollState())
							.padding(top = 8.dp),
						horizontalArrangement = Arrangement.spacedBy(8.dp),
					) {
						ThemeMode.entries.forEach { mode ->
							FilterChip(
								selected = settings.themeMode == mode,
								onClick = { onSettingsChange(settings.copy(themeMode = mode)) },
								label = { Text(mode.label) },
							)
						}
					}
					SettingSwitch(
						title = "跟随系统取色",
						subtitle = "Android 12+ 使用壁纸动态配色",
						checked = settings.dynamicColor,
						onCheckedChange = { onSettingsChange(settings.copy(dynamicColor = it)) },
					)
					Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
						val colors = listOf("蓝" to 0xFF527DA2, "绿" to 0xFF43805F, "橙" to 0xFFAB633C, "紫" to 0xFF8267A3)
						for((name, hex) in colors) {
							val color = Color(hex)
							FilterChip(
								selected = !settings.dynamicColor && settings.accentColor == color.toArgb(),
								onClick = { onSettingsChange(settings.copy(dynamicColor = false, accentColor = color.toArgb())) },
								leadingIcon = { Surface(color = color, shape = RoundedCornerShape(8.dp), modifier = Modifier.size(12.dp)) {} },
								label = { Text(name) },
							)
						}
					}
				}
			}
			item {
				SectionCard("观战帧率") {
					Text(
						text = "应用于横屏观战与回放",
						style = MaterialTheme.typography.bodySmall,
						color = MaterialTheme.colorScheme.onSurfaceVariant,
					)
					Row(
						modifier = Modifier
							.fillMaxWidth()
							.horizontalScroll(rememberScrollState())
							.padding(top = 8.dp),
						horizontalArrangement = Arrangement.spacedBy(8.dp),
					) {
						refreshRates.forEach { rate ->
							FilterChip(
								selected = rate == frameRate,
								onClick = { onSettingsChange(settings.copy(frameRate = rate)) },
								label = { Text("$rate Hz") },
							)
						}
					}
					SettingSwitch(
						title = "垂直同步",
						subtitle = "锁定屏幕刷新；关闭可降低输入延迟，但可能撕裂",
						checked = settings.vsync,
						onCheckedChange = { onSettingsChange(settings.copy(vsync = it)) },
					)
					SettingSwitch(GamePreference.Fps.label, "", settings.gameOptions.gameValue(GamePreference.Fps) != 0) {
						change(GamePreference.Fps, if(it) 1 else 0)
					}
					val backends = listOf("GLES", "Vulkan")
					SettingChoices("图形后端 · 下次进入生效", backends, backends.indexOf(settings.backend)) {
						if(it in backends.indices) onSettingsChange(settings.copy(backend = backends[it]))
					}
				}
			}
			item {
				SectionCard("声音") {
					TextButton(onClick = { resourcesOpen = true }) { Text("资源与工坊") }
					for(option in listOf(GamePreference.MainVolume, GamePreference.AmbientVolume,
						GamePreference.EffectsVolume, GamePreference.UiVolume)) {
						GameVolume(option, settings.gameOptions.gameValue(option), onCommit = { change(option, it) })
					}
				}
			}
			item {
				SectionCard("回放") {
					SettingSwitch(GamePreference.AutoDemo.label, "", settings.gameOptions.gameValue(GamePreference.AutoDemo) != 0) {
						change(GamePreference.AutoDemo, if(it) 1 else 0)
					}
					val options = listOf(5, 10, 20, 50, 100)
					SettingChoices(GamePreference.AutoDemoLimit.label, options.map(Int::toString),
						options.indexOf(settings.gameOptions.gameValue(GamePreference.AutoDemoLimit))) {
						change(GamePreference.AutoDemoLimit, options[it])
					}
				}
			}
			item {
				SectionCard("数据") {
					TextButton(onClick = { storageOpen = true }) { Text("存储与缓存") }
					TextButton(onClick = onClearPings) { Text("清除 Ping 缓存") }
				}
			}
			item {
				SectionCard("应用") {
					TextButton(onClick = { aboutOpen = true }) { Text("关于 DDNet Mobile") }
				}
			}
		}
	}
}

@Composable
private fun SettingChoices(title: String, values: List<String>, selected: Int, onSelect: (Int) -> Unit) {
	Text(title, style = MaterialTheme.typography.bodyMedium)
	Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
		values.forEachIndexed { index, value ->
			FilterChip(selected == index, { onSelect(index) }, { Text(value) })
		}
	}
}

@Composable
private fun GameVolume(option: GamePreference, value: Int, onCommit: (Int) -> Unit) {
	var preview by remember(value) { mutableStateOf(value.toFloat()) }
	Text("${option.label} · ${preview.roundToInt()}%")
	Slider(
		value = preview,
		onValueChange = { preview = it },
		onValueChangeFinished = { onCommit(preview.roundToInt()) },
		valueRange = 0f..100f,
	)
}

@Composable
private fun SectionCard(title: String, content: @Composable () -> Unit) {
	Surface(
		shape = MaterialTheme.shapes.medium,
		color = MaterialTheme.colorScheme.surfaceContainerLow,
		modifier = Modifier.fillMaxWidth(),
	) {
		Column(modifier = Modifier.padding(16.dp)) {
			Text(
				text = title,
				style = MaterialTheme.typography.titleSmall,
				fontWeight = FontWeight.SemiBold,
				color = MaterialTheme.colorScheme.primary,
			)
			Spacer(Modifier.height(8.dp))
			content()
		}
	}
}

@Composable
private fun SettingSwitch(
	title: String,
	subtitle: String,
	checked: Boolean,
	onCheckedChange: (Boolean) -> Unit,
) {
	Row(
		modifier = Modifier
			.fillMaxWidth()
			.padding(vertical = 6.dp),
		verticalAlignment = Alignment.CenterVertically,
	) {
		Column(modifier = Modifier.weight(1f)) {
			Text(title, style = MaterialTheme.typography.bodyLarge)
			if(subtitle.isNotEmpty()) Text(
				subtitle,
				style = MaterialTheme.typography.bodySmall,
				color = MaterialTheme.colorScheme.onSurfaceVariant,
			)
		}
		Switch(checked = checked, onCheckedChange = onCheckedChange)
	}
}

@Composable
private fun LoadingState() {
	Column(
		modifier = Modifier.fillMaxSize(),
		horizontalAlignment = Alignment.CenterHorizontally,
		verticalArrangement = Arrangement.Center,
	) {
		CircularProgressIndicator(color = MaterialTheme.colorScheme.primary)
		Spacer(Modifier.height(16.dp))
		Text("正在获取服务器列表…", color = MaterialTheme.colorScheme.onSurfaceVariant)
	}
}

@Composable
private fun ErrorState(message: String, onRetry: () -> Unit) {
	Column(
		modifier = Modifier
			.fillMaxSize()
			.padding(32.dp),
		horizontalAlignment = Alignment.CenterHorizontally,
		verticalArrangement = Arrangement.Center,
	) {
		Text("加载失败", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
		Spacer(Modifier.height(8.dp))
		Text(
			text = message,
			style = MaterialTheme.typography.bodySmall,
			color = MaterialTheme.colorScheme.onSurfaceVariant,
		)
		Spacer(Modifier.height(16.dp))
		TextButton(onClick = onRetry) { Text("重试") }
	}
}

@Composable
internal fun EmptyState(title: String, subtitle: String) {
	Column(
		modifier = Modifier
			.fillMaxSize()
			.padding(32.dp),
		horizontalAlignment = Alignment.CenterHorizontally,
		verticalArrangement = Arrangement.Center,
	) {
		Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
		Spacer(Modifier.height(8.dp))
		Text(
			text = subtitle,
			style = MaterialTheme.typography.bodySmall,
			color = MaterialTheme.colorScheme.onSurfaceVariant,
		)
	}
}

private fun locationLabel(location: String): String {
	if(location.isBlank()) return "未知地区"
	val parts = location.split(":", limit = 2)
	val region = when(parts[0].lowercase(Locale.ROOT)) {
		"eu" -> "欧洲"
		"na" -> "北美"
		"sa" -> "南美"
		"as" -> "亚洲"
		"af" -> "非洲"
		"oc" -> "大洋洲"
		else -> parts[0].uppercase(Locale.ROOT)
	}
	return if(parts.size == 2 && parts[1].isNotBlank()) {
		"$region · ${parts[1].uppercase(Locale.ROOT)}"
	} else {
		region
	}
}
