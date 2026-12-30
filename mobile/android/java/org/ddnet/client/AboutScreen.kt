package org.ddnet.client

import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Xml
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Image
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import androidx.core.graphics.drawable.toBitmap
import androidx.core.content.pm.PackageInfoCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import java.io.File
import java.net.HttpURLConnection
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.ProxySelector
import java.net.URI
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
internal const val UPDATE_PREFS = "app_updates"
private const val KEY_AUTO_PROXY = "auto_proxy"
private const val KEY_MANUAL_PROXY = "manual_proxy"
internal const val KEY_AUTO_CHECK = "auto_check"
internal const val KEY_CHECK_INTERVAL = "check_interval"
internal const val CHECK_INTERVAL_LAUNCH = "launch"
internal const val CHECK_INTERVAL_6H = "6h"
internal const val CHECK_INTERVAL_24H = "24h"
internal val CHECK_INTERVAL_OPTIONS = listOf(CHECK_INTERVAL_LAUNCH, CHECK_INTERVAL_6H, CHECK_INTERVAL_24H)
private val RELEASE_VERSION = Regex("v?([0-9]+(?:\\.[0-9]+){1,3})(?:-([0-9A-Za-z-]+(?:\\.[0-9A-Za-z-]+)*))?")

private enum class AboutPage { CHANGELOG, PROXY, UPDATE }

internal enum class UpdateMirrorChannel(
	val storageKey: String,
	val label: String,
	val description: String,
	val prefix: String,
) {
	DIRECT("direct", "GitHub 直连", "官方源，适合直连或系统代理", ""),
	GH_PROXY("gh_proxy", "gh-proxy.org 镜像", "Kazumi 常用 GitHub 加速通道", "https://gh-proxy.org"),
	GH_FAST("ghfast", "ghfast.top 镜像", "备用 GitHub 文件加速通道", "https://ghfast.top"),
	CUSTOM("custom", "自定义镜像", "手动填写 HTTPS 下载加速前缀", ""),
	;

	companion object {
		fun fromStorage(key: String?, legacyCustomMirror: String): UpdateMirrorChannel {
			val matched = entries.firstOrNull { it.storageKey == key }
			if(matched != null) return matched
			val legacy = legacyCustomMirror.trim().trimEnd('/')
			return entries.firstOrNull { it.prefix.isNotEmpty() && it.prefix == legacy }
				?: if(legacy.isNotEmpty()) CUSTOM else DIRECT
		}
	}
}

internal fun isValidHttpsMirrorPrefix(raw: String): Boolean {
	val trimmed = raw.trim()
	if(trimmed.isEmpty()) return true
	val uri = runCatching { URI(trimmed) }.getOrNull() ?: return false
	return uri.scheme == "https" && !uri.host.isNullOrBlank() &&
		uri.userInfo == null && uri.query == null && uri.fragment == null
}

internal fun resolveUpdateMirrorPrefix(channel: UpdateMirrorChannel, customPrefix: String): String? = when(channel) {
	UpdateMirrorChannel.DIRECT -> null
	UpdateMirrorChannel.GH_PROXY, UpdateMirrorChannel.GH_FAST -> channel.prefix
	UpdateMirrorChannel.CUSTOM -> customPrefix.trim().trimEnd('/').takeIf {
		it.isNotEmpty() && isValidHttpsMirrorPrefix(it)
	}
}

internal fun rewriteWithMirror(rawUrl: String, mirrorPrefix: String?): String {
	val prefix = mirrorPrefix?.trim()?.trimEnd('/')?.takeIf { it.isNotEmpty() } ?: return rawUrl
	val host = runCatching { URI(rawUrl).host?.lowercase() }.getOrNull()
	return if(host == "github.com" || host == "api.github.com" || host == "raw.githubusercontent.com") "$prefix/$rawUrl" else rawUrl
}

internal fun resolveMirrorChannelDisplay(channel: UpdateMirrorChannel, customPrefix: String): String = when(channel) {
	UpdateMirrorChannel.CUSTOM -> customPrefix.trim().ifBlank { "自定义（未填写）" }
	else -> channel.label
}

internal fun loadMirrorConfig(prefs: SharedPreferences): Pair<UpdateMirrorChannel, String> {
	val custom = prefs.getString("mirror", "").orEmpty()
	val channel = UpdateMirrorChannel.fromStorage(prefs.getString("mirror_channel", null), custom)
	return channel to custom
}

internal fun resolveCheckInterval(prefs: SharedPreferences): String {
	val stored = prefs.getString(KEY_CHECK_INTERVAL, CHECK_INTERVAL_24H).orEmpty()
	return stored.takeIf { it in CHECK_INTERVAL_OPTIONS } ?: CHECK_INTERVAL_24H
}

internal fun checkIntervalLabel(interval: String): String = when(interval) {
	CHECK_INTERVAL_LAUNCH -> "每次打开"
	CHECK_INTERVAL_6H -> "每 6 小时"
	else -> "每 24 小时"
}

