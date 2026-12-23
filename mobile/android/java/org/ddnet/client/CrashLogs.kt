package org.ddnet.client

import android.Manifest
import android.annotation.TargetApi
import android.app.Activity
import android.app.ActivityManager
import android.app.Application
import android.app.ApplicationExitInfo
import android.content.ClipData
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import android.provider.MediaStore
import android.util.Base64
import androidx.core.content.FileProvider
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.io.PrintWriter
import java.io.StringWriter
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.atomic.AtomicInteger

class DDNetApplication : Application() {
	override fun onCreate() {
		super.onCreate()
		CrashLogs.installHandler(this)
		if(CrashLogs.isMainProcess(this)) {
			CrashLogs.collectApplicationExitsAsync(applicationContext, null)
		}
	}
}

// Crash logs go to the public Download/DDNetMobile folder on Android 10+,
// and to app-specific external storage on older versions. Nothing is uploaded.
object CrashLogs {
	private const val PREFS_NAME = "ddnet_crash_logs"
	private const val KEY_LAST_EXIT_TIMESTAMP = "last_exit_timestamp"
	private const val KEY_LEGACY_STORAGE_ASKED = "legacy_storage_asked"
	private const val PENDING_MARKER = "crash_pending"
	private const val CRASH_DIR = "crash"
	private const val PUBLIC_DIR = "DDNetMobile"
	private const val PUBLIC_RELATIVE_PATH = "Download/$PUBLIC_DIR"
	private const val FILE_PREFIX = "DDNet-crash-"
	private const val MAX_REPORTS = 30
	private const val MAX_TRACE_BYTES = 256 * 1024
	private const val LOCATION_FILE = "crash_last_location"
	private const val PUBLIC_LOCATION = "下载/DDNetMobile"
	private const val EXIT_COLLECT_INTERVAL_MS = 1000L

	@Volatile
	private var handlerInstalled = false
	private val sequence = AtomicInteger()
	private val mainHandler = Handler(Looper.getMainLooper())
	private val exitWaiters = ArrayList<() -> Unit>()
	private var exitCollecting = false
	private var lastExitCollectionAt = 0L

	fun installHandler(context: Context) {
		if(handlerInstalled) return
		synchronized(this) {
			if(handlerInstalled) return
			handlerInstalled = true
			val appContext = context.applicationContext
			val previous = Thread.getDefaultUncaughtExceptionHandler()
			Thread.setDefaultUncaughtExceptionHandler { thread, throwable ->
				try {
					writeJavaCrash(appContext, thread.name, throwable)
				} catch(_: Throwable) {
					// Never mask the original crash.
				}
				if(previous != null) {
					previous.uncaughtException(thread, throwable)
				} else {
					Process.killProcess(Process.myPid())
					Runtime.getRuntime().exit(10)
				}
			}
		}
	}

	fun isMainProcess(context: Context): Boolean = currentProcessName(context) == context.packageName

	fun hasPendingCrash(context: Context): Boolean {
		return try {
			pendingFile(context).exists()
		} catch(_: Throwable) {
			false
		}
	}

	fun clearPendingCrash(context: Context) {
		try {
			pendingFile(context).delete()
		} catch(_: Throwable) {
		}
	}

	private fun pendingFile(context: Context): File = File(context.filesDir, PENDING_MARKER)

	private fun markPendingCrash(context: Context) {
		try {
			pendingFile(context).writeText("1")
		} catch(_: Throwable) {
		}
	}

	fun buildShareChooser(activity: Activity): Intent? {
		val latest = latestCrashUri(activity) ?: return null
		val uri = latest.first
		val name = latest.second
		val send = Intent(Intent.ACTION_SEND).apply {
			type = "text/plain"
			putExtra(Intent.EXTRA_STREAM, uri)
			putExtra(Intent.EXTRA_SUBJECT, name)
			clipData = ClipData.newUri(activity.contentResolver, name, uri)
			addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
		}
		return Intent.createChooser(send, "发送崩溃日志")
	}

