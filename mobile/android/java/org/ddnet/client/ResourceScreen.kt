package org.ddnet.client

import android.content.Context
import android.graphics.BitmapFactory
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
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
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.UUID
import java.util.zip.ZipInputStream
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

private enum class TextureSlot(val folder: String, val label: String) {
	Game("game", "游戏"), Hud("hud", "HUD"), Particles("particles", "粒子"),
	Emoticons("emoticons", "表情"), Extras("extras", "其他"),
}

private data class WorkshopTexture(val key: String, val name: String, val author: String, val hash: String,
	val category: String, val original: String, val preview: String)

private const val TEXTURE_LIMIT = 12 * 1024 * 1024

@Composable
internal fun ResourceScreen(onBack: () -> Unit) {
	val context = LocalContext.current
	val scope = rememberCoroutineScope()
	var slot by rememberSaveable { mutableStateOf(TextureSlot.Game) }
	var query by rememberSaveable { mutableStateOf("") }
	var catalog by remember { mutableStateOf<List<WorkshopTexture>?>(null) }
	var busy by remember { mutableStateOf(false) }
	var selected by remember { mutableStateOf<WorkshopTexture?>(null) }
	var error by remember { mutableStateOf("") }
	var refresh by remember { mutableIntStateOf(0) }
	val root = context.getExternalFilesDir(null)?.resolve("user/assets")

	fun perform(operation: suspend () -> Unit) {
		if(busy) return
		scope.launch {
			busy = true
			error = ""
			try {
				operation()
				refresh++
			} catch(exception: CancellationException) {
				throw exception
			} catch(exception: Exception) {
				error = exception.message ?: "操作失败"
			} finally {
				busy = false
			}
		}
	}

	val importTexture = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
		val folder = slot.folder
		if(uri != null) perform {
			withContext(Dispatchers.IO) {
				val bytes = context.contentResolver.openInputStream(uri)?.use { readAsset(it, TEXTURE_LIMIT) }
					?: error("无法打开贴图")
				writeTexture(root?.resolve(folder) ?: error("存储不可用"), bytes)
			}
		}
	}
	val importSounds = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
		if(uri != null) perform {
			withContext(Dispatchers.IO) {
				val audio = root?.resolve("mobile-audio") ?: error("存储不可用")
				context.contentResolver.openInputStream(uri)?.use { importSoundPack(context, audio, it) }
					?: error("无法打开音效包")
			}
		}
	}
	BackHandler(onBack = onBack)
	Column(Modifier.fillMaxSize()) {
		ScreenHeader("资源与工坊", "下次进入观战或回放时生效") {
			TextButton(onClick = onBack) { Text("返回") }
		}
		androidx.compose.foundation.lazy.LazyRow(contentPadding = PaddingValues(horizontal = 16.dp),
			horizontalArrangement = Arrangement.spacedBy(8.dp)) {
			items(TextureSlot.entries) { option ->
				FilterChip(selected = slot == option, onClick = { slot = option }, label = { Text(option.label) }, enabled = !busy)
			}
		}
		val target = root?.resolve("${slot.folder}/mobile.png")
		val customized = remember(slot, refresh) { target?.isFile == true }
		Row(Modifier.padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
			TextButton(onClick = { importTexture.launch(arrayOf("image/png", "application/octet-stream")) }, enabled = !busy) {
				Text("导入 PNG")
			}
			TextButton(onClick = { perform {
				withContext(Dispatchers.IO) { check(target?.delete() == true || target?.exists() != true) { "无法恢复默认" } }
			} }, enabled = !busy && customized) { Text("恢复默认") }
			TextButton(onClick = { perform { catalog = loadWorkshop(context) } }, enabled = !busy) {
				Text(if(catalog == null) "浏览工坊" else "刷新工坊")
			}
		}
		Text(if(customized) "当前使用自定义${slot.label}贴图" else "当前使用默认${slot.label}贴图",
			Modifier.padding(horizontal = 20.dp), style = MaterialTheme.typography.bodySmall)
		val soundSelection = root?.resolve("mobile-audio/active")
		val customSound = remember(refresh) { soundSelection?.isFile == true }
		Row(Modifier.padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
			TextButton(enabled = !busy, onClick = {
				importSounds.launch(arrayOf("application/zip", "application/octet-stream"))
			}) { Text("导入音效 ZIP") }
			TextButton(enabled = !busy && customSound, onClick = {
				perform {
					withContext(Dispatchers.IO) {
						check(soundSelection?.delete() == true || soundSelection?.exists() != true) { "无法恢复默认音效" }
						soundSelection?.parentFile?.listFiles()?.filter { it.isDirectory }?.forEach { it.deleteRecursively() }
					}
				}
			}) { Text("恢复默认音效") }
		}
		if(busy) LinearProgressIndicator(Modifier.fillMaxWidth())
		if(error.isNotEmpty()) Text(error, Modifier.padding(horizontal = 20.dp, vertical = 6.dp), color = MaterialTheme.colorScheme.error)
		catalog?.let { textures ->
			OutlinedTextField(query, { query = it }, modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
				label = { Text("搜索名称或作者") }, singleLine = true)
			val visible = remember(textures, slot, query) {
				textures.filter { it.category == slot.label && (it.name.contains(query.trim(), true) || it.author.contains(query.trim(), true)) }
			}
			if(visible.isEmpty()) EmptyState("没有匹配的贴图", "换一个类别或关键词")
			else LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(16.dp)) {
				items(visible, key = { it.key }) { texture ->
					ListItem(
						headlineContent = { Text(texture.name, maxLines = 2) },
						supportingContent = { Text(texture.author, maxLines = 1) },
						leadingContent = { TexturePreview(texture) },
						trailingContent = { TextButton(onClick = { selected = texture }, enabled = !busy) { Text("应用") } },
					)
				}
			}
		}
	}
	selected?.let { texture ->
		AlertDialog(
			onDismissRequest = { selected = null },
			title = { Text("应用 ${texture.name}？") },
			text = { Text("将替换当前使用的${slot.label}贴图") },
			confirmButton = {
				TextButton(onClick = {
					selected = null
					val folder = slot.folder
					perform {
						withContext(Dispatchers.IO) {
							val bytes = fetchAsset(texture.original, TEXTURE_LIMIT)
							val hash = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
							check(hash.startsWith(texture.hash)) { "工坊贴图校验失败" }
							writeTexture(root?.resolve(folder) ?: error("存储不可用"), bytes)
						}
					}
				}) { Text("下载并应用") }
			},
			dismissButton = { TextButton(onClick = { selected = null }) { Text("取消") } },
		)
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
		if(item.optString("x", "png") != "png" || TextureSlot.entries.none { it.label == category }) return@mapNotNull null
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

private fun writeTexture(directory: File, bytes: ByteArray) {
	val signature = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)
	require(bytes.size >= signature.size && bytes.copyOfRange(0, signature.size).contentEquals(signature)) { "请选择 PNG 贴图" }
	val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
	BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
	require(options.outWidth in 1..4096 && options.outHeight in 1..4096) { "贴图尺寸无效" }
	writeResource(directory.resolve("mobile.png"), bytes)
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
				check(bytes.size >= 32 && bytes.copyOfRange(0, 4).contentEquals("wvpk".toByteArray())) { "$path 不是 WavPack 音效" }
				pack.resolve(path).writeBytes(bytes)
			}
		}
		check(seen.isNotEmpty()) { "音效包中没有匹配的 DDNet WavPack 文件" }
		writeResource(root.resolve("active"), pack.name.toByteArray(Charsets.US_ASCII))
	} catch(exception: Exception) {
		pack.deleteRecursively()
		throw exception
	}
	root.listFiles()?.filter { it.isDirectory && it != pack }?.forEach { it.deleteRecursively() }
}
