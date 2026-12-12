package org.ddnet.client

import androidx.activity.compose.BackHandler
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.List
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExposedDropdownMenuBox
import androidx.compose.material3.ExposedDropdownMenuDefaults
import androidx.compose.material3.ExposedDropdownMenuAnchorType
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.ListItem
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.layout.Arrangement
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
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.graphics.toArgb
import kotlin.math.roundToInt

@Composable
internal fun SettingsScreen(
	settings: LobbySettings,
	active: Boolean,
	aboutRequest: Int,
	onConsumeAboutRequest: () -> Unit,
	onSettingsChange: (LobbySettings) -> Unit,
	onClearPings: () -> Unit,
) {
	val context = LocalContext.current
	var category by rememberSaveable { mutableStateOf<String?>(null) }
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
	BackHandler(enabled = active && category != null) { category = null }
	// M3 Expressive 共享轴过渡：进二级/三级页向左滑入，返回向右滑出。
	val destination = when {
		aboutOpen -> "about"
		resourcesOpen -> "resources"
		storageOpen -> "storage"
		category != null -> "category"
		else -> "root"
	}
	fun depthOf(key: String) = when(key) {
		"root" -> 0
		"category" -> 1
		else -> 2
	}
	val scheme = MaterialTheme.motionScheme
	AnimatedContent(
		targetState = destination,
		transitionSpec = {
			val forward = depthOf(targetState) >= depthOf(initialState)
						(slideInHorizontally(scheme.defaultSpatialSpec()) { offset -> if(forward) offset / 3 else -offset / 3 } +
				fadeIn(scheme.fastEffectsSpec())) togetherWith
				(slideOutHorizontally(scheme.defaultSpatialSpec()) { offset -> if(forward) -offset / 3 else offset / 3 } +
				fadeOut(scheme.fastEffectsSpec()))
		},
		label = "settingsDestination",
	) { key ->
	when(key) {
		"about" -> AboutScreen(onBack = { aboutOpen = false })
		"resources" -> ResourceScreen(onBack = { resourcesOpen = false })
		"storage" -> StorageScreen(onBack = { storageOpen = false }, onClearPings = onClearPings)
		else -> SettingsListBody(settings, category, onSettingsChange, { option, value -> change(option, value) }, { category = it }, { category = null }, { resourcesOpen = true }, { storageOpen = true }, { aboutOpen = true })
	}
	}
}

