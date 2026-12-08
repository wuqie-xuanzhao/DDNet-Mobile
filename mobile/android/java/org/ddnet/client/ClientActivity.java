package org.ddnet.client;

import android.app.AlertDialog;
import android.content.*;
import android.content.pm.ActivityInfo;
import android.os.*;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.WindowManager;
import androidx.core.graphics.Insets;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowInsetsCompat;

import org.libsdl.app.SDLActivity;
import java.nio.charset.StandardCharsets;

public class ClientActivity extends SDLActivity {

	private static final int COMMAND_RESTART_APP = SDLActivity.COMMAND_USER + 1;
	static final int RESULT_CONNECTION_FAILED = RESULT_FIRST_USER;
	static final String CONNECTION_ERROR = "session.connectionError";

	private int frameRate = 120;
	private SpectatorOverlay spectatorOverlay;
	private boolean sessionReady;
	private boolean endingSession;
	private final Handler handler = new Handler(Looper.getMainLooper());
	private final Runnable connectionTimeout = () -> {
		if(!sessionReady) {
			nativeSpectatorMenuAction(2);
			finishFailedConnection("15 秒内未能进入观战。请检查网络或服务器地址。");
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

		frameRate = Math.max(30, getIntent().getIntExtra(ClientSession.FRAME_RATE, 120));

		super.onCreate(savedInstanceState);
		getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
		if(mLayout != null) {
			ViewCompat.setOnApplyWindowInsetsListener(mLayout, (view, insets) -> {
				Insets safe = insets.getInsetsIgnoringVisibility(
					WindowInsetsCompat.Type.systemBars() | WindowInsetsCompat.Type.displayCutout());
				view.setPadding(safe.left, safe.top, safe.right, safe.bottom);
				return insets;
			});
			ViewCompat.requestApplyInsets(mLayout);
		}
		if(mSurface != null && getIntent().getStringExtra(ClientSession.SERVER) != null)
			handler.postDelayed(connectionTimeout, 15000);
		requestHighRefreshRate();
		if(mSurface != null) {
			mSurface.getHolder().addCallback(new SurfaceHolder.Callback() {
				public void surfaceCreated(SurfaceHolder holder) { requestHighRefreshRate(); }
				public void surfaceChanged(SurfaceHolder holder, int format, int width, int height) { requestHighRefreshRate(); }
				public void surfaceDestroyed(SurfaceHolder holder) {}
			});
		}
	}

	private void requestHighRefreshRate() {
		if(Build.VERSION.SDK_INT < Build.VERSION_CODES.R || mSurface == null) {
			return;
		}
		WindowManager.LayoutParams attributes = getWindow().getAttributes();
		attributes.preferredRefreshRate = frameRate;
		getWindow().setAttributes(attributes);
		Surface surface = mSurface.getHolder().getSurface();
		if(surface != null && surface.isValid()) {
			if(Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
				surface.setFrameRate(frameRate, Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE, Surface.CHANGE_FRAME_RATE_ALWAYS);
			} else {
				surface.setFrameRate(frameRate, Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE);
			}
		}
	}

	@Override
	protected void onResume() {
		super.onResume();
		requestHighRefreshRate();
	}

	private static byte[] utf8(String value) {
		return value == null ? new byte[0] : value.getBytes(StandardCharsets.UTF_8);
	}

	public static native void nativeConfigureSession(byte[] server, byte[] name, byte[] clan,
		byte[] demo, int frameRate, boolean autoSpectate, boolean hideHud,
		byte[] playerName, byte[] playerClan, int skinSource, byte[] skinUrl, boolean vsync,
		byte[] languageFile, byte[] backend, int[] gameOptions);
	public static native void nativeSpectatorMenuAction(int action);
	public static native byte[] nativeSpectatorMenuServerAddress();
	public static native boolean nativeSpectatorMenuHideHud();
	public static native boolean nativeSpectatorMenuVsync();
	public static native int nativeQuickSettings();
	public static native byte[] nativeChatHistory();
	public static native boolean nativeSendChat(byte[] message);

	@Override
	protected void main() {
		Intent request = getIntent();
		nativeConfigureSession(utf8(request.getStringExtra(ClientSession.SERVER)),
			utf8(request.getStringExtra(ClientSession.FOLLOW_NAME)), utf8(request.getStringExtra(ClientSession.FOLLOW_CLAN)),
			utf8(request.getStringExtra(ClientSession.DEMO)), frameRate,
			request.getBooleanExtra(ClientSession.AUTO_SPECTATE, true), request.getBooleanExtra(ClientSession.HIDE_HUD, false),
			utf8(request.getStringExtra(ClientSession.PLAYER_NAME)),
			utf8(request.getStringExtra(ClientSession.PLAYER_CLAN)),
			request.getIntExtra(ClientSession.SKIN_SOURCE, 0),
			utf8(request.getStringExtra(ClientSession.SKIN_URL)),
			request.getBooleanExtra(ClientSession.VSYNC, false),
			utf8(request.getStringExtra(ClientSession.LANGUAGE_FILE)),
			utf8(request.getStringExtra(ClientSession.BACKEND)),
			request.getIntArrayExtra(ClientSession.GAME_OPTIONS));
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

	private void finishFailedConnection(String message) {
		if(isFinishing() || isDestroyed() || endingSession) return;
		endingSession = true;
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
			spectatorOverlay = new SpectatorOverlay(this, mLayout, frameRate, this::closeSpectatorOverlay);
		});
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

}
