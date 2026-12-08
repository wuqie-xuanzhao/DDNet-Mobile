package org.ddnet.client

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

private const val RELEASES_LATEST = "https://api.github.com/repos/wuqie-xuanzhao/DDNet-Mobile/releases/latest"
private const val RELEASES_LIST = "https://api.github.com/repos/wuqie-xuanzhao/DDNet-Mobile/releases?per_page=30"
private const val APK_NAME = "DDNet-mobile.apk"
private const val CHANNEL_STABLE = "stable"
private const val CHANNEL_PREVIEW = "preview"

class UpdateFileProvider : FileProvider()

internal data class AndroidRelease(val version: String, val apk: String, val sums: String, val mirror: String?, val prerelease: Boolean)

@Composable
internal fun AboutScreen(onBack: () -> Unit) {
	val context = LocalContext.current
	val scope = rememberCoroutineScope()
	val app = remember(context) { context.packageManager.getPackageInfo(context.packageName, 0) }
	val preferences = remember(context) { context.getSharedPreferences("app_updates", Context.MODE_PRIVATE) }
	var mirrorBase by remember { mutableStateOf(preferences.getString("mirror", "").orEmpty()) }
	var channel by remember { mutableStateOf(preferences.getString("channel", CHANNEL_STABLE).orEmpty().ifBlank { CHANNEL_STABLE }) }
	var mirrorDraft by rememberSaveable { mutableStateOf<String?>(null) }
	var release by remember { mutableStateOf<AndroidRelease?>(null) }
	var apk by remember { mutableStateOf<File?>(null) }
	var busy by remember { mutableStateOf(false) }
	var status by remember { mutableStateOf("") }
	var progress by remember { mutableStateOf<Float?>(null) }
	fun run(action: suspend () -> Unit) {
		if(busy) return
		scope.launch {
			busy = true
			status = ""
			try {
				action()
			} catch(exception: CancellationException) {
				throw exception
			} catch(exception: Exception) {
				status = exception.message ?: "操作失败"
			} finally {
				busy = false
				progress = null
			}
		}
	}
	fun refresh() = run {
		release = null
		apk = null
		val found = withContext(Dispatchers.IO) { findAndroidRelease(channel) }
		if(found != null && compareReleaseVersions(found.version, app.versionName.orEmpty()) > 0) release = found
		else status = if(found == null) "尚未发布可更新版本" else "当前已是最新版本"
	}
	BackHandler(onBack = onBack)
	LaunchedEffect(Unit) {
		refresh()
	}
	mirrorDraft?.let { draft ->
		val uri = Uri.parse(draft.trim())
		val valid = draft.isBlank() || (uri.scheme == "https" && !uri.host.isNullOrBlank() &&
			uri.userInfo == null && uri.query == null && uri.fragment == null)
		AlertDialog(
			onDismissRequest = { mirrorDraft = null },
			title = { Text("更新镜像") },
			text = {
				OutlinedTextField(draft, { mirrorDraft = it.take(512) }, label = { Text("HTTPS 下载代理前缀") },
					singleLine = true, isError = !valid, supportingText = { Text("留空后从 GitHub 下载") })
			},
			confirmButton = { TextButton(enabled = valid, onClick = {
				mirrorBase = draft.trim().trimEnd('/')
				preferences.edit().putString("mirror", mirrorBase).apply()
				mirrorDraft = null
			}) { Text("保存") } },
			dismissButton = { TextButton(onClick = { mirrorDraft = null }) { Text("取消") } },
		)
	}
	Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(bottom = 16.dp)) {
		ScreenHeader("关于 DDNet Mobile", "版本 ${app.versionName} · DYL") {
			TextButton(onClick = onBack) { Text("返回") }
		}
		Column(Modifier.padding(horizontal = 20.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
			Text("DDraceNetwork 观战、回放与服务器管理")
			Text("更新通道")
			Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
				for((value, label) in listOf(CHANNEL_STABLE to "正式版", CHANNEL_PREVIEW to "预览版")) {
					FilterChip(
						selected = channel == value,
						onClick = {
							if(channel != value) {
								channel = value
								preferences.edit().putString("channel", value).apply()
								refresh()
							}
						},
						label = { Text(label) },
						enabled = !busy,
					)
				}
			}
			Button(enabled = !busy, onClick = {
				refresh()
			}) { Text("检查更新") }
			TextButton(enabled = !busy, onClick = { mirrorDraft = mirrorBase }) { Text("更新镜像") }
			val update = release
			if(update != null) {
				Text("可更新至 ${update.version}${if(update.prerelease) "（预览版）" else ""}")
				val mirror = mirrorBase.takeIf(String::isNotBlank)?.let { "$it/${update.apk}" } ?: update.mirror
				Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
					for((label, source) in listOfNotNull("GitHub" to update.apk, mirror?.let { "镜像" to it })) {
						OutlinedButton(enabled = !busy, onClick = {
							run {
								apk = downloadAndroidRelease(context, update, source, PackageInfoCompat.getLongVersionCode(app)) {
									progress = it
								}
								status = "下载并校验完成"
							}
						}) { Text(label) }
					}
				}
			}
			val verifiedApk = apk
			if(verifiedApk != null) Button(enabled = !busy, onClick = {
				run {
					if(Build.VERSION.SDK_INT >= 26 && !context.packageManager.canRequestPackageInstalls()) {
						context.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}")))
						status = "授权后返回此页，点击安装更新"
					} else {
						val uri = FileProvider.getUriForFile(context, "${context.packageName}.updates", verifiedApk)
						context.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri, "application/vnd.android.package-archive")
							.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
					}
				}
			}) { Text("安装更新") }
			if(busy) {
				val fraction = progress
				if(fraction == null) LinearProgressIndicator(Modifier.fillMaxWidth())
				else LinearProgressIndicator(progress = { fraction }, modifier = Modifier.fillMaxWidth())
			}
			if(status.isNotBlank()) Text(status)
		}
	}
}

