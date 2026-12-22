package org.ddnet.client;

import android.app.AlertDialog;
import android.content.*;
import android.content.pm.ActivityInfo;
import android.os.*;
import android.view.Display;
import android.view.Surface;
import android.view.View;
import android.view.WindowManager;
import androidx.activity.result.ActivityResultRegistry;
import androidx.activity.result.ActivityResultRegistryOwner;
import androidx.activity.result.contract.ActivityResultContract;
import androidx.core.app.ActivityOptionsCompat;
import androidx.core.graphics.Insets;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowInsetsCompat;
import org.libsdl.app.SDLActivity;
import java.nio.charset.StandardCharsets;

public class ClientActivity extends SDLActivity implements ActivityResultRegistryOwner {
	static native byte[] nativePlayerTeams();

	private static final int COMMAND_RESTART_APP = SDLActivity.COMMAND_USER + 1;
	static final int RESULT_CONNECTION_FAILED = RESULT_FIRST_USER;
	static final String CONNECTION_ERROR = "session.connectionError";

	private SpectatorOverlay spectatorOverlay;
	private boolean sessionReady;
	private boolean endingSession;
	private static final long CONNECTION_IDLE_MS = 15_000L;
	private final ActivityResultRegistry activityResults = new ActivityResultRegistry() {
		@Override
		public <I, O> void onLaunch(int requestCode, ActivityResultContract<I, O> contract, I input, ActivityOptionsCompat options) {
			startActivityForResult(contract.createIntent(ClientActivity.this, input), requestCode,
				options == null ? null : options.toBundle());
		}
	};
	private final Handler handler = new Handler(Looper.getMainLooper());
	private float[] refreshRates = null;
	private float lastVotedRate = -1f;
	private Surface lastVotedSurface = null;
	private float lastWindowPreferredRate = -1f;
	// 开垂直同步、或设了渲染帧率上限时，向系统申请对应刷新率档位；
	// 两者都关则撤销申请（0），由系统按省电策略选档。浮层里改开关不需要
	// 回调这边，定时同步一次即可跟上。
	private final Runnable refreshRateVote = new Runnable() {
		@Override
		public void run() {
			updateRefreshRateVote();
			handler.postDelayed(this, 500);
		}
	};
	private final Runnable connectionTimeout = () -> {
		if(!sessionReady) {
			nativeSpectatorMenuAction(2);
			finishFailedConnection("连接或加载已停滞 15 秒。请检查网络后重试。");
		}
	};

	@Override
	protected String[] getLibraries() {
		return new String[] {
			"DDNet",
		};
	}

	@Override
	public void onCreate(Bundle savedInstanceState) {
		setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE);

