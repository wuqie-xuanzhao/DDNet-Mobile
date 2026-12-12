package org.ddnet.client

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Xml
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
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
import org.xmlpull.v1.XmlPullParser

private const val RELEASES_LATEST = "https://api.github.com/repos/wuqie-xuanzhao/DDNet-Mobile/releases/latest"
private const val RELEASES_LIST = "https://api.github.com/repos/wuqie-xuanzhao/DDNet-Mobile/releases?per_page=30"
private const val RELEASE_PAGE = "https://github.com/wuqie-xuanzhao/DDNet-Mobile/releases"
private const val APK_NAME = "DDNet-mobile.apk"
private const val CHANNEL_STABLE = "stable"
private const val CHANNEL_PREVIEW = "preview"
private val RELEASE_VERSION = Regex("v?([0-9]+(?:\\.[0-9]+){1,3})(?:-([0-9A-Za-z-]+(?:\\.[0-9A-Za-z-]+)*))?")

class UpdateFileProvider : FileProvider()

internal data class AndroidRelease(val version: String, val apk: String, val sums: String, val mirror: String?, val prerelease: Boolean)

private object UpdateDownload {
	private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
	private var job: Job? = null
	var apk by mutableStateOf<File?>(null)
		private set
	var progress by mutableStateOf<Float?>(null)
		private set
	var busy by mutableStateOf(false)
		private set
	var status by mutableStateOf("")
		private set

	fun start(context: Context, release: AndroidRelease, source: String, fallbackSource: String?, versionCode: Long) {
		if(busy) return
		busy = true
		apk = null
		status = ""
		job = scope.launch {
			try {
				apk = downloadAndroidRelease(context, release, source, fallbackSource, versionCode) { progress = it }
				status = "下载并校验完成"
			} catch(exception: CancellationException) {
				status = "已取消下载"
				throw exception
			} catch(exception: Exception) {
				status = exception.message ?: "下载失败"
			} finally {
				busy = false
				progress = null
			}
		}
	}

	fun cancel() { job?.cancel() }

