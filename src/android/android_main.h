#ifndef ANDROID_ANDROID_MAIN_H
#define ANDROID_ANDROID_MAIN_H

#include <base/detect.h>
#if !defined(CONF_PLATFORM_ANDROID)
#error "This header should only be included when compiling for Android"
#endif

#include <string>
#include <utility>
#include <vector>

enum class EAndroidGameOption
{
	Fps = 1,
	Nameplates = 2,
	Clan = 3,
	HookGuide = 4,
	OtherTeams = 5,
	Chat = 6,
	KillFeed = 7,
	HighDetail = 8,
	AutoDemo = 9,
	AutoDemoLimit = 10,
	MainVolume = 11,
	AmbientVolume = 12,
	EffectsVolume = 13,
	UiVolume = 14,
	ShowMotd = 15,
	RenderFps = 16,
	FreeViewSmooth = 17,
};

struct CAndroidSession
{
	std::string m_Server;
	std::string m_FollowName;
	std::string m_FollowClan;
	std::string m_Demo;
	std::string m_PlayerName;
	std::string m_PlayerClan;
	std::string m_SkinUrl;
	std::string m_LanguageFile;
	// 0 = 跟随系统刷新率；不再由会话参数强制屏幕 Hz。
	int m_FrameRate = 0;
	int m_SkinSource = 0;
	bool m_AutoSpectate = true;
	bool m_HideHud = false;
	bool m_Vsync = false;
	std::string m_Backend;
	std::vector<std::pair<EAndroidGameOption, int>> m_vGameOptions;
};

const CAndroidSession &AndroidSession();

struct CAndroidWindowInsets
{
	float m_Left = 0.0f;
	float m_Top = 0.0f;
	float m_Right = 0.0f;
	float m_Bottom = 0.0f;
};

CAndroidWindowInsets AndroidWindowInsets();

/**
 * @defgroup Android Android
 *
 * Android-specific functions to interact with the ClientActivity.
 *
 * Important note: These functions may only be called from the main native thread
 * which is created by the SDLActivity (super class of ClientActivity), otherwise
 * JNI calls are not possible because the JNI environment is not attached to that
 * thread. See https://developer.android.com/training/articles/perf-jni#threads
 */

/**
 * Initializes the Android storage. Must be called on Android-systems
 * before using any of the I/O and storage functions.
 *
 * @ingroup Android
 *
 * This will change the current working directory to the app specific external
 * storage location and unpack the assets from the APK file to the `data` folder.
 * The folder `user` is created in the external storage to store the user data.
 *
 * Failure must be handled by exiting the app.
 *
 * @return `nullptr` on success, error message on failure.
 */
const char *InitAndroid();

/**
 * Sends an intent to the Android system to restart the app.
 *
 * @ingroup Android
 *
 * This will restart the main activity in a new task. The current process
 * must immediately terminate after this function is called.
 */
void RestartAndroidApp();

/**
 * Closes the game activity and returns to the lobby.
 *
 * @ingroup Android
 *
 * @param pReason Short message shown to the user before the activity closes.
 */
void FinishAndroidApp(const char *pReason);
void QmAndroidMarkSessionReady();
void QmAndroidMarkConnectionProgress();

/**
 * Shows the native in-game spectator menu overlay.
 *
 * @ingroup Android
 *
 * Must be called from the main native thread. The overlay is started on the
 * Android UI thread by ClientActivity.showSpectatorMenu().
 */
void QmAndroidShowSpectatorMenu();

#endif // ANDROID_ANDROID_MAIN_H