		super.onCreate(savedInstanceState);
		getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
		getWindow().setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
		if(Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
			WindowManager.LayoutParams layout = getWindow().getAttributes();
			layout.layoutInDisplayCutoutMode = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R
				? WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
				: WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
			getWindow().setAttributes(layout);
		}
		if(mSurface != null && getIntent().getStringExtra(ClientSession.SERVER) != null)
			handler.postDelayed(connectionTimeout, CONNECTION_IDLE_MS);
		installWindowInsets();
	}

	private void installWindowInsets() {
		if(mSurface == null || mLayout == null) return;
		ViewCompat.setOnApplyWindowInsetsListener(mLayout, (view, insets) -> {
			publishWindowInsets(insets);
			return insets;
		});
		mSurface.addOnLayoutChangeListener((view, l, t, r, b, oldLeft, oldTop, oldRight, oldBottom) -> {
			WindowInsetsCompat insets = ViewCompat.getRootWindowInsets(mLayout);
			if(insets != null) publishWindowInsets(insets);
		});
		ViewCompat.requestApplyInsets(mLayout);
		handler.post(refreshRateVote);
	}

	// 读取设备所有显示模式的实际刷新率（60/90/120/144/165/...），避免写死档位。
	private float[] supportedRefreshRates() {
		if(refreshRates == null) {
			Display display = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R
				? getDisplay()
				: getWindowManager().getDefaultDisplay();
			java.util.TreeSet<Float> rates = new java.util.TreeSet<>();
			if(display != null) {
				for(Display.Mode mode : display.getSupportedModes()) {
					if(mode.getRefreshRate() > 0f) rates.add(mode.getRefreshRate());
				}
			}
			refreshRates = new float[rates.size()];
			int index = 0;
			for(float value : rates) refreshRates[index++] = value;
		}
		return refreshRates;
	}

	private float maxSupportedRefreshRate() {
		float[] rates = supportedRefreshRates();
		return rates.length > 0 ? rates[rates.length - 1] : 0f;
	}

	// 把期望帧率吸附到设备支持的显示模式；高于最高档时取最高档。
	private float nearestSupportedRefreshRate(float desired) {
		float[] rates = supportedRefreshRates();
		if(rates.length == 0) return desired;
		float best = rates[0];
		float bestDiff = Math.abs(best - desired);
		for(float value : rates) {
			float diff = Math.abs(value - desired);
			if(diff < bestDiff - 0.001f) {
				best = value;
				bestDiff = diff;
			}
		}
		return best;
	}

	private void updateRefreshRateVote() {
		if(mSurface == null || isFinishing() || isDestroyed()) return;
		float desired = 0f;
		int renderFps = nativeRenderFps();
		if(renderFps > 0) {
			desired = renderFps;
		} else if((nativeQuickSettings() & (1 << 5)) != 0) {
			desired = maxSupportedRefreshRate();
		}
		float rate = desired > 0f ? nearestSupportedRefreshRate(desired) : 0f;
		// 部分 OEM 只认 Window.preferredRefreshRate 投票，Surface.setFrameRate 单独调用仍停在 60Hz。
		updateWindowPreferredRefreshRate(rate);
		try {
			Surface surface = mSurface.getHolder().getSurface();
			if(Build.VERSION.SDK_INT >= Build.VERSION_CODES.R
				&& surface != null && surface.isValid() && (surface != lastVotedSurface || rate != lastVotedRate)) {
				surface.setFrameRate(rate, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT);
				lastVotedSurface = surface;
				lastVotedRate = rate;
			}
		} catch(Exception ignored) {
		}
	}

	private void publishWindowInsets(WindowInsetsCompat insets) {
		int width = mSurface.getWidth();
		int height = mSurface.getHeight();
		if(width <= 0 || height <= 0) return;
		View decor = getWindow().getDecorView();
		Insets safe = insets.getInsets(WindowInsetsCompat.Type.displayCutout()
			| WindowInsetsCompat.Type.systemBars() | WindowInsetsCompat.Type.ime());
		int[] surface = new int[2];
		int[] window = new int[2];
		mSurface.getLocationInWindow(surface);
		decor.getLocationInWindow(window);
		int x = surface[0] - window[0];
		int y = surface[1] - window[1];
		nativeSetWindowInsets(
			insetFraction(safe.left - x, width),
			insetFraction(safe.top - y, height),
			insetFraction(x + width - (decor.getWidth() - safe.right), width),
			insetFraction(y + height - (decor.getHeight() - safe.bottom), height));
	}

	private static float insetFraction(int pixels, int size) {
		return Math.max(0, Math.min(pixels, size)) / (float)size;
	}

	private static byte[] utf8(String value) {
		return value == null ? new byte[0] : value.getBytes(StandardCharsets.UTF_8);
	}

	public static native void nativeConfigureSession(byte[] server, byte[] name, byte[] clan,
		byte[] demo, boolean autoSpectate, boolean hideHud,
		byte[] playerName, byte[] playerClan, int skinSource, byte[] skinUrl, boolean vsync,
		byte[] languageFile, byte[] backend, int[] gameOptions);
	public static native void nativeSpectatorMenuAction(int action);
	public static native byte[] nativeSpectatorMenuSnapshot();
	public static native long nativeRequestResourceReload(int action);
	public static native int nativeResourceReloadResult(long request);
	public static native boolean nativeCancelResourceReload(long request);
	public static native int nativeQuickSettings();
	public static native void nativeSetQuickSetting(int flag, boolean enabled);
	public static native int nativePanelOpacity();
	public static native void nativeSetPanelOpacity(int percent);
	public static native int nativeDragSmooth();
	public static native void nativeSetDragSmooth(int percent);
	public static native int nativeDragSpeed();
	public static native void nativeSetDragSpeed(int percent);
	public static native int nativeRenderFps();
	public static native void nativeSetRenderFps(int fps);
	private static native void nativeSetWindowInsets(float left, float top, float right, float bottom);

	@Override
	protected void main() {
		Intent request = getIntent();
		nativeConfigureSession(utf8(request.getStringExtra(ClientSession.SERVER)),
			utf8(request.getStringExtra(ClientSession.FOLLOW_NAME)), utf8(request.getStringExtra(ClientSession.FOLLOW_CLAN)),
			utf8(request.getStringExtra(ClientSession.DEMO)),
			request.getBooleanExtra(ClientSession.AUTO_SPECTATE, true), request.getBooleanExtra(ClientSession.HIDE_HUD, false),
			utf8(request.getStringExtra(ClientSession.PLAYER_NAME)),
			utf8(request.getStringExtra(ClientSession.PLAYER_CLAN)),
			request.getIntExtra(ClientSession.SKIN_SOURCE, 0),
			utf8(request.getStringExtra(ClientSession.SKIN_URL)),
			request.getBooleanExtra(ClientSession.VSYNC, false),
			utf8(request.getStringExtra(ClientSession.LANGUAGE_FILE)),
			utf8(request.getStringExtra(ClientSession.BACKEND)),
			request.getIntArrayExtra(ClientSession.GAME_OPTIONS));
		nativeSetPanelOpacity(request.getIntExtra(ClientSession.PANEL_OPACITY, 70));
		super.main();
	}

	@Override
	protected boolean onUnhandledMessage(int command, Object param) {
		switch(command) {
		case COMMAND_RESTART_APP:
			restartApp();
			return true;
		}
		return false;
	}

	private void restartApp() {
		Intent restartIntent =
			Intent.makeRestartActivityTask(
				getPackageManager().getLaunchIntentForPackage(
					getPackageName()
				).getComponent()
			);
		restartIntent.setPackage(getPackageName());
		startActivity(restartIntent);
	}

	// Called from native code, see android_main.cpp
	public void finishWithMessage(byte[] utf8Message) {
		String message = new String(utf8Message, StandardCharsets.UTF_8).trim();
		runOnUiThread(() -> {
			if(!sessionReady && !message.isEmpty() && getIntent().getStringExtra(ClientSession.SERVER) != null)
				finishFailedConnection(message);
			else
				finishSession(message);
		});
	}

	public void markSessionReady() {
		runOnUiThread(() -> {
			sessionReady = true;
			handler.removeCallbacks(connectionTimeout);
		});
	}

	public void markConnectionProgress() {
		runOnUiThread(() -> {
			if(sessionReady || endingSession || isFinishing() || isDestroyed()) return;
			handler.removeCallbacks(connectionTimeout);
			handler.postDelayed(connectionTimeout, CONNECTION_IDLE_MS);
		});
	}

	private void finishFailedConnection(String message) {
		if(isFinishing() || isDestroyed() || endingSession) return;
		endingSession = true;
		handler.removeCallbacks(connectionTimeout);
		getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
		Intent retry = new Intent(getIntent());
		retry.putExtra(CONNECTION_ERROR, message);
		setResult(RESULT_CONNECTION_FAILED, retry);
		finish();
	}

	private void finishSession(String message) {
		if(isFinishing() || isDestroyed() || endingSession) return;
		endingSession = true;
		handler.removeCallbacks(connectionTimeout);
		getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
		closeSpectatorOverlay();
		if(message.isEmpty()) {
			finish();
			return;
		}
		AlertDialog dialog = new AlertDialog.Builder(this)
			.setTitle("观战已结束")
			.setMessage(message)
			.setCancelable(false)
			.setPositiveButton("返回大厅", (ignored, which) -> finish())
			.show();
		handler.postDelayed(() -> {
			if(!isFinishing() && !isDestroyed()) {
				dialog.dismiss();
				finish();
			}
		}, 8000);
	}

	@Override
	protected void onDestroy() {
		handler.removeCallbacks(refreshRateVote);
		handler.removeCallbacksAndMessages(null);
		closeSpectatorOverlay();
		super.onDestroy();
	}
	// Called from native code, see android_main.cpp
	public void showSpectatorMenu() {
		runOnUiThread(() -> {
			if(isFinishing() || isDestroyed() || endingSession || spectatorOverlay != null || mLayout == null) {
				return;
			}
			spectatorOverlay = new SpectatorOverlay(this, mLayout, this::closeSpectatorOverlay);
		});
	}

	private void updateWindowPreferredRefreshRate(float rate) {
		if(isFinishing() || isDestroyed() || rate == lastWindowPreferredRate) return;
		lastWindowPreferredRate = rate;
		WindowManager.LayoutParams layout = getWindow().getAttributes();
		layout.preferredRefreshRate = rate;
		getWindow().setAttributes(layout);
	}

	private void closeSpectatorOverlay() {
		if(spectatorOverlay == null) return;
		spectatorOverlay.close();
		spectatorOverlay = null;
		if(mSurface != null) mSurface.requestFocus();
	}

	@Override
	public void onBackPressed() {
		if(spectatorOverlay != null) spectatorOverlay.onBackPressed();
		else super.onBackPressed();
	}

	@Override
	public ActivityResultRegistry getActivityResultRegistry() {
		return activityResults;
	}

	@Override
	protected void onActivityResult(int requestCode, int resultCode, Intent data) {
		if(!activityResults.dispatchResult(requestCode, resultCode, data))
			super.onActivityResult(requestCode, resultCode, data);
	}

}
