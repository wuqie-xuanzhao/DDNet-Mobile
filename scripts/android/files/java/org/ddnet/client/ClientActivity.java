package org.ddnet.client;

import android.content.*;
import android.content.pm.ActivityInfo;
import android.os.*;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.WindowManager;
import android.widget.Toast;

import org.libsdl.app.SDLActivity;
import java.nio.charset.StandardCharsets;

public class ClientActivity extends SDLActivity {

	private static final int COMMAND_RESTART_APP = SDLActivity.COMMAND_USER + 1;

	private int frameRate = 120;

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
		requestHighRefreshRate();
	}

	private static byte[] utf8(String value) {
		return value == null ? new byte[0] : value.getBytes(StandardCharsets.UTF_8);
	}

	public static native void nativeConfigureSession(byte[] server, byte[] name, byte[] clan,
		byte[] demo, int frameRate, boolean autoSpectate, boolean hideHud);

	@Override
	protected void main() {
		Intent request = getIntent();
		nativeConfigureSession(utf8(request.getStringExtra(ClientSession.SERVER)),
			utf8(request.getStringExtra(ClientSession.FOLLOW_NAME)), utf8(request.getStringExtra(ClientSession.FOLLOW_CLAN)),
			utf8(request.getStringExtra(ClientSession.DEMO)), frameRate,
			request.getBooleanExtra(ClientSession.AUTO_SPECTATE, true), request.getBooleanExtra(ClientSession.HIDE_HUD, false));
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
			if(isFinishing()) {
				return;
			}
			if(utf8Message.length != 0) {
				Toast.makeText(this, new String(utf8Message, StandardCharsets.UTF_8), Toast.LENGTH_SHORT).show();
			}
			finish();
		});
	}

}
