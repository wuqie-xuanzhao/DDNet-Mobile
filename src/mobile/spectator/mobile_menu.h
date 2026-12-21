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
	QM_MOBILE_MENU_ACTION_HIDE_KEYBOARD = 5,
	QM_MOBILE_MENU_ACTION_RELOAD_GAME = 9,
	QM_MOBILE_MENU_ACTION_RELOAD_ENTITIES = 10,
	QM_MOBILE_MENU_ACTION_RELOAD_HUD = 11,
	QM_MOBILE_MENU_ACTION_RELOAD_PARTICLES = 12,
	QM_MOBILE_MENU_ACTION_RELOAD_EMOTICONS = 13,
	QM_MOBILE_MENU_ACTION_RELOAD_EXTRAS = 14,
	QM_MOBILE_MENU_ACTION_RELOAD_SOUNDS = 15,
	QM_MOBILE_MENU_ACTION_RELOAD_ENTITY_BG = 16,
};

// Thread-safe: may be called from the Android UI thread. Actions are queued and
// executed by the game thread in CQmMobileSpectator::OnRender.
void QmMobileMenuEnqueueAction(int Action);
void QmMobileMenuClearActions();

// 一次取全的菜单状态：地址、服务器信息、HUD 显隐、垂直同步。
struct SQmMobileMenuSnapshot
{
	std::string m_ServerAddress;
	std::string m_ServerInfo;
	bool m_HideHud = false;
	bool m_Vsync = false;
};

// Game-thread only: 每帧把四项状态在同一把锁下一次发布。
void QmMobileMenuPublish(const SQmMobileMenuSnapshot &Snapshot);

// Thread-safe: 一次锁取全四项，壳层不再逐项读。Never touches GameClient() or Client().
SQmMobileMenuSnapshot QmMobileMenuSnapshot();

// Zero means the reload was rejected before queuing. Results: pending 0, applied 1,
// rejected -1, session ended or request superseded -2.
int64_t QmMobileRequestResourceReload(int Action);
// Request zero reads the current status without requiring a ticket.
int QmMobileResourceReloadResult(int64_t Request);
bool QmMobileCancelResourceReload(int64_t Request);
bool QmMobileBeginResourceCommit(int64_t Request);
void QmMobileResetResourceReload();
void QmMobileFinishResourceReload(int64_t Request, bool Applied);

// 三端通用横屏快捷设置（FPS/静音/聊天/禅模式/隐藏 HUD/垂直同步/准星/分数 HUD）：
// 引擎侧在游戏线程统一应用，壳层只读写位掩码。
enum EQmMobileQuickSetting
{
	QM_MOBILE_QUICK_FPS = 1 << 0,
	QM_MOBILE_QUICK_MUTE = 1 << 1,
	QM_MOBILE_QUICK_CHAT = 1 << 2,
	QM_MOBILE_QUICK_ZEN = 1 << 3,
	QM_MOBILE_QUICK_HIDE_HUD = 1 << 4,
	QM_MOBILE_QUICK_VSYNC = 1 << 5,
	QM_MOBILE_QUICK_CROSSHAIR = 1 << 6,
	QM_MOBILE_QUICK_SCORE_HUD = 1 << 7,
};
int QmMobileQuickSettingsSnapshot();
void QmMobileSetQuickSetting(int Flag, bool Enabled);
bool QmMobileZenActive();

int QmMobilePanelOpacity();
void QmMobileSetPanelOpacity(int Percent);

#if defined(CONF_PLATFORM_ANDROID)
int QmMobileDragSmooth();
void QmMobileSetDragSmooth(int Percent);
int QmMobileDragSpeed();
void QmMobileSetDragSpeed(int Percent);
int QmMobileRenderFps();
void QmMobileSetRenderFps(int Fps);
std::string QmMobileRequestPlayerTeams();
#endif

#endif
