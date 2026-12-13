package org.ddnet.client

import android.content.ClipData
import android.content.ClipboardManager
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Star
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.SmallFloatingActionButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import java.util.Locale
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class, ExperimentalLayoutApi::class)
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
	selectedCountry: String = "",
	onSelectCountry: (String) -> Unit = {},
	selectedMode: String = "",
	onSelectMode: (String) -> Unit = {},
	onlyNonEmpty: Boolean,
	onToggleOnlyNonEmpty: () -> Unit,
	pings: Map<String, Int?>,
	pingSortStale: Boolean = false,
	onResort: () -> Unit = {},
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
	var pinnedFiltersCsv by rememberSaveable { mutableStateOf("") }
	val pinnedKeys = remember(pinnedFiltersCsv) {
		pinnedFiltersCsv.split("\n").map { it.trim() }.filter { it.isNotEmpty() }
	}
	fun togglePinnedFilter(key: String) {
		val next = pinnedKeys.toMutableList()
		if(key in next) next.remove(key) else next.add(key)
		pinnedFiltersCsv = next.joinToString("\n")
	}
	fun toggleCountryCodes(codesCsv: String) {
		val codes = codesCsv.split(",").map { it.trim() }.filter { it.isNotEmpty() }
		val current = selectedCountry.split(",").map { it.trim() }.filter { it.isNotEmpty() }.toMutableSet()
		if(codes.all { it in current }) current.removeAll(codes.toSet()) else current.addAll(codes)
		onSelectCountry(current.sorted().joinToString(","))
	}
	fun toggleModeType(type: String) {
		val current = selectedMode.split(",").map { it.trim() }.filter { it.isNotEmpty() }.toMutableSet()
		if(type in current) current.remove(type) else current.add(type)
		onSelectMode(current.joinToString(","))
	}
	var searching by rememberSaveable { mutableStateOf(false) }
	var sortMenuOpen by remember { mutableStateOf(false) }
	var scrollToTopOnUpdate by remember { mutableStateOf(false) }
	val showBackToTop by remember(listState) { derivedStateOf { listState.firstVisibleItemIndex >= 5 } }
	LaunchedEffect(listState, frameMetrics, active) {
		if(frameMetrics != null && active) {
			snapshotFlow { listState.isScrollInProgress }.collect(frameMetrics::setServerScrolling)
		}
	}
	val scope = rememberCoroutineScope()
	val motionScheme = MaterialTheme.motionScheme
	val favoritesByAddress = remember(favorites) { favorites.associateBy { it.key } }
	val serversByAddress = remember(allServers) { allServers.associateBy { it.address } }
	val bookmarks = when(shortcuts) {
		"收藏" -> favorites
		"最近观战" -> recent
		else -> null
	}
	// 仅在查看「收藏 / 最近观战」时按书签过滤，延迟在单卡内细粒度读取以维持 120Hz 滚动性能。
	val rows = remember(bookmarks, servers, serversByAddress, query) {
		bookmarks?.filter { bookmark ->
			val term = query.trim()
			term.isEmpty() || bookmark.name.contains(term, true) ||
				(serversByAddress[bookmark.key]?.mapName?.contains(term, true) == true)
		}?.map { bookmark ->
			serversByAddress[bookmark.key] ?: ServerInfo(
				address = bookmark.key, name = bookmark.name, mapName = "", gameType = "",
				communityId = "", location = "", players = 0, maxPlayers = 0,
				clients = emptyList(), connectAddress = bookmark.address,
			)
		} ?: servers
	}
	val totals = remember(allServers) { allServers.sumOf { it.players } to allServers.sumOf { it.maxPlayers } }
	val countryOptions = remember(allServers) {
		val byLabel = linkedMapOf<String, MutableSet<String>>()
		val counts = mutableMapOf<String, Int>()
		val unknownCodes = linkedSetOf<String>()
		var unknownCount = 0
		for(server in allServers) {
			val raw = server.location.trim()
			val code = raw.substringAfter(':', raw).trim().lowercase(Locale.ROOT)
			if(code.isEmpty()) {
				unknownCodes.add("__unknown__")
				unknownCount++
				continue
			}
			val label = formatServerLocation(code)
			if(label == code.uppercase(Locale.ROOT)) {
				unknownCodes.add(code)
				unknownCount++
				continue
			}
			byLabel.getOrPut(label) { mutableSetOf() }.add(code)
			counts[label] = (counts[label] ?: 0) + 1
		}
		val options = byLabel.entries.map { (label, codes) -> Triple(label, codes.sorted().joinToString(","), counts[label] ?: 0) }
			.sortedByDescending { it.third }
			.map { it.first to it.second }
		if(unknownCodes.isEmpty()) options else options + ("未知" to unknownCodes.joinToString(","))
	}
	val modeOptions = remember(allServers) {
		val trimmed = allServers.map { it.gameType.trim() }.filter { it.isNotEmpty() }
		val counts = trimmed.groupingBy { it.lowercase(Locale.ROOT) }.eachCount()
		val display = trimmed.groupBy { it.lowercase(Locale.ROOT) }
			.mapValues { (_, values) -> values.groupingBy { it }.eachCount().maxByOrNull { it.value }?.key ?: values.first() }
		// 与原版一致只展示常用类型：按服务器数取前 8，避免上百种小众模式淹没筛选。
		counts.entries.sortedByDescending { it.value }.take(8).mapNotNull { display[it.key] }
	}
	BackHandler(enabled = active && searching) { searching = false; onQueryChange("") }
	LaunchedEffect(shortcuts) { listState.scrollToItem(0) }
	LaunchedEffect(populationSort, sortByPing, reverseSort, selectedCommunity, selectedCountry, selectedMode, onlyNonEmpty) {
		listState.scrollToItem(0)
	}
	LaunchedEffect(servers) {
		if(scrollToTopOnUpdate) {
			listState.scrollToItem(0)
			scrollToTopOnUpdate = false
		}
	}

	Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
		ScreenHeader(
			title = "服务器",
			subtitle = "${allServers.size} 个服务器 · ${totals.first}/${totals.second} 在线",
		) {
			IconButton(onClick = { searching = !searching; if(!searching) onQueryChange("") }) {
				Icon(if(searching) Icons.Filled.Close else Icons.Filled.Search, if(searching) "关闭搜索" else "搜索")
			}
			IconButton(onClick = { direct = true }) {
				Icon(Icons.Filled.Add, "手动直连")
			}
			IconButton(onClick = onRefresh, enabled = !refreshing) {
				Icon(Icons.Filled.Refresh, "刷新")
			}
		}

		AnimatedVisibility(
			visible = active && searching,
			enter = expandVertically(motionScheme.fastSpatialSpec()) + fadeIn(motionScheme.fastEffectsSpec()),
			exit = shrinkVertically(motionScheme.fastSpatialSpec()) + fadeOut(motionScheme.fastEffectsSpec()),
		) {
			val focus = remember { FocusRequester() }
			val keyboard = LocalSoftwareKeyboardController.current
			LaunchedEffect(Unit) { focus.requestFocus(); keyboard?.show() }
			LobbySearchField(query, onQueryChange, "搜索服务器或地图", Modifier.focusRequester(focus))
		}

		Row(
			modifier = Modifier
				.fillMaxWidth()
				.padding(start = 16.dp, end = 8.dp, bottom = 4.dp),
			verticalAlignment = Alignment.CenterVertically,
		) {
			Row(
				modifier = Modifier
					.weight(1f)
					.horizontalScroll(rememberScrollState()),
				horizontalArrangement = Arrangement.spacedBy(8.dp),
			) {
				if(selectedCommunity != "all" && "community:$selectedCommunity" !in pinnedKeys) {
					val communityLabel = communities[selectedCommunity]?.name ?: selectedCommunity
					FilterChip(
						selected = true,
						onClick = { filtersOpen = true },
						label = { Text(communityLabel, maxLines = 1, overflow = TextOverflow.Ellipsis) },
					)
				}
				if(selectedCountry.isNotEmpty() && "country:$selectedCountry" !in pinnedKeys) {
					val countryLabel = countryOptions.firstOrNull { it.second == selectedCountry }?.first ?: selectedCountry
					FilterChip(
						selected = true,
						onClick = { filtersOpen = true },
						label = { Text(countryLabel, maxLines = 1, overflow = TextOverflow.Ellipsis) },
					)
				}
				if(selectedMode.isNotEmpty() && "mode:$selectedMode" !in pinnedKeys) {
					FilterChip(
						selected = true,
						onClick = { filtersOpen = true },
						label = { Text(selectedMode, maxLines = 1, overflow = TextOverflow.Ellipsis) },
					)
				}
				for(key in pinnedKeys) {
					when {
						key.startsWith("shortcut:") -> {
							val label = key.removePrefix("shortcut:")
							FilterChip(
								selected = shortcuts == label,
								onClick = { shortcuts = if(shortcuts == label) null else label },
								label = { Text(label, maxLines = 1, overflow = TextOverflow.Ellipsis) },
								leadingIcon = { Icon(Icons.Filled.Star, contentDescription = null, modifier = Modifier.size(16.dp)) },
							)
						}
						key.startsWith("community:") -> {
							val id = key.removePrefix("community:")
							val community = communities[id] ?: continue
							FilterChip(
								selected = selectedCommunity == id,
								onClick = {
									onSelectCommunity(if(selectedCommunity == id) "all" else id)
									shortcuts = null
								},
								label = { Text(community.name, maxLines = 1, overflow = TextOverflow.Ellipsis) },
								leadingIcon = { Icon(Icons.Filled.Star, contentDescription = null, modifier = Modifier.size(16.dp)) },
							)
						}
						key.startsWith("country:") -> {
							val codes = key.removePrefix("country:")
							val label = countryOptions.firstOrNull { it.second == codes }?.first ?: codes
							val codeSet = codes.split(",").map { it.trim() }.filter { it.isNotEmpty() }
							val currentSet = selectedCountry.split(",").map { it.trim() }.filter { it.isNotEmpty() }.toSet()
							FilterChip(
								selected = codeSet.all { it in currentSet },
								onClick = { toggleCountryCodes(codes) },
								label = { Text(label, maxLines = 1, overflow = TextOverflow.Ellipsis) },
								leadingIcon = { Icon(Icons.Filled.Star, contentDescription = null, modifier = Modifier.size(16.dp)) },
							)
						}
						key.startsWith("mode:") -> {
							val type = key.removePrefix("mode:")
							FilterChip(
								selected = type in selectedMode.split(",").map { it.trim() },
								onClick = { toggleModeType(type) },
								label = { Text(type, maxLines = 1, overflow = TextOverflow.Ellipsis) },
								leadingIcon = { Icon(Icons.Filled.Star, contentDescription = null, modifier = Modifier.size(16.dp)) },
							)
						}
					}
				}
			}
			Box {
				val hasSort = shortcuts == null && (populationSort || sortByPing)
				val ascending = if(populationSort) reverseSort else !reverseSort
				Row(verticalAlignment = Alignment.CenterVertically) {
					if(hasSort && pingSortStale) {
						TextButton(
							onClick = {
								scrollToTopOnUpdate = true
								onResort()
							},
							contentPadding = PaddingValues(horizontal = 8.dp, vertical = 0.dp),
						) { Text("重排", maxLines = 1) }
					}
					TextButton(onClick = { sortMenuOpen = true }) {
						Text(
							text = when {
								!hasSort -> "排序"
								populationSort -> "人数与延迟"
								else -> "延迟"
							},
							maxLines = 1,
							overflow = TextOverflow.Ellipsis,
						)
						Icon(
							imageVector = when {
								!hasSort -> Icons.Filled.ArrowDropDown
								ascending -> Icons.Filled.KeyboardArrowUp
								else -> Icons.Filled.KeyboardArrowDown
							},
							contentDescription = if(!hasSort) null else if(ascending) "升序" else "降序",
							modifier = Modifier.size(18.dp),
						)
					}
				}
				val sortOptions = listOf(
					Triple(null, false, "默认（人数优先）"),
					Triple(false, false, "延迟从低到高"),
					Triple(false, true, "延迟从高到低"),
					Triple(true, false, "综合 · 低延迟且人数多优先"),
					Triple(true, true, "综合 · 反向排列"),
				)
				DropdownMenu(active && sortMenuOpen, onDismissRequest = { sortMenuOpen = false }) {
					for((population, reverse, label) in sortOptions) {
						val isCurrent = when(population) {
							null -> !populationSort && !sortByPing && !reverseSort
							false -> !populationSort && sortByPing && reverseSort == reverse
							true -> populationSort && reverseSort == reverse
						}
						DropdownMenuItem(
							text = { Text(label) },
							trailingIcon = if(isCurrent) ({
								Icon(Icons.Filled.Check, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
							}) else null,
							onClick = {
								sortMenuOpen = false
								shortcuts = null
								scrollToTopOnUpdate = true
								onSort(population, reverse)
							},
						)
					}
				}
			}
			IconButton(onClick = { filtersOpen = true }) {
				Icon(Icons.AutoMirrored.Filled.List, "全部筛选")
			}
		}

		if(active && filtersOpen) {
			ServerFilterSheet(
				communities = communities.values.toList(),
				allCount = allServers.size,
				allPlayers = totals.first,
				countryOptions = countryOptions,
				modeOptions = modeOptions,
				initialCountry = selectedCountry,
				initialMode = selectedMode,
				initialCommunity = selectedCommunity,
				initialShortcuts = shortcuts,
				onlyNonEmpty = onlyNonEmpty,
				pinnedKeys = pinnedKeys,
				onToggleOnlyNonEmpty = onToggleOnlyNonEmpty,
				onTogglePin = { togglePinnedFilter(it) },
				onDismiss = { filtersOpen = false },
				onCommit = { community, country, mode, newShortcuts ->
					onSelectCommunity(community)
					onSelectCountry(country)
					onSelectMode(mode)
					shortcuts = newShortcuts
				},
			)
		}

		if(active && direct) {
			val normalized = normalizeServerAddress(address)
			val invalid = address.isNotBlank() && normalized == null
			val focus = remember { FocusRequester() }
			LaunchedEffect(Unit) { focus.requestFocus() }
			val submit = {
				val endpoint = normalized
				if(endpoint != null) {
					direct = false
					onBookmark(ServerBookmark(endpoint, endpoint.substringAfter("://")))
				}
			}
			AlertDialog(
				onDismissRequest = { direct = false },
				title = { Text("手动直连") },
				text = {
					OutlinedTextField(
						value = address,
						onValueChange = { address = it.take(512) },
						label = { Text("服务器地址") },
						placeholder = { Text("127.0.0.1:8303") },
						singleLine = true,
						isError = invalid,
						supportingText = {
							Text(if(invalid) "请输入有效地址和端口，例如 127.0.0.1:8303" else "格式为 IP:端口 或 域名:端口")
						},
						keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Done),
						keyboardActions = KeyboardActions(onDone = { submit() }),
						modifier = Modifier.fillMaxWidth().focusRequester(focus),
					)
				},
				confirmButton = {
					Button(enabled = normalized != null, onClick = submit) { Text("连接") }
				},
				dismissButton = {
					TextButton(onClick = { direct = false }) { Text("取消") }
				},
			)
		}

		if(state is LobbyState.Ready) {
			Box(Modifier.fillMaxWidth().height(3.dp)) {
				if(refreshing) LinearProgressIndicator(Modifier.fillMaxWidth())
			}
			if(refreshError != null) {
				StatusNoticeBanner(
					message = "显示缓存服务器列表 · $refreshError",
					isError = true,
					actionLabel = "重试",
					onAction = onRefresh,
					modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
				)
			} else if(state.cached) {
				StatusNoticeBanner(
					message = "正在显示上次缓存的服务器列表，后台同步中…",
					modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
				)
			}
		}

		Box(Modifier.weight(1f)) {
			when {
				bookmarks == null && state is LobbyState.Loading -> LoadingState()
				bookmarks == null && state is LobbyState.Error -> ErrorState(state.message, onRefresh)
				rows.isEmpty() -> EmptyState(
					title = shortcuts?.let { "暂无${it}记录" } ?: "没有符合条件的服务器",
					subtitle = if(shortcuts == "收藏") "点击服务器卡片右侧星标即可加入收藏。" else "尝试调整搜索关键词或社区筛选。",
				)
				else -> LazyColumn(
					state = listState,
					contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 24.dp),
					verticalArrangement = Arrangement.spacedBy(8.dp),
					modifier = Modifier.fillMaxSize(),
				) {
					items(rows, key = { it.address }, contentType = { "server" }) { server ->
						val stored = favoritesByAddress[server.address]
						ServerCard(
							server = server,
							pings = pings,
							favorite = stored != null,
							onSpectate = onSpectate,
							onToggleFavorite = { item ->
								val current = favoritesByAddress[item.address]
								if(current != null) onRemoveFavorite(current) else onFavorite(item)
							},
						)
					}
				}
			}
			BackToTopButton(
				visible = showBackToTop,
				onClick = { scope.launch { listState.animateScrollToItem(0) } },
				modifier = Modifier.align(Alignment.BottomEnd).padding(16.dp),
			)
		}
	}
}

