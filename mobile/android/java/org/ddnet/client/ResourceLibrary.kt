package org.ddnet.client

import java.io.File
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.provider.OpenableColumns
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import org.json.JSONObject


// UI models only. Catalog parsing, downloading, validation and the local
// library store all live in C++ (resource_library.cpp) behind the
// spectator ABI; the slot table here mirrors TextureSlotInfo order there
// (ordinal == ABI slot index) and only carries presentation data.

internal enum class TextureSlot(
	val folder: String,
	val label: String,
	val columns: Int,
	val rows: Int,
	val reloadAction: Int,
	val isMap: Boolean = false,
) {
	Game("game", "游戏", 32, 16, 9),
	Entities("entities", "DDNet 实体层", 16, 16, 10),
	EntityBg("entity_bg", "实体层背景图", 0, 0, 16, isMap = true),
	Hud("hud", "HUD", 16, 16, 11),
	Particles("particles", "粒子", 8, 8, 12),
	Emoticons("emoticons", "表情", 4, 4, 13),
	Extras("extras", "其他", 16, 16, 14);

	val fileExtension: String
		get() = if(isMap) "map" else "png"

	val defaultImage: String?
		get() = when(this) {
			EntityBg -> null
			Entities -> "mapres/entities_clear/ddnet.png"
			else -> "$folder.png"
		}

	val category: String
		get() = when(this) {
			Entities -> "实体层"
			EntityBg -> "实体层背景图"
			else -> label
		}

	fun activeFile(userRoot: File): File =
		if(isMap) userRoot.resolve("maps/mobile_entity_bg.map") else userRoot.resolve("assets/$folder/mobile.png")
}

internal data class WorkshopTexture(
	val key: String,
	val name: String,
	val author: String,
	val hash: String,
	val category: String,
	val original: String,
	val preview: String,
	val fileExtension: String,
	val downloads: Int = 0,
	val downloaded: Boolean = false,
	val active: Boolean = false,
)

internal enum class ResourceSource(val key: String, val label: String) {
	WORKSHOP("workshop", "工坊下载"),
	LOCAL("local", "本地导入");

	companion object {
		fun fromKey(raw: String): ResourceSource = entries.firstOrNull { it.key == raw } ?: LOCAL
	}
}

internal data class LocalResourceEntry(
	val id: String,
	val name: String,
	val author: String,
	val source: ResourceSource,
	val workshopHash: String?,
	val file: File,
	val previewFile: File?,
	val fileSize: Long,
	val updatedAt: Long,
	val active: Boolean,
)

internal const val TEXTURE_LIMIT = 12 * 1024 * 1024
internal const val MAP_RESOURCE_LIMIT = 32 * 1024 * 1024

// ABI snapshot decoding and small shell-side IO helpers.
// Business logic (catalog/download/validation/library store) lives in C++.

internal data class CatalogPoll(
	val entries: List<WorkshopTexture>,
	val loading: Boolean,
	val error: String,
)

internal fun parseCatalogSnapshot(text: String?): CatalogPoll? {
	if(text.isNullOrEmpty()) return null
	val obj = runCatching { JSONObject(text) }.getOrNull() ?: return null
	val arr = obj.optJSONArray("entries") ?: return null
	val entries = (0 until arr.length()).mapNotNull { index ->
		val e = arr.optJSONObject(index) ?: return@mapNotNull null
		WorkshopTexture(
			key = e.optString("key"),
			name = e.optString("name"),
			author = e.optString("author"),
			hash = e.optString("hash"),
			category = e.optString("category"),
			original = e.optString("original"),
			preview = e.optString("preview"),
			fileExtension = e.optString("ext"),
			downloads = e.optInt("downloads"),
			downloaded = e.optBoolean("downloaded"),
			active = e.optBoolean("active"),
		)
	}
	return CatalogPoll(entries, obj.optBoolean("loading"), obj.optString("error"))
}

