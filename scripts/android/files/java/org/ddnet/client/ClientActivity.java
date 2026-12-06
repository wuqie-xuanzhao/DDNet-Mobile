package org.ddnet.client;

import android.app.NativeActivity;
import android.content.*;
import android.content.pm.ActivityInfo;
import android.os.*;
import android.view.Surface;
import android.view.WindowManager;

import androidx.core.content.ContextCompat;

import org.libsdl.app.SDLActivity;

public class ClientActivity extends SDLActivity {

	private static final int COMMAND_RESTART_APP = SDLActivity.COMMAND_USER + 1;

	private String[] launchArguments = new String[0];

	private final Object serverServiceMonitor = new Object();
	private Messenger serverServiceMessenger = null;
	private final ServiceConnection serverServiceConnection = new ServiceConnection() {
		@Override
		public void onServiceConnected(ComponentName name, IBinder service) {
			synchronized(serverServiceMonitor) {
				serverServiceMessenger = new Messenger(service);
			}
		}

		@Override
		public void onServiceDisconnected(ComponentName name) {
			synchronized(serverServiceMonitor) {
				serverServiceMessenger = null;
			}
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

		Intent intent = getIntent();
		if(intent != null) {
			String connectCommand = intent.getStringExtra("connect-command");
			if(connectCommand != null && !connectCommand.isEmpty()) {
				launchArguments = appendArgument(launchArguments, connectCommand);
			}
			String[] extraCommands = intent.getStringArrayExtra("extra-commands");
			if(extraCommands != null) {
				for(String command : extraCommands) {
					if(command != null && !command.isEmpty()) {
						launchArguments = appendArgument(launchArguments, command);
					}
				}
			}
			String gfxBackend = intent.getStringExtra("gfx-backend");
			if(gfxBackend != null) {
				if(gfxBackend.equals("Vulkan")) {
					launchArguments = appendArgument(launchArguments, "gfx_backend Vulkan");
				} else if(gfxBackend.equals("GLES")) {
					launchArguments = appendArgument(launchArguments, "gfx_backend GLES");
				}
			}
		}

		super.onCreate(savedInstanceState);
		requestHighRefreshRate();
		if(mSurface != null) {
			mSurface.postDelayed(this::requestHighRefreshRate, 1500);
			mSurface.postDelayed(this::requestHighRefreshRate, 4000);
			mSurface.postDelayed(this::requestHighRefreshRate, 8000);
		}
	}

	private void requestHighRefreshRate() {
		if(Build.VERSION.SDK_INT < Build.VERSION_CODES.R || mSurface == null) {
			return;
		}
		WindowManager.LayoutParams attributes = getWindow().getAttributes();
		attributes.preferredRefreshRate = 120.0f;
		getWindow().setAttributes(attributes);
		Surface surface = mSurface.getHolder().getSurface();
		if(surface != null && surface.isValid()) {
			if(Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
				surface.setFrameRate(120.0f, Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE, Surface.CHANGE_FRAME_RATE_ALWAYS);
			} else {
				surface.setFrameRate(120.0f, Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE);
			}
		}
	}

	@Override
	protected void onResume() {
		super.onResume();
		requestHighRefreshRate();
	}

	private static String[] appendArgument(String[] arguments, String argument) {
		String[] newArguments = new String[arguments.length + 1];
		System.arraycopy(arguments, 0, newArguments, 0, arguments.length);
		newArguments[arguments.length] = argument;
		return newArguments;
	}

	@Override
	protected void onDestroy() {
		super.onDestroy();
		synchronized(serverServiceMonitor) {
			if(serverServiceMessenger != null) {
				unbindService(serverServiceConnection);
			}
		}
	}

	@Override
	protected String[] getArguments() {
		return launchArguments;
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
	public void startServer(String[] arguments) {
		synchronized(serverServiceMonitor) {
			if(serverServiceMessenger != null) {
				return;
			}
			Intent startIntent = ServerService.createStartIntent(this, arguments);
			ContextCompat.startForegroundService(this, startIntent);
			bindService(startIntent, serverServiceConnection, 0);
		}
	}

	// Called from native code, see android_main.cpp
	public void executeCommand(String command) {
		synchronized(serverServiceMonitor) {
			if(serverServiceMessenger == null) {
				return;
			}
			try {
				serverServiceMessenger.send(ServerService.createExecuteCommandMessage(command));
			} catch (RemoteException e) {
				// Connection broken
				unbindService(serverServiceConnection);
			}
		}
	}

	// Called from native code, see android_main.cpp
	public boolean isServerRunning() {
		synchronized(serverServiceMonitor) {
			return serverServiceMessenger != null;
		}
	}
}
