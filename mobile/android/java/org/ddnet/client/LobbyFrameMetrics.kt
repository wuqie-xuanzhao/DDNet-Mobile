package org.ddnet.client

import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.FrameMetrics
import android.view.Window
import android.view.WindowManager
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.util.Locale
import kotlin.math.roundToInt

internal class LobbyFrameMetrics(private val window: Window) : AutoCloseable {
	private companion object {
		const val SAMPLE_INTERVAL_MS = 20L // 50 Hz
		const val WINDOW_FRAMES = 120
		const val IDLE_MS = 500L
	}
	private val handler = Handler(Looper.getMainLooper())
	private val frameDurations = ArrayDeque<Long>()
	private val fpsSamples = ArrayDeque<Float>()
	private var lastFrameAt = 0L
	private var gapSumNanos = 0L
	private var gapCount = 0
	private var lastFrameUptime = 0L
	private var tab = ""
	private var scrolling = false
	private var droppedReports = 0
	private var enabled = false
	private var attached = false
	private var idlePublished = false
	@Suppress("DEPRECATION")
	private val budgetNanos = run {
		val rate = window.context.getSystemService(WindowManager::class.java)
			?.defaultDisplay?.refreshRate?.takeIf { it > 1f } ?: 60f
		(1_000_000_000.0 / rate).toLong()
	}
	var report by mutableStateOf("Debug · 等待采样")
		private set
	var history by mutableStateOf<List<Float>>(emptyList())
		private set

	private fun publish() {
		val count = frameDurations.size
		if(count == 0 || fpsSamples.isEmpty()) {
			report = "$tab · 空闲"
			history = emptyList()
			return
		}
		val sorted = frameDurations.sorted()
		val p95 = sorted[((count * 95 + 99) / 100 - 1).coerceIn(0, count - 1)]
		val timing = String.format(Locale.ROOT, "P95 %.1f ms", p95 / 1_000_000.0)
		val late = frameDurations.count { it > budgetNanos }
		val latestFps = fpsSamples.last().roundToInt()
		val sample = if(scrolling) "滚动 $latestFps FPS" else "$latestFps FPS"
		report = "$tab · $sample · $timing · 超预算 $late/$count" +
			if(droppedReports > 0) " · 漏报 $droppedReports" else ""
		history = fpsSamples.toList()
	}

	// 50 Hz 采样：用窗口内真实帧间隔的平均值换算 FPS，避免 20ms 窗口内 2/3 帧
	// 交替导致的量化抖动（120Hz 稳定时应稳定在 120，掉帧才出现波动）。
	private val sampleTimer = object : Runnable {
		override fun run() {
			if(!enabled) return
			val now = SystemClock.uptimeMillis()
			if(gapCount > 0) {
				val averageGap = gapSumNanos.toDouble() / gapCount
				gapSumNanos = 0
				gapCount = 0
				if(averageGap > 0.0) {
					fpsSamples.addLast((1_000_000_000.0 / averageGap).toFloat())
					while(fpsSamples.size > WINDOW_FRAMES) fpsSamples.removeFirst()
					idlePublished = false
					publish()
				}
			} else if(!idlePublished && fpsSamples.isNotEmpty() && now - lastFrameUptime >= IDLE_MS) {
				idlePublished = true
				fpsSamples.clear()
				frameDurations.clear()
				report = "$tab · 空闲"
				history = emptyList()
			}
			handler.postDelayed(this, SAMPLE_INTERVAL_MS)
		}
	}
	private val listener = Window.OnFrameMetricsAvailableListener { _, metrics, dropped ->
		if(!enabled) return@OnFrameMetricsAvailableListener
		val duration = metrics.getMetric(FrameMetrics.TOTAL_DURATION)
		if(duration < 0) return@OnFrameMetricsAvailableListener
		val vsync = if(Build.VERSION.SDK_INT >= 34) metrics.getMetric(FrameMetrics.VSYNC_TIMESTAMP) else -1L
		val now = if(vsync > 0) vsync else System.nanoTime()
		if(lastFrameAt != 0L) {
			val gap = now - lastFrameAt
			if(gap in 1..100_000_000L) {
				gapSumNanos += gap
				gapCount++
			}
		}
		lastFrameAt = now
		frameDurations.addLast(duration)
		while(frameDurations.size > WINDOW_FRAMES) frameDurations.removeFirst()
		droppedReports += dropped
		lastFrameUptime = SystemClock.uptimeMillis()
	}

	fun setEnabled(active: Boolean) {
		if(active == enabled) return
		enabled = active
		handler.removeCallbacks(sampleTimer)
		if(active) {
			if(!attached) {
				window.addOnFrameMetricsAvailableListener(listener, handler)
				attached = true
			}
			resetSample()
			if(tab.isNotEmpty()) handler.postDelayed(sampleTimer, SAMPLE_INTERVAL_MS) else report = "Debug · 等待采样"
		} else {
			if(attached) {
				window.removeOnFrameMetricsAvailableListener(listener)
				attached = false
			}
			resetSample()
		}
	}

	fun startTab(label: String) {
		handler.removeCallbacks(sampleTimer)
		tab = label
		scrolling = false
		if(!enabled) return
		resetSample()
		handler.postDelayed(sampleTimer, SAMPLE_INTERVAL_MS)
	}

	fun setServerScrolling(active: Boolean) {
		if(!enabled || tab != "服务器" || scrolling == active) return
		scrolling = active
	}

	private fun resetSample() {
		frameDurations.clear()
		fpsSamples.clear()
		lastFrameAt = 0
		gapSumNanos = 0
		gapCount = 0
		lastFrameUptime = SystemClock.uptimeMillis()
		droppedReports = 0
		idlePublished = false
	}

	override fun close() {
		enabled = false
		handler.removeCallbacks(sampleTimer)
		if(attached) {
			window.removeOnFrameMetricsAvailableListener(listener)
			attached = false
		}
	}
}
