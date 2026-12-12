package org.ddnet.client

import org.junit.Assert.assertEquals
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
}