	fun clear() {
		if(!busy) {
			apk = null
			status = ""
		}
	}
}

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
	var checking by remember { mutableStateOf(false) }
	val busy = checking || UpdateDownload.busy
	var status by remember { mutableStateOf("") }
	var changelogOpen by remember { mutableStateOf(false) }
	var licenseOpen by remember { mutableStateOf(false) }
	var thirdPartyOpen by remember { mutableStateOf(false) }
	var changelog by remember { mutableStateOf<List<ReleaseNote>?>(null) }
	var changelogError by remember { mutableStateOf("") }
	LaunchedEffect(changelogOpen) {
		if(changelogOpen && changelog == null && changelogError.isEmpty()) {
			try {
				changelog = withContext(Dispatchers.IO) { loadReleaseNotes() }
			} catch(exception: Exception) {
				changelogError = exception.message ?: "加载更新日志失败"
			}
		}
	}
	val licenseText = remember(context) {
		context.resources.openRawResource(R.raw.ddnet_license).bufferedReader().use { it.readText() }
	}
	fun run(action: suspend () -> Unit) {
		if(checking || UpdateDownload.busy) return
		checking = true
		scope.launch {
			status = ""
			try {
				action()
			} catch(exception: CancellationException) {
				throw exception
			} catch(exception: Exception) {
				status = exception.message ?: "操作失败"
			} finally {
				checking = false
			}
		}
	}
	fun refresh() = run {
		release = null
		val found = withContext(Dispatchers.IO) { findAndroidRelease(channel) }
		if(found != null && compareReleaseVersions(found.version, app.versionName.orEmpty()) > 0) release = found
		else status = if(found == null) "尚未发布可更新版本" else "当前已是最新版本"
	}
	BackHandler(onBack = onBack)
	LaunchedEffect(Unit) {
		if(!UpdateDownload.busy) refresh()
	}
	LaunchedEffect(UpdateDownload.busy) {
		if(!UpdateDownload.busy && release == null && UpdateDownload.apk == null && UpdateDownload.status.isNotEmpty()) refresh()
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
	Column(Modifier.fillMaxSize()) {
		BackTitleHeader("关于", onBack)
		Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
			Column(Modifier.fillMaxWidth().padding(vertical = 8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
				Text("版本 ${app.versionName}", style = MaterialTheme.typography.titleMedium)
				Text("作者 DYL · DDraceNetwork 观战、回放与服务器管理", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
			}
			SectionCard("更新") {
			Text("更新通道", style = MaterialTheme.typography.bodyMedium)
			Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
				for((value, label) in listOf(CHANNEL_STABLE to "正式版", CHANNEL_PREVIEW to "预览版")) {
					FilterChip(
						selected = channel == value,
						onClick = {
							if(channel != value) {
								UpdateDownload.clear()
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
			AboutRow(
				title = "检查更新",
				trailing = when {
					UpdateDownload.busy -> "下载中…"
					checking -> "检查中…"
					release != null -> "可更新至 ${release?.version}"
					else -> "已是最新"
				},
				enabled = !busy,
			) { refresh() }
			AboutRow("更新镜像", mirrorBase.ifBlank { "GitHub 直连" }, enabled = !busy) { mirrorDraft = mirrorBase }
			AboutRow("更新日志", "") { changelogOpen = true }
			}
			val update = release
			if(update != null) {
				Text("可更新至 ${update.version}${if(update.prerelease) "（预览版）" else ""}")
				val mirror = mirrorBase.takeIf(String::isNotBlank)?.let { "$it/${update.apk}" } ?: update.mirror
				Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
					for((label, source) in listOfNotNull("GitHub" to update.apk, mirror?.let { "镜像" to it })) {
						OutlinedButton(enabled = !busy, onClick = {
							val fallback = if(source == update.apk) mirror else update.apk
							UpdateDownload.start(context.applicationContext, update, source, fallback, PackageInfoCompat.getLongVersionCode(app))
						}) { Text(label) }
					}
				}
			}
			val verifiedApk = UpdateDownload.apk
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
				val fraction = UpdateDownload.progress
				if(fraction == null) LinearProgressIndicator(Modifier.fillMaxWidth())
				else LinearProgressIndicator(progress = { fraction }, modifier = Modifier.fillMaxWidth())
			}
			if(UpdateDownload.busy) TextButton(onClick = UpdateDownload::cancel) { Text("取消下载") }
			if(UpdateDownload.status.isNotBlank()) Text(UpdateDownload.status)
			if(status.isNotBlank()) Text(status, color = MaterialTheme.colorScheme.onSurfaceVariant)
			SectionCard("项目") {
				AboutRow("源代码", "GitHub") { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(REPO_URL))) }
				AboutRow("开源许可证", "") { licenseOpen = true }
				AboutRow("第三方许可证", "") { thirdPartyOpen = true }
			}
		}
	}
	if(changelogOpen) {
		AlertDialog(
			onDismissRequest = { changelogOpen = false },
			title = { Text("更新日志") },
			text = {
				Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
					val notes = changelog
					when {
						notes != null -> notes.forEach { note ->
							Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
								Text(note.version, style = MaterialTheme.typography.titleSmall)
								if(note.date.isNotEmpty()) Text(note.date, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
								Text(note.body, style = MaterialTheme.typography.bodySmall)
							}
						}
						changelogError.isNotEmpty() -> Text(changelogError, color = MaterialTheme.colorScheme.error)
						else -> Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
							CircularProgressIndicator(Modifier.size(18.dp))
							Text("正在加载更新日志…")
						}
					}
				}
			},
			confirmButton = { TextButton(onClick = { changelogOpen = false }) { Text("关闭") } },
		)
	}
	if(licenseOpen) {
		AlertDialog(
			onDismissRequest = { licenseOpen = false },
			title = { Text("开源许可证") },
			text = {
				Column(Modifier.verticalScroll(rememberScrollState())) {
					Text(licenseText, style = MaterialTheme.typography.bodySmall)
				}
			},
			confirmButton = { TextButton(onClick = { licenseOpen = false }) { Text("关闭") } },
		)
	}
	if(thirdPartyOpen) {
		AlertDialog(
			onDismissRequest = { thirdPartyOpen = false },
			title = { Text("第三方许可证") },
			text = {
				Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
					for((name, license) in ThirdPartyLicenses) {
						Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
							Text(name, style = MaterialTheme.typography.titleSmall)
							Text(license, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
						}
					}
				}
			},
			confirmButton = { TextButton(onClick = { thirdPartyOpen = false }) { Text("关闭") } },
		)
	}
}

private const val REPO_URL = "https://github.com/wuqie-xuanzhao/DDNet-Mobile"

private val ThirdPartyLicenses = listOf(
	"DDNet 引擎（Teeworlds / DDRace / DDNet）" to "开源许可证见「开源许可证」",
	"SDL3" to "zlib 许可证 · https://www.libsdl.org/",
	"AndroidX Compose 与 Material 3" to "Apache-2.0",
	"Kotlin 标准库与协程" to "Apache-2.0",
	"ddnet-libs 预编译依赖" to "随上游各自许可证，见源代码仓库",
)

private data class ReleaseNote(val version: String, val date: String, val body: String)

private fun loadReleaseNotes(): List<ReleaseNote> {
	val text = releaseTextOrNull(RELEASES_LIST, 1024 * 1024) ?: error("无法获取更新日志")
	val array = JSONArray(text)
	return (0 until array.length()).mapNotNull { index ->
		val item = runCatching { array.getJSONObject(index) }.getOrNull() ?: return@mapNotNull null
		val tag = item.optString("tag_name").ifBlank { return@mapNotNull null }
		ReleaseNote(tag, item.optString("published_at").take(10), item.optString("body").ifBlank { "暂无更新说明" })
	}
}