internal fun updateSettingsSummary(autoCheck: Boolean, interval: String, channel: UpdateMirrorChannel, customPrefix: String): String {
	val source = resolveMirrorChannelDisplay(channel, customPrefix)
	return if(autoCheck) "${checkIntervalLabel(interval)} · $source" else "自动检查已关闭 · $source"
}

internal fun shouldRunStartupUpdateCheckForInterval(
	lastCheckedMs: Long,
	nowMs: Long,
	interval: String,
): Boolean = when(interval) {
	CHECK_INTERVAL_LAUNCH -> true
	CHECK_INTERVAL_6H -> shouldRunStartupUpdateCheck(lastCheckedMs, nowMs, 6L * 60 * 60 * 1000L)
	else -> shouldRunStartupUpdateCheck(lastCheckedMs, nowMs, STARTUP_CHECK_INTERVAL_MS)
}

class UpdateFileProvider : FileProvider()

internal data class AndroidRelease(
	val version: String,
	val apk: String,
	val sums: String,
	val mirror: String?,
	val prerelease: Boolean,
	val notes: String = "",
	val checkSource: String = "",
)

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

	fun start(
		context: Context,
		release: AndroidRelease,
		source: String,
		fallbackSource: String?,
		mirrorPrefix: String?,
		autoProxy: Boolean,
		versionCode: Long,
	) {
		if(busy) return
		busy = true
		apk = null
		status = ""
		job = scope.launch {
			try {
				apk = downloadAndroidRelease(context, release, source, fallbackSource, mirrorPrefix, autoProxy, versionCode) { progress = it }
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
internal fun AboutScreen(
	onBack: () -> Unit,
	onPredictiveBack: (() -> Boolean)? = null,
	background: (@Composable () -> Unit)? = null,
	onPreviewUpdateDialog: ((AndroidRelease) -> Unit)? = null,
	active: Boolean = true,
) {
	val context = LocalContext.current
	val isDebuggable = remember(context) {
		(context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
	}
	val scope = rememberCoroutineScope()
	val app = remember(context) { context.packageManager.getPackageInfo(context.packageName, 0) }
	val appIcon = remember(context) {
		runCatching { context.packageManager.getApplicationIcon(context.packageName).toBitmap(192, 192).asImageBitmap() }.getOrNull()
	}
	val preferences = remember(context) { context.getSharedPreferences(UPDATE_PREFS, Context.MODE_PRIVATE) }
	val initialMirror = remember(preferences) { loadMirrorConfig(preferences) }
	var mirrorChannel by remember { mutableStateOf(initialMirror.first) }
	var customMirror by remember { mutableStateOf(initialMirror.second) }
	var autoProxy by remember { mutableStateOf(preferences.getBoolean(KEY_AUTO_PROXY, true)) }
	var manualProxy by remember { mutableStateOf(preferences.getString(KEY_MANUAL_PROXY, "").orEmpty()) }
	var manualProxyDraft by remember { mutableStateOf(manualProxy) }
	var autoCheck by remember { mutableStateOf(preferences.getBoolean(KEY_AUTO_CHECK, true)) }
	var checkInterval by remember { mutableStateOf(resolveCheckInterval(preferences)) }
	var channel by remember { mutableStateOf(preferences.getString("channel", CHANNEL_STABLE).orEmpty().ifBlank { CHANNEL_STABLE }) }
	var mirrorDialogChannel by rememberSaveable { mutableStateOf<UpdateMirrorChannel?>(null) }
	var mirrorDraft by rememberSaveable { mutableStateOf("") }
	val activeMirrorPrefix = resolveUpdateMirrorPrefix(mirrorChannel, customMirror)
	val activeSourceLabel = resolveMirrorChannelDisplay(mirrorChannel, customMirror)
	var release by remember { mutableStateOf<AndroidRelease?>(null) }
	var checking by remember { mutableStateOf(false) }
	val busy = checking || UpdateDownload.busy
	var status by remember { mutableStateOf("") }
	var aboutPage by remember { mutableStateOf<AboutPage?>(null) }
	var suppressTransition by remember { mutableStateOf(false) }
	fun navigateForward(target: AboutPage) {
		// 只有预测式返回提交需要抑制过渡；主动进入子页面必须恢复正常动画。
		suppressTransition = false
		aboutPage = target
	}
	val aboutListScroll = rememberSaveable(saver = ScrollState.Saver) { ScrollState(0) }
	var licenseOpen by remember { mutableStateOf(false) }
	var thirdPartyOpen by remember { mutableStateOf(false) }
	var changelog by remember { mutableStateOf<List<ReleaseNote>?>(null) }
	var changelogError by remember { mutableStateOf("") }
	var changelogReloadToken by remember { mutableIntStateOf(0) }
	LaunchedEffect(aboutPage == AboutPage.CHANGELOG, changelogReloadToken) {
		if(aboutPage == AboutPage.CHANGELOG && (changelog == null || changelogReloadToken > 0)) {
			changelogError = ""
			try {
				changelog = withContext(Dispatchers.IO) { loadReleaseNotes(context.applicationContext, autoProxy) }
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
		val found = withContext(Dispatchers.IO) {
			findAndroidRelease(channel, activeMirrorPrefix, context.applicationContext, autoProxy, activeSourceLabel)
		}
		if(found != null && compareReleaseVersions(found.version, app.versionName.orEmpty()) > 0) release = found
		else status = if(found == null) "尚未发布可更新版本" else ""
		val now = System.currentTimeMillis()
		preferences.edit().putLong("last_check", now).putLong("startup_check", now).apply()
	}
	LaunchedEffect(active) {
		if(active) {
			val (storedChannel, storedCustom) = loadMirrorConfig(preferences)
			mirrorChannel = storedChannel
			customMirror = storedCustom
			autoProxy = preferences.getBoolean(KEY_AUTO_PROXY, true)
			manualProxy = preferences.getString(KEY_MANUAL_PROXY, "").orEmpty()
			manualProxyDraft = manualProxy
			autoCheck = preferences.getBoolean(KEY_AUTO_CHECK, true)
			checkInterval = resolveCheckInterval(preferences)
		}
	}
	LaunchedEffect(aboutPage) {
		if(suppressTransition) {
			withFrameNanos { }
			suppressTransition = false
		}
	}
	LaunchedEffect(Unit) {
		if(!UpdateDownload.busy) refresh()
	}
	LaunchedEffect(UpdateDownload.busy) {
		if(!UpdateDownload.busy && release == null && UpdateDownload.apk == null && UpdateDownload.status.isNotEmpty()) refresh()
	}
	mirrorDialogChannel?.let { selectedChannel ->
		val valid = selectedChannel != UpdateMirrorChannel.CUSTOM || isValidHttpsMirrorPrefix(mirrorDraft)
		AlertDialog(
			onDismissRequest = { mirrorDialogChannel = null },
			title = { Text("更新源") },
			text = {
				Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
					for(option in UpdateMirrorChannel.entries) {
						Row(
							modifier = Modifier
								.fillMaxWidth()
								.clickable { mirrorDialogChannel = option }
								.padding(vertical = 4.dp),
							verticalAlignment = Alignment.CenterVertically,
							horizontalArrangement = Arrangement.spacedBy(8.dp),
						) {
							RadioButton(
								selected = selectedChannel == option,
								onClick = { mirrorDialogChannel = option },
							)
							Column(Modifier.weight(1f)) {
								Text(option.label, style = MaterialTheme.typography.bodyLarge)
								Text(option.description, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
							}
						}
					}
					if(selectedChannel == UpdateMirrorChannel.CUSTOM) {
						OutlinedTextField(
							value = mirrorDraft,
							onValueChange = { it.take(512) },
							label = { Text("HTTPS 镜像前缀") },
							singleLine = true,
							isError = !valid,
							supportingText = { Text("检查更新与下载均使用该源；例如 https://gh-proxy.org，留空视为直连") },
							modifier = Modifier.fillMaxWidth().padding(top = 4.dp),
						)
					}
				}
			},
			confirmButton = {
				TextButton(enabled = valid, onClick = {
					val trimmed = mirrorDraft.trim().trimEnd('/')
					val resolvedChannel = if(selectedChannel == UpdateMirrorChannel.CUSTOM && trimmed.isEmpty()) {
						UpdateMirrorChannel.DIRECT
					} else selectedChannel
					mirrorChannel = resolvedChannel
					if(selectedChannel == UpdateMirrorChannel.CUSTOM) {
						customMirror = trimmed
					}
					preferences.edit()
						.putString("mirror_channel", resolvedChannel.storageKey)
						.putString("mirror", customMirror)
						.apply()
					mirrorDialogChannel = null
					refresh()
				}) { Text("保存") }
			},
			dismissButton = { TextButton(onClick = { mirrorDialogChannel = null }) { Text("取消") } },
		)
	}
	@OptIn(ExperimentalMaterial3ExpressiveApi::class)
	val spatialSpec = MaterialTheme.motionScheme.defaultSpatialSpec<androidx.compose.ui.unit.IntOffset>()
	@OptIn(ExperimentalMaterial3ExpressiveApi::class)
	val effectsSpec = MaterialTheme.motionScheme.defaultEffectsSpec<Float>()
	val aboutListContent: @Composable () -> Unit = {
		Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
			BackTitleHeader("关于", onBack)
			Column(
				Modifier
					.fillMaxSize()
					.verticalScroll(aboutListScroll)
					.padding(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 24.dp),
				verticalArrangement = Arrangement.spacedBy(12.dp),
			) {
				Surface(
					shape = MaterialTheme.shapes.large,
					color = MaterialTheme.colorScheme.surfaceContainerLow,
					modifier = Modifier.fillMaxWidth(),
				) {
					Column(
						Modifier.fillMaxWidth().padding(20.dp),
						horizontalAlignment = Alignment.CenterHorizontally,
						verticalArrangement = Arrangement.spacedBy(6.dp),
					) {
						appIcon?.let { icon ->
							Image(
								bitmap = icon,
								contentDescription = null,
								modifier = Modifier.size(76.dp).clip(MaterialTheme.shapes.extraLarge),
							)
						}
						Text("DDNet Mobile", style = MaterialTheme.typography.headlineSmall)
						Surface(
							shape = CircleShape,
							color = MaterialTheme.colorScheme.primaryContainer,
							contentColor = MaterialTheme.colorScheme.onPrimaryContainer,
						) {
							Text(
								text = "v${app.versionName}",
								modifier = Modifier.padding(horizontal = 12.dp, vertical = 3.dp),
								style = MaterialTheme.typography.labelLarge,
							)
						}
						Text(
							text = "作者 DYL · DDraceNetwork 观战、回放与服务器管理",
							style = MaterialTheme.typography.bodySmall,
							color = MaterialTheme.colorScheme.onSurfaceVariant,
							textAlign = TextAlign.Center,
						)
					}
				}
				SectionCard("更新") {
					SettingChoices(
						title = "更新通道",
						values = listOf("正式版", "预览版"),
						selected = if(channel == CHANNEL_PREVIEW) 1 else 0,
					) { index ->
						val value = if(index == 1) CHANNEL_PREVIEW else CHANNEL_STABLE
						if(!busy && channel != value) {
							UpdateDownload.clear()
							channel = value
							preferences.edit().putString("channel", value).apply()
							refresh()
						}
					}
					HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.55f))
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
					HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.55f))
					AboutRow(
						title = "更新设置",
						trailing = updateSettingsSummary(autoCheck, checkInterval, mirrorChannel, customMirror),
						enabled = !busy,
					) {
						navigateForward(AboutPage.UPDATE)
					}
					HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.55f))
					AboutRow(
						title = "系统代理",
						trailing = when {
							manualProxy.isNotBlank() && autoProxy -> "自动/手动"
							manualProxy.isNotBlank() -> "手动"
							autoProxy -> "自动识别"
							else -> "已关闭"
						},
					) {
						navigateForward(AboutPage.PROXY)
					}
					HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.55f))
					AboutRow("更新日志", changelog?.firstOrNull()?.version ?: "") { navigateForward(AboutPage.CHANGELOG) }
					if(isDebuggable && onPreviewUpdateDialog != null) {
						HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.55f))
						AboutRow("预览更新弹窗（Debug）", "模拟新版本提醒") {
							onPreviewUpdateDialog(
								release ?: AndroidRelease(
									version = "v${app.versionName ?: "1.0.0"}-preview.test",
									apk = "$RELEASE_PAGE/download/preview/$APK_NAME",
									sums = "$RELEASE_PAGE/download/preview/SHA256SUMS.txt",
									mirror = null,
									prerelease = channel == CHANNEL_PREVIEW,
									notes = "### 更新亮点\n- M3 Expressive 视觉与动效统一\n- 修复观战信息滚动掉帧与设置页返回跳动\n\n| 平台 | 构建产物 | 说明 |\n| --- | --- | --- |\n| Android | `DDNet-mobile.apk` | 通用安装包 |\n| HarmonyOS | `DDNet-mobile-harmony.hap` | NEXT 原生壳 |",
								),
							)
						}
					}
				}
				val update = release
				val verifiedApk = UpdateDownload.apk
				if(update != null || verifiedApk != null || busy || UpdateDownload.status.isNotBlank()) {
					Surface(
						shape = MaterialTheme.shapes.large,
						color = if(update != null || verifiedApk != null) MaterialTheme.colorScheme.primaryContainer
						else MaterialTheme.colorScheme.surfaceContainerLow,
						modifier = Modifier.fillMaxWidth(),
					) {
						Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
							if(update != null) {
								Text(
									text = "可更新至 ${update.version}${if(update.prerelease) "（预览版）" else ""}",
									style = MaterialTheme.typography.titleMedium,
								)
								Text(
									text = "检查源：${update.checkSource.ifBlank { activeSourceLabel }} · 当前更新源：$activeSourceLabel",
									style = MaterialTheme.typography.bodySmall,
									color = MaterialTheme.colorScheme.onSurfaceVariant,
								)
								val mirrorUrl = activeMirrorPrefix?.let { rewriteWithMirror(update.apk, it) } ?: update.mirror
								val sources = if(mirrorUrl != null && activeMirrorPrefix != null) {
									listOf("镜像" to mirrorUrl, "GitHub" to update.apk)
								} else {
									listOfNotNull("GitHub" to update.apk, mirrorUrl?.let { "镜像" to it })
								}
								Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
									for((label, source) in sources) {
										FilledTonalButton(enabled = !busy, onClick = {
											val fallback = if(source == update.apk) mirrorUrl else update.apk
											UpdateDownload.start(
												context.applicationContext,
												update,
												source,
												fallback,
												activeMirrorPrefix,
												autoProxy,
												PackageInfoCompat.getLongVersionCode(app),
											)
										}) { Text(label) }
									}
								}
							}
							if(verifiedApk != null) {
								Button(enabled = !busy, onClick = {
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
							}
							if(busy) {
								val fraction = UpdateDownload.progress
								if(fraction == null) LinearProgressIndicator(Modifier.fillMaxWidth())
								else LinearProgressIndicator(progress = { fraction }, modifier = Modifier.fillMaxWidth())
							}
							if(UpdateDownload.busy) TextButton(onClick = UpdateDownload::cancel) { Text("取消下载") }
							if(UpdateDownload.status.isNotBlank()) Text(UpdateDownload.status, style = MaterialTheme.typography.bodySmall)
						}
					}
				}
				if(status.isNotBlank() && status != "当前已是最新版本") {
					StatusNoticeBanner(message = status, onDismiss = { status = "" })
				}
				SectionCard("项目") {
					AboutRow("源代码", "GitHub") { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(REPO_URL))) }
					HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.55f))
					AboutRow("开源许可证", "") { licenseOpen = true }
					HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.55f))
					AboutRow("第三方许可证", "") { thirdPartyOpen = true }
				}
			}
		}
	}
	AnimatedContent(
		targetState = aboutPage,
		transitionSpec = {
			if(suppressTransition) {
				EnterTransition.None togetherWith ExitTransition.None
			} else {
				val spec = if(targetState != null) {
					(slideInHorizontally(spatialSpec) { it / 4 } + fadeIn(effectsSpec)) togetherWith
						(slideOutHorizontally(spatialSpec) { -it / 4 } + fadeOut(effectsSpec))
				} else {
					(slideInHorizontally(spatialSpec) { -it / 4 } + fadeIn(effectsSpec)) togetherWith
						(slideOutHorizontally(spatialSpec) { it / 4 } + fadeOut(effectsSpec))
				}
				// 目标页始终在更高 Z 轴，返回时旧页退出不会截获触摸。
				spec.apply { targetContentZIndex = 1f }
			}
		},
		label = "aboutChangelogNav",
		modifier = Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface),
	) { showPage ->
		Box(
			Modifier
				.fillMaxSize()
				.pointerInput(Unit) {
					awaitPointerEventScope {
						while(true) {
							awaitPointerEvent()
						}
					}
				},
		) {
		if(showPage == AboutPage.CHANGELOG) {
			SwipeBackContainer(
				enabled = active,
				onBack = { aboutPage = null },
				onPredictiveBack = {
					suppressTransition = true
					aboutPage = null
					true
				},
				background = aboutListContent,
			) {
				ChangelogScreen(
					notes = changelog,
					error = changelogError,
					onRetry = {
						changelog = null
						changelogReloadToken++
					},
					onBack = { aboutPage = null },
				)
			}
		} else if(showPage == AboutPage.UPDATE) {
			SwipeBackContainer(
				enabled = active,
				onBack = { aboutPage = null },
				onPredictiveBack = {
					suppressTransition = true
					aboutPage = null
					true
				},
				background = aboutListContent,
			) {
				Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
					BackTitleHeader("更新设置", onBack = { aboutPage = null })
					Column(
						Modifier
							.fillMaxSize()
							.verticalScroll(rememberScrollState())
							.padding(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 24.dp),
						verticalArrangement = Arrangement.spacedBy(12.dp),
					) {
						SectionCard("自动检查") {
							SettingSwitch(
								title = "自动检查更新",
								checked = autoCheck,
							) { enabled ->
								autoCheck = enabled
								preferences.edit().putBoolean(KEY_AUTO_CHECK, enabled).apply()
							}
							HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.55f))
							SettingChoices(
								title = "检查间隔",
								values = listOf("每次打开", "每 6 小时", "每 24 小时"),
								selected = CHECK_INTERVAL_OPTIONS.indexOf(checkInterval).coerceAtLeast(0),
							) { index ->
								if(!busy) {
									val value = CHECK_INTERVAL_OPTIONS[index]
									checkInterval = value
									preferences.edit().putString(KEY_CHECK_INTERVAL, value).apply()
								}
							}
						}
						SectionCard("更新源") {
							AboutRow(
								title = "检查与下载源",
								trailing = activeSourceLabel,
								enabled = !busy,
							) {
								mirrorDraft = customMirror
								mirrorDialogChannel = mirrorChannel
							}
						}
						Text(
							text = "更新源同时用于检查更新与下载安装包；镜像在前缀后拼接 GitHub 原始地址。系统代理在「关于 > 系统代理」中配置。",
							style = MaterialTheme.typography.bodySmall,
							color = MaterialTheme.colorScheme.onSurfaceVariant,
							modifier = Modifier.padding(horizontal = 4.dp),
						)
					}
				}
			}
		} else if(showPage == AboutPage.PROXY) {
			val manualValid = manualProxyDraft.isBlank() || parseManualProxy(manualProxyDraft) != null
			val savedManual = manualProxyDraft.trim()
			SwipeBackContainer(
				enabled = active,
				onBack = { aboutPage = null },
				onPredictiveBack = {
					suppressTransition = true
					aboutPage = null
					true
				},
				background = aboutListContent,
			) {
				Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
					BackTitleHeader("系统代理", onBack = { aboutPage = null })
					Column(
						Modifier
							.fillMaxSize()
							.verticalScroll(rememberScrollState())
							.padding(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 24.dp),
						verticalArrangement = Arrangement.spacedBy(12.dp),
					) {
						SectionCard("代理设置") {
							SettingSwitch(
								title = "自动识别系统代理",
								checked = autoProxy,
							) { enabled ->
								autoProxy = enabled
								preferences.edit().putBoolean(KEY_AUTO_PROXY, enabled).apply()
							}
							HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.55f))
							OutlinedTextField(
								value = manualProxyDraft,
								onValueChange = { manualProxyDraft = it.take(160) },
								label = { Text("手动代理") },
								placeholder = { Text("host:port，例如 127.0.0.1:7890") },
								supportingText = if(!manualValid) ({ Text("格式应为 host:port，端口 1–65535") }) else null,
								isError = !manualValid,
								singleLine = true,
								modifier = Modifier.fillMaxWidth(),
							)
							Row(
								Modifier.fillMaxWidth(),
								verticalAlignment = Alignment.CenterVertically,
								horizontalArrangement = Arrangement.spacedBy(8.dp),
							) {
								if(manualProxyDraft.isNotBlank()) {
									TextButton(onClick = {
										manualProxyDraft = ""
										if(manualProxy.isNotEmpty()) {
											preferences.edit().putString(KEY_MANUAL_PROXY, "").apply()
											manualProxy = ""
										}
									}) { Text("清除") }
								}
								Spacer(Modifier.weight(1f))
								Button(
									enabled = manualValid && savedManual != manualProxy,
									onClick = {
										preferences.edit().putString(KEY_MANUAL_PROXY, savedManual).apply()
										manualProxy = savedManual
										manualProxyDraft = savedManual
									},
								) { Text("保存") }
							}
						}
						Text(
							text = "系统代理仅用于检查更新、下载 APK 与加载更新日志；自动识别失败时可填写 HTTP/HTTPS 代理 host:port。关闭自动识别后若填写手动代理则使用手动代理，否则强制直连。",
							style = MaterialTheme.typography.bodySmall,
							color = MaterialTheme.colorScheme.onSurfaceVariant,
							modifier = Modifier.padding(horizontal = 4.dp),
						)
					}
				}
			}
		} else {
			SwipeBackContainer(
				enabled = active,
				onBack = onBack,
				onPredictiveBack = onPredictiveBack,
				background = background,
			) { aboutListContent() }
		}
		}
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
	"MiSans 字体（小米）" to "免费商用授权 · https://hyperos.mi.com/font/",
)

