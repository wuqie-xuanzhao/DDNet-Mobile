package org.ddnet.client

import androidx.compose.ui.graphics.Color
import java.net.InetSocketAddress
import java.net.Proxy
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class UpdateVersionTest {
	@Test
	fun comparesReleaseVersionsSemantically() {
		assertEquals(0, compareReleaseVersions("1.0.0", "1.0.0"))
		assertEquals(0, compareReleaseVersions("v1.0.0", "1.0.0"))
		assertEquals(0, compareReleaseVersions("1.0", "1.0.0"))
		assertTrue(compareReleaseVersions("1.0.1", "1.0.0") > 0)
		assertTrue(compareReleaseVersions("1.10.0", "1.9.0") > 0)
		assertTrue(compareReleaseVersions("1.0.0", "1.0.1") < 0)
		assertTrue(compareReleaseVersions("1.0.0-beta", "1.0.0") < 0)
		assertTrue(compareReleaseVersions("1.0.0", "1.0.0-beta") > 0)
		assertTrue(compareReleaseVersions("1.0.0-beta.2", "1.0.0-beta.1") > 0)
	}

	@Test
	fun extractsApkChecksum() {
		val hash = "a".repeat(64)
		assertEquals(hash, apkChecksum("$hash  DDNet-mobile.apk"))
		assertEquals(hash, apkChecksum("$hash *DDNet-mobile.apk"))
		assertEquals(hash, apkChecksum("$hash  ./DDNet-mobile.apk"))
		assertEquals(hash, apkChecksum("${"A".repeat(64)}  DDNet-mobile.apk"))
		assertEquals(hash, apkChecksum("deadbeef  other.apk\n$hash  DDNet-mobile.apk"))
		assertNull(apkChecksum("deadbeef  DDNet-mobile.apk"))
		assertNull(apkChecksum(""))
	}

	@Test
	fun evaluatesStartupUpdateThrottleAndEligibility() {
		val now = 1_000_000_000L
		assertTrue(shouldRunStartupUpdateCheck(0L, now))
		assertFalse(shouldRunStartupUpdateCheck(now - 60_000L, now))
		assertFalse(shouldRunStartupUpdateCheck(now - STARTUP_CHECK_INTERVAL_MS + 1L, now))
		assertTrue(shouldRunStartupUpdateCheck(now - STARTUP_CHECK_INTERVAL_MS, now))

		assertTrue(isUpdateEligible("1.0.0", "v1.1.0", null))
		assertFalse(isUpdateEligible("1.1.0", "v1.1.0", null))
		assertFalse(isUpdateEligible("1.2.0", "v1.1.0", null))
		assertFalse(isUpdateEligible("1.0.0", "v1.1.0", "v1.1.0"))
		assertTrue(isUpdateEligible("1.0.0", "v1.2.0", "v1.1.0"))
	}

	@Test
	fun parsesStableAndPreviewReleasesWithNotes() {
		val stableJson = """
			{
				"tag_name": "v1.2.0",
				"prerelease": false,
				"body": "修复观战滚动卡顿",
				"mirror_download_url": "https://mirror.example.com/v1.2.0/DDNet-mobile.apk",
				"assets": [
					{"name": "DDNet-mobile.apk", "browser_download_url": "https://github.com/example/DDNet-mobile.apk"},
					{"name": "SHA256SUMS.txt", "browser_download_url": "https://github.com/example/SHA256SUMS.txt"}
				]
			}
		""".trimIndent()
		val stable = parseAndroidReleaseFromJson(stableJson, "stable")
		assertNotNull(stable)
		assertEquals("v1.2.0", stable!!.version)
		assertFalse(stable.prerelease)
		assertEquals("修复观战滚动卡顿", stable.notes)
		assertEquals("https://mirror.example.com/v1.2.0/DDNet-mobile.apk", stable.mirror)

		val previewListJson = """
			[
				{
					"tag_name": "v1.3.0-preview.2",
					"draft": true,
					"prerelease": true,
					"body": "草稿不应选中",
					"assets": [
						{"name": "DDNet-mobile.apk", "browser_download_url": "https://github.com/example/draft.apk"},
						{"name": "SHA256SUMS.txt", "browser_download_url": "https://github.com/example/draft.txt"}
					]
				},
				{
					"tag_name": "v1.3.0-preview.1",
					"draft": false,
					"prerelease": true,
					"body": "预览版更新内容",
					"assets": [
						{"name": "DDNet-mobile.apk", "browser_download_url": "https://github.com/example/p1.apk"},
						{"name": "SHA256SUMS.txt", "browser_download_url": "https://github.com/example/p1.txt"}
					]
				}
			]
		""".trimIndent()
		val preview = parseAndroidReleaseFromJson(previewListJson, "preview")
		assertNotNull(preview)
		assertEquals("v1.3.0-preview.1", preview!!.version)
		assertTrue(preview.prerelease)
		assertEquals("预览版更新内容", preview.notes)
	}

	@Test
	fun resolvesMirrorChannelsAndRewritesGithubUrls() {
		assertEquals(UpdateMirrorChannel.DIRECT, UpdateMirrorChannel.fromStorage(null, ""))
		assertEquals(UpdateMirrorChannel.GH_PROXY, UpdateMirrorChannel.fromStorage(null, "https://gh-proxy.org/"))
		assertEquals(UpdateMirrorChannel.CUSTOM, UpdateMirrorChannel.fromStorage(null, "https://mirror.custom.dev/"))
		assertEquals(UpdateMirrorChannel.GH_FAST, UpdateMirrorChannel.fromStorage("ghfast", ""))

		assertTrue(isValidHttpsMirrorPrefix(""))
		assertTrue(isValidHttpsMirrorPrefix("https://gh-proxy.org"))
		assertFalse(isValidHttpsMirrorPrefix("http://gh-proxy.org"))
		assertFalse(isValidHttpsMirrorPrefix("https://user@gh-proxy.org"))

		assertNull(resolveUpdateMirrorPrefix(UpdateMirrorChannel.DIRECT, "https://ignored.dev"))
		assertEquals("https://gh-proxy.org", resolveUpdateMirrorPrefix(UpdateMirrorChannel.GH_PROXY, ""))
		assertEquals("https://mirror.custom.dev", resolveUpdateMirrorPrefix(UpdateMirrorChannel.CUSTOM, "https://mirror.custom.dev/"))
		assertNull(resolveUpdateMirrorPrefix(UpdateMirrorChannel.CUSTOM, "http://insecure.dev"))

		assertEquals(
			"https://gh-proxy.org/https://github.com/wuqie-xuanzhao/DDNet-Mobile/releases.atom",
			rewriteWithMirror("https://github.com/wuqie-xuanzhao/DDNet-Mobile/releases.atom", "https://gh-proxy.org/"),
		)
		assertEquals(
			"https://gh-proxy.org/https://api.github.com/repos/wuqie-xuanzhao/DDNet-Mobile/releases/latest",
			rewriteWithMirror("https://api.github.com/repos/wuqie-xuanzhao/DDNet-Mobile/releases/latest", "https://gh-proxy.org"),
		)
		assertEquals(
			"https://gh-proxy.org/https://github.com/wuqie-xuanzhao/DDNet-Mobile/releases/download/v1/SHA256SUMS.txt",
			rewriteWithMirror("https://github.com/wuqie-xuanzhao/DDNet-Mobile/releases/download/v1/SHA256SUMS.txt", "https://gh-proxy.org"),
		)
	}

	@Test
	fun respectsAutoCheckIntervalOptions() {
		val now = 1_000_000_000L
		assertTrue(shouldRunStartupUpdateCheckForInterval(now - 60_000L, now, CHECK_INTERVAL_LAUNCH))
		assertFalse(shouldRunStartupUpdateCheckForInterval(now - 60_000L, now, CHECK_INTERVAL_6H))
		assertTrue(shouldRunStartupUpdateCheckForInterval(now - 6L * 60 * 60 * 1000L, now, CHECK_INTERVAL_6H))
		assertFalse(shouldRunStartupUpdateCheckForInterval(now - 7L * 60 * 60 * 1000L, now, CHECK_INTERVAL_24H))
		assertTrue(shouldRunStartupUpdateCheckForInterval(now - STARTUP_CHECK_INTERVAL_MS, now, CHECK_INTERVAL_24H))
	}

	@Test
	fun detectsSystemProxyFromPropertiesAndRespectsToggle() {
		val prevHost = System.getProperty("https.proxyHost")
		val prevPort = System.getProperty("https.proxyPort")
		try {
			System.setProperty("https.proxyHost", "127.0.0.1")
			System.setProperty("https.proxyPort", "7890")
			val disabled = resolveSystemProxy(null, "https://github.com/a/b", autoProxy = false)
			assertEquals(Proxy.Type.DIRECT, disabled.type())

			val detected = resolveSystemProxy(null, "https://github.com/a/b", autoProxy = true)
			assertEquals(Proxy.Type.HTTP, detected.type())
			val addr = detected.address() as InetSocketAddress
			assertEquals("127.0.0.1", addr.hostString)
			assertEquals(7890, addr.port)
		} finally {
			if(prevHost == null) System.clearProperty("https.proxyHost") else System.setProperty("https.proxyHost", prevHost)
			if(prevPort == null) System.clearProperty("https.proxyPort") else System.setProperty("https.proxyPort", prevPort)
		}
	}

	@Test
	fun rendersMarkdownReleaseNotes() {
		val md = """
			### 新增功能
			- 支持 **镜像加速** 与 `系统代理`
			- 查看 [发布说明](https://github.com/example/repo)
		""".trimIndent()
		val rendered = renderMarkdownText(md, Color.Blue, Color.LightGray)
		val plain = rendered.text
		assertTrue(plain.contains("新增功能"))
		assertTrue(plain.contains("• 支持 镜像加速 与 系统代理"))
		assertTrue(plain.contains("• 查看 发布说明"))
		assertFalse(plain.contains("###"))
		assertFalse(plain.contains("**"))
		assertFalse(plain.contains("https://github.com/example/repo"))
	}

	@Test
	fun parsesMarkdownTablesAndCodeBlocks() {
		val md = """
			### 下载资产

			| 平台 | 文件 | 说明 |
			| --- | --- | --- |
			| Android | `DDNet-mobile.apk` | 通用包 |
			| HarmonyOS | [HAP](https://example.com) | 平板与手机 |

			```
			adb install -r DDNet-mobile.apk
			```
		""".trimIndent()
		val blocks = parseMarkdownBlocks(md, Color.Blue, Color.LightGray)
		assertEquals(3, blocks.size)
		assertTrue(blocks[0] is MarkdownBlock.RichText)
		val table = blocks[1] as MarkdownBlock.Table
		assertEquals(listOf("平台", "文件", "说明"), table.headers)
		assertEquals(2, table.rows.size)
		assertEquals(listOf("Android", "`DDNet-mobile.apk`", "通用包"), table.rows[0])
		assertEquals(listOf("HarmonyOS", "[HAP](https://example.com)", "平板与手机"), table.rows[1])
		val code = blocks[2] as MarkdownBlock.CodeBlock
		assertEquals("adb install -r DDNet-mobile.apk", code.code)
	}
}
