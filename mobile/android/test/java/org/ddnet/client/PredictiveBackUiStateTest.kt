package org.ddnet.client

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PredictiveBackUiStateTest {
	@Test
	fun newGestureClearsStaleIntermediateProgress() {
		val stale = PredictiveBackUiState(progress = 0.8f, systemProgressed = true, gestureActive = true)
		val started = stale.gestureStarted()
		assertEquals(0f, started.progress)
		assertFalse(started.systemProgressed)
		assertTrue(started.gestureActive)
	}

	@Test
	fun progressScalesAndClamps() {
		assertEquals(0.75f, PredictiveBackUiState().gestureProgressed(0.5f).progress)
		assertEquals(1f, PredictiveBackUiState().gestureProgressed(0.9f).progress)
		assertEquals(0f, PredictiveBackUiState().gestureProgressed(-0.2f).progress)
	}

	@Test
	fun cancelledGestureRequestsRestoreAndClearsProgressedFlag() {
		val progressed = PredictiveBackUiState().gestureProgressed(0.5f)
		val (next, restore) = progressed.gestureCancelled()
		assertTrue(restore)
		assertFalse(next.systemProgressed)
		assertFalse(next.gestureActive)
		assertEquals(0.75f, next.progress)
	}

	@Test
	fun invokedWithPartialProgressAlwaysSettles() {
		val progressed = PredictiveBackUiState().gestureProgressed(0.4f)
		val (_, action) = progressed.invoked(now = 10_000L)
		assertEquals(BackInvokeAction.Settle, action)
		// 即使 systemProgressed 丢失，只要有残留进度也必须走提交动画而不是原地卡住。
		val stale = progressed.copy(systemProgressed = false, gestureActive = false)
		val (_, staleAction) = stale.invoked(now = 10_000L)
		assertEquals(BackInvokeAction.Settle, staleAction)
	}

	@Test
	fun invokedWithoutProgressFallsBack() {
		val (_, action) = PredictiveBackUiState().invoked(now = 10_000L)
		assertEquals(BackInvokeAction.Fallback, action)
	}

	@Test
	fun acceptedCommitArmsGuardAndBlocksDuplicate() {
		val (committed, accepted) = PredictiveBackUiState().commit(now = 1_000L) { true }
		assertTrue(accepted)
		val (_, duplicate) = committed.commit(now = 1_299L) { true }
		assertFalse(duplicate)
		// 提交动画被去重拦下时会回弹，不能把进度停在 1。
		val (_, next) = committed.invoked(now = 2_000L)
		assertEquals(BackInvokeAction.Fallback, next)
	}

	@Test
	fun rejectedCommitDoesNotArmGuard() {
		val (rejected, accepted) = PredictiveBackUiState().commit(now = 1_000L) { false }
		assertFalse(accepted)
		val (_, retried) = rejected.commit(now = 1_100L) { true }
		assertTrue(retried)
	}

	@Test
	fun invokedWithinGuardWithoutProgressIsIgnoredOnlyWhenNoResidue() {
		val (committed, _) = PredictiveBackUiState().commit(now = 1_000L) { true }
		val (_, action) = committed.invoked(now = 1_100L)
		assertEquals(BackInvokeAction.Ignore, action)
		val (_, fallback) = committed.invoked(now = 1_400L)
		assertEquals(BackInvokeAction.Fallback, fallback)
	}

	@Test
	fun stalledGestureRecoversOnlyOnce() {
		val progressed = PredictiveBackUiState().gestureProgressed(0.5f)
		val (next, restore) = progressed.stalled()
		assertTrue(restore)
		assertFalse(next.gestureActive)
		val (_, second) = next.stalled()
		assertFalse(second)
	}

	@Test
	fun restFinishesAtExactZero() {
		val resting = PredictiveBackUiState().restStarted()
		assertTrue(resting.backCancelling)
		assertEquals(0f, resting.restProgress(0.001f).rested().progress)
		assertFalse(resting.gestureActive)
		assertFalse(resting.systemProgressed)
	}

	@Test
	fun interruptedPageRestoresOnlyWhenProgressExists() {
		val (idleState, idleRestore) = PredictiveBackUiState().interrupted()
		assertFalse(idleRestore)
		assertEquals(0f, idleState.progress)
		val (_, restore) = PredictiveBackUiState(progress = 0.6f).interrupted()
		assertTrue(restore)
	}
}
