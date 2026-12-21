package org.ddnet.client

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.net.Uri
import android.os.Bundle
import java.util.UUID

internal object LiveAdminSession {
	private var lease: String? = null
	private var log = emptyList<AdminLogLine>()

	@Synchronized fun open(): String = UUID.randomUUID().toString().also { lease = it }

	@Synchronized fun publish(token: String?, lines: List<AdminLogLine>) {
		if(token != null && token == lease) log = lines.takeLast(150)
	}

	@Synchronized fun close(token: String?) {
		if(token == null || token != lease) return
		lease = null
		log = emptyList()
	}

	@Synchronized fun call(token: String?, method: String, extras: Bundle?): Bundle {
		val result = Bundle()
		val admin = SpectatorNative.rconAdminSnapshot()
		if(token == null || token != lease || admin?.state != SpectatorNative.RCON_STATE_AUTHENTICATED) {
			return result
		}
		result.putBoolean("connected", true)
		when(method) {
			"snapshot" -> {
				result.putBoolean("complete", admin.playersComplete)
				result.putParcelableArrayList("players", ArrayList(admin.players.map { player ->
					Bundle().apply {
						putInt("id", player.id)
						putInt("flags", player.flags)
						putString("name", player.name)
						putString("address", player.address)
						putString("client", player.client)
					}
				}))
				result.putParcelableArrayList("log", ArrayList(log.map { line ->
					Bundle().apply {
						putLong("id", line.id)
						putString("text", line.text.take(1024))
						putBoolean("error", line.error)
					}
				}))
			}
			"status" -> result.putInt("result", 0) // 状态由会话线程自动刷新，手动刷新为空操作
			"execute" -> {
				val command = extras?.getString("command").orEmpty().trim()
				if(command.isEmpty() || command.length > 1024 || command.any { it == '\n' || it == '\r' || it == '\u0000' })
					result.putInt("result", -1)
				else result.putInt("result", SpectatorNative.rconExecute(command))
			}
			"player_action" -> {
				val playerId = extras?.getInt("playerId", -1) ?: -1
				val name = extras?.getString("name").orEmpty()
				val action = extras?.getInt("action", 0) ?: 0
				val duration = extras?.getInt("duration", 0) ?: 0
				val reason = extras?.getString("reason").orEmpty()
				result.putInt(
					"result",
					if(playerId < 0 || action < 0 || duration < 0) SpectatorNative.STATUS_INVALID_ARGUMENT
					else SpectatorNative.rconPlayerAction(playerId, name, action, duration, reason),
				)
			}
		}
		return result
	}
}

class LiveAdminProvider : ContentProvider() {
	override fun onCreate() = true
	override fun call(method: String, arg: String?, extras: Bundle?): Bundle = LiveAdminSession.call(arg, method, extras)
	override fun getType(uri: Uri): String? = null
	override fun query(uri: Uri, projection: Array<out String>?, selection: String?, selectionArgs: Array<out String>?, sortOrder: String?): Cursor? = null
	override fun insert(uri: Uri, values: ContentValues?): Uri? = null
	override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?) = 0
	override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?) = 0
}

internal class LiveAdminClient(context: Context, private val token: String) {
	private val resolver = context.contentResolver
	private val endpoint = Uri.parse("content://${context.packageName}.liveAdmin")

	data class State(
		val connected: Boolean = false,
		val complete: Boolean = false,
		val players: List<SpectatorNative.RconPlayer> = emptyList(),
		val log: List<AdminLogLine> = emptyList(),
	)

	@Suppress("DEPRECATION")
	fun snapshot(): State {
		val bundle = resolver.call(endpoint, "snapshot", token, null) ?: return State()
		val players = bundle.getParcelableArrayList<Bundle>("players").orEmpty().map {
			SpectatorNative.RconPlayer(it.getInt("id"), it.getInt("flags"), it.getString("name").orEmpty(),
				it.getString("address").orEmpty(), it.getString("client").orEmpty())
		}
		val log = bundle.getParcelableArrayList<Bundle>("log").orEmpty().map {
			AdminLogLine(it.getLong("id"), it.getString("text").orEmpty(), it.getBoolean("error"))
		}
		return State(bundle.getBoolean("connected"), bundle.getBoolean("complete"), players, log)
	}

	fun execute(text: String): Int =
		resolver.call(endpoint, "execute", token, Bundle().apply { putString("command", text) })?.getInt("result", -1) ?: -1

	fun playerAction(playerId: Int, name: String, action: Int, duration: Int, reason: String): Int =
		resolver.call(
			endpoint,
			"player_action",
			token,
			Bundle().apply {
				putInt("playerId", playerId)
				putString("name", name)
				putInt("action", action)
				putInt("duration", duration)
				putString("reason", reason)
			},
		)?.getInt("result", -1) ?: -1

	fun refresh() {
		resolver.call(endpoint, "status", token, null)
	}
}