private fun loadReleaseNotes(context: Context? = null, autoProxy: Boolean = true): List<ReleaseNote> {
	val text = releaseTextOrNull(RELEASES_LIST, 1024 * 1024, context, autoProxy) ?: error("无法获取更新日志")
	val array = JSONArray(text)
	return (0 until array.length()).mapNotNull { index ->
		val item = runCatching { array.getJSONObject(index) }.getOrNull() ?: return@mapNotNull null
		if(item.optBoolean("draft")) return@mapNotNull null
		val tag = item.optString("tag_name").ifBlank { return@mapNotNull null }
		ReleaseNote(
			version = tag,
			date = item.optString("published_at").take(10),
			body = item.optString("body").ifBlank { "暂无更新说明" },
			prerelease = item.optBoolean("prerelease"),
		)
	}
}

@Composable
private fun AboutRow(title: String, trailing: String, enabled: Boolean = true, onClick: () -> Unit) {
	ListItem(
		colors = transparentListItemColors(),
		headlineContent = { Text(title) },
		supportingContent = { if(trailing.isNotEmpty()) Text(trailing, maxLines = 1) },
		modifier = Modifier.pointRippleClickable(enabled = enabled, onClick = onClick),
		trailingContent = { Icon(Ph.CaretRight, null) },
	)
}