	fun latestReportLocation(context: Context): String {
		return try {
			val text = File(context.filesDir, LOCATION_FILE).readText()
			if(text.isBlank()) PUBLIC_LOCATION else text
		} catch(_: Throwable) {
			PUBLIC_LOCATION
		}
	}

	private fun recordReportLocation(context: Context, location: String) {
		try {
			File(context.filesDir, LOCATION_FILE).writeText(location)
		} catch(_: Throwable) {
		}
	}

	private fun fallbackLocation(context: Context): String {
		return if(context.getExternalFilesDir(CRASH_DIR) != null) {
			"Android/data/${context.packageName}/files/$CRASH_DIR"
		} else {
			"应用内部存储/$CRASH_DIR"
		}
	}

	private fun latestCrashUri(context: Context): Pair<Uri, String>? {
		if(Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
			try {
				val cursor = context.contentResolver.query(
					MediaStore.Downloads.EXTERNAL_CONTENT_URI,
					arrayOf(MediaStore.MediaColumns._ID, MediaStore.MediaColumns.DISPLAY_NAME),
					"${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ? AND ${MediaStore.MediaColumns.RELATIVE_PATH} LIKE ?",
					arrayOf("$FILE_PREFIX%", "$PUBLIC_RELATIVE_PATH%"),
					"${MediaStore.MediaColumns.DATE_MODIFIED} DESC",
				)
				cursor?.use {
					if(it.moveToFirst()) {
						val uri = ContentUris.withAppendedId(MediaStore.Downloads.EXTERNAL_CONTENT_URI, it.getLong(0))
						val name = it.getString(1) ?: "DDNet-crash.txt"
						return uri to name
					}
				}
			} catch(_: Throwable) {
			}
		}
		val directories = ArrayList<File>()
		@Suppress("DEPRECATION")
		directories.add(File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), PUBLIC_DIR))
		context.getExternalFilesDir(CRASH_DIR)?.let { directories.add(it) }
		directories.add(File(context.filesDir, CRASH_DIR))
		var newest: File? = null
		for(directory in directories) {
			val files = directory.listFiles { entry ->
				entry.isFile && entry.name.startsWith(FILE_PREFIX) && entry.name.endsWith(".txt")
			} ?: continue
			for(file in files) {
				if(newest == null || file.lastModified() > newest.lastModified()) {
					newest = file
				}
			}
		}
		val file = newest ?: return null
		return try {
			FileProvider.getUriForFile(context, "${context.packageName}.updates", file) to file.name
		} catch(_: Throwable) {
			null
		}
	}

	fun ensureLegacyStoragePermission(activity: Activity) {
		if(Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) return
		if(activity.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED) return
		val prefs = activity.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
		if(prefs.getBoolean(KEY_LEGACY_STORAGE_ASKED, false)) return
		prefs.edit().putBoolean(KEY_LEGACY_STORAGE_ASKED, true).apply()
		try {
			activity.requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), 0)
		} catch(_: Throwable) {
		}
	}

	fun collectApplicationExits(context: Context) {
		if(Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
		collectApplicationExitsApi30(context.applicationContext)
	}

	fun collectApplicationExitsAsync(context: Context, onComplete: (() -> Unit)?) {
		val appContext = context.applicationContext
		var runNow = false
		var startThread = false
		synchronized(this) {
			if(onComplete != null) exitWaiters.add(onComplete)
			if(Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
				runNow = true
			} else if(exitCollecting) {
				return
			} else if(SystemClock.elapsedRealtime() - lastExitCollectionAt < EXIT_COLLECT_INTERVAL_MS) {
				runNow = true
			} else {
				exitCollecting = true
				startThread = true
			}
		}
		if(runNow) {
			val callbacks = synchronized(this) {
				val pending = exitWaiters.toList()
				exitWaiters.clear()
				pending
			}
			if(callbacks.isNotEmpty()) mainHandler.post { callbacks.forEach { it() } }
		}
		if(startThread) {
			Thread({
				try {
					collectApplicationExits(appContext)
				} finally {
					val callbacks: List<() -> Unit>
					synchronized(this) {
						exitCollecting = false
						lastExitCollectionAt = SystemClock.elapsedRealtime()
						callbacks = exitWaiters.toList()
						exitWaiters.clear()
					}
					if(callbacks.isNotEmpty()) mainHandler.post { callbacks.forEach { it() } }
				}
			}, "crash-log-collect").start()
		}
	}

	private fun writeJavaCrash(context: Context, threadName: String, throwable: Throwable) {
		val stack = StringWriter().also { writer -> throwable.printStackTrace(PrintWriter(writer)) }.toString()
		val body = buildString(256 + stack.length) {
			append(header(context, currentProcessName(context)))
			append("kind=java\n")
			append("thread=").append(threadName).append('\n')
			append("exception=").append(throwable.javaClass.name)
			append(": ").append(throwable.message ?: "").append('\n')
			append("--- stack trace ---\n")
			append(stack)
			if(!stack.endsWith('\n')) append('\n')
		}
		writeReport(context, "java", body)
	}

	@TargetApi(Build.VERSION_CODES.R)
	private fun collectApplicationExitsApi30(context: Context) {
		val manager = context.getSystemService(ActivityManager::class.java) ?: return
		val exits = try {
			manager.getHistoricalProcessExitReasons(context.packageName, 0, 64)
		} catch(_: Throwable) {
			return
		}
		if(exits.isEmpty()) return

		val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
		val last = prefs.getLong(KEY_LAST_EXIT_TIMESTAMP, 0L)
		var newest = last
		for(info in exits) {
			val timestamp = info.timestamp
			if(timestamp > newest) newest = timestamp
			if(timestamp <= last) continue
			val reason = info.reason
			// REASON_CRASH is a Java uncaught exception, already written above.
			val isCrash = reason == ApplicationExitInfo.REASON_CRASH_NATIVE ||
				reason == ApplicationExitInfo.REASON_ANR ||
				reason == ApplicationExitInfo.REASON_INITIALIZATION_FAILURE
			if(!isCrash) continue
			try {
				val traceBytes = try {
					val stream: InputStream? = info.traceInputStream
					stream?.use { readLimited(it, MAX_TRACE_BYTES) } ?: ByteArray(0)
				} catch(_: Throwable) {
					ByteArray(0)
				}
				val trace = traceText(traceBytes)
				val reasonName = when(reason) {
					ApplicationExitInfo.REASON_CRASH_NATIVE -> "REASON_CRASH_NATIVE"
					ApplicationExitInfo.REASON_ANR -> "REASON_ANR"
					ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "REASON_INITIALIZATION_FAILURE"
					else -> "REASON_$reason"
				}
				val processName = info.processName.orEmpty()
				val body = buildString {
					append(header(context, processName))
					append("kind=exit\n")
					append("exit_time=").append(formatTime(timestamp)).append('\n')
					append("reason=").append(reasonName).append(" (").append(reason).append(")\n")
					append("pid=").append(info.pid).append('\n')
					append("description=").append(info.description.orEmpty()).append('\n')
					append("--- trace ---\n")
					if(trace.isEmpty()) append("(trace unavailable)\n")
					else {
						append(trace)
						if(!trace.endsWith('\n')) append('\n')
					}
				}
				writeReport(context, "exit", body)
			} catch(_: Throwable) {
				// Keep collecting the remaining entries.
			}
		}
		if(newest > last) {
			prefs.edit().putLong(KEY_LAST_EXIT_TIMESTAMP, newest).commit()
		}
	}

	private fun header(context: Context, processName: String): String {
		val (versionName, versionCode) = appVersion(context)
		return buildString {
			append("time=").append(formatTime(System.currentTimeMillis())).append('\n')
			append("app=").append(versionName).append(" (").append(versionCode).append(")\n")
			append("android=").append(Build.VERSION.RELEASE).append(" (SDK ").append(Build.VERSION.SDK_INT).append(")\n")
			append("device=").append(Build.MANUFACTURER).append(' ').append(Build.MODEL).append('\n')
			append("abi=").append(Build.SUPPORTED_ABIS.joinToString(",")).append('\n')
			append("process=").append(processName).append('\n')
		}
	}

	private fun appVersion(context: Context): Pair<String, Long> {
		return try {
			val info = context.packageManager.getPackageInfo(context.packageName, 0)
			@Suppress("DEPRECATION")
			val code = if(Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode else info.versionCode.toLong()
			(info.versionName ?: "?") to code
		} catch(_: Throwable) {
			"?" to 0L
		}
	}

	private fun currentProcessName(context: Context): String {
		if(Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
			Application.getProcessName()?.takeIf { it.isNotEmpty() }?.let { return it }
		}
		return try {
			val bytes = File("/proc/self/cmdline").readBytes()
			val end = bytes.indexOf(0)
			String(bytes, 0, if(end < 0) bytes.size else end, Charsets.UTF_8)
		} catch(_: Throwable) {
			""
		}.ifEmpty { context.packageName }
	}

	private fun crashDir(context: Context): File? {
		val dir = context.getExternalFilesDir(CRASH_DIR) ?: File(context.filesDir, CRASH_DIR)
		if(!dir.exists() && !dir.mkdirs()) return null
		return dir
	}

	@Synchronized
	private fun writeReport(context: Context, kind: String, body: String) {
		val stamp = SimpleDateFormat("yyyyMMdd-HHmmss-SSS", Locale.US).format(Date())
		val fileName = "$FILE_PREFIX$kind-$stamp-${Process.myPid()}-${sequence.incrementAndGet()}.txt"
		try {
			if(Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
				if(writeDownloads(context, fileName, body)) {
					recordReportLocation(context, PUBLIC_LOCATION)
					pruneDownloads(context)
					markPendingCrash(context)
					return
				}
			} else if(writeLegacyDownloads(context, fileName, body)) {
				recordReportLocation(context, PUBLIC_LOCATION)
				markPendingCrash(context)
				return
			}
		} catch(_: Throwable) {
			// Fall through to app-specific storage.
		}
		try {
			if(writeFallback(context, fileName, body)) {
				recordReportLocation(context, fallbackLocation(context))
				markPendingCrash(context)
			}
		} catch(_: Throwable) {
			// Crash logging must never throw into the crash path.
		}
	}

	@Suppress("DEPRECATION")
	private fun writeLegacyDownloads(context: Context, fileName: String, body: String): Boolean {
		if(Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) return false
		if(context.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED) return false
		val base = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
		return writeToDir(File(base, PUBLIC_DIR), fileName, body)
	}

	@TargetApi(Build.VERSION_CODES.Q)
	private fun writeDownloads(context: Context, fileName: String, body: String): Boolean {
		val resolver = context.contentResolver
		val values = ContentValues().apply {
			put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
			put(MediaStore.MediaColumns.MIME_TYPE, "text/plain")
			put(MediaStore.MediaColumns.RELATIVE_PATH, PUBLIC_RELATIVE_PATH)
			put(MediaStore.MediaColumns.IS_PENDING, 1)
		}
		val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values) ?: return false
		try {
			val stream = resolver.openOutputStream(uri)
			if(stream == null) {
				runCatching { resolver.delete(uri, null, null) }
				return false
			}
			stream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
			val publish = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
			resolver.update(uri, publish, null, null)
			return true
		} catch(_: Throwable) {
			runCatching { resolver.delete(uri, null, null) }
			return false
		}
	}

	@TargetApi(Build.VERSION_CODES.Q)
	private fun pruneDownloads(context: Context) {
		try {
			val resolver = context.contentResolver
			val projection = arrayOf(MediaStore.MediaColumns._ID, MediaStore.MediaColumns.RELATIVE_PATH)
			val cursor = resolver.query(
				MediaStore.Downloads.EXTERNAL_CONTENT_URI,
				projection,
				"${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ?",
				arrayOf("$FILE_PREFIX%"),
				"${MediaStore.MediaColumns.DATE_MODIFIED} ASC",
			) ?: return
			val ids = ArrayList<Long>()
			cursor.use {
				val idColumn = it.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
				val pathColumn = it.getColumnIndexOrThrow(MediaStore.MediaColumns.RELATIVE_PATH)
				while(it.moveToNext()) {
					val relativePath = it.getString(pathColumn) ?: continue
					if(relativePath.startsWith(PUBLIC_RELATIVE_PATH)) {
						ids.add(it.getLong(idColumn))
					}
				}
			}
			if(ids.size <= MAX_REPORTS) return
			for(i in 0 until ids.size - MAX_REPORTS) {
				val uri = ContentUris.withAppendedId(MediaStore.Downloads.EXTERNAL_CONTENT_URI, ids[i])
				runCatching { resolver.delete(uri, null, null) }
			}
		} catch(_: Throwable) {
			// Retention cleanup is best effort.
		}
	}

	private fun writeFallback(context: Context, fileName: String, body: String): Boolean {
		val dir = crashDir(context) ?: return false
		return writeToDir(dir, fileName, body)
	}

	private fun writeToDir(dir: File, fileName: String, body: String): Boolean {
		if(!dir.exists() && !dir.mkdirs()) return false
		val file = File(dir, fileName)
		val tmp = File(dir, "$fileName.tmp")
		tmp.writeText(body, Charsets.UTF_8)
		if(!tmp.renameTo(file)) {
			tmp.copyTo(file, overwrite = true)
			tmp.delete()
		}
		val reports = dir.listFiles { entry ->
			entry.isFile && entry.name.endsWith(".txt") &&
				(entry.name.startsWith(FILE_PREFIX) || entry.name.startsWith("crash-"))
		} ?: return true
		if(reports.size > MAX_REPORTS) {
			reports.sortedBy { it.lastModified() }
				.take(reports.size - MAX_REPORTS)
				.forEach { it.delete() }
		}
		return true
	}

	@TargetApi(Build.VERSION_CODES.R)
	private fun readLimited(input: InputStream, limit: Int): ByteArray {
		val out = ByteArrayOutputStream()
		val buffer = ByteArray(8192)
		var total = 0
		while(total < limit) {
			val read = input.read(buffer, 0, minOf(buffer.size, limit - total))
			if(read <= 0) break
			out.write(buffer, 0, read)
			total += read
		}
		return out.toByteArray()
	}

	private fun traceText(bytes: ByteArray): String {
		if(bytes.isEmpty()) return ""
		val text = String(bytes, Charsets.UTF_8)
		val looksText = '\uFFFD' !in text && text.none { ch -> ch.code < 0x20 && ch != '\n' && ch != '\r' && ch != '\t' }
		if(looksText) return text
		// Android 14+ may return a proto tombstone instead of plain text.
		return buildString {
			append("trace_encoding=base64\n")
			val hints = printableStrings(bytes)
			if(hints.isNotEmpty()) {
				append("--- printable strings ---\n")
				append(hints)
				if(!hints.endsWith('\n')) append('\n')
			}
			append("--- trace base64 ---\n")
			append(Base64.encodeToString(bytes, Base64.NO_WRAP))
		}
	}

	private fun printableStrings(bytes: ByteArray, limit: Int = 4096): String {
		val out = StringBuilder()
		val run = StringBuilder()
		for(byte in bytes) {
			val value = byte.toInt() and 0xFF
			if(value in 0x20..0x7E) {
				run.append(value.toChar())
			} else {
				if(run.length >= 4) {
					out.append(run).append('\n')
					if(out.length >= limit) break
				}
				run.setLength(0)
			}
		}
		if(run.length >= 4 && out.length < limit) out.append(run).append('\n')
		return if(out.length > limit) out.substring(0, limit) else out.toString()
	}

	private fun formatTime(timestamp: Long): String =
		SimpleDateFormat("yyyy-MM-dd HH:mm:ss.SSS Z", Locale.US).format(Date(timestamp))
}