private fun releaseConnection(raw: String): HttpURLConnection {
	val url = URL(raw)
	require(url.protocol == "https" && url.userInfo == null) { "更新源必须使用 HTTPS" }
	return (url.openConnection() as HttpURLConnection).apply {
		connectTimeout = 10000
		readTimeout = 15000
		setRequestProperty("User-Agent", "DDNet-Mobile")
	}
}

private fun releaseTextOrNull(url: String, limit: Int): String? {
	val connection = releaseConnection(url)
	try {
		if(connection.responseCode == HttpURLConnection.HTTP_NOT_FOUND) return null
		check(connection.responseCode == 200) { "更新源返回 HTTP ${connection.responseCode}" }
		return connection.inputStream.bufferedReader().use { reader ->
			val result = StringBuilder()
			val buffer = CharArray(4096)
			while(true) {
				val count = reader.read(buffer)
				if(count < 0) break
				check(result.length + count <= limit) { "更新元数据超过大小限制" }
				result.append(buffer, 0, count)
			}
			result.toString()
		}
	} finally {
		connection.disconnect()
	}
}

private fun findAndroidRelease(channel: String): AndroidRelease? {
	val json = if(channel == CHANNEL_PREVIEW) {
		val text = releaseTextOrNull(RELEASES_LIST, 512 * 1024) ?: return null
		val releases = JSONArray(text)
		(0 until releases.length()).mapNotNull { index ->
			runCatching { releases.getJSONObject(index) }.getOrNull()
		}.filter { !it.optBoolean("draft") }
			.filter { release ->
				val assets = release.optJSONArray("assets") ?: return@filter false
				val names = (0 until assets.length()).mapNotNull { index ->
					runCatching { assets.getJSONObject(index).optString("name") }.getOrNull()
				}
				APK_NAME in names && "SHA256SUMS.txt" in names
			}
			.maxWithOrNull { left, right -> compareReleaseVersions(left.optString("tag_name"), right.optString("tag_name")) }
			?: return null
	} else {
		val text = releaseTextOrNull(RELEASES_LATEST, 512 * 1024) ?: return null
		JSONObject(text)
	}
	val assets = json.getJSONArray("assets")
	val byName = (0 until assets.length()).map { assets.getJSONObject(it) }.associateBy { it.getString("name") }
	val apk = byName[APK_NAME] ?: error("此版本未发布通用 APK")
	val sums = byName["SHA256SUMS.txt"] ?: error("此版本缺少 SHA-256 校验文件")
	val version = json.getString("tag_name")
	require(version.removePrefix("v").matches(Regex("[0-9]+(?:\\.[0-9]+){1,3}"))) { "无法识别发布版本 $version" }
	val mirror = apk.optString("mirror_download_url").ifBlank { json.optString("mirror_download_url") }
		.takeIf { it.startsWith("https://") }
	return AndroidRelease(version, apk.getString("browser_download_url"), sums.getString("browser_download_url"), mirror,
		json.optBoolean("prerelease"))
}

