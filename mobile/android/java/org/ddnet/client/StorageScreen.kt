package org.ddnet.client

import android.os.Build
import android.text.format.Formatter
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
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
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

@Composable
internal fun StorageScreen(
	onBack: () -> Unit,
	onNotice: (String) -> Unit = {},
	onClearPings: () -> Unit,
	active: Boolean = true,
	onPredictiveBack: (() -> Unit)? = null,
	background: (@Composable () -> Unit)? = null,
) {
	val context = LocalContext.current
	val user = context.getExternalFilesDir(null)?.resolve("user")
	val groups = remember(context, user) {
		linkedMapOf(
			"地图" to listOfNotNull(user?.resolve("downloadedmaps")),
			"皮肤" to listOfNotNull(user?.resolve("downloadedskins"), context.cacheDir.resolve("skins")),
			"工坊预览和目录" to listOf(context.filesDir.resolve("lobby-cache/workshop")),
			"自动录制" to listOfNotNull(user?.resolve("demos/auto")),
		)
	}
	var usage by remember { mutableStateOf<Map<String, Long>>(emptyMap()) }
	var confirm by remember { mutableStateOf<String?>(null) }
	var clearing by remember { mutableStateOf<String?>(null) }
	var error by remember { mutableStateOf("") }
	var logInfo by remember { mutableStateOf(Triple(0, 0L, "")) }
	var showLog by remember { mutableStateOf(false) }
	val clipboard = LocalClipboardManager.current
	val appVersion = remember(context) {
		runCatching { context.packageManager.getPackageInfo(context.packageName, 0).versionName }.getOrNull().orEmpty()
	}
	fun buildDiagnostics(): String = buildString {
		appendLine("DDNet Mobile $appVersion")
		appendLine("设备：${Build.MODEL} · Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})")
		appendLine("存储占用：")
		usage.forEach { (name, bytes) -> appendLine("- $name：${Formatter.formatShortFileSize(context, bytes)}") }
		appendLine("日志文件：${logInfo.first} 个 · ${Formatter.formatShortFileSize(context, logInfo.second)}")
	}
	val listState = rememberSaveable(saver = LazyListState.Saver) { LazyListState() }
	LaunchedEffect(groups, clearing) {
		val selection = clearing
		val (sizes, logs, failure) = withContext(Dispatchers.IO) {
			var failed = false
			val logFiles = user?.walkTopDown()?.maxDepth(2)?.filter { file ->
				file.isFile && (file.extension.equals("log", ignoreCase = true) || file.name.contains("log", ignoreCase = true))
			}?.toList().orEmpty()
			if(selection == "日志") {
				logFiles.forEach { if(!it.delete()) failed = true }
			} else {
				val paths = if(selection == "") groups.values.flatten() else selection?.let { groups[it] }.orEmpty()
				paths.forEach { root -> root.listFiles()?.forEach { if(!it.deleteRecursively()) failed = true } }
			}
			val remainingLogs = logFiles.filter { it.exists() }
			val sizes = groups.mapValues { (_, files) ->
				files.sumOf { folder -> folder.walkTopDown().filter(File::isFile).sumOf(File::length) }
			}
			val logs = Triple(
				remainingLogs.size,
				remainingLogs.sumOf { it.length() },
				remainingLogs.maxByOrNull { it.lastModified() }?.name.orEmpty(),
			)
			Triple(sizes, logs, failed)
		}
		usage = sizes
		logInfo = logs
		if(failure) error = "部分文件无法清理"
		if(selection != null) {
			if(!failure) onNotice(
				when(selection) {
					"" -> "已清理全部缓存与自动录制"
					"日志" -> "已清理日志"
					else -> "已清理$selection"
				},
			)
			clearing = null
		}
	}
	SwipeBackContainer(
		enabled = active && clearing == null,
		onBack = onBack,
		onPredictiveBack = onPredictiveBack,
		background = background,
	) {
		Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
			BackTitleHeader("存储与缓存", onBack = { if(clearing == null) onBack() })
			if(clearing != null) LinearProgressIndicator(Modifier.fillMaxWidth())
			LazyColumn(
				state = listState,
				modifier = Modifier.weight(1f),
				contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 24.dp),
				verticalArrangement = Arrangement.spacedBy(12.dp),
			) {
				if(error.isNotEmpty()) {
					item {
						StatusNoticeBanner(message = error, isError = true, onDismiss = { error = "" })
					}
				}
				item {
					SectionCard("缓存与自动录制") {
						val entries = usage.entries.toList()
						entries.forEachIndexed { index, (name, bytes) ->
							if(index > 0) {
								HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.55f))
							}
							ListItem(
								colors = transparentListItemColors(),
								headlineContent = { Text(name) },
								supportingContent = { Text(Formatter.formatShortFileSize(context, bytes)) },
								trailingContent = {
									FilledTonalButton(
										enabled = clearing == null && bytes > 0,
										onClick = { confirm = name },
										contentPadding = PaddingValues(horizontal = 14.dp, vertical = 0.dp),
									) { Text("清理") }
								},
							)
						}
						OutlinedButton(
							enabled = clearing == null && usage.values.any { it > 0 },
							onClick = { confirm = "" },
							colors = ButtonDefaults.outlinedButtonColors(contentColor = MaterialTheme.colorScheme.error),
							modifier = Modifier.fillMaxWidth(),
						) {
							Icon(Icons.Filled.Delete, contentDescription = null)
							Text("  清理全部缓存与自动录制")
						}
					}
				}
				item {
					SectionCard("诊断日志") {
						Text(
							text = "日志文件：${logInfo.first} 个 · ${Formatter.formatShortFileSize(context, logInfo.second)}" +
								if(logInfo.third.isNotEmpty()) " · 最新 ${logInfo.third}" else "",
							style = MaterialTheme.typography.bodyLarge,
						)
						Text(
							text = "包含应用版本、设备型号、Android 版本与各项存储占用，可复制后粘贴到反馈中用于定位问题。",
							style = MaterialTheme.typography.bodySmall,
							color = MaterialTheme.colorScheme.onSurfaceVariant,
						)
						Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
							FilledTonalButton(
								onClick = {
									clipboard.setText(AnnotatedString(buildDiagnostics()))
									onNotice("诊断信息已复制")
								},
							) { Text("复制诊断信息") }
							TextButton(
								onClick = { showLog = true },
								enabled = clearing == null && logInfo.first > 0,
							) { Text("查看日志") }
							TextButton(
								onClick = { confirm = "日志" },
								enabled = clearing == null && logInfo.first > 0,
							) { Text("清理日志", color = MaterialTheme.colorScheme.error) }
						}
					}
				}
			}
		}
	}
	confirm?.let { selection ->
		AlertDialog(
			onDismissRequest = { confirm = null },
			title = { Text(when(selection) { "" -> "清理所有列出的缓存和自动录制？"; "日志" -> "清理日志？"; else -> "清理$selection？" }) },
			text = { Text(if(selection == "日志") "将删除全部日志文件，清理后无法恢复。" else "清理后的资源会在下次需要时重新下载，自动录制文件无法恢复。") },
			confirmButton = {
				Button(
					onClick = {
						error = ""
						clearing = selection
						confirm = null
					},
					colors = ButtonDefaults.buttonColors(
						containerColor = MaterialTheme.colorScheme.error,
						contentColor = MaterialTheme.colorScheme.onError,
					),
				) { Text("确认清理") }
			},
			dismissButton = { TextButton(onClick = { confirm = null }) { Text("取消") } },
		)
	}
	if(showLog) {
		val logContent by produceState("", user) {
			value = withContext(Dispatchers.IO) {
				try {
					val newest = user?.walkTopDown()?.maxDepth(2)?.filter { file ->
						file.isFile && (file.extension.equals("log", ignoreCase = true) || file.name.contains("log", ignoreCase = true))
					}?.maxByOrNull { it.lastModified() }
					if(newest == null) {
						"暂无日志文件"
					} else {
						val bytes = if(newest.length() > 65536L) {
							RandomAccessFile(newest, "r").use { raf ->
								raf.seek(raf.length() - 65536L)
								ByteArray(65536).also { raf.readFully(it) }
							}
						} else {
							newest.readBytes()
						}
						newest.name + "\n\n" + bytes.toString(Charsets.UTF_8)
					}
				} catch(exception: IOException) {
					"读取日志失败：${exception.message ?: "无法读取日志文件"}"
				}
			}
		}
		AlertDialog(
			onDismissRequest = { showLog = false },
			title = { Text("诊断日志") },
			text = {
				Column(Modifier.verticalScroll(rememberScrollState())) {
					Text(
						text = logContent.ifEmpty { "正在读取日志…" },
						style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
					)
				}
			},
			confirmButton = { TextButton(onClick = { showLog = false }) { Text("关闭") } },
			dismissButton = {
				TextButton(onClick = {
					clipboard.setText(AnnotatedString(logContent))
					onNotice("日志已复制")
				}) { Text("复制日志") }
			},
		)
	}
}
