package org.ddnet.client

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

private enum class AdminPage(val title: String) {
	Overview("管理台"), Suspects("可疑队列"), Reports("举报"), Case("案件详情"),
	Watchlist("关注名单"), Audit("审计日志"), Connection("管理服务")
}

private enum class AdminSignal(val title: String) {
	RepeatChat("重复文案"), HighPing("高 Ping"), Report("玩家举报"), Inactive("无活动")
}

private data class AdminCase(
	val id: Int,
	val clientId: Int,
	val name: String,
	val signal: AdminSignal,
	val summary: String,
	val time: String,
	val ping: Int,
	val humanScore: Int,
	val sameIp: Int,
	val reports: Int = 0,
	val closed: Boolean = false,
)

private val sampleCases = listOf(
	AdminCase(1024, 12, "SampleRunner", AdminSignal.RepeatChat, "两名玩家发送了相似的公屏消息", "18:04", 48, 2, 1, reports = 1),
	AdminCase(1023, 27, "SampleTee", AdminSignal.HighPing, "连接采样连续触发高延迟提醒", "17:58", 178, 4, 3),
	AdminCase(1022, 8, "SampleHook", AdminSignal.Report, "举报内容为公屏广告", "17:42", 62, 3, 1, reports = 2, closed = true),
	AdminCase(1021, 35, "SampleJump", AdminSignal.Inactive, "进服后无活动记录", "17:16", 35, 0, 1),
)

private enum class AdminAction(val title: String) {
	Shadow("影子禁言 10 分钟"), Mute("IP 禁言 5 分钟"), Kick("踢出玩家"),
	Watch("加入关注名单"), FalsePositive("标记误报"), Undo("撤销上次处置")
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun AdminWorkspace(onExit: () -> Unit) {
	var page by rememberSaveable { mutableStateOf(AdminPage.Overview) }
	var caseParent by rememberSaveable { mutableStateOf(AdminPage.Overview) }
	var caseId by rememberSaveable { mutableIntStateOf(0) }
	val stateHolder = rememberSaveableStateHolder()
	val goBack = {
		when(page) {
			AdminPage.Overview -> onExit()
			AdminPage.Case -> page = caseParent
			else -> page = AdminPage.Overview
		}
	}
	fun openCase(id: Int) {
		caseParent = page
		caseId = id
		page = AdminPage.Case
	}
	BackHandler(onBack = goBack)
	Scaffold(
		topBar = {
			TopAppBar(
				title = { Text(page.title) },
				navigationIcon = {
					IconButton(onClick = goBack) {
						Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回")
					}
				},
			)
		},
	) { padding ->
		Column(Modifier.fillMaxSize().padding(padding)) {
			Surface(color = MaterialTheme.colorScheme.secondaryContainer, modifier = Modifier.fillMaxWidth()) {
				Text(
					"演示数据 · 管理服务未连接",
					Modifier.padding(horizontal = 20.dp, vertical = 10.dp),
					style = MaterialTheme.typography.labelLarge,
				)
			}
			val motion = MaterialTheme.motionScheme
			AnimatedContent(
				targetState = page,
				transitionSpec = { fadeIn(motion.defaultEffectsSpec()) togetherWith fadeOut(motion.fastEffectsSpec()) },
				label = "Admin page",
				modifier = Modifier.weight(1f),
			) { displayed ->
				stateHolder.SaveableStateProvider(if(displayed == AdminPage.Case) "case:$caseId" else displayed.name) {
					when(displayed) {
						AdminPage.Overview -> AdminOverview(onNavigate = { page = it }, onOpenCase = ::openCase)
						AdminPage.Suspects, AdminPage.Reports ->
							AdminQueue(reports = displayed == AdminPage.Reports, onOpenCase = ::openCase)
						AdminPage.Case -> sampleCases.firstOrNull { it.id == caseId }?.let { AdminCaseDetail(it) }
						AdminPage.Watchlist -> AdminWatchlist(::openCase)
						AdminPage.Audit -> AdminAudit(::openCase)
						AdminPage.Connection -> EmptyState("尚未配置管理服务", "连接 qm-admin 后可登录管理员账号。")
					}
				}
			}
		}
	}
}

@Composable
private fun AdminOverview(onNavigate: (AdminPage) -> Unit, onOpenCase: (Int) -> Unit) {
	val active = sampleCases.filterNot { it.closed }
	val pendingReports = active.sumOf { it.reports }
	LazyColumn(
		modifier = Modifier.fillMaxSize(),
		contentPadding = PaddingValues(horizontal = 16.dp, vertical = 16.dp),
		verticalArrangement = Arrangement.spacedBy(8.dp),
	) {
		item {
			Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
				AdminMetric("在线玩家", "84", Modifier.weight(1f))
				AdminMetric("今日处置", "1", Modifier.weight(1f))
			}
		}
		item { AdminRow("可疑队列", "${active.size} 条待核查") { onNavigate(AdminPage.Suspects) } }
		item { AdminRow("举报", "$pendingReports 条待处理举报") { onNavigate(AdminPage.Reports) } }
		item { Text("最近待处理", Modifier.padding(top = 12.dp, bottom = 4.dp), style = MaterialTheme.typography.titleMedium) }
		items(active.take(2), key = { it.id }) { AdminCaseRow(it) { onOpenCase(it.id) } }
		item { HorizontalDivider(Modifier.padding(vertical = 8.dp)) }
		item { AdminRow("关注名单", "1 位关注玩家") { onNavigate(AdminPage.Watchlist) } }
		item { AdminRow("审计日志", "查看处置和撤销记录") { onNavigate(AdminPage.Audit) } }
		item { AdminRow("管理服务", "未连接") { onNavigate(AdminPage.Connection) } }
	}
}