internal data class ManualProxyEndpoint(val host: String, val port: Int)

internal fun parseManualProxy(raw: String): ManualProxyEndpoint? {
	var value = raw.trim()
	if(value.startsWith("http://", ignoreCase = true)) value = value.substring(7)
	if(value.startsWith("https://", ignoreCase = true)) value = value.substring(8)
	if(value.endsWith("/")) value = value.dropLast(1)
	if(value.isEmpty() || value.any { it.isWhitespace() } || value.contains('/') || value.contains('@')) return null
	val host: String
	val portText: String
	if(value.startsWith("[")) {
		val end = value.indexOf(']')
		if(end <= 1 || end + 1 >= value.length || value[end + 1] != ':') return null
		host = value.substring(1, end)
		portText = value.substring(end + 2)
	} else {
		val colon = value.lastIndexOf(':')
		if(colon <= 0 || value.indexOf(':') != colon) return null
		host = value.substring(0, colon)
		portText = value.substring(colon + 1)
	}
	if(host.isBlank()) return null
	val port = portText.toIntOrNull() ?: return null
	if(port !in 1..65535) return null
	return ManualProxyEndpoint(host, port)
}

private fun manualProxyFromContext(context: Context?): Proxy? {
	val prefs = context?.applicationContext?.getSharedPreferences(UPDATE_PREFS, Context.MODE_PRIVATE) ?: return null
	val endpoint = parseManualProxy(prefs.getString(KEY_MANUAL_PROXY, "").orEmpty()) ?: return null
	return runCatching { Proxy(Proxy.Type.HTTP, InetSocketAddress(endpoint.host, endpoint.port)) }.getOrNull()
}

