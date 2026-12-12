package org.ddnet.client

import android.content.Context
import android.graphics.BitmapFactory
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.io.RandomAccessFile
import java.net.HttpURLConnection
import java.net.URL
import java.nio.channels.OverlappingFileLockException
import java.security.MessageDigest
import java.util.UUID
import java.util.zip.ZipInputStream
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject

private enum class TextureSlot(val folder: String, val label: String, val columns: Int, val rows: Int, val reloadAction: Int) {
	Game("game", "游戏", 32, 16, 9),
	Entities("entities", "DDNet 实体层", 16, 16, 10),
	Hud("hud", "HUD", 16, 16, 11),
	Particles("particles", "粒子", 8, 8, 12),
	Emoticons("emoticons", "表情", 4, 4, 13),
	Extras("extras", "其他", 16, 16, 14);

	val defaultImage get() = if(this == Entities) "mapres/entities_clear/ddnet.png" else "$folder.png"
	val category get() = if(this == Entities) "实体层" else label
}

private data class WorkshopTexture(val key: String, val name: String, val author: String, val hash: String,
	val category: String, val original: String, val preview: String)

private const val TEXTURE_LIMIT = 12 * 1024 * 1024
private const val RELOAD_SOUNDS = 15

@Composable
internal fun ResourceScreen(onBack: () -> Unit, liveSession: Boolean = false) {
	val context = LocalContext.current
	val scope = rememberCoroutineScope()
	var slot by rememberSaveable { mutableStateOf(TextureSlot.Game) }
	var query by rememberSaveable { mutableStateOf("") }
	var catalog by remember { mutableStateOf<List<WorkshopTexture>?>(null) }
	var busy by remember { mutableStateOf(false) }
	var selected by remember { mutableStateOf<Pair<TextureSlot, WorkshopTexture>?>(null) }
	var error by remember { mutableStateOf("") }
	var notice by remember { mutableStateOf("") }
	var refresh by remember { mutableIntStateOf(0) }
	val listState = rememberLazyListState()
	val root = context.getExternalFilesDir(null)?.resolve("user/assets")

	fun perform(reloadAction: Int? = null, operation: suspend () -> Unit) {
		if(busy) return
		scope.launch {
			busy = true
			error = ""
			notice = ""
			try {
				val selection = reloadAction?.let { action ->
					val assets = root ?: error("存储不可用")
					assets.resolve("${TextureSlot.entries.first { it.reloadAction == action }.folder}/mobile.png")
				}
				if(selection == null || reloadAction == null) {
					operation()
				} else {
					notice = if(liveSession) "正在校验并应用到当前会话" else "正在校验并保存"
					applyResource(context, selection, reloadAction, liveSession, operation)
					notice = if(liveSession) "已应用到当前会话" else "已保存，下次进入观战或回放时生效"
				}
			} catch(exception: CancellationException) {
				throw exception
			} catch(exception: Exception) {
				notice = ""
				error = exception.message ?: "操作失败"
			} finally {
				refresh++
				busy = false
			}
		}
	}

	val importTexture = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
		val destination = slot
		if(uri != null) perform(destination.reloadAction) {
			withContext(Dispatchers.IO) {
				val bytes = context.contentResolver.openInputStream(uri)?.use { readAsset(it, TEXTURE_LIMIT) }
					?: error("无法打开贴图")
				writeTexture(root ?: error("存储不可用"), destination, bytes)
			}
		}
	}
	fun leave() {
		if(!busy) onBack()
	}
	BackHandler(onBack = ::leave)
	Column(Modifier.fillMaxSize()) {
		BackTitleHeader("资源与工坊") { if(!busy) leave() }
		Text("贴图工坊：在线浏览并校验下载，或导入本地 PNG。", Modifier.padding(horizontal = 20.dp),
			style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
		LazyRow(contentPadding = PaddingValues(horizontal = 16.dp),
			horizontalArrangement = Arrangement.spacedBy(8.dp)) {
			items(TextureSlot.entries) { option ->
				FilterChip(selected = slot == option, onClick = {
					slot = option
					scope.launch { listState.scrollToItem(0) }
				}, label = { Text(option.label) }, enabled = !busy)
			}
		}
		val target = root?.resolve("${slot.folder}/mobile.png")
		val customized = remember(slot, refresh) { target?.isFile == true }
		val visible = remember(catalog, slot, query) {
			val term = query.trim()
			catalog.orEmpty().filter { it.category == slot.category && (it.name.contains(term, true) || it.author.contains(term, true)) }
		}
		if(busy) LinearProgressIndicator(Modifier.fillMaxWidth())
		if(error.isNotEmpty() || notice.isNotEmpty()) {
			Text(error.ifEmpty { notice }, Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
				color = if(error.isNotEmpty()) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
		}
		LazyColumn(Modifier.weight(1f), state = listState, contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp)) {
			item(key = "current") {
				CurrentTexture(slot, target?.takeIf { customized }, refresh)
			}
			item(key = "texture-actions") {
				Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
					TextButton(onClick = { importTexture.launch(arrayOf("image/png", "application/octet-stream")) }, enabled = !busy) {
						Text("导入 PNG")
					}
					TextButton(onClick = {
						perform(slot.reloadAction) {
							withContext(Dispatchers.IO) { check(target?.delete() == true || target?.exists() != true) { "无法恢复默认" } }
						}
					}, enabled = !busy && customized) { Text("恢复默认") }
					TextButton(onClick = { perform { catalog = loadWorkshop(context) } }, enabled = !busy) {
						Text(if(catalog == null) "浏览工坊" else "刷新工坊")
					}
				}
			}
			if(catalog != null) {
				item(key = "search") {
					OutlinedTextField(query, { query = it }, modifier = Modifier.fillMaxWidth().padding(vertical = 6.dp),
						label = { Text("搜索名称或作者") }, singleLine = true)
				}
				if(visible.isEmpty()) item(key = "empty") { EmptyState("没有匹配的贴图", "换一个类别或关键词") }
				items(visible, key = { it.key }) { texture ->
					ListItem(
						headlineContent = { Text(texture.name, maxLines = 2) },
						supportingContent = { Text(texture.author, maxLines = 1) },
						leadingContent = { TexturePreview(texture) },
						trailingContent = { TextButton(onClick = { selected = slot to texture }, enabled = !busy) { Text("应用") } },
					)
				}
			}
		}
	}
	selected?.let { (destination, texture) ->
		AlertDialog(
			onDismissRequest = { selected = null },
			title = { Text("应用 ${texture.name}？") },
			text = { Text("将替换当前使用的${destination.label}贴图") },
			confirmButton = {
				TextButton(onClick = {
					selected = null
					perform(destination.reloadAction) {
						withContext(Dispatchers.IO) {
							val bytes = fetchAsset(texture.original, TEXTURE_LIMIT)
							val hash = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
							check(hash.startsWith(texture.hash)) { "工坊贴图校验失败" }
							writeTexture(root ?: error("存储不可用"), destination, bytes)
						}
					}
				}) { Text("下载并应用") }
			},
			dismissButton = { TextButton(onClick = { selected = null }) { Text("取消") } },
		)
	}
}

