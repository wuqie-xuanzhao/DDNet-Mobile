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
		const val SAMPLE_INTERVAL_MS = 20L // 50 Hz 实时展示；空闲时不跑任何定时器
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
	private var publishScheduled = false
	private var skipNextFrame = false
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
			publishIdle()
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

	private fun publishIdle() {
		val idleText = "$tab · 空闲"
		if(report == idleText && history.isEmpty()) return
		frameDurations.clear()
		fpsSamples.clear()
		lastFrameAt = 0L
		gapSumNanos = 0L
		gapCount = 0
		droppedReports = 0
		report = idleText
		history = emptyList()
		// 这次状态写入自己会引发一帧，标记跳过，避免空闲后还要多跑一拍。
		skipNextFrame = true
	}

	private val publishTimer = Runnable { publishSample() }
	private val idleTimer = Runnable {
		if(enabled && SystemClock.uptimeMillis() - lastFrameUptime >= IDLE_MS) publishIdle()
	}

	private fun schedulePublish() {
		if(!enabled || tab.isEmpty() || publishScheduled) return
		publishScheduled = true
		handler.postDelayed(publishTimer, SAMPLE_INTERVAL_MS)
	}

	private fun publishSample() {
		publishScheduled = false
		if(!enabled) return
		if(gapCount == 0) {
			if(SystemClock.uptimeMillis() - lastFrameUptime >= IDLE_MS) publishIdle()
			return
		}
		val averageGap = gapSumNanos.toDouble() / gapCount
		gapSumNanos = 0L
		gapCount = 0
		if(averageGap <= 0.0) return
		fpsSamples.addLast((1_000_000_000.0 / averageGap).toFloat())
		while(fpsSamples.size > WINDOW_FRAMES) fpsSamples.removeFirst()
		publish()
		// 悬浮层写状态会额外触发一帧；跳过这一帧，避免把监控自己算成真实动画帧。
		skipNextFrame = true
		handler.removeCallbacks(idleTimer)
		handler.postDelayed(idleTimer, IDLE_MS)
	}

	private val listener = Window.OnFrameMetricsAvailableListener { _, metrics, dropped ->
		if(!enabled) return@OnFrameMetricsAvailableListener
		val duration = metrics.getMetric(FrameMetrics.TOTAL_DURATION)
		if(duration < 0) return@OnFrameMetricsAvailableListener
		val vsync = if(Build.VERSION.SDK_INT >= 34) metrics.getMetric(FrameMetrics.VSYNC_TIMESTAMP) else -1L
		val now = if(vsync > 0) vsync else System.nanoTime()
		lastFrameUptime = SystemClock.uptimeMillis()
		if(skipNextFrame) {
			// 悬浮层自己刷新出来的帧：更新基准时间但不采样、也不再排下一次更新。
			skipNextFrame = false
			lastFrameAt = now
			return@OnFrameMetricsAvailableListener
		}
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
		schedulePublish()
	}

	fun setEnabled(active: Boolean) {
		if(active == enabled) return
		enabled = active
		handler.removeCallbacks(publishTimer)
		handler.removeCallbacks(idleTimer)
		publishScheduled = false
		if(active) {
			if(!attached) {
				window.addOnFrameMetricsAvailableListener(listener, handler)
				attached = true
			}
			resetSample()
			if(tab.isNotEmpty()) report = "$tab · 等待采样"
		} else {
			if(attached) {
				window.removeOnFrameMetricsAvailableListener(listener)
				attached = false
			}
			resetSample()
		}
	}

	fun startTab(label: String) {
		handler.removeCallbacks(publishTimer)
		handler.removeCallbacks(idleTimer)
		publishScheduled = false
		tab = label
		scrolling = false
		if(!enabled) return
		resetSample()
		report = "$label · 等待采样"
	}

	fun setServerScrolling(active: Boolean) {
		if(!enabled || tab != "服务器" || scrolling == active) return
		scrolling = active
	}

	private fun resetSample() {
		frameDurations.clear()
		fpsSamples.clear()
		lastFrameAt = 0L
		gapSumNanos = 0L
		gapCount = 0
		lastFrameUptime = SystemClock.uptimeMillis()
		droppedReports = 0
	}

	override fun close() {
		enabled = false
		handler.removeCallbacks(publishTimer)
		handler.removeCallbacks(idleTimer)
		publishScheduled = false
		if(attached) {
			window.removeOnFrameMetricsAvailableListener(listener)
			attached = false
		}
	}
}