private fun detectSystemProxy(context: Context?, targetUrl: String): Proxy {
	val uri = runCatching { URI(targetUrl) }.getOrNull() ?: return Proxy.NO_PROXY
	val selectorProxy = runCatching {
		ProxySelector.getDefault()?.select(uri)?.firstOrNull { it.type() != Proxy.Type.DIRECT }
	}.getOrNull()
	if(selectorProxy != null) return selectorProxy
	val host = uri.host?.lowercase().orEmpty()
	if(Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && context != null) {
		val info = runCatching {
			val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
			cm?.defaultProxy
		}.getOrNull()
		if(info != null) {
			val proxyHost = info.host?.trim().orEmpty()
			val proxyPort = info.port
			val excluded = info.exclusionList.orEmpty().any { pattern ->
				val p = pattern.trim().lowercase()
				p.isNotEmpty() && (host == p || host.endsWith(".$p"))
			}
			if(proxyHost.isNotEmpty() && proxyPort in 1..65535 && !excluded) {
				return Proxy(Proxy.Type.HTTP, InetSocketAddress(proxyHost, proxyPort))
			}
		}
	}
	for((hostKey, portKey, type) in listOf(
		Triple("https.proxyHost", "https.proxyPort", Proxy.Type.HTTP),
		Triple("http.proxyHost", "http.proxyPort", Proxy.Type.HTTP),
		Triple("socksProxyHost", "socksProxyPort", Proxy.Type.SOCKS),
	)) {
		val propHost = System.getProperty(hostKey)?.trim().orEmpty()
		val propPort = System.getProperty(portKey)?.toIntOrNull()
		if(propHost.isNotEmpty() && propPort != null && propPort in 1..65535) {
			return Proxy(type, InetSocketAddress(propHost, propPort))
		}
	}
	return Proxy.NO_PROXY
}