@Composable
private fun CommunityFilterRow(
	title: String,
	subtitle: String,
	selected: Boolean,
	favorite: Boolean? = null,
	onToggleFavorite: (() -> Unit)? = null,
	onClick: () -> Unit,
) {
	ListItem(
		colors = transparentListItemColors(),
		headlineContent = { Text(title) },
		supportingContent = { Text(subtitle) },
		modifier = Modifier.selectable(selected, role = Role.RadioButton, onClick = onClick),
		trailingContent = {
			Row(verticalAlignment = Alignment.CenterVertically) {
				if(favorite != null && onToggleFavorite != null) {
					IconButton(onClick = onToggleFavorite) {
						Icon(
							imageVector = Icons.Filled.Star,
							contentDescription = if(favorite) "取消收藏社区" else "收藏社区",
							tint = if(favorite) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outline,
						)
					}
				}
				RadioButton(selected, onClick = null)
			}
		},
	)
}


private fun LazyListScope.filterSectionHeader(key: String, title: String) {
	item(key = key) {
		Box(Modifier.padding(horizontal = 16.dp)) { LobbySectionHeader(title) }
	}
}

@Composable
private fun FilterPinIcon(pinned: Boolean, onToggle: () -> Unit) {
	IconButton(onClick = onToggle, modifier = Modifier.size(28.dp)) {
		Icon(
			imageVector = Icons.Filled.Star,
			contentDescription = if(pinned) "取消顶栏常驻" else "顶栏常驻",
			tint = if(pinned) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outline,
			modifier = Modifier.size(16.dp),
		)
	}
}

