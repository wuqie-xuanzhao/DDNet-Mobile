package org.ddnet.client

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import org.json.JSONArray
import org.json.JSONObject

internal data class SavedAdminServer(val alias: String, val address: String, val encrypted: String?, val username: String = "")

internal class SavedAdminServers(context: Context) {
	private val preferences = context.getSharedPreferences("saved_admin_servers", Context.MODE_PRIVATE)

	fun load(): List<SavedAdminServer> {
		val array = runCatching { JSONArray(preferences.getString("servers", "[]")) }.getOrElse { JSONArray() }
		return (0 until array.length()).mapNotNull { index ->
			val item = array.optJSONObject(index) ?: return@mapNotNull null
			val address = normalizeServerAddress(item.optString("address")) ?: return@mapNotNull null
			SavedAdminServer(item.optString("alias").ifBlank { address.substringAfter("://") }, address,
				item.optString("encrypted").takeIf(String::isNotEmpty), item.optString("username"))
		}
	}

	fun save(servers: List<SavedAdminServer>) {
		val array = JSONArray()
		servers.forEach { server ->
			array.put(JSONObject().put("alias", server.alias).put("address", server.address).put("encrypted", server.encrypted).put("username", server.username))
		}
		check(preferences.edit().putString("servers", array.toString()).commit()) { "无法保存管理服务器" }
	}

	fun encrypt(address: String, password: String): String {
		val cipher = Cipher.getInstance("AES/GCM/NoPadding")
		cipher.init(Cipher.ENCRYPT_MODE, key(create = true))
		cipher.updateAAD(address.toByteArray(Charsets.UTF_8))
		val bytes = password.toByteArray(Charsets.UTF_8)
		try {
			return Base64.encodeToString(cipher.iv + cipher.doFinal(bytes), Base64.NO_WRAP)
		} finally {
			bytes.fill(0)
		}
	}

	fun decrypt(server: SavedAdminServer): String {
		val encoded = server.encrypted ?: return ""
		val bytes = Base64.decode(encoded, Base64.NO_WRAP)
		require(bytes.size > 12)
		val cipher = Cipher.getInstance("AES/GCM/NoPadding")
		cipher.init(Cipher.DECRYPT_MODE, key(create = false), GCMParameterSpec(128, bytes, 0, 12))
		cipher.updateAAD(server.address.toByteArray(Charsets.UTF_8))
		val decrypted = cipher.doFinal(bytes, 12, bytes.size - 12)
		try {
			return decrypted.toString(Charsets.UTF_8)
		} finally {
			decrypted.fill(0)
		}
	}

	private fun key(create: Boolean): SecretKey = synchronized(keyLock) {
		val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
		(store.getKey(KEY, null) as? SecretKey) ?: run {
			check(create) { "当前设备无法解密此密码" }
			KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
				init(KeyGenParameterSpec.Builder(KEY, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
					.setBlockModes(KeyProperties.BLOCK_MODE_GCM)
					.setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
					.setKeySize(256).build())
			}.generateKey()
		}
	}

	private companion object {
		const val KEY = "ddnet.rcon.passwords"
		val keyLock = Any()
	}
}