internal fun resolveSystemProxy(context: Context?, targetUrl: String, autoProxy: Boolean = true): Proxy {
	if(autoProxy) {
		val system = detectSystemProxy(context, targetUrl)
		if(system.type() != Proxy.Type.DIRECT) return system
	}
	return manualProxyFromContext(context) ?: Proxy.NO_PROXY
}

private fun releaseConnection(raw: String, context: Context? = null, autoProxy: Boolean = true): HttpURLConnection {
	val url = URL(raw)
	require(url.protocol == "https" && url.userInfo == null) { "更新源必须使用 HTTPS" }
	val proxy = resolveSystemProxy(context, raw, autoProxy)
	return (url.openConnection(proxy) as HttpURLConnection).apply {
		connectTimeout = 10000
		readTimeout = 15000
		setRequestProperty("User-Agent", "DDNet-Mobile")
	}
}

private fun releaseTextOrNull(
	url: String,
	limit: Int,
	context: Context? = null,
	autoProxy: Boolean = true,
): String? {
	val connection = releaseConnection(url, context, autoProxy)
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

private fun findAndroidRelease(
	channel: String,
	mirrorPrefix: String? = null,
	context: Context? = null,
	autoProxy: Boolean = true,
	sourceLabel: String = "GitHub 直连",
): AndroidRelease? {
	val candidates = mutableListOf(mirrorPrefix to sourceLabel)
	if(mirrorPrefix != null) {
		candidates += null to UpdateMirrorChannel.DIRECT.label
	} else {
		candidates += UpdateMirrorChannel.GH_PROXY.prefix to UpdateMirrorChannel.GH_PROXY.label
	}
	var lastError: Exception? = null
	for((prefix, label) in candidates) {
		try {
			val release = try {
				findAndroidReleaseApi(channel, prefix, context, autoProxy)
			} catch(error: Exception) {
				val canFallbackFeed = prefix != null || (error is ReleaseHttpError && error.code in listOf(403, 429))
				if(!canFallbackFeed) throw error
				findAndroidReleaseFeed(channel, prefix, context, autoProxy)
			}
			if(release != null) return release.copy(checkSource = label)
		} catch(error: Exception) {
			lastError = error
		}
	}
	if(lastError != null) throw lastError
	return null
}

private fun findAndroidReleaseFeed(
	channel: String,
	mirrorPrefix: String? = null,
	context: Context? = null,
	autoProxy: Boolean = true,
): AndroidRelease? {
	val feedUrl = rewriteWithMirror("$RELEASE_PAGE.atom", mirrorPrefix)
	val feed = releaseTextOrNull(feedUrl, 512 * 1024, context, autoProxy) ?: return null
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
		val sumsUrl = rewriteWithMirror(sums, mirrorPrefix)
		val checksumText = runCatching { releaseTextOrNull(sumsUrl, 65536, context, autoProxy) }.getOrNull()
			?: if(sumsUrl != sums) runCatching { releaseTextOrNull(sums, 65536, context, autoProxy) }.getOrNull() else null
		if(checksumText?.let(::apkChecksum) == null) continue
		return AndroidRelease(tag, "$base/$APK_NAME", sums, null, '-' in tag)
	}
	return null
}

