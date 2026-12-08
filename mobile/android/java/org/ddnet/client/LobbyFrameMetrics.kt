package org.ddnet.client

import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.FrameMetrics
import android.view.Window
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.util.Locale

internal class LobbyFrameMetrics(private val window: Window) : AutoCloseable {
	private val handler = Handler(Looper.getMainLooper())
	private val durations = ArrayList<Long>()
	private var startedAt = 0L
	private var tab = ""
	private var scrolling = false
	private var late = 0
	private var droppedReports = 0
	var report by mutableStateOf("Debug · 等待采样")
		private set

	private fun publish(span: Long) {
		val count = durations.size
		val p95 = durations.sorted().getOrNull((count * 95 + 99) / 100 - 1)
		val timing = p95?.let { String.format(Locale.ROOT, "P95 %.1f ms", it / 1_000_000.0) } ?: "— ms"
		val sample = if(scrolling) "滚动 ${count * 1000 / span} FPS" else "切页 $count 帧"
		report = "$tab · $sample · $timing · 超预算 $late/$count" +
			if(droppedReports > 0) " · 漏报 $droppedReports" else ""
	}
	private val publishSample = object : Runnable {
		override fun run() {
			val span = SystemClock.uptimeMillis() - startedAt
			publish(span.coerceAtLeast(1))
			if(scrolling) {
				resetSample()
				handler.postDelayed(this, 1000)
			} else {
				startedAt = 0
			}
		}
	}
	private val listener = Window.OnFrameMetricsAvailableListener { _, metrics, dropped ->
		if(startedAt == 0L) return@OnFrameMetricsAvailableListener
		val duration = metrics.getMetric(FrameMetrics.TOTAL_DURATION)
		if(duration < 0) return@OnFrameMetricsAvailableListener
		durations.add(duration)
		val budget = if(Build.VERSION.SDK_INT >= 31) metrics.getMetric(FrameMetrics.DEADLINE) else -1L
		if(duration > (budget.takeIf { it > 0 } ?: 16_666_667L)) late++
		droppedReports += dropped
	}

	init {
		window.addOnFrameMetricsAvailableListener(listener, handler)
	}

	fun startTab(label: String) {
		handler.removeCallbacks(publishSample)
		tab = label
		scrolling = false
		resetSample()
		handler.postDelayed(publishSample, 1000)
	}

	fun setServerScrolling(active: Boolean) {
		if(tab != "服务器" || scrolling == active) return
		handler.removeCallbacks(publishSample)
		if(active) {
			scrolling = true
			resetSample()
			handler.postDelayed(publishSample, 1000)
		} else {
			val span = SystemClock.uptimeMillis() - startedAt
			if(span >= 250 && durations.isNotEmpty()) publish(span)
			scrolling = false
			startedAt = 0
		}
	}

	private fun resetSample() {
		durations.clear()
		late = 0
		droppedReports = 0
		startedAt = SystemClock.uptimeMillis()
	}

	override fun close() {
		handler.removeCallbacks(publishSample)
		window.removeOnFrameMetricsAvailableListener(listener)
	}
}
