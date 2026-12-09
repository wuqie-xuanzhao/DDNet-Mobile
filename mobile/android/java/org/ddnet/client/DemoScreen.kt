package org.ddnet.client

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlin.coroutines.coroutineContext
import java.io.File

private fun demoFolder(context: Context): File? =
	context.getExternalFilesDir(null)?.resolve("user/demos")

private enum class DemoFolder(val path: String, val label: String) {
	Recordings("", "手动录制与导入"),
	Automatic("auto", "自动录制"),
	Replays("replays", "精彩回放"),
}

@Composable
fun DemoScreen(externalImportError: String?, onPlay: (File) -> Unit) {
	val context = LocalContext.current
	val scope = rememberCoroutineScope()
	var files by remember { mutableStateOf<Map<DemoFolder, List<File>>?>(null) }
	var readError by remember { mutableStateOf<String?>(null) }
	var message by rememberSaveable { mutableStateOf(externalImportError.orEmpty()) }
	var exporting by rememberSaveable { mutableStateOf<String?>(null) }
	var working by remember { mutableStateOf(false) }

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

	val importDemo = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
		if(uri != null) transfer {
			withContext(Dispatchers.IO) { importDemoFile(context, uri) }
			refresh()
			message = "已导入回放"
		}
	}
	val exportDemo = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")) { uri ->
		val relativePath = exporting
		exporting = null
		if(uri != null && relativePath != null) transfer {
			withContext(Dispatchers.IO) {
				val demo = demoFolder(context)?.resolve(relativePath) ?: error("无法访问回放目录")
				demo.inputStream().use { input ->
					val output = context.contentResolver.openOutputStream(uri, "wt") ?: error("无法写入文件")
					output.use { input.copyTo(it) }
				}
			}
			message = "已导出回放"
		}
	}

	LaunchedEffect(Unit) { refresh() }
	Column(Modifier.fillMaxSize()) {
		val currentFiles = files
		ScreenHeader("回放", currentFiles?.let { "${it.values.sumOf { recordings -> recordings.size }} 个回放" }) {
			IconButton(onClick = { importDemo.launch(arrayOf("*/*")) }, enabled = !working) {
				Icon(Icons.Filled.Add, contentDescription = "导入 Demo")
			}
		}
		if(working) LinearProgressIndicator(Modifier.fillMaxWidth())
		if(message.isNotEmpty()) Text(message, Modifier.padding(horizontal = 20.dp), style = MaterialTheme.typography.bodySmall)
		val failure = readError
		if(failure != null) {
			TextButton(onClick = { scope.launch { refresh() } }) { Text("重试") }
			EmptyState(failure, "检查存储是否可用后重试")
			return@Column
		}
		if(currentFiles == null) {
			if(!working) LinearProgressIndicator(Modifier.fillMaxWidth())
			return@Column
		}
		if(currentFiles.values.all { it.isEmpty() }) {
			EmptyState("暂无回放", "观战录制或导入的 Demo 会显示在这里。")
			return@Column
		}
		LazyColumn(
			contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 24.dp),
			verticalArrangement = Arrangement.spacedBy(4.dp),
		) {
			for((folder, recordings) in currentFiles) {
				if(recordings.isEmpty()) continue
				item(key = folder.name) {
					LobbySectionHeader(folder.label, recordings.size)
				}
				items(recordings, key = { it.path }) { file ->
					Surface(shape = MaterialTheme.shapes.medium, color = MaterialTheme.colorScheme.surfaceContainerLow) {
						ListItem(
						colors = ListItemDefaults.colors(containerColor = MaterialTheme.colorScheme.surfaceContainerLow),
						headlineContent = { Text(file.nameWithoutExtension, maxLines = 1, overflow = TextOverflow.Ellipsis) },
						trailingContent = {
							Row {
								TextButton(onClick = {
									exporting = if(folder.path.isEmpty()) file.name else "${folder.path}/${file.name}"
									exportDemo.launch(file.name)
								}, enabled = !working) { Text("导出") }
								TextButton(onClick = { onPlay(file) }, enabled = !working) { Text("播放") }
							}
						},
						)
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
