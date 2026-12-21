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
	private val handler = Handler(Looper.getMainLooper())
	private val durations = ArrayList<Long>()
	private var startedAt = 0L
	private var lastFrameAt = 0L
	private var activeIntervalNanos = 0L
	private var activeIntervalCount = 0
	private var tab = ""
	private var scrolling = false
	private var late = 0
	private var droppedReports = 0
	private var enabled = false
	private var attached = false
	@Suppress("DEPRECATION")
	private val budgetNanos = run {
		val rate = window.context.getSystemService(WindowManager::class.java)
			?.defaultDisplay?.refreshRate?.takeIf { it > 1f } ?: 60f
		(1_000_000_000.0 / rate).toLong()
	}
	var report by mutableStateOf("Debug · 等待采样")
		private set

	private fun publish() {
		val count = durations.size
		val p95 = durations.sorted().getOrNull((count * 95 + 99) / 100 - 1)
		val timing = p95?.let { String.format(Locale.ROOT, "P95 %.1f ms", it / 1_000_000.0) } ?: "— ms"
		// 只统计连续绘制帧之间的间隔；切页动画结束后的空闲间隙不计入 FPS。
		val fps = if(activeIntervalNanos > 0 && activeIntervalCount > 0) {
			((activeIntervalCount * 1_000_000_000.0 / activeIntervalNanos).roundToInt())
		} else null
		val fpsText = fps?.let { "$it FPS" } ?: "— FPS"
		val sample = if(scrolling) "滚动 $fpsText" else "切页 $count 帧 · $fpsText"
		report = "$tab · $sample · $timing · 超预算 $late/$count" +
			if(droppedReports > 0) " · 漏报 $droppedReports" else ""
	}
	private val publishSample = object : Runnable {
		override fun run() {
			publish()
			if(scrolling) {
				resetSample()
				handler.postDelayed(this, 1000)
			} else {
				startedAt = 0
			}
		}
	}
	private val listener = Window.OnFrameMetricsAvailableListener { _, metrics, dropped ->
		if(!enabled || startedAt == 0L) return@OnFrameMetricsAvailableListener
		val duration = metrics.getMetric(FrameMetrics.TOTAL_DURATION)
		if(duration < 0) return@OnFrameMetricsAvailableListener
		val vsync = if(Build.VERSION.SDK_INT >= 34) metrics.getMetric(FrameMetrics.VSYNC_TIMESTAMP) else -1L
		val now = if(vsync > 0) vsync else System.nanoTime()
		if(lastFrameAt != 0L) {
			val gap = now - lastFrameAt
			if(gap in 1..100_000_000L) {
				activeIntervalNanos += gap
				activeIntervalCount++
			}
		}
		lastFrameAt = now
		durations.add(duration)
		if(duration > budgetNanos) late++
		droppedReports += dropped
	}

	fun setEnabled(active: Boolean) {
		if(active == enabled) return
		enabled = active
		handler.removeCallbacks(publishSample)
		if(active) {
			if(!attached) {
				window.addOnFrameMetricsAvailableListener(listener, handler)
				attached = true
			}
			if(tab.isNotEmpty()) startTab(tab) else report = "Debug · 等待采样"
		} else {
			if(attached) {
				window.removeOnFrameMetricsAvailableListener(listener)
				attached = false
			}
			scrolling = false
			startedAt = 0
			durations.clear()
			late = 0
			droppedReports = 0
			lastFrameAt = 0
			activeIntervalNanos = 0
			activeIntervalCount = 0
		}
	}

	fun startTab(label: String) {
		handler.removeCallbacks(publishSample)
		tab = label
		scrolling = false
		if(!enabled) return
		resetSample()
		handler.postDelayed(publishSample, 1000)
	}

	fun setServerScrolling(active: Boolean) {
		if(!enabled || tab != "服务器" || scrolling == active) return
		handler.removeCallbacks(publishSample)
		if(active) {
			scrolling = true
			resetSample()
			handler.postDelayed(publishSample, 1000)
		} else {
			val span = SystemClock.uptimeMillis() - startedAt
			if(span >= 250 && durations.isNotEmpty()) publish()
			scrolling = false
			startedAt = 0
		}
	}

	private fun resetSample() {
		durations.clear()
		late = 0
		droppedReports = 0
		lastFrameAt = 0
		activeIntervalNanos = 0
		activeIntervalCount = 0
		startedAt = SystemClock.uptimeMillis()
	}

	override fun close() {
		enabled = false
		handler.removeCallbacks(publishSample)
		if(attached) {
			window.removeOnFrameMetricsAvailableListener(listener)
			attached = false
		}
	}
}