private fun findAndroidReleaseApi(
	channel: String,
	mirrorPrefix: String? = null,
	context: Context? = null,
	autoProxy: Boolean = true,
): AndroidRelease? {
	val url = rewriteWithMirror(if(channel == CHANNEL_PREVIEW) RELEASES_LIST else RELEASES_LATEST, mirrorPrefix)
	val text = releaseTextOrNull(url, 512 * 1024, context, autoProxy) ?: return null
	return parseAndroidReleaseFromJson(text, channel)
}

internal fun parseAndroidReleaseFromJson(jsonText: String, channel: String): AndroidRelease? {
	val json = if(channel == CHANNEL_PREVIEW) {
		val releases = JSONArray(jsonText)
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
		JSONObject(jsonText)
	}
	val assets = json.getJSONArray("assets")
	val byName = (0 until assets.length()).map { assets.getJSONObject(it) }.associateBy { it.getString("name") }
	val apk = byName[APK_NAME] ?: error("此版本未发布通用 APK")
	val sums = byName["SHA256SUMS.txt"] ?: error("此版本缺少 SHA-256 校验文件")
	val version = json.getString("tag_name")
	require(RELEASE_VERSION.matches(version)) { "无法识别发布版本 $version" }
	val mirror = apk.optString("mirror_download_url").ifBlank { json.optString("mirror_download_url") }
		.takeIf { it.startsWith("https://") }
	val notes = json.optString("body").trim()
	return AndroidRelease(
		version = version,
		apk = apk.getString("browser_download_url"),
		sums = sums.getString("browser_download_url"),
		mirror = mirror,
		prerelease = json.optBoolean("prerelease"),
		notes = notes,
	)
}