@Composable
private fun AdminMetric(label: String, value: String, modifier: Modifier) {
	Surface(modifier, shape = MaterialTheme.shapes.medium, color = MaterialTheme.colorScheme.surfaceContainerLow) {
		Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
			Text(label, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
			Text(value, style = MaterialTheme.typography.headlineMedium)
		}
	}
}

@Composable
private fun AdminRow(title: String, subtitle: String, onClick: () -> Unit) {
	Surface(
		onClick = onClick,
		shape = MaterialTheme.shapes.medium,
		color = MaterialTheme.colorScheme.surfaceContainerLow,
		modifier = Modifier.fillMaxWidth(),
	) {
		Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
			Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
				Text(title, style = MaterialTheme.typography.titleMedium)
				Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
			}
			Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null)
		}
	}
}

@Composable
private fun AdminCaseRow(case: AdminCase, onClick: () -> Unit) {
	AdminRow(
		"${case.name} · #${case.id}",
		listOfNotNull(
			"CID ${case.clientId}",
			case.signal.title,
			case.time,
			if(case.reports > 0) "${case.reports} 条举报" else null,
			if(case.closed) "已处理" else "待处理",
		).joinToString(" · "),
		onClick,
	)
}

@Composable
private fun AdminQueue(reports: Boolean, onOpenCase: (Int) -> Unit) {
	var search by rememberSaveable { mutableStateOf("") }
	var openOnly by rememberSaveable { mutableStateOf(reports) }
	var sharedIp by rememberSaveable { mutableStateOf(false) }
	var signal by rememberSaveable { mutableStateOf<AdminSignal?>(null) }
	var choosingSignal by remember { mutableStateOf(false) }
	val query = search.trim().removePrefix("#")
	val visible = sampleCases.filter { case ->
		(!reports || case.reports > 0) &&
			(!openOnly || !case.closed) &&
			(!sharedIp || case.sameIp > 1) &&
			(signal == null || case.signal == signal) &&
			(case.name.contains(query, ignoreCase = true) || query == case.clientId.toString() || query == case.id.toString())
	}
	Column(Modifier.fillMaxSize().padding(horizontal = 16.dp)) {
		OutlinedTextField(
			value = search,
			onValueChange = { search = it },
			label = { Text("搜索玩家、CID 或案件号") },
			singleLine = true,
			leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null) },
			trailingIcon = {
				if(search.isNotEmpty()) IconButton(onClick = { search = "" }) {
					Icon(Icons.Filled.Close, contentDescription = "清空搜索")
				}
			},
			modifier = Modifier.fillMaxWidth().padding(top = 12.dp),
		)
		Row(
			horizontalArrangement = Arrangement.spacedBy(8.dp),
			modifier = Modifier.horizontalScroll(rememberScrollState()).padding(vertical = 6.dp),
		) {
			FilterChip(selected = openOnly, onClick = { openOnly = !openOnly }, label = { Text("待处理") })
			if(!reports) {
				FilterChip(selected = sharedIp, onClick = { sharedIp = !sharedIp }, label = { Text("同 IP") })
				Box {
					FilterChip(selected = signal != null, onClick = { choosingSignal = true },
						label = { Text(signal?.title ?: "全部原因") })
					DropdownMenu(expanded = choosingSignal, onDismissRequest = { choosingSignal = false }) {
						for(option in listOf(null) + AdminSignal.entries) {
							DropdownMenuItem(text = { Text(option?.title ?: "全部原因") }, onClick = {
								signal = option
								choosingSignal = false
							})
						}
					}
				}
			}
		}
		if(visible.isEmpty()) {
			EmptyState("没有匹配的案件", "可以更换搜索词或筛选条件。")
		} else {
			LazyColumn(
				contentPadding = PaddingValues(bottom = 20.dp),
				verticalArrangement = Arrangement.spacedBy(6.dp),
			) {
				items(visible, key = { it.id }) { AdminCaseRow(it) { onOpenCase(it.id) } }
			}
		}
	}
}