@Composable
private fun AboutRow(title: String, trailing: String, enabled: Boolean = true, onClick: () -> Unit) {
	ListItem(
		headlineContent = { Text(title) },
		supportingContent = { if(trailing.isNotEmpty()) Text(trailing, maxLines = 1) },
		modifier = Modifier.clickable(enabled = enabled, onClick = onClick),
		trailingContent = { Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null) },
	)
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
		if(connection.responseCode != 200) throw ReleaseHttpError(connection.responseCode)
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

private class ReleaseHttpError(val code: Int) : java.io.IOException("更新源返回 HTTP $code")

private fun findAndroidRelease(channel: String): AndroidRelease? = try {
	findAndroidReleaseApi(channel)
} catch(error: ReleaseHttpError) {
	if(error.code !in listOf(403, 429)) throw error
	findAndroidReleaseFeed(channel)
}

private fun findAndroidReleaseFeed(channel: String): AndroidRelease? {
	val feed = releaseTextOrNull("$RELEASE_PAGE.atom", 512 * 1024) ?: return null
	val parser = Xml.newPullParser().apply { setInput(feed.reader()) }
	val prefix = "$RELEASE_PAGE/tag/"
	val tags = mutableSetOf<String>()
	while(parser.next() != XmlPullParser.END_DOCUMENT) {
		if(parser.eventType != XmlPullParser.START_TAG || parser.depth != 3 || parser.name != "link") continue
		val href = parser.getAttributeValue(null, "href") ?: continue
		if(!href.startsWith(prefix)) continue
		val tag = href.removePrefix(prefix)
		val version = RELEASE_VERSION.matchEntire(tag) ?: continue
		if(channel == CHANNEL_PREVIEW || version.groupValues[2].isEmpty()) tags += tag
	}
	for(tag in tags.sortedWith { left, right -> compareReleaseVersions(right, left) }) {
		val base = "$RELEASE_PAGE/download/$tag"
		val sums = "$base/SHA256SUMS.txt"
		if(releaseTextOrNull(sums, 65536)?.let(::apkChecksum) == null) continue
		return AndroidRelease(tag, "$base/$APK_NAME", sums, null, '-' in tag)
	}
	return null
}