@OptIn(ExperimentalLayoutApi::class)
private fun LazyListScope.countryFilterItems(
	options: List<Pair<String, String>>,
	selectedCsv: String,
	pinnedKeys: Set<String>,
	onTogglePin: (String) -> Unit,
	onSelect: (String) -> Unit,
) {
	val selected = selectedCsv.split(",").map { it.trim() }.filter { it.isNotEmpty() }.toSet()
	filterSectionHeader("country_header", "国家/地区")
	item(key = "country_chips") {
		FlowRow(
			modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp),
			horizontalArrangement = Arrangement.spacedBy(8.dp),
			verticalArrangement = Arrangement.spacedBy(8.dp),
		) {
			FilterChip(
				selected = selected.isEmpty(),
				onClick = { onSelect("") },
				label = { Text("全部") },
			)
			for((label, codesCsv) in options) {
				val codes = codesCsv.split(",").map { it.trim() }.filter { it.isNotEmpty() }
				val isSelected = codes.all { it in selected }
				FilterChip(
					selected = isSelected,
					onClick = {
						val next = selected.toMutableSet()
						if(isSelected) codes.forEach { next.remove(it) } else codes.forEach { next.add(it) }
						onSelect(next.sorted().joinToString(","))
					},
					label = { Text(label, maxLines = 1, overflow = TextOverflow.Ellipsis) },
					trailingIcon = { FilterPinIcon(pinned = "country:$codesCsv" in pinnedKeys, onToggle = { onTogglePin("country:$codesCsv") }) },
				)
			}
		}
	}
}

