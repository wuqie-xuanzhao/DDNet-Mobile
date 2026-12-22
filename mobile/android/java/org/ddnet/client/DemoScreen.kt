package org.ddnet.client

import android.content.Context
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.text.format.Formatter
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import java.io.File
import java.text.DateFormat
import java.util.Date
import kotlin.coroutines.coroutineContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

private fun demoFolder(context: Context): File? =
	context.getExternalFilesDir(null)?.resolve("user/demos")

private enum class DemoFolder(val path: String, val label: String) {
	Recordings("", "手动录制与导入"),
	Automatic("auto", "自动录制"),
	Replays("replays", "精彩回放"),
}

private enum class DemoSelectionAction { EXPORT, DELETE }

@Composable
fun DemoScreen(
	externalImportError: String?,
	active: Boolean = true,
	onNotice: (String) -> Unit = {},
	onPlay: (File) -> Unit,
) {
	val context = LocalContext.current
	val scope = rememberCoroutineScope()
	var files by remember { mutableStateOf<Map<DemoFolder, List<File>>?>(null) }
	var readError by remember { mutableStateOf<String?>(null) }
	var message by rememberSaveable { mutableStateOf(externalImportError.orEmpty()) }
	var working by remember { mutableStateOf(false) }
	var selecting by remember { mutableStateOf(false) }
	var selectionAction by remember { mutableStateOf(DemoSelectionAction.EXPORT) }
	var selected by remember { mutableStateOf<Set<String>>(emptySet()) }
	var confirmDelete by remember { mutableStateOf(false) }

	suspend fun refresh() {
		readError = null
		try {
			files = withContext(Dispatchers.IO) {
				val root = demoFolder(context) ?: error("回放存储不可用")
				DemoFolder.entries.associateWith { folder ->
					val directory = root.resolve(folder.path)
					if(!directory.exists()) emptyList()
					else (directory.listFiles { file -> file.isFile && file.extension.equals("demo", ignoreCase = true) }
						?: error("无法读取${folder.label}目录")).sortedByDescending { it.lastModified() }
				}
			}
		} catch(exception: CancellationException) {
			throw exception
		} catch(exception: Exception) {
			readError = exception.message ?: "无法读取回放"
		}
	}

	fun transfer(action: suspend () -> Unit) {
		scope.launch {
			working = true
			try {
				action()
			} catch(exception: CancellationException) {
				throw exception
			} catch(exception: Exception) {
				message = exception.message ?: "文件操作失败"
			} finally {
				working = false
			}
		}
	}

	val importDemo = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
		if(uris.isNotEmpty()) transfer {
			var imported = 0
			val failures = mutableListOf<String>()
			withContext(Dispatchers.IO) {
				for(uri in uris) {
					try {
						importDemoFile(context, uri)
						imported++
					} catch(exception: CancellationException) {
						throw exception
					} catch(exception: Exception) {
						failures += exception.message ?: "导入失败"
					}
				}
			}
			refresh()
			if(failures.isEmpty()) {
				message = ""
				onNotice("已导入 $imported 个回放")
			} else {
				message = "已导入 $imported 个，${failures.size} 个失败：${failures.first()}"
				if(imported > 0) onNotice("已导入 $imported 个回放")
			}
		}
	}
	val exportTree = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { treeUri ->
		val keys = selected.toList()
		if(treeUri != null && keys.isNotEmpty()) transfer {
			val exported = withContext(Dispatchers.IO) {
				val root = demoFolder(context) ?: error("无法访问回放目录")
				val resolver = context.contentResolver
				val parentId = DocumentsContract.getTreeDocumentId(treeUri)
				val parentUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, parentId)
				var count = 0
				for(key in keys) {
					val source = root.resolve(key) ?: continue
					if(!source.isFile) continue
					val target = DocumentsContract.createDocument(resolver, parentUri, "application/octet-stream", source.name)
						?: error("无法在所选目录创建 ${source.name}")
					source.inputStream().use { input ->
						val output = resolver.openOutputStream(target, "wt") ?: error("无法写入 ${source.name}")
						output.use { input.copyTo(it) }
					}
					count++
				}
				count
			}
			message = ""
			selecting = false
			selected = emptySet()
			onNotice("已导出 $exported 个回放")
		}
	}
	fun confirmSelection() {
		if(selected.isEmpty() || working) return
		if(selectionAction == DemoSelectionAction.DELETE) confirmDelete = true
		else exportTree.launch(null)
	}

	LaunchedEffect(active) {
		if(active) refresh()
	}
	Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
		val currentFiles = files
		val totalCount = currentFiles?.values?.sumOf { it.size }
		val totalBytes = currentFiles?.values?.flatten()?.sumOf { it.length() } ?: 0L
		ScreenHeader(
			if(selecting) {
				if(selectionAction == DemoSelectionAction.DELETE) "选择要删除的回放" else "选择要导出的回放"
			} else "回放",
			if(selecting) "已选 ${selected.size} 项" else totalCount?.let { count ->
				if(totalBytes > 0) "$count 个回放 · 占用 ${Formatter.formatShortFileSize(context, totalBytes)}" else "$count 个回放"
			},
		) {
			if(selecting) {
				IconButton(onClick = { confirmSelection() }, enabled = selected.isNotEmpty() && !working) {
					Icon(
						if(selectionAction == DemoSelectionAction.DELETE) Icons.Filled.Delete else Icons.Filled.Share,
						contentDescription = if(selectionAction == DemoSelectionAction.DELETE) "确认删除" else "确认导出",
					)
				}
				IconButton(
					onClick = { selecting = false; selected = emptySet() },
					enabled = !working,
				) {
					Icon(Icons.Filled.Close, contentDescription = "取消选择")
				}
			} else {
				IconButton(
					onClick = { selectionAction = DemoSelectionAction.EXPORT; selecting = true; selected = emptySet() },
					enabled = !working && (totalCount ?: 0) > 0,
				) {
					Icon(Icons.Filled.Share, contentDescription = "导出回放")
				}
				IconButton(
					onClick = { selectionAction = DemoSelectionAction.DELETE; selecting = true; selected = emptySet() },
					enabled = !working && (totalCount ?: 0) > 0,
				) {
					Icon(Icons.Filled.Delete, contentDescription = "删除回放")
				}
				IconButton(onClick = { importDemo.launch(arrayOf("*/*")) }, enabled = !working) {
					Icon(Icons.Filled.Add, contentDescription = "导入 Demo")
				}
			}
		}
		if(working) LinearProgressIndicator(Modifier.fillMaxWidth())
		if(message.isNotEmpty()) {
			StatusNoticeBanner(
				message = message,
				isError = true,
				onDismiss = { message = "" },
				modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
			)
		}
		if(confirmDelete) {
			val keys = selected.toList()
			AlertDialog(
				onDismissRequest = { confirmDelete = false },
				title = { Text("删除所选回放？") },
				text = { Text("将删除选中的 ${keys.size} 个回放，此操作无法恢复。") },
				confirmButton = {
					Button(onClick = {
						confirmDelete = false
						transfer {
							val deleted = withContext(Dispatchers.IO) {
								val root = demoFolder(context) ?: error("无法访问回放目录")
								var count = 0
								for(key in keys) {
									val file = root.resolve(key) ?: continue
									if(file.isFile && file.delete()) count++
								}
								count
							}
							refresh()
							message = ""
							selecting = false
							selected = emptySet()
							onNotice("已删除 $deleted 个回放")
						}
					}) { Text("确认删除") }
				},
				dismissButton = { TextButton(onClick = { confirmDelete = false }) { Text("取消") } },
			)
		}
		val failure = readError
		if(failure != null) {
			ErrorState(failure) { scope.launch { refresh() } }
			return@Column
		}
		if(currentFiles == null) {
			LoadingState("正在读取回放…")
			return@Column
		}
		if(currentFiles.values.all { it.isEmpty() }) {
			Box(Modifier.weight(1f).fillMaxWidth()) {
				EmptyState("暂无回放", "观战录制或导入的 Demo 会显示在这里。", Icons.Filled.PlayArrow)
				FilledTonalButton(
					onClick = { importDemo.launch(arrayOf("*/*")) },
					enabled = !working,
					modifier = Modifier
						.align(Alignment.BottomCenter)
						.padding(bottom = 32.dp),
				) {
					Text("导入 Demo")
				}
			}
			return@Column
		}
		val dateFormatter = remember { DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT) }
		LazyColumn(
			contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 24.dp),
			verticalArrangement = Arrangement.spacedBy(8.dp),
			modifier = Modifier.weight(1f),
		) {
			for((folder, recordings) in currentFiles) {
				if(recordings.isEmpty()) continue
				item(key = folder.name) {
					LobbySectionHeader(folder.label, recordings.size)
				}
				items(recordings, key = { it.path }) { file ->
					val fileKey = if(folder.path.isEmpty()) file.name else "${folder.path}/${file.name}"
					val isSelected = fileKey in selected
					val sizeText = remember(file.path, file.length()) {
						Formatter.formatShortFileSize(context, file.length())
					}
					val timeText = remember(file.path, file.lastModified()) {
						dateFormatter.format(Date(file.lastModified()))
					}
					Surface(
						shape = MaterialTheme.shapes.medium,
						color = if(selecting && isSelected) MaterialTheme.colorScheme.secondaryContainer else MaterialTheme.colorScheme.surfaceContainerLow,
						modifier = Modifier.fillMaxWidth(),
					) {
						Row(
							modifier = Modifier.fillMaxWidth().clickable(enabled = !working) {
								if(selecting) {
									selected = if(isSelected) selected - fileKey else selected + fileKey
								} else {
									onPlay(file)
								}
							}.padding(horizontal = 12.dp, vertical = 10.dp),
							verticalAlignment = Alignment.CenterVertically,
							horizontalArrangement = Arrangement.spacedBy(4.dp),
						) {
							if(selecting) {
								Checkbox(checked = isSelected, onCheckedChange = null)
							} else {
								FilledIconButton(
									onClick = { onPlay(file) },
									enabled = !working,
									colors = IconButtonDefaults.filledIconButtonColors(
										containerColor = MaterialTheme.colorScheme.primaryContainer,
										contentColor = MaterialTheme.colorScheme.onPrimaryContainer,
									),
								) {
									Icon(Icons.Filled.PlayArrow, contentDescription = "播放")
								}
							}
							Column(
								modifier = Modifier.weight(1f).padding(horizontal = 8.dp),
								verticalArrangement = Arrangement.spacedBy(2.dp),
							) {
								Text(file.nameWithoutExtension, style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
								Text("$sizeText · $timeText", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
							}
						}
					}
				}
			}
		}
	}
}