// 音效包管理：语义上属于声音而非贴图工坊，设置页「声音」与游戏内设置共用。
@Composable
internal fun SoundPackSection(liveSession: Boolean = false) {
	val context = LocalContext.current
	val scope = rememberCoroutineScope()
	var busy by remember { mutableStateOf(false) }
	var error by remember { mutableStateOf("") }
	var notice by remember { mutableStateOf("") }
	var refresh by remember { mutableIntStateOf(0) }
	val root = context.getExternalFilesDir(null)?.resolve("user/assets")
	val selection = root?.resolve("mobile-audio/active")
	val customSound = remember(refresh) { selection?.isFile == true }
	fun performSound(operation: suspend () -> Unit) {
		if(busy) return
		scope.launch {
			busy = true
			error = ""
			notice = ""
			try {
				val target = selection ?: error("存储不可用")
				notice = if(liveSession) "正在校验并应用到当前会话" else "正在校验并保存"
				applyResource(context, target, RELOAD_SOUNDS, liveSession, operation)
				notice = if(liveSession) "已应用到当前会话" else "已保存，下次进入观战或回放时生效"
			} catch(exception: CancellationException) {
				throw exception
			} catch(exception: Exception) {
				notice = ""
				error = exception.message ?: "操作失败"
			} finally {
				refresh++
				busy = false
			}
		}
	}
	val importSounds = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
		if(uri != null) performSound {
			withContext(Dispatchers.IO) {
				val audio = root?.resolve("mobile-audio") ?: error("存储不可用")
				context.contentResolver.openInputStream(uri)?.use { importSoundPack(context, audio, it) }
					?: error("无法打开音效包")
			}
		}
	}
	Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
		Text(if(customSound) "当前音效：自定义音效包" else "当前音效：默认",
			style = MaterialTheme.typography.bodyMedium)
		Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
			TextButton(enabled = !busy, onClick = {
				importSounds.launch(arrayOf("application/zip", "application/octet-stream"))
			}) { Text("导入音效 ZIP") }
			TextButton(enabled = !busy && customSound, onClick = {
				performSound {
					withContext(Dispatchers.IO) {
						check(selection?.delete() == true || selection?.exists() != true) { "无法恢复默认音效" }
					}
				}
			}) { Text("恢复默认音效") }
		}
		if(busy) LinearProgressIndicator(Modifier.fillMaxWidth())
		if(error.isNotEmpty() || notice.isNotEmpty()) {
			Text(error.ifEmpty { notice },
				color = if(error.isNotEmpty()) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
				style = MaterialTheme.typography.bodySmall)
		}
	}
}