@OptIn(ExperimentalLayoutApi::class)
private fun LazyListScope.modeFilterItems(
	options: List<String>,
	selectedCsv: String,
	pinnedKeys: Set<String>,
	onTogglePin: (String) -> Unit,
	onSelect: (String) -> Unit,
) {
	val selected = selectedCsv.split(",").map { it.trim() }.filter { it.isNotEmpty() }.toSet()
	filterSectionHeader("mode_header", "游戏模式")
	item(key = "mode_chips") {
		FlowRow(
			modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp),
			horizontalArrangement = Arrangement.spacedBy(8.dp),
			verticalArrangement = Arrangement.spacedBy(8.dp),
		) {
			FilterChip(
				selected = selected.isEmpty(),
				onClick = { onSelect("") },
				label = { Text("全部") },
			)
			for(mode in options) {
				val isSelected = mode in selected
				FilterChip(
					selected = isSelected,
					onClick = {
						val next = selected.toMutableSet()
						if(isSelected) next.remove(mode) else next.add(mode)
						onSelect(next.joinToString(","))
					},
					label = { Text(mode, maxLines = 1, overflow = TextOverflow.Ellipsis) },
					trailingIcon = { FilterPinIcon(pinned = "mode:$mode" in pinnedKeys, onToggle = { onTogglePin("mode:$mode") }) },
				)
			}
		}
	}
}