internal fun parseWorkshopLibrary(text: String?, root: File, slot: TextureSlot): List<LocalResourceEntry> {
	if(text.isNullOrEmpty()) return emptyList()
	val obj = runCatching { JSONObject(text) }.getOrNull() ?: return emptyList()
	val slots = obj.optJSONArray("slots") ?: return emptyList()
	for(index in 0 until slots.length()) {
		val item = slots.optJSONObject(index) ?: continue
		if(item.optString("folder") != slot.folder) continue
		val arr = item.optJSONArray("entries") ?: return emptyList()
		return (0 until arr.length()).mapNotNull { entryIndex ->
			val e = arr.optJSONObject(entryIndex) ?: return@mapNotNull null
			val fileRel = e.optString("file")
			if(fileRel.isEmpty()) return@mapNotNull null
			val previewRel = e.optString("preview")
			LocalResourceEntry(
				id = e.optString("id"),
				name = e.optString("name"),
				author = e.optString("author"),
				source = ResourceSource.fromKey(e.optString("source")),
				workshopHash = e.optString("hash").ifBlank { null },
				file = File(root, fileRel),
				previewFile = if(previewRel.isEmpty()) null else File(root, previewRel),
				fileSize = e.optLong("size"),
				updatedAt = e.optLong("updatedAt"),
				active = e.optBoolean("active"),
			)
		}
	}
	return emptyList()
}

internal suspend fun loadOrCacheWorkshopWebpBytes(context: Context, hash: String, previewUrl: String): ByteArray? =
	withContext(Dispatchers.IO) {
		if(previewUrl.isBlank()) return@withContext null
		// C++ queues the download on its worker; poll briefly until cached.
		repeat(14) {
			val path = SpectatorNative.resourcePreviewPath(hash, previewUrl)
			if(!path.isNullOrEmpty()) {
				val bytes = runCatching { File(path).readBytes() }.getOrNull()
				if(bytes != null) return@withContext bytes
			}
			kotlinx.coroutines.delay(500)
		}
		null
	}

internal suspend fun readBoundedAsset(input: InputStream, limit: Int): ByteArray = withContext(Dispatchers.IO) {
	val output = java.io.ByteArrayOutputStream()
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

internal fun writeBytesAtomic(target: File, bytes: ByteArray) {
	val directory = target.parentFile ?: error("资源目录不可用")
	check(directory.isDirectory || directory.mkdirs()) { "无法创建资源目录" }
	val partial = File.createTempFile(".asset-", ".tmp", directory)
	try {
		partial.writeBytes(bytes)
		if(!partial.renameTo(target)) {
			if(target.exists()) target.delete()
			check(partial.renameTo(target)) { "无法保存资源" }
		}
	} finally {
		partial.delete()
	}
}

internal fun resolveDisplayName(context: Context, uri: Uri, fallback: String): String {
	val raw = runCatching {
		context.contentResolver.query(uri, null, null, null, null)?.use { cursor ->
			val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
			if(index >= 0 && cursor.moveToFirst()) cursor.getString(index) else null
		}
	}.getOrNull().orEmpty()
	val base = raw.substringAfterLast('/').substringBeforeLast('.', raw)
	return base.ifBlank { fallback }
}

internal fun decodePreviewBitmap(
	context: Context,
	slot: TextureSlot,
	localFile: File?,
	webpPreviewFile: File?,
	maxEdge: Int,
): Bitmap? {
	if(webpPreviewFile != null && webpPreviewFile.isFile) {
		val bytes = runCatching { webpPreviewFile.readBytes() }.getOrNull()
		if(bytes != null) return decodeSampledBitmap(bytes, maxEdge)
	}
	if(slot.isMap) return null
	val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
	fun decode(): Bitmap? = if(localFile != null) {
		BitmapFactory.decodeFile(localFile.path, options)
	} else {
		val defaultPath = slot.defaultImage ?: return null
		context.assets.open("asset_integrity_files/data/$defaultPath").use { BitmapFactory.decodeStream(it, null, options) }
	}
	return try {
		decode()
		if(options.outWidth !in 1..8192 || options.outHeight !in 1..8192) return null
		options.inJustDecodeBounds = false
		options.inSampleSize = (maxOf(options.outWidth, options.outHeight) / maxEdge).coerceAtLeast(1)
		decode()
	} catch(_: IOException) {
		null
	}
}

internal fun decodeSampledBitmap(bytes: ByteArray, maxEdge: Int): Bitmap? {
	val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
	BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
	if(bounds.outWidth !in 1..8192 || bounds.outHeight !in 1..8192) return null
	val options = BitmapFactory.Options().apply {
		inSampleSize = (maxOf(bounds.outWidth, bounds.outHeight) / maxEdge).coerceAtLeast(1)
	}
	return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
}

