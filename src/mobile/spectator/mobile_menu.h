#ifndef MOBILE_SPECTATOR_MOBILE_MENU_H
#define MOBILE_SPECTATOR_MOBILE_MENU_H

#include <string>

enum EQmMobileMenuAction
{
	QM_MOBILE_MENU_ACTION_TOGGLE_CONSOLE = 1,
	QM_MOBILE_MENU_ACTION_DISCONNECT = 2,
	QM_MOBILE_MENU_ACTION_TOGGLE_HIDE_HUD = 3,
	QM_MOBILE_MENU_ACTION_TOGGLE_VSYNC = 4,
	QM_MOBILE_MENU_ACTION_TOGGLE_FPS = 5,
	QM_MOBILE_MENU_ACTION_TOGGLE_MUTE = 6,
	QM_MOBILE_MENU_ACTION_TOGGLE_CHAT = 7,
	QM_MOBILE_MENU_ACTION_TOGGLE_ZEN = 8,
};

// Thread-safe: may be called from the Android UI thread. Actions are queued and
// executed by the game thread in CQmMobileSpectator::OnRender.
void QmMobileMenuEnqueueAction(int Action);
void QmMobileMenuClearActions();

// Game-thread only: refresh the state consumed by the native overlay.
void QmMobileMenuUpdateSnapshot(const char *pServerAddress, bool HideHud, bool Vsync);
void QmMobileMenuUpdateServerInfo(const char *pServerInfo);

// Thread-safe snapshots for JNI. These never touch GameClient() or Client().
bool QmMobileMenuHideHudSnapshot();
bool QmMobileMenuVsyncSnapshot();
std::string QmMobileMenuServerAddressSnapshot();
std::string QmMobileMenuServerInfoSnapshot();

#if defined(CONF_PLATFORM_ANDROID)
int QmMobileQuickSettingsSnapshot();
bool QmMobileZenActive();
int QmMobileRenderFps();
void QmMobileSetRenderFps(int Fps);
#endif

#endif