private fun LazyListScope.communityFilterItems(
	communities: List<CommunityInfo>,
	allCount: Int,
	allPlayers: Int,
	selectedCommunity: String,
	pinnedKeys: Set<String>,
	onTogglePin: (String) -> Unit,
	onSelect: (String) -> Unit,
) {
	filterSectionHeader("community_header", "社区")
	item(key = "community_all") {
		CommunityFilterRow(
			title = "全部社区",
			subtitle = "$allCount 服 · $allPlayers 在线",
			selected = selectedCommunity == "all",
			onClick = { onSelect("all") },
		)
	}
	items(communities, key = { it.id }) { community ->
		CommunityFilterRow(
			title = community.name,
			subtitle = "${community.serverCount} 服 · ${community.onlinePlayers} 在线",
			selected = selectedCommunity == community.id,
			favorite = "community:${community.id}" in pinnedKeys,
			onToggleFavorite = { onTogglePin("community:${community.id}") },
			onClick = { onSelect(community.id) },
		)
	}
}


@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ServerFilterSheet(
	communities: List<CommunityInfo>,
	allCount: Int,
	allPlayers: Int,
	countryOptions: List<Pair<String, String>>,
	modeOptions: List<String>,
	initialCountry: String,
	initialMode: String,
	initialCommunity: String,
	initialShortcuts: String?,
	onlyNonEmpty: Boolean,
	pinnedKeys: List<String>,
	onToggleOnlyNonEmpty: () -> Unit,
	onTogglePin: (String) -> Unit,
	onDismiss: () -> Unit,
	onCommit: (community: String, country: String, mode: String, shortcuts: String?) -> Unit,
) {
	// 打开时冻结选项并使用草稿状态，关闭弹层时一次性提交：避免筛选过程中触发整页重组导致滚动卡顿。
	val frozenCountries = remember { countryOptions }
	val frozenModes = remember { modeOptions }
	var draftCountry by remember { mutableStateOf(initialCountry) }
	var draftMode by remember { mutableStateOf(initialMode) }
	var draftShortcuts by remember { mutableStateOf(initialShortcuts) }
	var draftCommunity by remember { mutableStateOf(initialCommunity) }
	fun commitAndDismiss(community: String = draftCommunity) {
		onCommit(community, draftCountry, draftMode, draftShortcuts)
		onDismiss()
	}
	val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = false)
	ModalBottomSheet(onDismissRequest = { commitAndDismiss() }, sheetState = sheetState) {
		LazyColumn(
			modifier = Modifier.fillMaxWidth().fillMaxHeight(0.88f).navigationBarsPadding(),
			contentPadding = PaddingValues(bottom = 16.dp),
		) {
			item(key = "filter_header") {
				Row(
					modifier = Modifier.fillMaxWidth().padding(start = 20.dp, end = 12.dp, bottom = 4.dp),
					verticalAlignment = Alignment.CenterVertically,
				) {
					Text("全部筛选", Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
					if(draftCommunity != "all" || draftCountry.isNotEmpty() || draftMode.isNotEmpty() || draftShortcuts != null || !onlyNonEmpty) {
						TextButton(onClick = {
							draftCommunity = "all"
							draftCountry = ""
							draftMode = ""
							draftShortcuts = null
							if(!onlyNonEmpty) onToggleOnlyNonEmpty()
						}) { Text("重置") }
					}
				}
			}
			item(key = "only_nonempty") {
				ListItem(
					colors = transparentListItemColors(),
					headlineContent = { Text("仅看有人服务器") },
					supportingContent = { Text("过滤掉当前 0 人在线的空服务器") },
					trailingContent = { Switch(onlyNonEmpty, onCheckedChange = { onToggleOnlyNonEmpty() }) },
				)
			}
			item(key = "filter_divider") {
				HorizontalDivider(Modifier.padding(horizontal = 16.dp, vertical = 4.dp))
			}
			quickFilterItems(draftShortcuts, pinnedKeys.toSet(), onTogglePin) { draftShortcuts = it }
			countryFilterItems(frozenCountries, draftCountry, pinnedKeys.toSet(), onTogglePin) { draftCountry = it }
			modeFilterItems(frozenModes, draftMode, pinnedKeys.toSet(), onTogglePin) { draftMode = it }
			communityFilterItems(
				communities = communities,
				allCount = allCount,
				allPlayers = allPlayers,
				selectedCommunity = draftCommunity,
				pinnedKeys = pinnedKeys.toSet(),
				onTogglePin = onTogglePin,
				onSelect = { id -> commitAndDismiss(id) },
			)
		}
	}
}

@OptIn(ExperimentalLayoutApi::class)
private fun LazyListScope.quickFilterItems(selected: String?, pinnedKeys: Set<String>, onTogglePin: (String) -> Unit, onSelect: (String?) -> Unit) {
	filterSectionHeader("quick_header", "快捷筛选")
	item(key = "quick_chips") {
		FlowRow(
			modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp),
			horizontalArrangement = Arrangement.spacedBy(8.dp),
			verticalArrangement = Arrangement.spacedBy(8.dp),
		) {
			for(label in listOf("收藏", "最近观战")) {
				FilterChip(
					selected = selected == label,
					onClick = { onSelect(if(selected == label) null else label) },
					label = { Text(label) },
					trailingIcon = { FilterPinIcon(pinned = "shortcut:$label" in pinnedKeys, onToggle = { onTogglePin("shortcut:$label") }) },
				)
			}
		}
	}
}

private val DifficultyBadgeShape = RoundedCornerShape(8.dp)

internal fun ServerInfo.displayName(): String = displayName

@Composable
private fun ServerPingBadge(address: String, fallbackPing: Int, pings: Map<String, Int?>) {
	val pingMs = if(address in pings) (pings[address] ?: -2) else fallbackPing
	PingStatusPill(pingMs)
}