private suspend fun applyResource(context: Context, selection: File, action: Int, liveSession: Boolean,
	operation: suspend () -> Unit) = withContext(Dispatchers.IO + NonCancellable) {
	// Both the lobby and the game can edit the same selection. Keep it locked until
	// the engine has consumed it or the previous selection has been restored.
	RandomAccessFile(context.filesDir.resolve("asset-selection.lock"), "rw").use { file ->
		val lock = try {
			file.channel.tryLock()
		} catch(exception: OverlappingFileLockException) {
			null
		}
		checkNotNull(lock) { "上一项资源仍在应用" }.use {
			if(liveSession) check(ClientActivity.nativeResourceReloadResult(0) != 0) { "上一项资源仍在应用" }
			val previous = if(liveSession && selection.isFile) {
				selection.inputStream().use { readAsset(it, TEXTURE_LIMIT) }
			} else null
			operation()
			if(liveSession && !waitForResourceReload(action)) {
				if(previous != null) writeResource(selection, previous)
				else check(!selection.exists() || selection.delete()) { "无法恢复上一个资源" }
				if(action == RELOAD_SOUNDS) pruneSoundPacks(selection)
				error("引擎未能应用资源，已恢复上一次选择")
			}
			if(action == RELOAD_SOUNDS) pruneSoundPacks(selection)
		}
	}
}

private suspend fun waitForResourceReload(action: Int): Boolean {
	val request = ClientActivity.nativeRequestResourceReload(action)
	if(request == 0L) return false
	suspend fun awaitResult(): Int {
		var status = ClientActivity.nativeResourceReloadResult(request)
		while(status == 0) {
			delay(100)
			status = ClientActivity.nativeResourceReloadResult(request)
		}
		return status
	}
	val result = withTimeoutOrNull(20_000) { awaitResult() }
	if(result != null) return result == 1
	if(ClientActivity.nativeCancelResourceReload(request)) return false
	return awaitResult() == 1
}

private fun pruneSoundPacks(selection: File) {
	val active = if(selection.isFile) selection.readText(Charsets.US_ASCII) else null
	selection.parentFile?.listFiles()?.filter {
		it.isDirectory && it.name != active && runCatching { UUID.fromString(it.name).toString() == it.name }.getOrDefault(false)
	}?.forEach { it.deleteRecursively() }
}