@Composable
private fun SettingsListBody(
	settings: LobbySettings,
	category: String?,
	onSettingsChange: (LobbySettings) -> Unit,
	change: (GamePreference, Int) -> Unit,
	onSelectCategory: (String) -> Unit,
	onBackToRoot: () -> Unit,
	onOpenResources: () -> Unit,
	onOpenStorage: () -> Unit,
	onOpenAbout: () -> Unit,
) {
	val context = LocalContext.current
	if(category == null) {
		Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
			ScreenHeader("设置")
			LazyColumn(contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
				verticalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.weight(1f)) {
				item { SettingsGroup(listOf("玩家", "外观", "语言", "他人皮肤")) { onSelectCategory(it) } }
				item { SettingsGroup(listOf("观战", "观战帧率", "声音", "回放")) { onSelectCategory(it) } }
				item { SettingsGroup(listOf("资源与工坊", "存储与缓存", "关于")) {
					when(it) {
						"资源与工坊" -> onOpenResources()
						"存储与缓存" -> onOpenStorage()
						else -> onOpenAbout()
					}
				} }
			}
		}
		return
	}
	Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
		Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
			IconButton(onClick = onBackToRoot) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "返回") }
			Text(category.orEmpty(), style = MaterialTheme.typography.titleLarge)
		}
		LazyColumn(
			contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 24.dp),
			verticalArrangement = Arrangement.spacedBy(10.dp),
			modifier = Modifier.weight(1f),
		) {
			if(category == "观战") item {
				SectionCard("观战") {
					SettingSwitch(
						title = "隐藏观战触控 HUD",
						subtitle = "隐藏观战快捷按钮，保留菜单和视角状态",
						checked = settings.hideHud,
						onCheckedChange = { onSettingsChange(settings.copy(hideHud = it)) },
					)
					SettingSwitch(
						title = "显示服务器 MOTD",
						subtitle = "关闭后进入服务器不再弹出 MOTD 信息",
						checked = settings.gameOptions.gameValue(GamePreference.ShowMotd) != 0,
					) { change(GamePreference.ShowMotd, if(it) 1 else 0) }
					for(option in listOf(GamePreference.Nameplates, GamePreference.Clan, GamePreference.HookGuide,
						GamePreference.Chat, GamePreference.KillFeed, GamePreference.HighDetail)) {
						SettingSwitch(option.label, "", settings.gameOptions.gameValue(option) != 0) {
							change(option, if(it) 1 else 0)
						}
					}
					SettingChoices(GamePreference.OtherTeams.label, listOf("隐藏", "显示", "半透明"),
						settings.gameOptions.gameValue(GamePreference.OtherTeams)) { change(GamePreference.OtherTeams, it) }
					DragSmoothSetting(settings.gameOptions.gameValue(GamePreference.FreeViewSmooth)) { change(GamePreference.FreeViewSmooth, it) }
				}
			}
			if(category == "玩家") item {
				SectionCard("玩家") {
					OutlinedTextField(
						value = settings.playerName,
						onValueChange = { onSettingsChange(settings.copy(playerName = fitGameUtf8(it, 15))) },
						modifier = Modifier.fillMaxWidth(),
						label = { Text("玩家名") },
						singleLine = true,
						keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
					)
					OutlinedTextField(
						value = settings.playerClan,
						onValueChange = { onSettingsChange(settings.copy(playerClan = fitGameUtf8(it, 11))) },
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
			if(category == "语言") item {
				val languages = remember(context) { gameLanguages(context) }
				SectionCard("语言") {
					SettingsDropdown("游戏语言", languages.map { it.label }, languages.indexOfFirst { it.file == settings.language }) {
						onSettingsChange(settings.copy(language = languages[it].file))
					}
				}
			}
			if(category == "他人皮肤") item {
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
							SkinSourceMode.CUSTOM -> "使用自定义皮肤站点，URL 需以 https:// 开头。"
							SkinSourceMode.DDSTATS -> "使用 DDStats 皮肤库。"
						},
						style = MaterialTheme.typography.bodySmall,
						color = MaterialTheme.colorScheme.onSurfaceVariant,
					)
				}
			}
			if(category == "外观") item {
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
			if(category == "观战帧率") item {
				SectionCard("屏幕刷新与渲染") {
					Text(
						text = "开垂直同步时按屏幕最高刷新率运行；设上限后按上限运行", 
						style = MaterialTheme.typography.bodySmall,
						color = MaterialTheme.colorScheme.onSurfaceVariant,
					)
					RenderFpsSetting(settings.gameOptions.gameValue(GamePreference.RenderFps)) {
						change(GamePreference.RenderFps, it)
					}
					SettingSwitch(
						title = "垂直同步",
						subtitle = "锁定屏幕刷新；关闭可降低输入延迟，但可能撕裂",
						checked = settings.vsync,
						onCheckedChange = { onSettingsChange(settings.copy(vsync = it)) },
					)
					PanelOpacitySetting(settings.panelOpacity) {
						onSettingsChange(settings.copy(panelOpacity = it))
					}
					SettingSwitch(GamePreference.Fps.label, "", settings.gameOptions.gameValue(GamePreference.Fps) != 0) {
						change(GamePreference.Fps, if(it) 1 else 0)
					}
					val backends = listOf("GLES", "Vulkan")
					SettingsDropdown("图形后端 · 下次进入生效", backends, backends.indexOf(settings.backend)) {
						if(it in backends.indices) onSettingsChange(settings.copy(backend = backends[it]))
					}
				}
			}
			if(category == "声音") item {
				SectionCard("声音") {
					for(option in listOf(GamePreference.MainVolume, GamePreference.AmbientVolume,
						GamePreference.EffectsVolume, GamePreference.UiVolume)) {
						GameVolume(option, settings.gameOptions.gameValue(option), onCommit = { change(option, it) })
					}
				}
			}
			if(category == "声音") item {
				SectionCard("音效包") {
					Text(
						"导入本地 WavPack 音效 ZIP 替换游戏内音效；只影响声音，不属于贴图工坊。",
						style = MaterialTheme.typography.bodySmall,
						color = MaterialTheme.colorScheme.onSurfaceVariant,
					)
					SoundPackSection()
				}
			}
			if(category == "回放") item {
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
		}
	}
}