private val demoImportMutex = Mutex()

internal suspend fun importDemoFile(context: Context, uri: Uri) = demoImportMutex.withLock {
	val resolver = context.contentResolver
	val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
		if(cursor.moveToFirst()) cursor.getString(0) else null
	} ?: uri.lastPathSegment?.substringAfterLast('/') ?: error("无法读取文件名")
	require(name.endsWith(".demo", ignoreCase = true)) { "请选择 .demo 文件" }
	val folder = demoFolder(context) ?: error("无法访问回放目录")
	check(folder.isDirectory || folder.mkdirs()) { "无法创建回放目录" }
	val stem = name.substringBeforeLast('.').replace(Regex("""[^\p{L}\p{N}_. -]"""), "_").take(48).ifEmpty { "Demo" }
	var target = folder.resolve("$stem.demo")
	var suffix = 2
	while(target.exists()) target = folder.resolve("$stem (${suffix++}).demo")
	val partial = File.createTempFile("import-", ".tmp", folder)
	try {
		val input = resolver.openInputStream(uri) ?: error("无法打开文件")
		input.use { source ->
			val header = ByteArray(7)
			java.io.DataInputStream(source).readFully(header)
			require(header.contentEquals(byteArrayOf(84, 87, 68, 69, 77, 79, 0))) { "文件不是 DDNet Demo" }
			partial.outputStream().use { output ->
				output.write(header)
				val buffer = ByteArray(64 * 1024)
				var size = header.size.toLong()
				while(true) {
					coroutineContext.ensureActive()
					val count = source.read(buffer)
					if(count < 0) break
					size += count
					require(size <= 512L * 1024 * 1024) { "回放文件超过 512 MiB" }
					output.write(buffer, 0, count)
				}
			}
		}
		require(SpectatorNative.validateDemo(partial.absolutePath)) { "回放文件不完整或版本不受支持" }
		check(partial.renameTo(target)) { "无法保存回放" }
	} finally {
		partial.delete()
	}
}