@Composable
private fun CurrentTexture(slot: TextureSlot, file: File?, revision: Int) {
	val context = LocalContext.current
	val image by produceState<android.graphics.Bitmap?>(null, slot, file, revision) {
		value = null
		value = withContext(Dispatchers.IO) {
			val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
			fun decode() = if(file != null) BitmapFactory.decodeFile(file.path, options) else
				context.assets.open("asset_integrity_files/data/${slot.defaultImage}").use { BitmapFactory.decodeStream(it, null, options) }
			try {
				decode()
				options.inJustDecodeBounds = false
				options.inSampleSize = (maxOf(options.outWidth, options.outHeight) / 512).coerceAtLeast(1)
				decode()
			} catch(exception: java.io.IOException) {
				null
			}
		}
	}
	OutlinedCard(Modifier.fillMaxWidth()) {
		Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
			Text("当前${slot.label}贴图 · ${if(file == null) "默认" else "自定义"}",
				style = MaterialTheme.typography.titleSmall)
			image?.let { Image(it.asImageBitmap(), contentDescription = "当前${slot.label}贴图", modifier = Modifier.fillMaxWidth().height(104.dp)) }
		}
	}
}

@Composable
private fun TexturePreview(texture: WorkshopTexture) {
	val context = LocalContext.current
	val bitmap by produceState<android.graphics.Bitmap?>(null, texture.preview) {
		value = null
		value = withContext(Dispatchers.IO) {
			try {
				val dir = context.cacheDir.resolve("workshop").apply { mkdirs() }
				val cache = dir.resolve("${texture.hash}.webp")
				val bytes = if(cache.isFile) cache.readBytes() else fetchAsset(texture.preview, 1024 * 1024)
				val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
				BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
				if(bounds.outMimeType != "image/webp" || bounds.outWidth !in 1..4096 || bounds.outHeight !in 1..4096)
					return@withContext null
				val options = BitmapFactory.Options().apply { inSampleSize = (maxOf(bounds.outWidth, bounds.outHeight) / 150).coerceAtLeast(1) }
				BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)?.also {
					if(!cache.isFile) writeResource(cache, bytes)
					cache.setLastModified(System.currentTimeMillis())
					dir.listFiles()?.filter { file -> file.extension == "webp" }?.sortedByDescending { file -> file.lastModified() }
						?.drop(128)?.forEach { file -> file.delete() }
				}
			} catch(exception: CancellationException) {
				throw exception
			} catch(exception: Exception) {
				null
			}
		}
	}
	Box(Modifier.size(72.dp, 48.dp)) {
		bitmap?.let { Image(it.asImageBitmap(), contentDescription = null, modifier = Modifier.fillMaxSize()) }
	}
}

private suspend fun loadWorkshop(context: Context): List<WorkshopTexture> = withContext(Dispatchers.IO) {
	val baseUrl = "https://ddrace.cn/api/community/v1"
	val dir = context.cacheDir.resolve("workshop").apply { mkdirs() }
	val cache = dir.resolve("catalog.json")
	val known = try {
		JSONObject(cache.readText())
	} catch(exception: Exception) {
		null
	}
	val catalog = try {
		val meta = JSONObject(fetchAsset("$baseUrl/meta", 128 * 1024).toString(Charsets.UTF_8)).getJSONObject("data")
		val version = meta.getString("version")
		if(known != null && known.optString("version") == version) known else {
			val data = JSONObject(fetchAsset("$baseUrl/textures", 2 * 1024 * 1024).toString(Charsets.UTF_8)).getJSONObject("data")
			val result = JSONObject().put("version", version).put("data", data)
			writeResource(cache, result.toString().toByteArray(Charsets.UTF_8))
			result
		}
	} catch(exception: CancellationException) {
		throw exception
	} catch(exception: Exception) {
		known ?: throw exception
	}
	val data = catalog.getJSONObject("data")
	val assets = data.getJSONArray("assets")
	val base = data.getString("base")
	val suffix = data.optString("suffix", "!/format/webp")
	(0 until assets.length()).mapNotNull { index ->
		val item = assets.optJSONObject(index) ?: return@mapNotNull null
		val hash = item.optString("h").takeIf { it.matches(Regex("[0-9a-f]{12}")) } ?: return@mapNotNull null
		val category = item.optString("c")
		if(item.optString("x", "png") != "png" || TextureSlot.entries.none { it.category == category }) return@mapNotNull null
		val original = item.optString("u").ifBlank { "$base$hash.png" }
		val thumbnail = item.optString("w").takeIf { it.matches(Regex("[0-9a-f]{12}")) }
		val preview = item.optString("i").ifBlank { thumbnail?.let { "$base$it.png$suffix" } ?: "$original$suffix" }
		WorkshopTexture(item.optString("id", hash), item.optString("n", hash), item.optString("a"), hash, category, original, preview)
	}.distinctBy { it.key }
}