@Composable
internal fun RenderFpsSetting(value: Int, onChange: (Int) -> Unit) {
	val presets = listOf(0, 60, 90, 120, 144, 165, 240, 300)
	var editing by rememberSaveable { mutableStateOf(false) }
	var custom by rememberSaveable { mutableStateOf("") }
	val values = if(value in presets) presets else presets + value
	val labels = values.map { if(it == 0) "不限帧" else "$it FPS" } + "自定义…"
	SettingsDropdown("渲染帧率上限", labels, values.indexOf(value)) { index ->
		if(index == values.size) {
			custom = value.takeIf { it > 0 }?.toString().orEmpty()
			editing = true
		} else onChange(values[index])
	}
	if(editing) {
		val fps = custom.toIntOrNull()?.takeIf { it in 1..1000 }
		AlertDialog(onDismissRequest = { editing = false }, title = { Text("自定义帧率上限") },
			text = { OutlinedTextField(custom, { custom = it.filter(Char::isDigit).take(4) },
				label = { Text("1–1000 FPS") }, singleLine = true,
				keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number)) },
			confirmButton = { TextButton(enabled = fps != null, onClick = {
				fps?.let(onChange)
				editing = false
			}) { Text("确定") } },
			dismissButton = { TextButton(onClick = { editing = false }) { Text("取消") } })
	}
}

@Composable
internal fun DragSmoothSetting(value: Int, onChange: (Int) -> Unit) {
	var smooth by remember(value) { mutableStateOf(value.toFloat()) }
	Column(Modifier.fillMaxWidth()) {
		Text(
			text = "自由视角拖拽平滑 · ${smooth.toInt()}%",
			style = MaterialTheme.typography.bodySmall,
			color = MaterialTheme.colorScheme.onSurfaceVariant,
		)
		Text(
			text = "0% 立即跟手；数值越大拖动越顺滑，松手后带惯性滑行。",
			style = MaterialTheme.typography.bodySmall,
			color = MaterialTheme.colorScheme.onSurfaceVariant,
		)
		Slider(
			value = smooth,
			onValueChange = { smooth = it },
			onValueChangeFinished = { onChange(smooth.toInt()) },
			valueRange = 0f..100f,
		)
	}
}

@Composable
internal fun PanelOpacitySetting(value: Int, onChange: (Int) -> Unit) {
	var opacity by remember(value) { mutableStateOf(value.toFloat()) }
	Column(Modifier.fillMaxWidth()) {
		Text(
			text = "面板不透明度 · ${opacity.toInt()}%",
			style = MaterialTheme.typography.bodySmall,
			color = MaterialTheme.colorScheme.onSurfaceVariant,
		)
		Slider(
			value = opacity,
			onValueChange = { opacity = it },
			onValueChangeFinished = { onChange(opacity.toInt()) },
			valueRange = 30f..100f,
			steps = 13,
		)
	}
}

@Composable
internal fun SettingsGroup(entries: List<String>, onSelect: (String) -> Unit) {
	Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainerLow) {
		Column {
			entries.forEachIndexed { index, title ->
				if(index > 0) HorizontalDivider(Modifier.padding(horizontal = 16.dp))
				ListItem(headlineContent = { Text(title) }, modifier = Modifier.clickable { onSelect(title) },
					leadingContent = {
						Icon(when(title) {
							"玩家", "他人皮肤" -> Icons.Filled.Person
							"关于" -> Icons.Filled.Info
							else -> Icons.Filled.Settings
						}, null)
					},
					trailingContent = { Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null) })
			}
		}
	}
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SettingsDropdown(title: String, options: List<String>, selected: Int, onSelect: (Int) -> Unit) {
	var expanded by remember { mutableStateOf(false) }
	ExposedDropdownMenuBox(expanded, onExpandedChange = { expanded = it }) {
		OutlinedTextField(options.getOrNull(selected) ?: options.firstOrNull().orEmpty(), {},
			Modifier.menuAnchor(ExposedDropdownMenuAnchorType.PrimaryNotEditable).fillMaxWidth(),
			readOnly = true, singleLine = true, label = { Text(title) },
			trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(expanded) })
		DropdownMenu(expanded, onDismissRequest = { expanded = false },
			modifier = Modifier.exposedDropdownSize().heightIn(max = 320.dp)) {
			options.forEachIndexed { index, name ->
				DropdownMenuItem(text = { Text(name) }, onClick = { expanded = false; onSelect(index) })
			}
		}
	}
}

@Composable
internal fun SettingChoices(title: String, values: List<String>, selected: Int, onSelect: (Int) -> Unit) {
	Text(title, style = MaterialTheme.typography.bodyMedium)
	Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
		values.forEachIndexed { index, value ->
			FilterChip(selected == index, { onSelect(index) }, { Text(value) })
		}
	}
}

@Composable
internal fun GameVolume(option: GamePreference, value: Int, onCommit: (Int) -> Unit) {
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
internal fun SectionCard(title: String, content: @Composable () -> Unit) {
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
internal fun SettingSwitch(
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
internal fun LoadingState() {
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
internal fun ErrorState(message: String, onRetry: () -> Unit) {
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
		if(subtitle.isNotBlank()) {
			Spacer(Modifier.height(8.dp))
			Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
		}
	}
}