internal const val STARTUP_CHECK_INTERVAL_MS = 24L * 60 * 60 * 1000L

internal fun shouldRunStartupUpdateCheck(
	lastCheckedMs: Long,
	nowMs: Long,
	intervalMs: Long = STARTUP_CHECK_INTERVAL_MS,
): Boolean = nowMs - lastCheckedMs !in 0L until intervalMs

internal fun isUpdateEligible(
	currentVersion: String,
	candidateVersion: String,
	ignoredVersion: String? = null,
): Boolean = candidateVersion.isNotBlank() &&
	candidateVersion != ignoredVersion &&
	compareReleaseVersions(candidateVersion, currentVersion) > 0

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
	if(!prefs.getBoolean(KEY_AUTO_CHECK, true)) return@withContext null
	val now = System.currentTimeMillis()
	val interval = resolveCheckInterval(prefs)
	if(!shouldRunStartupUpdateCheckForInterval(prefs.getLong("startup_check", 0L), now, interval)) return@withContext null
	val version = context.packageManager.getPackageInfo(context.packageName, 0).versionName.orEmpty()
	val channel = prefs.getString("channel", CHANNEL_STABLE).orEmpty().ifBlank { CHANNEL_STABLE }
	val (mirrorChannel, customMirror) = loadMirrorConfig(prefs)
	val mirrorPrefix = resolveUpdateMirrorPrefix(mirrorChannel, customMirror)
	val sourceLabel = resolveMirrorChannelDisplay(mirrorChannel, customMirror)
	val autoProxy = prefs.getBoolean("auto_proxy", true)
	val ignored = prefs.getString("ignored_version", null)
	val release = try {
		findAndroidRelease(channel, mirrorPrefix, context.applicationContext, autoProxy, sourceLabel)
	} catch(exception: Exception) {
		return@withContext null
	}
	prefs.edit().putLong("startup_check", now).putLong("last_check", now).apply()
	if(release == null) return@withContext null
	release.takeIf { isUpdateEligible(version, it.version, ignored) }
}

internal fun ignoreStartupRelease(context: Context, version: String) {
	context.getSharedPreferences("app_updates", Context.MODE_PRIVATE)
		.edit()
		.putString("ignored_version", version)
		.apply()
}

private suspend fun downloadAndroidRelease(
	context: Context,
	update: AndroidRelease,
	source: String,
	fallbackSource: String?,
	mirrorPrefix: String?,
	autoProxy: Boolean,
	versionCode: Long,
	onProgress: (Float) -> Unit,
): File = withContext(Dispatchers.IO) {
	val preferredSums = rewriteWithMirror(update.sums, mirrorPrefix)
	val sumsText = runCatching { releaseTextOrNull(preferredSums, 65536, context, autoProxy) }.getOrNull()
		?: if(preferredSums != update.sums) releaseTextOrNull(update.sums, 65536, context, autoProxy) else null
	val expected = sumsText?.let(::apkChecksum)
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
		val connection = releaseConnection(downloadSource, context, autoProxy)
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