@Composable
private fun ServerCard(
	server: ServerInfo,
	pings: Map<String, Int?>,
	favorite: Boolean,
	onSpectate: (ServerInfo) -> Unit,
	onToggleFavorite: (ServerInfo) -> Unit,
) {
	Row(
		modifier = Modifier
			.fillMaxWidth()
			.clip(MaterialTheme.shapes.medium)
			.background(MaterialTheme.colorScheme.surfaceContainerLow)
			.clickable { onSpectate(server) }
			.padding(start = 16.dp, end = 10.dp, top = 12.dp, bottom = 12.dp),
		verticalAlignment = Alignment.CenterVertically,
		horizontalArrangement = Arrangement.spacedBy(8.dp),
	) {
		Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
			Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
				if(server.hasPassword) {
					Icon(
						imageVector = Icons.Filled.Lock,
						contentDescription = "需要密码",
						tint = MaterialTheme.colorScheme.onSurfaceVariant,
						modifier = Modifier.size(15.dp),
					)
				}
				Text(
					text = server.displayName,
					style = MaterialTheme.typography.titleMedium,
					maxLines = 2,
					overflow = TextOverflow.Ellipsis,
				)
			}
			Row(
				modifier = Modifier.fillMaxWidth(),
				verticalAlignment = Alignment.CenterVertically,
				horizontalArrangement = Arrangement.spacedBy(8.dp),
			) {
				Text(
					text = server.mapName.ifBlank { server.connectAddress.substringAfter("://") },
					modifier = Modifier.weight(1f, fill = false),
					style = MaterialTheme.typography.bodyMedium,
					color = MaterialTheme.colorScheme.onSurfaceVariant,
					maxLines = 1,
					overflow = TextOverflow.Ellipsis,
				)
				if(server.mapDifficultyLabel.isNotEmpty()) {
					Text(
						text = server.mapDifficultyLabel,
						color = MaterialTheme.colorScheme.onSurfaceVariant,
						modifier = Modifier
							.clip(DifficultyBadgeShape)
							.background(MaterialTheme.colorScheme.surfaceContainerHigh)
							.padding(horizontal = 6.dp, vertical = 2.dp),
						style = MaterialTheme.typography.labelSmall,
						maxLines = 1,
					)
				}
			}
			val modeText = server.gameType.trim()
			if(server.regionLabel.isNotEmpty() || modeText.isNotEmpty()) {
				Row(
					modifier = Modifier.fillMaxWidth(),
					verticalAlignment = Alignment.CenterVertically,
					horizontalArrangement = Arrangement.spacedBy(6.dp),
				) {
					if(server.regionLabel.isNotEmpty()) {
						Text(
							text = server.regionLabel,
							color = MaterialTheme.colorScheme.onSecondaryContainer,
							modifier = Modifier
								.clip(DifficultyBadgeShape)
								.background(MaterialTheme.colorScheme.secondaryContainer.copy(alpha = 0.72f))
								.padding(horizontal = 6.dp, vertical = 2.dp),
							style = MaterialTheme.typography.labelSmall,
							maxLines = 1,
						)
					}
					if(modeText.isNotEmpty()) {
						Text(
							text = modeText,
							color = MaterialTheme.colorScheme.onSurfaceVariant,
							modifier = Modifier
								.clip(DifficultyBadgeShape)
								.background(MaterialTheme.colorScheme.surfaceContainerHigh)
								.padding(horizontal = 6.dp, vertical = 2.dp),
							style = MaterialTheme.typography.labelSmall,
							maxLines = 1,
							overflow = TextOverflow.Ellipsis,
						)
					}
				}
			}
		}
		Column(
			horizontalAlignment = Alignment.End,
			verticalArrangement = Arrangement.spacedBy(4.dp),
		) {
			Box(
				modifier = Modifier
					.size(36.dp)
					.clip(CircleShape)
					.clickable(role = Role.Button) { onToggleFavorite(server) },
				contentAlignment = Alignment.Center,
			) {
				Icon(
					imageVector = Icons.Filled.Star,
					contentDescription = if(favorite) "取消收藏" else "收藏",
					tint = if(favorite) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outline,
				)
			}
			ServerPingBadge(server.address, server.pingMs, pings)
			Text(
				text = if(server.maxPlayers > 0) "${server.players}/${server.maxPlayers}" else "—",
				style = MaterialTheme.typography.labelMedium,
				color = if(server.players > 0) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
			)
		}
	}
}

