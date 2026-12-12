#ifndef MOBILE_SPECTATOR_MOBILE_MENU_H
#define MOBILE_SPECTATOR_MOBILE_MENU_H

#include <cstdint>
#include <string>

enum EQmMobileMenuAction
{
	QM_MOBILE_MENU_ACTION_TOGGLE_CONSOLE = 1,
	QM_MOBILE_MENU_ACTION_DISCONNECT = 2,
	QM_MOBILE_MENU_ACTION_TOGGLE_HIDE_HUD = 3,
	QM_MOBILE_MENU_ACTION_TOGGLE_VSYNC = 4,
	QM_MOBILE_MENU_ACTION_RELOAD_GAME = 9,
	QM_MOBILE_MENU_ACTION_RELOAD_ENTITIES = 10,
	QM_MOBILE_MENU_ACTION_RELOAD_HUD = 11,
	QM_MOBILE_MENU_ACTION_RELOAD_PARTICLES = 12,
	QM_MOBILE_MENU_ACTION_RELOAD_EMOTICONS = 13,
	QM_MOBILE_MENU_ACTION_RELOAD_EXTRAS = 14,
	QM_MOBILE_MENU_ACTION_RELOAD_SOUNDS = 15,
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
// Zero means the reload was rejected before queuing. Results: pending 0, applied 1,
// rejected -1, session ended or request superseded -2.
int64_t QmMobileRequestResourceReload(int Action);
// Request zero reads the current status without requiring a ticket.
int QmMobileResourceReloadResult(int64_t Request);
bool QmMobileCancelResourceReload(int64_t Request);
bool QmMobileBeginResourceCommit(int64_t Request);
void QmMobileResetResourceReload();
void QmMobileFinishResourceReload(int64_t Request, bool Applied);
enum EQmMobileQuickSetting
{
	QM_MOBILE_QUICK_FPS = 1 << 0,
	QM_MOBILE_QUICK_MUTE = 1 << 1,
	QM_MOBILE_QUICK_CHAT = 1 << 2,
	QM_MOBILE_QUICK_ZEN = 1 << 3,
	QM_MOBILE_QUICK_HIDE_HUD = 1 << 4,
	QM_MOBILE_QUICK_VSYNC = 1 << 5,
};
int QmMobileQuickSettingsSnapshot();
void QmMobileSetQuickSetting(int Flag, bool Enabled);
int QmMobilePanelOpacity();
void QmMobileSetPanelOpacity(int Percent);
int QmMobileDragSmooth();
void QmMobileSetDragSmooth(int Percent);
bool QmMobileZenActive();
int QmMobileRenderFps();
void QmMobileSetRenderFps(int Fps);
std::string QmMobileRequestPlayerTeams();
#endif

#endif
