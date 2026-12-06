package org.ddnet.client

import java.io.InputStream
import java.io.ByteArrayOutputStream

object FriendConfig {
	private const val MAX_BYTES = 4 * 1024 * 1024
	private val token = Regex("""("(?:\\.|[^"\\])*"|[^\s"#;]+)(?=\s|#|$)""")
	private val escape = Regex("""\\(["\\])""")

	fun read(input: InputStream): List<FriendEntry> {
		val output = ByteArrayOutputStream()
		val buffer = ByteArray(8192)
		while(true) {
			val count = input.read(buffer)
			if(count < 0) break
			require(output.size() + count <= MAX_BYTES) { "配置文件超过 4 MiB" }
			output.write(buffer, 0, count)
		}
		val bytes = output.toByteArray()
		val entries = linkedMapOf<String, FriendEntry>()
		bytes.decodeToString(throwOnInvalidSequence = true).removePrefix("\uFEFF").lineSequence().forEach { line ->
			val fields = fields(line)
			val name = fields.getOrNull(1) ?: return@forEach
			val identity = FriendEntry(name, clan = fields.getOrElse(2) { "" })
			if(identity.label.isEmpty()) return@forEach
			when(fields[0]) {
				"add_friend" -> entries.putIfAbsent(identity.key, identity.copy(category = fields.getOrElse(3) { "" }))
				"qm_friend_pin" -> entries.computeIfPresent(identity.key) { _, entry ->
					entry.copy(pinned = fields.getOrNull(3) == "1")
				}
				"set_friend_note" -> entries.computeIfPresent(identity.key) { _, entry ->
					entry.copy(note = fields.getOrElse(3) { "" })
				}
			}
		}
		return entries.values.toList()
	}

	private fun fields(line: String): List<String> {
		val values = ArrayList<String>(4)
		var offset = 0
		while(offset < line.length) {
			while(offset < line.length && line[offset].isWhitespace()) offset++
			if(offset == line.length || line[offset] == '#') break
			val match = token.matchAt(line, offset) ?: return emptyList()
			val value = match.value
			values += if(value.startsWith('"')) escape.replace(value.substring(1, value.length - 1)) {
				it.groupValues[1]
			} else value
			if(values.size > 4) return emptyList()
			offset = match.range.last + 1
		}
		return values
	}
}