private enum class FriendFilter(val label: String) {
	All("全部"),
	Online("在线"),
	Offline("离线"),
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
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
	onClearImportResult: () -> Unit = {},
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
	onNotice: (String) -> Unit = {},
) {
	var newFriend by rememberSaveable { mutableStateOf("") }
	var addError by rememberSaveable { mutableStateOf("") }
	var adding by rememberSaveable { mutableStateOf(false) }
	var confirmClear by rememberSaveable { mutableStateOf(false) }
	var pendingRemove by remember { mutableStateOf<FriendEntry?>(null) }
	var menuOpen by remember { mutableStateOf(false) }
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
			.background(MaterialTheme.colorScheme.surface),
	) {
		val summary = if(presenceKnown) "$onlineCount 位在线" else "在线状态待同步"
		ScreenHeader("好友", "${friends.size} 位好友 · $summary") {
			IconButton(onClick = { adding = true }) {
				Icon(Icons.Filled.Add, contentDescription = "添加好友")
			}
			Box {
				IconButton(onClick = { menuOpen = true }) {
					Icon(Icons.Filled.MoreVert, contentDescription = "更多操作")
				}
				DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
					DropdownMenuItem(
						text = { Text(if(importing) "正在导入…" else "导入 CFG 好友") },
						enabled = !importing,
						onClick = {
							menuOpen = false
							onImport()
						},
					)
					DropdownMenuItem(
						text = { Text("清除全部好友", color = if(friends.isNotEmpty()) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant) },
						enabled = friends.isNotEmpty(),
						onClick = {
							menuOpen = false
							confirmClear = true
						},
					)
				}
			}
		}
		if(importResult.isNotEmpty()) {
			StatusNoticeBanner(
				message = importResult,
				isError = importResult.startsWith("导入失败"),
				onDismiss = onClearImportResult,
				modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
			)
		}
		LobbySearchField(search, onFriendSearchChange, "搜索玩家名 / ID")
		if(friends.isNotEmpty()) {
			SingleChoiceSegmentedButtonRow(
				modifier = Modifier
					.fillMaxWidth()
					.padding(horizontal = 16.dp, vertical = 6.dp),
			) {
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
		}
		if(query.isNotBlank() && profileSearching && (groupEntries.any { it.second.isNotEmpty() } || matches.isNotEmpty() || offlineMatch != null)) {
			LinearProgressIndicator(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 2.dp))
		}
		if(confirmClear) {
			AlertDialog(
				onDismissRequest = { confirmClear = false },
				title = { Text("清除全部好友？") },
				text = { Text("将移除当前列表中的全部 ${friends.size} 位好友，此操作无法撤销。") },
				confirmButton = {
					TextButton(onClick = { confirmClear = false; onClearFriends() }) {
						Text("清除", color = MaterialTheme.colorScheme.error)
					}
				},
				dismissButton = { TextButton(onClick = { confirmClear = false }) { Text("取消") } },
			)
		}
		pendingRemove?.let { target ->
			AlertDialog(
				onDismissRequest = { pendingRemove = null },
				title = { Text("移除好友") },
				text = { Text("确定将「${target.label}」从好友列表中移除吗？") },
				confirmButton = {
					TextButton(onClick = {
						pendingRemove = null
						onRemoveFriend(target.key)
					}) { Text("移除", color = MaterialTheme.colorScheme.error) }
				},
				dismissButton = { TextButton(onClick = { pendingRemove = null }) { Text("取消") } },
			)
		}
		if(adding) {
			val dismiss = {
				adding = false
				newFriend = ""
				addError = ""
			}
			val submitAdd = {
				val name = newFriend.trim()
				if(name.isNotEmpty()) {
					if(friends.any { it.key == FriendEntry(name).key }) {
						addError = "该好友已在列表中"
					} else {
						onAddFriend(name)
						dismiss()
					}
				}
			}
			val focus = remember { FocusRequester() }
			LaunchedEffect(Unit) { focus.requestFocus() }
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
						keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
						keyboardActions = KeyboardActions(onDone = { submitAdd() }),
						modifier = Modifier.fillMaxWidth().focusRequester(focus),
					)
				},
				confirmButton = {
					Button(enabled = newFriend.isNotBlank(), onClick = submitAdd) { Text("添加") }
				},
				dismissButton = { TextButton(onClick = dismiss) { Text("取消") } },
			)
		}
		if(groupEntries.all { it.second.isEmpty() } && matches.isEmpty() && offlineMatch == null && profileSearching) {
			Box(modifier = Modifier.weight(1f).fillMaxWidth()) {
				LoadingState("正在查询玩家…")
			}
		} else if(friends.isEmpty() && query.isBlank()) {
			Box(modifier = Modifier.weight(1f), contentAlignment = Alignment.Center) {
				Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
					EmptyState("还没有好友", "添加好友或从电脑端导入 CFG 文件。", Icons.Filled.Person)
				}
				Row(
					modifier = Modifier
						.align(Alignment.BottomCenter)
						.padding(bottom = 32.dp),
					horizontalArrangement = Arrangement.spacedBy(12.dp),
				) {
					OutlinedButton(onClick = onImport, enabled = !importing) {
						Text(if(importing) "导入中…" else "导入 CFG")
					}
					Button(onClick = { adding = true }) { Text("添加好友") }
				}
			}
		} else if(groupEntries.all { it.second.isEmpty() } && matches.isEmpty() && offlineMatch == null) {
			Box(modifier = Modifier.weight(1f)) {
				if(officialLookupFailed || statsLookupFailed) ErrorState("部分玩家档案来源暂时不可用") { lookupAttempt++ }
				else EmptyState("没有匹配的好友", "换个关键词或状态筛选试试", Icons.Filled.Search)
			}
		} else {
			LazyColumn(
				contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 24.dp),
				verticalArrangement = Arrangement.spacedBy(10.dp),
				modifier = Modifier.weight(1f),
			) {
				if(matches.isNotEmpty()) {
					item(key = "search-results") { LobbySectionHeader("在线玩家", matches.size) }
					items(matches, key = { "match:${it.server.address}:${it.client.name}" }) { match ->
						val added = friends.any { it.matches(match.client) }
						Surface(
							shape = MaterialTheme.shapes.medium,
							color = MaterialTheme.colorScheme.surfaceContainerLow,
							modifier = Modifier.fillMaxWidth(),
						) {
							Row(
								modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
								verticalAlignment = Alignment.CenterVertically,
								horizontalArrangement = Arrangement.spacedBy(10.dp),
							) {
								TeeAvatar(match.client.skinName, match.client.colorBody, match.client.colorFeet)
								Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
									CopyPlayerName(match.client.name, onCopied = { onNotice("已复制玩家 ID：${match.client.name}") })
									Text(
										text = match.server.displayName(),
										maxLines = 1,
										overflow = TextOverflow.Ellipsis,
										style = MaterialTheme.typography.bodySmall,
										color = MaterialTheme.colorScheme.onSurfaceVariant,
									)
								}
								TextButton(onClick = { onAddFriend(match.client.name) }, enabled = !added) {
									Text(if(added) "已添加" else "添加")
								}
								FilledTonalButton(
									onClick = { onSpectate(match.server, match.client) },
									contentPadding = PaddingValues(horizontal = 14.dp, vertical = 0.dp),
								) { Text("跟随") }
							}
						}
					}
				}
				offlineMatch?.let { profile ->
					item(key = "offline-search-result") {
						LobbySectionHeader("玩家档案")
						Spacer(Modifier.height(6.dp))
						val added = friends.any { it.name.equals(profile.name, true) && it.clan.isBlank() }
						Surface(
							shape = MaterialTheme.shapes.medium,
							color = MaterialTheme.colorScheme.surfaceContainerLow,
							modifier = Modifier.fillMaxWidth(),
						) {
							Row(
								modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
								verticalAlignment = Alignment.CenterVertically,
								horizontalArrangement = Arrangement.spacedBy(10.dp),
							) {
								TeeAvatar(profile.skinName, profile.colorBody, profile.colorFeet, offlineProfile = true)
								Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
									CopyPlayerName(profile.name, onCopied = { onNotice("已复制玩家 ID：${profile.name}") })
									Text(
										text = if(profile.lastSeen.isBlank()) "已找到官方档案" else "最近在线 ${profile.lastSeen}",
										style = MaterialTheme.typography.bodySmall,
										color = MaterialTheme.colorScheme.onSurfaceVariant,
									)
								}
								FilledTonalButton(onClick = { onAddFriend(profile.name) }, enabled = !added) {
									Text(if(added) "已添加" else "添加")
								}
							}
						}
					}
				}
				for((title, entries) in groupEntries) {
					if(entries.isEmpty()) continue
					item(key = "header:$title") { LobbySectionHeader(title, entries.size) }
					items(entries, key = { "friend:${it.key}" }) { entry ->
						FriendCard(
							entry = entry,
							presences = presenceMap[entry.key].orEmpty(),
							presenceKnown = presenceKnown,
							profile = profiles[entry.name.lowercase(Locale.ROOT)],
							onTogglePin = { onTogglePin(entry.key) },
							onRemove = { pendingRemove = entry },
							onCopied = { onNotice("已复制玩家 ID：${entry.label}") },
							onSpectate = onSpectate,
						)
					}
				}
			}
		}
	}
}

