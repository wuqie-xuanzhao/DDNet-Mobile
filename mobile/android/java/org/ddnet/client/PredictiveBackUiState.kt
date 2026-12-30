package org.ddnet.client

/**
 * 返回张力的动作结果，由 Compose 层执行对应的动画或导航。
 */
internal enum class BackInvokeAction {
	Settle,
	Fallback,
	Ignore,
}

/**
 * 预测式返回手势的纯状态。所有进度与取消/提交标记集中在这里，
 * 避免页面停在一个孤立的中间进度上留下半透明残影。
 */
internal data class PredictiveBackUiState(
	val progress: Float = 0f,
	val backCancelling: Boolean = false,
	val systemProgressed: Boolean = false,
	val gestureActive: Boolean = false,
	val commitGuardUntil: Long = 0L,
) {
	/** 新一次系统返回手势开始：从 0 起算，并清掉上一次可能残留的中间进度。 */
	fun gestureStarted(): PredictiveBackUiState = copy(
		progress = 0f,
		backCancelling = false,
		systemProgressed = false,
		gestureActive = true,
	)

	fun gestureProgressed(systemProgress: Float): PredictiveBackUiState = copy(
		// 系统进度略放大到 1.5 倍；完成约需 0.67 屏宽。
		progress = (systemProgress * 1.5f).coerceIn(0f, 1f),
		backCancelling = false,
		systemProgressed = true,
		gestureActive = true,
	)

	fun gestureDragged(fraction: Float): PredictiveBackUiState = copy(
		progress = fraction.coerceIn(0f, 1f),
		backCancelling = false,
		systemProgressed = true,
		gestureActive = true,
	)

	/** 取消手势：返回是否需要回弹。 */
	fun gestureCancelled(): Pair<PredictiveBackUiState, Boolean> {
		val restore = systemProgressed || progress > 0f
		return copy(systemProgressed = false, gestureActive = false) to restore
	}

	/** 系统手势或返回键触发提交时的动作。 */
	fun invoked(now: Long): Pair<PredictiveBackUiState, BackInvokeAction> {
		val settled = copy(gestureActive = false)
		return when {
			// 只要还有进度就继续走提交，不能因 systemProgressed 丢失而直接忽略，
			// 否则进度会永久停在中间。
			systemProgressed || progress > 0f ->
				copy(gestureActive = false, backCancelling = false) to BackInvokeAction.Settle
			now >= commitGuardUntil -> settled to BackInvokeAction.Fallback
			else -> settled to BackInvokeAction.Ignore
		}
	}

	fun settleProgress(value: Float): PredictiveBackUiState =
		copy(progress = value, backCancelling = false, gestureActive = false)

	fun settled(): PredictiveBackUiState =
		copy(progress = 1f, backCancelling = false, gestureActive = false)

	/**
	 * 记录一次提交结果。只有被接受才写入去重窗口，拒绝后立即允许下一次返回。
	 * 去重窗口内的重复提交返回 false，让调用方回弹而不是停在进度 1。
	 */
	fun commit(now: Long, invoke: () -> Boolean): Pair<PredictiveBackUiState, Boolean> {
		if(now < commitGuardUntil) return this to false
		val accepted = invoke()
		val next = if(accepted) copy(commitGuardUntil = now + COMMIT_GUARD_MILLIS) else this
		return next to accepted
	}

	fun restStarted(): PredictiveBackUiState = copy(
		backCancelling = true,
		systemProgressed = false,
		gestureActive = false,
	)

	fun restProgress(value: Float): PredictiveBackUiState = copy(progress = value)

	fun rested(): PredictiveBackUiState = copy(progress = 0f)

	/** 页面被禁用或返回被打断：返回是否需要回弹。 */
	fun interrupted(): Pair<PredictiveBackUiState, Boolean> {
		val restore = progress > 0f
		return copy(systemProgressed = false, gestureActive = false) to restore
	}

	/** 兜底：手势结束回调丢失且不再有进度事件时，允许回弹恢复。 */
	fun stalled(): Pair<PredictiveBackUiState, Boolean> {
		if(!gestureActive) return this to false
		val restore = progress > 0f
		return copy(systemProgressed = false, gestureActive = false) to restore
	}

	companion object {
		const val COMMIT_GUARD_MILLIS = 300L
		const val GESTURE_STALL_TIMEOUT_MILLIS = 4000L
	}
}
