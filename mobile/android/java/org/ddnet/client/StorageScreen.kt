package org.ddnet.client

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import android.text.format.Formatter
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

@Composable
internal fun StorageScreen(onBack: () -> Unit, onClearPings: () -> Unit) {
	val context = LocalContext.current
	val user = context.getExternalFilesDir(null)?.resolve("user")
	val groups = remember(context, user) {
		linkedMapOf(
			"地图" to listOfNotNull(user?.resolve("downloadedmaps")),
			"皮肤" to listOfNotNull(user?.resolve("downloadedskins"), context.cacheDir.resolve("skins")),
			"工坊预览和目录" to listOf(context.cacheDir.resolve("workshop")),
			"自动录制" to listOfNotNull(user?.resolve("demos/auto")),
		)
	}
	var usage by remember { mutableStateOf<Map<String, Long>>(emptyMap()) }
	var confirm by remember { mutableStateOf<String?>(null) }
	var clearing by remember { mutableStateOf<String?>(null) }
	var error by remember { mutableStateOf("") }
	LaunchedEffect(groups, clearing) {
		val selection = clearing
		val (sizes, failure) = withContext(Dispatchers.IO) {
			val paths = if(selection == "") groups.values.flatten() else selection?.let { groups[it] }.orEmpty()
			var failed = false
			paths.forEach { root -> root.listFiles()?.forEach { if(!it.deleteRecursively()) failed = true } }
			val sizes = groups.mapValues { (_, files) ->
				files.sumOf { folder -> folder.walkTopDown().filter(File::isFile).sumOf(File::length) }
			}
			sizes to failed
		}
		usage = sizes
		if(failure) error = "部分文件无法清理"
		if(selection != null) clearing = null
	}
	BackHandler(onBack = onBack, enabled = clearing == null)
	Column(Modifier.fillMaxSize()) {
		ScreenHeader("存储与缓存") {
			TextButton(onClick = onBack, enabled = clearing == null) { Text("返回") }
		}
		if(clearing != null) LinearProgressIndicator(Modifier.fillMaxWidth())
		for((name, bytes) in usage) {
			ListItem(
				headlineContent = { Text(name) },
				supportingContent = { Text(Formatter.formatShortFileSize(context, bytes)) },
				trailingContent = {
					TextButton(enabled = clearing == null && bytes > 0, onClick = { confirm = name }) { Text("清理") }
				},
			)
		}
		TextButton(onClick = onClearPings, modifier = Modifier.padding(horizontal = 16.dp)) { Text("清除 Ping 缓存") }
		if(error.isNotEmpty()) Text(error, Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.error)
		TextButton(enabled = clearing == null && usage.values.any { it > 0 }, onClick = { confirm = "" },
			modifier = Modifier.padding(horizontal = 16.dp)) { Text("清理全部") }
	}
	confirm?.let { selection ->
		AlertDialog(
			onDismissRequest = { confirm = null },
			title = { Text(if(selection.isEmpty()) "清理所有列出的缓存和自动录制？" else "清理$selection？") },
			confirmButton = {
				TextButton(onClick = {
					error = ""
					clearing = selection
					confirm = null
				}) { Text("清理") }
			},
			dismissButton = { TextButton(onClick = { confirm = null }) { Text("取消") } },
		)
	}
}