@Composable
private fun CopyPlayerName(name: String, modifier: Modifier = Modifier, onCopied: () -> Unit = {}) {
	val context = LocalContext.current
	Text(
		text = name,
		style = MaterialTheme.typography.titleMedium,
		modifier = modifier.clickable(onClickLabel = "复制玩家 ID") {
			context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(ClipData.newPlainText("DDNet ID", name))
			onCopied()
		},
		maxLines = 1,
		overflow = TextOverflow.Ellipsis,
	)
}

@Composable
private fun FriendCard(
	entry: FriendEntry,
	presences: List<FriendPresence>,
	presenceKnown: Boolean,
	profile: FriendProfile?,
	onTogglePin: () -> Unit,
	onRemove: () -> Unit,
	onCopied: () -> Unit,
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
				Spacer(Modifier.width(12.dp))
				Column(modifier = Modifier.weight(1f)) {
					Row(verticalAlignment = Alignment.CenterVertically) {
						CopyPlayerName(entry.label, Modifier.weight(1f, fill = false), onCopied = onCopied)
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
						imageVector = Icons.Filled.Star,
						contentDescription = if(entry.pinned) "取消置顶" else "置顶",
						tint = if(entry.pinned) MaterialTheme.colorScheme.primary
						else MaterialTheme.colorScheme.outline,
					)
				}
				IconButton(onClick = onRemove) {
					Icon(
						imageVector = Icons.Filled.Delete,
						contentDescription = "移除好友",
						tint = MaterialTheme.colorScheme.onSurfaceVariant,
					)
				}
			}
			if(online) {
				// 服务器顺序由 C++ 视图按 Ping 给出，此处直接渲染。
				presences.forEach { presence ->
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
	Surface(color = MaterialTheme.colorScheme.secondaryContainer, shape = RoundedCornerShape(6.dp)) {
		Text(
			text = "[$clan]",
			modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp),
			color = MaterialTheme.colorScheme.onSecondaryContainer,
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
		shape = MaterialTheme.shapes.small,
		modifier = Modifier
			.fillMaxWidth()
			.padding(top = 8.dp),
	) {
		Row(
			modifier = Modifier
				.clickable(onClick = onSpectate)
				.padding(start = 12.dp, end = 8.dp, top = 8.dp, bottom = 8.dp),
			verticalAlignment = Alignment.CenterVertically,
			horizontalArrangement = Arrangement.spacedBy(8.dp),
		) {
			Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
				Text(
					text = presence.server.displayName(),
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
			PingStatusPill(presence.server.pingMs)
			FilledTonalButton(
				onClick = onSpectate,
				contentPadding = PaddingValues(horizontal = 12.dp, vertical = 0.dp),
			) {
				Text("跟随")
			}
		}
	}
}
