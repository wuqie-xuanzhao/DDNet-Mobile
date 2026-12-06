package org.ddnet.client

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.util.Locale

private val PingGood = Color(0xFF6BBF8A)
private val PingMedium = Color(0xFFD9A760)
private val PingBad = Color(0xFFC96B6B)

@Composable
fun ServersScreen(
	state: LobbyState,
	servers: List<ServerInfo>,
	communities: List<CommunityInfo>,
	query: String,
	onQueryChange: (String) -> Unit,
	selectedCommunity: String,
	onSelectCommunity: (String) -> Unit,
	onlyNonEmpty: Boolean,
	onToggleOnlyNonEmpty: () -> Unit,
	pings: Map<String, Int?>,
	onRefresh: () -> Unit,
	onSpectate: (ServerInfo) -> Unit,
) {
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
				is LobbyState.Ready -> "${state.snapshot.servers.size} 个服务器 · ${servers.size} 个结果"
			},
			action = {
				IconButton(onClick = onRefresh) {
					Icon(Icons.Rounded.Refresh, contentDescription = "刷新")
				}
			},
		)
		SearchField(query, onQueryChange)
		CommunityFilters(
			communities = communities,
			selectedCommunity = selectedCommunity,
			onlyNonEmpty = onlyNonEmpty,
			onSelectCommunity = onSelectCommunity,
			onToggleOnlyNonEmpty = onToggleOnlyNonEmpty,
		)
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
							verticalArrangement = Arrangement.spacedBy(10.dp),
							modifier = Modifier.fillMaxSize(),
						) {
							item {
								Text(
									text = "${servers.size} 个可观战服务器",
									style = MaterialTheme.typography.labelMedium,
									color = MaterialTheme.colorScheme.onSurfaceVariant,
									modifier = Modifier.padding(bottom = 2.dp),
								)
							}
							items(servers, key = { it.address }) { server ->
								ServerCard(
									server = server,
									ping = pings[server.address],
									communityName = communities.firstOrNull { it.id == server.communityId }?.name
										?: server.communityId,
									onSpectate = { onSpectate(server) },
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
private fun ScreenHeader(title: String, subtitle: String, action: (@Composable () -> Unit)? = null) {
	Row(
		modifier = Modifier
			.fillMaxWidth()
			.padding(start = 20.dp, end = 8.dp, top = 10.dp, bottom = 8.dp),
		verticalAlignment = Alignment.CenterVertically,
	) {
		Column(modifier = Modifier.weight(1f)) {
			Text(title, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
			Spacer(Modifier.height(2.dp))
			Text(
				text = subtitle,
				style = MaterialTheme.typography.bodySmall,
				color = MaterialTheme.colorScheme.onSurfaceVariant,
			)
		}
		action?.invoke()
	}
}

@Composable
private fun SearchField(query: String, onQueryChange: (String) -> Unit) {
	OutlinedTextField(
		value = query,
		onValueChange = onQueryChange,
		placeholder = { Text("搜索服务器或地图", fontSize = 14.sp) },
		leadingIcon = { Icon(Icons.Rounded.Search, contentDescription = null) },
		trailingIcon = {
			if(query.isNotEmpty()) {
				IconButton(onClick = { onQueryChange("") }) {
					Icon(Icons.Rounded.Close, contentDescription = "清空搜索")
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
) {
	LazyRow(
		contentPadding = PaddingValues(horizontal = 16.dp),
		horizontalArrangement = Arrangement.spacedBy(8.dp),
		modifier = Modifier.padding(bottom = 8.dp),
	) {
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
	communityName: String,
	onSpectate: () -> Unit,
) {
	Surface(
		shape = RoundedCornerShape(18.dp),
		color = MaterialTheme.colorScheme.surface,
		border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
		modifier = Modifier
			.fillMaxWidth()
			.clickable(onClick = onSpectate),
	) {
		Column(modifier = Modifier.padding(16.dp)) {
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
					PingBadge(ping)
				}
			}
			Spacer(Modifier.height(12.dp))
			Row(verticalAlignment = Alignment.CenterVertically) {
				CommunityBadge(communityName)
				Spacer(Modifier.width(8.dp))
				Text(
					text = locationLabel(server.location),
					style = MaterialTheme.typography.labelSmall,
					color = MaterialTheme.colorScheme.onSurfaceVariant,
				)
				Spacer(Modifier.weight(1f))
				TextButton(onClick = onSpectate, contentPadding = PaddingValues(horizontal = 12.dp)) {
					Text("观战")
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
private fun PingBadge(ping: Int?) {
	val color = when {
		ping == null -> MaterialTheme.colorScheme.onSurfaceVariant
		ping < 80 -> PingGood
		ping < 180 -> PingMedium
		else -> PingBad
	}
	Surface(color = color.copy(alpha = 0.14f), shape = RoundedCornerShape(10.dp)) {
		Text(
			text = ping?.let { "$it ms" } ?: "PING …",
			modifier = Modifier.padding(horizontal = 9.dp, vertical = 4.dp),
			color = color,
			style = MaterialTheme.typography.labelSmall,
			fontWeight = FontWeight.SemiBold,
		)
	}
}

@Composable
private fun CommunityBadge(name: String) {
	Surface(color = MaterialTheme.colorScheme.primaryContainer, shape = RoundedCornerShape(8.dp)) {
		Text(
			text = name,
			modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
			color = MaterialTheme.colorScheme.onPrimaryContainer,
			style = MaterialTheme.typography.labelSmall,
			maxLines = 1,
			overflow = TextOverflow.Ellipsis,
		)
	}
}

@Composable
fun FriendsScreen(
	friends: Set<String>,
	onlineMap: Map<String, List<ServerInfo>>,
	onAddFriend: (String) -> Unit,
	onRemoveFriend: (String) -> Unit,
	onSpectate: (ServerInfo) -> Unit,
) {
	var newFriend by rememberSaveable { mutableStateOf("") }
	Column(
		modifier = Modifier
			.fillMaxSize()
			.background(MaterialTheme.colorScheme.background),
	) {
		ScreenHeader("好友", "${friends.size} 位好友 · 在线状态来自主服务器玩家列表")
		Row(
			modifier = Modifier
				.fillMaxWidth()
				.padding(horizontal = 16.dp, vertical = 8.dp),
			verticalAlignment = Alignment.CenterVertically,
		) {
			OutlinedTextField(
				value = newFriend,
				onValueChange = { newFriend = it },
				placeholder = { Text("输入好友 ID", fontSize = 14.sp) },
				singleLine = true,
				shape = RoundedCornerShape(24.dp),
				modifier = Modifier.weight(1f),
			)
			Spacer(Modifier.width(8.dp))
			Button(
				onClick = {
					if(newFriend.isNotBlank()) {
						onAddFriend(newFriend)
						newFriend = ""
					}
				},
				shape = RoundedCornerShape(24.dp),
			) {
				Icon(Icons.Rounded.Add, contentDescription = null)
				Spacer(Modifier.width(4.dp))
				Text("添加")
			}
		}
		if(friends.isEmpty()) {
			Box(modifier = Modifier.weight(1f)) {
				EmptyState("还没有好友", "添加好友 ID 后，这里会显示他在哪个服务器。")
			}
		} else {
			LazyColumn(
				contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 24.dp),
				verticalArrangement = Arrangement.spacedBy(10.dp),
				modifier = Modifier.weight(1f),
			) {
				items(friends.sortedBy { it.lowercase(Locale.ROOT) }, key = { it }) { friend ->
					val onlineServers = onlineMap[friend.lowercase(Locale.ROOT)].orEmpty()
					FriendCard(
						friend = friend,
						onlineServers = onlineServers,
						onSpectate = { onlineServers.firstOrNull()?.let(onSpectate) },
						onRemove = { onRemoveFriend(friend) },
					)
				}
			}
		}
	}
}

@Composable
private fun FriendCard(
	friend: String,
	onlineServers: List<ServerInfo>,
	onSpectate: () -> Unit,
	onRemove: () -> Unit,
) {
	val online = onlineServers.isNotEmpty()
	val firstServer = onlineServers.firstOrNull()
	Surface(
		shape = RoundedCornerShape(18.dp),
		color = MaterialTheme.colorScheme.surface,
		border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
		modifier = Modifier.fillMaxWidth(),
	) {
		Column(modifier = Modifier.padding(16.dp)) {
			Row(verticalAlignment = Alignment.CenterVertically) {
				Box(
					modifier = Modifier
						.size(9.dp)
						.background(
							if(online) PingGood else MaterialTheme.colorScheme.onSurfaceVariant,
							RoundedCornerShape(50),
						),
				)
				Spacer(Modifier.width(8.dp))
				Text(friend, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
				Spacer(Modifier.weight(1f))
				IconButton(onClick = onRemove) {
					Icon(Icons.Rounded.Close, contentDescription = "移除好友")
				}
			}
			Text(
				text = if(online) "在线 · ${onlineServers.size} 个服务器" else "离线",
				style = MaterialTheme.typography.bodySmall,
				color = if(online) PingGood else MaterialTheme.colorScheme.onSurfaceVariant,
			)
			if(firstServer != null) {
				Spacer(Modifier.height(8.dp))
				Text(
					text = firstServer.name,
					style = MaterialTheme.typography.bodyMedium,
					maxLines = 1,
					overflow = TextOverflow.Ellipsis,
				)
				Text(
					text = firstServer.mapName.ifBlank { "未知地图" },
					style = MaterialTheme.typography.bodySmall,
					color = MaterialTheme.colorScheme.onSurfaceVariant,
					maxLines = 1,
					overflow = TextOverflow.Ellipsis,
				)
				Spacer(Modifier.height(4.dp))
				Row(horizontalArrangement = Arrangement.End, modifier = Modifier.fillMaxWidth()) {
					Button(onClick = onSpectate, shape = RoundedCornerShape(20.dp)) {
						Text("一键观战")
					}
				}
			}
		}
	}
}

@Composable
fun CommunityScreen(communities: List<CommunityInfo>, onOpenCommunity: (String) -> Unit) {
	Column(
		modifier = Modifier
			.fillMaxSize()
			.background(MaterialTheme.colorScheme.background),
	) {
		ScreenHeader("社区", "${communities.size} 个社区 · 点击查看对应服务器")
		LazyColumn(
			contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 24.dp),
			verticalArrangement = Arrangement.spacedBy(10.dp),
			modifier = Modifier.weight(1f),
		) {
			items(communities, key = { it.id }) { community ->
				Surface(
					shape = RoundedCornerShape(18.dp),
					color = MaterialTheme.colorScheme.surface,
					border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
					modifier = Modifier.fillMaxWidth(),
				) {
					Column(modifier = Modifier.padding(16.dp)) {
						Text(
							text = community.name,
							style = MaterialTheme.typography.titleMedium,
							fontWeight = FontWeight.SemiBold,
						)
						Spacer(Modifier.height(4.dp))
						Text(
							text = "${community.serverCount} 个服务器 · ${community.onlinePlayers} 人在线",
							style = MaterialTheme.typography.bodySmall,
							color = MaterialTheme.colorScheme.onSurfaceVariant,
						)
						Spacer(Modifier.height(10.dp))
						Row(horizontalArrangement = Arrangement.End, modifier = Modifier.fillMaxWidth()) {
							TextButton(onClick = { onOpenCommunity(community.id) }) {
								Text("查看服务器")
							}
						}
					}
				}
			}
		}
	}
}

@Composable
fun SettingsScreen(
	settings: LobbySettings,
	friendCount: Int,
	onSettingsChange: (LobbySettings) -> Unit,
	onClearPings: () -> Unit,
	onClearFriends: () -> Unit,
) {
	Column(
		modifier = Modifier
			.fillMaxSize()
			.background(MaterialTheme.colorScheme.background),
	) {
		ScreenHeader("设置", "观战与列表偏好")
		LazyColumn(
			contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 24.dp),
			verticalArrangement = Arrangement.spacedBy(10.dp),
			modifier = Modifier.weight(1f),
		) {
			item {
				SectionCard("观战") {
					SettingSwitch(
						title = "进服自动切自由视角",
						subtitle = "连接成功后自动执行 spectate",
						checked = settings.autoSpectate,
						onCheckedChange = { onSettingsChange(settings.copy(autoSpectate = it)) },
					)
					SettingSwitch(
						title = "隐藏观战触控 HUD",
						subtitle = "隐藏移动、跳跃、开火等按钮",
						checked = settings.hideHud,
						onCheckedChange = { onSettingsChange(settings.copy(hideHud = it)) },
					)
				}
			}
			item {
				SectionCard("列表") {
					SettingSwitch(
						title = "仅看有人",
						subtitle = "过滤 0 人在线的服务器",
						checked = settings.onlyNonEmpty,
						onCheckedChange = { onSettingsChange(settings.copy(onlyNonEmpty = it)) },
					)
					SettingSwitch(
						title = "按 Ping 排序",
						subtitle = "Ping 未知的服务器排在最后",
						checked = settings.sortByPing,
						onCheckedChange = { onSettingsChange(settings.copy(sortByPing = it)) },
					)
				}
			}
			item {
				SectionCard("数据") {
					TextButton(onClick = onClearPings) { Text("清除 Ping 缓存") }
					TextButton(onClick = onClearFriends, enabled = friendCount > 0) {
						Text("清除好友（$friendCount）")
					}
				}
			}
			item {
				SectionCard("关于") {
					Text(
						text = "DDNet Mobile MVP 0.2 · 数据源 master1.ddnet.org",
						style = MaterialTheme.typography.bodySmall,
						color = MaterialTheme.colorScheme.onSurfaceVariant,
					)
				}
			}
		}
	}
}

@Composable
private fun SectionCard(title: String, content: @Composable () -> Unit) {
	Surface(
		shape = RoundedCornerShape(18.dp),
		color = MaterialTheme.colorScheme.surface,
		border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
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
			Text(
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
private fun EmptyState(title: String, subtitle: String) {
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