private fun compareReleaseVersions(a: String, b: String): Int {
	fun parts(version: String) = version.removePrefix("v").substringBefore('-').split('.').map { it.toIntOrNull() ?: 0 }
	val left = parts(a)
	val right = parts(b)
	for(index in 0 until maxOf(left.size, right.size)) {
		val difference = left.getOrElse(index) { 0 }.compareTo(right.getOrElse(index) { 0 })
		if(difference != 0) return difference
	}
	return 0
}

internal suspend fun checkStartupRelease(context: Context): AndroidRelease? = withContext(Dispatchers.IO) {
	val prefs = context.getSharedPreferences("app_updates", Context.MODE_PRIVATE)
	val now = System.currentTimeMillis()
	if(now - prefs.getLong("startup_check", 0L) in 0L until 24L * 60 * 60 * 1000) return@withContext null
	prefs.edit().putLong("startup_check", now).apply()
	val version = context.packageManager.getPackageInfo(context.packageName, 0).versionName.orEmpty()
	val channel = prefs.getString("channel", CHANNEL_STABLE).orEmpty().ifBlank { CHANNEL_STABLE }
	val release = try {
		findAndroidRelease(channel)
	} catch(exception: Exception) {
		return@withContext null
	} ?: return@withContext null
	release.takeIf { compareReleaseVersions(it.version, version) > 0 }
}

private suspend fun downloadAndroidRelease(
	context: Context, update: AndroidRelease, source: String, versionCode: Long, onProgress: (Float) -> Unit,
): File = withContext(Dispatchers.IO) {
	val expected = (releaseTextOrNull(update.sums, 65536) ?: error("更新校验文件返回 404"))
		.lineSequence().map { it.trim().split(Regex("\\s+"), limit = 2) }
		.firstOrNull { it.size == 2 && it[1].trimStart('*').removePrefix("./") == APK_NAME }
		?.first()?.lowercase()?.takeIf { it.matches(Regex("[0-9a-f]{64}")) }
		?: error("发布校验文件里没有 APK 的 SHA-256")
	val dir = context.cacheDir.resolve("updates")
	check(dir.isDirectory || dir.mkdirs()) { "无法创建更新目录" }
	val target = dir.resolve("${update.version}-$APK_NAME")
	if(!target.isFile || target.inputStream().use { stream ->
		val digest = MessageDigest.getInstance("SHA-256")
		val bytes = ByteArray(65536)
		while(true) {
			ensureActive()
			val count = stream.read(bytes)
			if(count < 0) break
			digest.update(bytes, 0, count)
		}
		digest.digest().joinToString("") { "%02x".format(it) }
	} != expected) {
		val temporary = File.createTempFile("download-", ".tmp", dir)
		val connection = releaseConnection(source)
		try {
			check(connection.responseCode == 200) { "下载失败，HTTP ${connection.responseCode}" }
			val limit = 512L * 1024 * 1024
			val total = connection.contentLengthLong
			check(total <= limit) { "APK 超过大小限制" }
			val digest = MessageDigest.getInstance("SHA-256")
			var received = 0L
			var percent = -1
			connection.inputStream.use { input ->
				temporary.outputStream().use { output ->
					val buffer = ByteArray(65536)
					while(true) {
						ensureActive()
						val count = input.read(buffer)
						if(count < 0) break
						received += count
						check(received <= limit) { "APK 超过大小限制" }
						digest.update(buffer, 0, count)
						output.write(buffer, 0, count)
						if(total > 0) {
							val next = ((100 * received / total).toInt()).coerceAtMost(100)
							if(next != percent) {
								percent = next
								withContext(Dispatchers.Main) { onProgress(percent / 100f) }
							}
						}
					}
				}
			}
			check(digest.digest().joinToString("") { "%02x".format(it) } == expected) { "APK 校验失败" }
			check(temporary.renameTo(target)) { "无法保存 APK" }
		} finally {
			connection.disconnect()
			temporary.delete()
		}
	}
	val archive = context.packageManager.getPackageArchiveInfo(target.path, 0) ?: error("APK 无法解析")
	check(archive.packageName == context.packageName && PackageInfoCompat.getLongVersionCode(archive) >= versionCode &&
		compareReleaseVersions(archive.versionName.orEmpty(), update.version) == 0) {
		"APK 包名或版本不适用于当前安装"
	}
	dir.listFiles()?.filter { it != target && it.extension == "apk" }?.forEach { it.delete() }
	target
}