private suspend fun fetchAsset(raw: String, limit: Int): ByteArray {
	val url = URL(raw)
	require(url.protocol == "https" && url.userInfo == null) { "工坊资源地址无效" }
	val connection = (url.openConnection() as HttpURLConnection).apply {
		connectTimeout = 8_000
		readTimeout = 12_000
		setRequestProperty("User-Agent", "DDNet-Mobile")
	}
	try {
		check(connection.responseCode == 200) { "工坊返回 HTTP ${connection.responseCode}" }
		return connection.inputStream.use { readAsset(it, limit) }
	} finally {
		connection.disconnect()
	}
}

private suspend fun readAsset(input: InputStream, limit: Int): ByteArray = withContext(Dispatchers.IO) {
	val output = ByteArrayOutputStream()
	val buffer = ByteArray(16 * 1024)
	while(true) {
		ensureActive()
		val count = input.read(buffer)
		if(count < 0) break
		check(output.size() + count <= limit) { "资源文件超过大小限制" }
		output.write(buffer, 0, count)
	}
	output.toByteArray()
}

private fun writeTexture(root: File, slot: TextureSlot, bytes: ByteArray) {
	val signature = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)
	require(bytes.size >= signature.size && bytes.copyOfRange(0, signature.size).contentEquals(signature)) { "请选择 PNG 贴图" }
	val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
	BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
	require(options.outWidth in slot.columns..4096 && options.outHeight in slot.rows..4096 &&
		options.outWidth % slot.columns == 0 && options.outHeight % slot.rows == 0) {
		"${slot.label}贴图的宽高必须分别是 ${slot.columns} 和 ${slot.rows} 的倍数，且不超过 4096 像素"
	}
	val requireRgba = slot != TextureSlot.Entities
	check(SpectatorNative.validateTexture(bytes, slot.columns, slot.rows, requireRgba)) {
		if(requireRgba) "贴图无法解码，或未使用带 Alpha 通道的 PNG 格式" else "引擎无法解码这张 PNG 贴图"
	}
	writeResource(root.resolve("${slot.folder}/mobile.png"), bytes)
}

private fun writeResource(target: File, bytes: ByteArray) {
	val directory = target.parentFile ?: error("资源目录不可用")
	check(directory.isDirectory || directory.mkdirs()) { "无法创建资源目录" }
	val partial = File.createTempFile(".asset-", ".tmp", directory)
	try {
		partial.writeBytes(bytes)
		check(partial.renameTo(target)) { "无法保存资源" }
	} finally {
		partial.delete()
	}
}

private suspend fun importSoundPack(context: Context, root: File, input: InputStream) {
	val allowed = context.assets.list("asset_integrity_files/data/audio").orEmpty().toSet()
	val pack = root.resolve(UUID.randomUUID().toString())
	check(pack.mkdirs()) { "无法创建音效目录" }
	try {
		var count = 0
		var total = 0
		var decodedSamples = 0L
		val seen = HashSet<String>()
		ZipInputStream(input).use { zip ->
			while(true) {
				val entry = zip.nextEntry ?: break
				check(++count <= 1024) { "音效包条目过多" }
				val path = entry.name.removePrefix("audio/")
				val bytes = readAsset(zip, 4 * 1024 * 1024)
				total += bytes.size
				check(total <= 32 * 1024 * 1024) { "解压后音效超过大小限制" }
				if(entry.isDirectory || path !in allowed || !path.endsWith(".wv")) continue
				check(seen.add(path)) { "音效包中有重复的文件名" }
				val samples = SpectatorNative.validateSound(bytes)
				check(samples > 0) { "$path 无法解码或超出音效格式限制" }
				decodedSamples += samples
				check(decodedSamples <= 16L * 1024 * 1024) { "音效包解码后超过大小限制" }
				pack.resolve(path).writeBytes(bytes)
			}
		}
		check(seen.isNotEmpty()) { "音效包中没有匹配的 DDNet WavPack 文件" }
		writeResource(root.resolve("active"), pack.name.toByteArray(Charsets.US_ASCII))
	} catch(exception: Exception) {
		pack.deleteRecursively()
		throw exception
	}
}