private fun findAndroidReleaseApi(channel: String): AndroidRelease? {
	val json = if(channel == CHANNEL_PREVIEW) {
		val text = releaseTextOrNull(RELEASES_LIST, 512 * 1024) ?: return null
		val releases = JSONArray(text)
		(0 until releases.length()).mapNotNull { index ->
			runCatching { releases.getJSONObject(index) }.getOrNull()
		}.filter { !it.optBoolean("draft") && RELEASE_VERSION.matches(it.optString("tag_name")) }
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
	require(RELEASE_VERSION.matches(version)) { "无法识别发布版本 $version" }
	val mirror = apk.optString("mirror_download_url").ifBlank { json.optString("mirror_download_url") }
		.takeIf { it.startsWith("https://") }
	return AndroidRelease(version, apk.getString("browser_download_url"), sums.getString("browser_download_url"), mirror,
		json.optBoolean("prerelease"))
}

internal fun apkChecksum(text: String): String? =
	text.lineSequence().map { it.trim().split(Regex("\\s+"), limit = 2) }
		.firstOrNull { it.size == 2 && it[1].trimStart('*').removePrefix("./") == APK_NAME }
		?.first()?.lowercase()?.takeIf { it.matches(Regex("[0-9a-f]{64}")) }

internal fun compareReleaseVersions(a: String, b: String): Int {
	val first = RELEASE_VERSION.matchEntire(a)
	val second = RELEASE_VERSION.matchEntire(b)
	if(first == null || second == null) return compareValues(first != null, second != null)
	fun compareNumber(left: String, right: String): Int {
		val x = left.trimStart('0')
		val y = right.trimStart('0')
		return x.length.compareTo(y.length).takeIf { it != 0 } ?: x.compareTo(y)
	}
	val left = first.groupValues[1].split('.')
	val right = second.groupValues[1].split('.')
	for(index in 0 until maxOf(left.size, right.size)) {
		val difference = compareNumber(left.getOrElse(index) { "0" }, right.getOrElse(index) { "0" })
		if(difference != 0) return difference
	}
	val firstSuffix = first.groupValues[2]
	val secondSuffix = second.groupValues[2]
	if(firstSuffix.isEmpty() || secondSuffix.isEmpty())
		return compareValues(firstSuffix.isEmpty(), secondSuffix.isEmpty())
	val firstIds = firstSuffix.split('.')
	val secondIds = secondSuffix.split('.')
	for(index in 0 until minOf(firstIds.size, secondIds.size)) {
		val x = firstIds[index]
		val y = secondIds[index]
		val difference = when {
			x.all(Char::isDigit) && y.all(Char::isDigit) -> compareNumber(x, y)
			x.all(Char::isDigit) -> -1
			y.all(Char::isDigit) -> 1
			else -> x.compareTo(y)
		}
		if(difference != 0) return difference
	}
	return firstIds.size.compareTo(secondIds.size)
}

internal suspend fun checkStartupRelease(context: Context): AndroidRelease? = withContext(Dispatchers.IO) {
	val prefs = context.getSharedPreferences("app_updates", Context.MODE_PRIVATE)
	val now = System.currentTimeMillis()
	if(now - prefs.getLong("startup_check", 0L) in 0L until 24L * 60 * 60 * 1000) return@withContext null
	val version = context.packageManager.getPackageInfo(context.packageName, 0).versionName.orEmpty()
	val channel = prefs.getString("channel", CHANNEL_STABLE).orEmpty().ifBlank { CHANNEL_STABLE }
	val release = try {
		findAndroidRelease(channel)
	} catch(exception: Exception) {
		return@withContext null
	}
	prefs.edit().putLong("startup_check", now).apply()
	if(release == null) return@withContext null
	release.takeIf { compareReleaseVersions(it.version, version) > 0 }
}

private suspend fun downloadAndroidRelease(
	context: Context, update: AndroidRelease, source: String, fallbackSource: String?, versionCode: Long, onProgress: (Float) -> Unit,
): File = withContext(Dispatchers.IO) {
	val expected = releaseTextOrNull(update.sums, 65536)?.let(::apkChecksum)
		?: error("发布校验文件里没有 APK 的 SHA-256")
	val dir = context.cacheDir.resolve("updates")
	check(dir.isDirectory || dir.mkdirs()) { "无法创建更新目录" }
	val target = dir.resolve("${update.version}-$APK_NAME")
	fun validateCandidate(file: File) {
		val signatureFlag = if(Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
		val manager = context.packageManager
		val archive = manager.getPackageArchiveInfo(file.path, signatureFlag) ?: error("APK 无法解析")
		check(archive.packageName == context.packageName && PackageInfoCompat.getLongVersionCode(archive) > versionCode &&
			compareReleaseVersions(archive.versionName.orEmpty(), update.version) == 0) {
			"APK 包名或版本不适用于当前安装"
		}
		val installed = manager.getPackageInfo(context.packageName, signatureFlag)
		val matchingSignature = if(Build.VERSION.SDK_INT >= 28) {
			val current = installed.signingInfo?.apkContentsSigners.orEmpty().toSet()
			val incoming = archive.signingInfo
			val candidate = incoming?.apkContentsSigners.orEmpty().toSet()
			current.isNotEmpty() && (current == candidate ||
				(current.size == 1 && incoming?.hasMultipleSigners() == false &&
					incoming.signingCertificateHistory.orEmpty().any { it in current }))
		} else {
			val current = installed.signatures.orEmpty().toSet()
			current.isNotEmpty() && current == archive.signatures.orEmpty().toSet()
		}
		check(matchingSignature) { "APK 签名与当前安装不兼容，请使用同一发行渠道的安装包" }
	}
	suspend fun downloadOnce(downloadSource: String) {
		val temporary = File.createTempFile("download-", ".tmp", dir)
		val connection = releaseConnection(downloadSource)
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
			validateCandidate(temporary)
			check(temporary.renameTo(target)) { "无法保存 APK" }
		} finally {
			connection.disconnect()
			temporary.delete()
		}
	}
	val targetValid = target.isFile && target.inputStream().use { stream ->
		val digest = MessageDigest.getInstance("SHA-256")
		val bytes = ByteArray(65536)
		while(true) {
			ensureActive()
			val count = stream.read(bytes)
			if(count < 0) break
			digest.update(bytes, 0, count)
		}
		digest.digest().joinToString("") { "%02x".format(it) } == expected
	}
	if(!targetValid) {
		try {
			downloadOnce(source)
		} catch(exception: CancellationException) {
			throw exception
		} catch(exception: Exception) {
			val fallback = fallbackSource?.takeIf { it != source } ?: throw exception
			try {
				downloadOnce(fallback)
			} catch(fallbackException: CancellationException) {
				throw fallbackException
			} catch(fallbackException: Exception) {
				throw java.io.IOException("更新源均下载失败：${exception.message ?: source}；备用源：${fallbackException.message ?: fallback}")
			}
		}
	} else {
		validateCandidate(target)
	}
	dir.listFiles()?.filter { it != target && it.extension == "apk" }?.forEach { it.delete() }
	target
}