@Composable
private fun AdminCaseDetail(case: AdminCase) {
	var action by rememberSaveable { mutableStateOf<AdminAction?>(null) }
	Column(
		Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(20.dp),
		verticalArrangement = Arrangement.spacedBy(12.dp),
	) {
		Text("#${case.id} · ${if(case.closed) "已处理" else "待处理"}", style = MaterialTheme.typography.labelLarge,
			color = MaterialTheme.colorScheme.primary)
		Text(case.name, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.SemiBold)
		Text("CID ${case.clientId} · ${case.signal.title} · ${case.time}", style = MaterialTheme.typography.bodyMedium)
		HorizontalDivider()
		Text("玩家状态", style = MaterialTheme.typography.titleMedium)
		Text("${case.ping} ms · 真人分 ${case.humanScore}/6 · 同 IP ${case.sameIp} 人 · ${case.reports} 条举报",
			style = MaterialTheme.typography.bodyMedium)
		Text("证据摘要", style = MaterialTheme.typography.titleMedium)
		Text(case.summary, style = MaterialTheme.typography.bodyMedium)
		HorizontalDivider()
		Text("处置", style = MaterialTheme.typography.titleMedium)
		val actions = if(case.closed) listOf(AdminAction.Undo, AdminAction.FalsePositive, AdminAction.Watch)
			else listOf(AdminAction.Shadow, AdminAction.Mute, AdminAction.Kick, AdminAction.Watch, AdminAction.FalsePositive)
		actions.forEach { option ->
			OutlinedButton(onClick = { action = option }, modifier = Modifier.fillMaxWidth()) { Text(option.title) }
		}
	}
	action?.let { selected ->
		var reason by rememberSaveable(selected) { mutableStateOf("") }
		AlertDialog(
			onDismissRequest = { action = null },
			title = { Text(selected.title) },
			text = {
				Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
					Text("${case.name} · 案件 #${case.id}")
					OutlinedTextField(reason, { reason = it }, label = { Text("处置原因") }, minLines = 2, maxLines = 4)
					Text("连接管理服务并完成管理员验证后可提交。", style = MaterialTheme.typography.bodySmall)
				}
			},
			confirmButton = { TextButton(onClick = {}, enabled = false) { Text("提交") } },
			dismissButton = { TextButton(onClick = { action = null }) { Text("取消") } },
		)
	}
}

@Composable
private fun AdminWatchlist(onOpenCase: (Int) -> Unit) {
	Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp)) {
		AdminRow("SampleRunner", "重复文案复查 · 值班管理员 · 12 月 13 日到期") { onOpenCase(1024) }
	}
}

@Composable
private fun AdminAudit(onOpenCase: (Int) -> Unit) {
	Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp)) {
		AdminRow("影子禁言 10 分钟 · #1022", "17:44 · 值班管理员 · SampleHook · 玩家举报 · 已执行") { onOpenCase(1022) }
	}
}
