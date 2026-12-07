package org.ddnet.client;

import android.app.AlertDialog;
import android.content.*;
import android.content.pm.ActivityInfo;
import android.os.*;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.WindowManager;

import org.libsdl.app.SDLActivity;
import java.nio.charset.StandardCharsets;

public class ClientActivity extends SDLActivity {

	private static final int COMMAND_RESTART_APP = SDLActivity.COMMAND_USER + 1;
	private static final int REQUEST_SPECTATOR_MENU = 0x5150;

	private int frameRate = 120;
	private boolean spectatorMenuVisible = false;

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
		spectatorMenuVisible = false;
		requestHighRefreshRate();
	}

	private static byte[] utf8(String value) {
		return value == null ? new byte[0] : value.getBytes(StandardCharsets.UTF_8);
	}

	public static native void nativeConfigureSession(byte[] server, byte[] name, byte[] clan,
		byte[] demo, int frameRate, boolean autoSpectate, boolean hideHud,
		byte[] playerName, byte[] playerClan, int skinSource, byte[] skinUrl, boolean vsync,
		byte[] languageFile);
	public static native void nativeSpectatorMenuAction(int action);
	public static native byte[] nativeSpectatorMenuServerAddress();
	public static native boolean nativeSpectatorMenuHideHud();
	public static native boolean nativeSpectatorMenuVsync();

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
			utf8(request.getStringExtra(ClientSession.LANGUAGE_FILE)));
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
		runOnUiThread(() -> {
			if(isFinishing() || isDestroyed()) {
				return;
			}
			String message = utf8Message.length != 0
				? new String(utf8Message, StandardCharsets.UTF_8).trim()
				: "";
			if(message.isEmpty()) {
				finish();
				return;
			}

			AlertDialog dialog = new AlertDialog.Builder(this)
				.setTitle("观战已结束")
				.setMessage("断开原因：" + message + "\n\n即将返回大厅，也可以立即返回。")
				.setCancelable(false)
				.setPositiveButton("返回大厅", (ignored, which) -> finish())
				.create();
			dialog.show();
			new Handler(Looper.getMainLooper()).postDelayed(() -> {
				if(!isFinishing() && !isDestroyed()) {
					dialog.dismiss();
					finish();
				}
			}, 8000);
		});
	}

	// Called from native code, see android_main.cpp
	public void showSpectatorMenu() {
		runOnUiThread(() -> {
			if(isFinishing() || isDestroyed() || spectatorMenuVisible) {
				return;
			}
			spectatorMenuVisible = true;
			Intent intent = new Intent(this, SpectatorMenuActivity.class);
			intent.putExtra(ClientSession.FRAME_RATE, frameRate);
			startActivityForResult(intent, REQUEST_SPECTATOR_MENU);
		});
	}

	@Override
	protected void onActivityResult(int requestCode, int resultCode, Intent data) {
		super.onActivityResult(requestCode, resultCode, data);
		if(requestCode == REQUEST_SPECTATOR_MENU) {
			spectatorMenuVisible = false;
		}
	}

}
