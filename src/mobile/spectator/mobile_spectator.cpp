#include "mobile_spectator.h"

#include "mobile_back.h"
#include "mobile_demo.h"
#include "mobile_menu.h"
#include "mobile_spectator_ui.h"
#include "mobile_status.h"
#include "mobile_touch_rules.h"
#include "mobile_vote_bar.h"

#include <base/str.h>
#include <base/time.h>

#if defined(CONF_PLATFORM_ANDROID)
#include <android/android_main.h>
#elif defined(CONF_PLATFORM_HARMONYOS)
#include <harmonyos/session.h>
#elif defined(CONF_PLATFORM_IOS)
#include <ios/ios_main.h>
#endif

#include <engine/client.h>
#include <engine/console.h>
#include <engine/demo.h>
#include <engine/graphics.h>
#include <engine/image.h>
#include <engine/shared/config.h>
#include <engine/shared/datafile.h>
#include <engine/shared/serverinfo.h>
#include <engine/storage.h>
#include <engine/textrender.h>

#include <game/client/gameclient.h>
#include <game/localization.h>

#include <atomic>
#include <cmath>
#include <deque>
#include <iterator>
#include <limits>
#include <mutex>
#include <string>
#include <utility>

using namespace qm_mobile_spectator;
using namespace qm_mobile_spectator_ui;

namespace
{
	constexpr size_t QM_MOBILE_MENU_MAX_PENDING_ACTIONS = 16;

	std::mutex s_MobileMenuMutex;
	std::deque<int> s_MobileMenuActions;
	bool s_MobileMenuHideHud = false;
	bool s_MobileMenuVsync = false;
	std::string s_MobileMenuServerAddress;
	std::string s_MobileMenuServerInfo;
	int64_t s_ResourceRequest = 0;
	int s_ResourceAction = 0;
	int s_ResourceResult = -2;
	bool s_ResourceCommitting = false;
#if defined(CONF_PLATFORM_ANDROID)
	int s_RenderFps = 0;
	std::optional<int> s_PendingRenderFps;
	int s_DragSmooth = 60;
	std::optional<int> s_PendingDragSmooth;
	int s_DragSpeed = 100;
	std::optional<int> s_PendingDragSpeed;
	std::atomic<bool> s_PlayerTeamsRequested{false};
	std::string s_PlayerTeams;
#endif
	// 三端通用：快捷设置位掩码与禅模式状态（引擎游戏线程应用）。
	int s_QuickSettings = 0;
	int s_PendingQuickMask = 0;
	int s_PendingQuickValues = 0;
	bool s_Zen = false;
	int s_VolumeBeforeMute = 30;
	// 三端通用：记分板/观战面板不透明度（30..100）。
	int s_PanelOpacity = 70;
	std::optional<int> s_PendingPanelOpacity;

	std::mutex s_MobileDemoMutex;
	std::deque<std::pair<int, float>> s_MobileDemoActions;
	SQmMobileDemoSnapshot s_MobileDemoSnapshot;

	std::mutex s_MobileStatusMutex;
	SQmMobileGameStatus s_MobileGameStatus;

	bool IsMenuActionValid(int Action)
	{
		return Action == QM_MOBILE_MENU_ACTION_TOGGLE_CONSOLE ||
		       Action == QM_MOBILE_MENU_ACTION_DISCONNECT ||
		       Action == QM_MOBILE_MENU_ACTION_TOGGLE_HIDE_HUD ||
		       Action == QM_MOBILE_MENU_ACTION_TOGGLE_VSYNC ||
		       Action == QM_MOBILE_MENU_ACTION_HIDE_KEYBOARD;
	}

	bool IsDemoActionValid(int Action)
	{
		return Action == QM_MOBILE_DEMO_ACTION_TOGGLE_PAUSE ||
		       Action == QM_MOBILE_DEMO_ACTION_SEEK_PERCENT ||
		       Action == QM_MOBILE_DEMO_ACTION_ADJUST_SPEED ||
		       Action == QM_MOBILE_DEMO_ACTION_CLOSE;
	}

}

int64_t QmMobileRequestResourceReload(int Action)
{
	if(Action < QM_MOBILE_MENU_ACTION_RELOAD_GAME || Action > QM_MOBILE_MENU_ACTION_RELOAD_ENTITY_BG)
		return 0;
	const std::lock_guard Lock(s_MobileMenuMutex);
	if(s_ResourceResult == 0)
		return 0;
	s_ResourceAction = Action;
	s_ResourceResult = 0;
	s_ResourceCommitting = false;
	return ++s_ResourceRequest;
}

int QmMobileResourceReloadResult(int64_t Request)
{
	const std::lock_guard Lock(s_MobileMenuMutex);
	return Request == 0 || Request == s_ResourceRequest ? s_ResourceResult : -2;
}

bool QmMobileCancelResourceReload(int64_t Request)
{
	const std::lock_guard Lock(s_MobileMenuMutex);
	if(Request != s_ResourceRequest || s_ResourceResult != 0 || s_ResourceCommitting)
		return false;
	s_ResourceAction = 0;
	s_ResourceResult = -1;
	return true;
}

bool QmMobileBeginResourceCommit(int64_t Request)
{
	const std::lock_guard Lock(s_MobileMenuMutex);
	if(Request != s_ResourceRequest || s_ResourceResult != 0 || s_ResourceCommitting)
		return false;
	s_ResourceCommitting = true;
	return true;
}

void QmMobileResetResourceReload()
{
	const std::lock_guard Lock(s_MobileMenuMutex);
	if(s_ResourceResult == 0 && !s_ResourceCommitting)
	{
		s_ResourceAction = 0;
		s_ResourceResult = -1;
	}
}

void QmMobileFinishResourceReload(int64_t Request, bool Applied)
{
	const std::lock_guard Lock(s_MobileMenuMutex);
	if(Request == s_ResourceRequest && s_ResourceResult == 0)
		s_ResourceResult = Applied ? 1 : -1;
}

#if defined(CONF_PLATFORM_ANDROID)
std::string QmMobileRequestPlayerTeams()
{
	s_PlayerTeamsRequested.store(true);
	const std::lock_guard Lock(s_MobileMenuMutex);
	return s_PlayerTeams;
}
#endif

void QmMobileMenuEnqueueAction(int Action)
{
	if(!IsMenuActionValid(Action))
		return;
	std::lock_guard<std::mutex> Lock(s_MobileMenuMutex);
	if(s_MobileMenuActions.size() < QM_MOBILE_MENU_MAX_PENDING_ACTIONS)
		s_MobileMenuActions.push_back(Action);
}

void QmMobileMenuClearActions()
{
	std::lock_guard<std::mutex> Lock(s_MobileMenuMutex);
	s_MobileMenuActions.clear();
	s_PendingQuickMask = 0;
	s_PendingQuickValues = 0;
	s_PendingPanelOpacity.reset();
	s_ResourceAction = 0;
	if(s_ResourceResult == 0)
		s_ResourceResult = -2;
#if defined(CONF_PLATFORM_ANDROID)
	s_PendingRenderFps.reset();
	s_PendingDragSmooth.reset();
	s_PendingDragSpeed.reset();
#endif
}

void QmMobileMenuPublish(const SQmMobileMenuSnapshot &Snapshot)
{
	std::lock_guard<std::mutex> Lock(s_MobileMenuMutex);
	s_MobileMenuHideHud = Snapshot.m_HideHud;
	s_MobileMenuVsync = Snapshot.m_Vsync;
	s_MobileMenuServerAddress = Snapshot.m_ServerAddress;
	s_MobileMenuServerInfo = Snapshot.m_ServerInfo;
}

SQmMobileMenuSnapshot QmMobileMenuSnapshot()
{
	std::lock_guard<std::mutex> Lock(s_MobileMenuMutex);
	SQmMobileMenuSnapshot Snapshot;
	Snapshot.m_ServerAddress = s_MobileMenuServerAddress;
	Snapshot.m_ServerInfo = s_MobileMenuServerInfo;
	Snapshot.m_HideHud = s_MobileMenuHideHud;
	Snapshot.m_Vsync = s_MobileMenuVsync;
	return Snapshot;
}

void QmMobileDemoEnqueueAction(int Action, float Value)
{
	if(!IsDemoActionValid(Action))
		return;
	std::lock_guard<std::mutex> Lock(s_MobileDemoMutex);
	if(s_MobileDemoActions.size() < QM_MOBILE_MENU_MAX_PENDING_ACTIONS)
		s_MobileDemoActions.emplace_back(Action, Value);
}

void QmMobileDemoClearActions()
{
	std::lock_guard<std::mutex> Lock(s_MobileDemoMutex);
	s_MobileDemoActions.clear();
}

void QmMobileDemoUpdateSnapshot(const SQmMobileDemoSnapshot &Snapshot)
{
	std::lock_guard<std::mutex> Lock(s_MobileDemoMutex);
	s_MobileDemoSnapshot = Snapshot;
}

SQmMobileDemoSnapshot QmMobileDemoSnapshot()
{
	std::lock_guard<std::mutex> Lock(s_MobileDemoMutex);
	return s_MobileDemoSnapshot;
}

void QmMobileGameStatusUpdate(const SQmMobileGameStatus &Status)
{
	std::lock_guard<std::mutex> Lock(s_MobileStatusMutex);
	s_MobileGameStatus = Status;
}

SQmMobileGameStatus QmMobileGameStatusSnapshot()
{
	std::lock_guard<std::mutex> Lock(s_MobileStatusMutex);
	return s_MobileGameStatus;
}

// 移动端 HUD 与返回栈只请求原生菜单，不直接操作 CMenus。
void QmMobileRequestMenu()
{
#if defined(CONF_PLATFORM_ANDROID)
	QmAndroidShowSpectatorMenu();
#elif defined(CONF_PLATFORM_HARMONYOS)
	QmHarmonyShowSpectatorMenu();
#elif defined(CONF_PLATFORM_IOS)
	QmIosShowSpectatorMenu();
#endif
}

void CQmMobileSpectator::ProcessMenuActions()
{
	std::deque<int> Actions;
	{
		std::lock_guard<std::mutex> Lock(s_MobileMenuMutex);
		Actions.swap(s_MobileMenuActions);
	}

	for(const int Action : Actions)
	{
		const bool InGame = Client()->State() == IClient::STATE_ONLINE || Client()->State() == IClient::STATE_DEMOPLAYBACK;
		if(Action == QM_MOBILE_MENU_ACTION_DISCONNECT)
		{
			const int State = Client()->State();
			if(State != IClient::STATE_OFFLINE && State < IClient::STATE_QUITTING)
				Client()->Disconnect();
			continue;
		}
		if(!InGame)
			continue;

		if(Action == QM_MOBILE_MENU_ACTION_HIDE_KEYBOARD)
		{
			if(GameClient()->m_Chat.IsActive() && Graphics()->IsScreenKeyboardShown())
				Input()->StopTextInput();
		}
		else if(Action == QM_MOBILE_MENU_ACTION_TOGGLE_CONSOLE)
		{
			GameClient()->m_GameConsole.Toggle(CGameConsole::CONSOLETYPE_LOCAL);
		}
		else if(Action == QM_MOBILE_MENU_ACTION_TOGGLE_HIDE_HUD)
		{
			Console()->ExecuteLine(
				g_Config.m_ClSpectateHideTouchControls ? "cl_spectate_hide_touch_controls 0" : "cl_spectate_hide_touch_controls 1",
				IConsole::CLIENT_ID_UNSPECIFIED);
		}
		else if(Action == QM_MOBILE_MENU_ACTION_TOGGLE_VSYNC)
		{
			Console()->ExecuteLine(g_Config.m_GfxVsync ? "gfx_vsync 0" : "gfx_vsync 1", IConsole::CLIENT_ID_UNSPECIFIED);
		}
	}
	int Mask;
	int Values;
	std::optional<int> PanelOpacity;
#if defined(CONF_PLATFORM_ANDROID)
	std::optional<int> Fps;
	std::optional<int> DragSmooth;
	std::optional<int> DragSpeed;
#endif
	{
		const std::lock_guard Lock(s_MobileMenuMutex);
		Mask = std::exchange(s_PendingQuickMask, 0);
		Values = std::exchange(s_PendingQuickValues, 0);
		PanelOpacity = std::exchange(s_PendingPanelOpacity, std::nullopt);
#if defined(CONF_PLATFORM_ANDROID)
		Fps = std::exchange(s_PendingRenderFps, std::nullopt);
		DragSmooth = std::exchange(s_PendingDragSmooth, std::nullopt);
		DragSpeed = std::exchange(s_PendingDragSpeed, std::nullopt);
#endif
	}
	if(Client()->State() == IClient::STATE_ONLINE || Client()->State() == IClient::STATE_DEMOPLAYBACK)
	{
		if(Mask & QM_MOBILE_QUICK_FPS)
			g_Config.m_ClShowfps = (Values & QM_MOBILE_QUICK_FPS) != 0;
		if(Mask & QM_MOBILE_QUICK_MUTE)
		{
			if((Values & QM_MOBILE_QUICK_MUTE) && g_Config.m_SndVolume > 0)
			{
				s_VolumeBeforeMute = g_Config.m_SndVolume;
				g_Config.m_SndVolume = 0;
			}
			else if(!(Values & QM_MOBILE_QUICK_MUTE) && g_Config.m_SndVolume == 0)
				g_Config.m_SndVolume = s_VolumeBeforeMute;
		}
		if(Mask & QM_MOBILE_QUICK_CHAT)
			g_Config.m_ClShowChat = (Values & QM_MOBILE_QUICK_CHAT) != 0;
		if(Mask & QM_MOBILE_QUICK_ZEN)
			s_Zen = (Values & QM_MOBILE_QUICK_ZEN) != 0;
		if(Mask & QM_MOBILE_QUICK_HIDE_HUD)
			Console()->ExecuteLine(Values & QM_MOBILE_QUICK_HIDE_HUD ? "cl_spectate_hide_touch_controls 1" : "cl_spectate_hide_touch_controls 0", IConsole::CLIENT_ID_UNSPECIFIED);
		if(Mask & QM_MOBILE_QUICK_CROSSHAIR)
			g_Config.m_ClSpectateShowCenterCrosshair = (Values & QM_MOBILE_QUICK_CROSSHAIR) != 0;
		if(Mask & QM_MOBILE_QUICK_SCORE_HUD)
			g_Config.m_ClShowhudScore = (Values & QM_MOBILE_QUICK_SCORE_HUD) != 0;
		if(Mask & QM_MOBILE_QUICK_VSYNC)
			Console()->ExecuteLine(Values & QM_MOBILE_QUICK_VSYNC ? "gfx_vsync 1" : "gfx_vsync 0", IConsole::CLIENT_ID_UNSPECIFIED);
#if defined(CONF_PLATFORM_ANDROID)
		if(Fps)
			g_Config.m_GfxRefreshRate = *Fps;
#endif
	}
	// 面板不透明度只影响绘制，离线时也要应用，避免开局前设置被丢弃。
	if(PanelOpacity)
		g_Config.m_QmPanelOpacity = *PanelOpacity;
#if defined(CONF_PLATFORM_ANDROID)
	// 拖拽平滑只影响触控，离线时也要应用，避免开局前设置被丢弃。
	if(DragSmooth)
		g_Config.m_QmMobileDragSmooth = *DragSmooth;
	if(DragSpeed)
		g_Config.m_QmMobileDragSpeed = *DragSpeed;
#endif
	const std::lock_guard Lock(s_MobileMenuMutex);
	s_PanelOpacity = g_Config.m_QmPanelOpacity;
#if defined(CONF_PLATFORM_ANDROID)
	s_RenderFps = g_Config.m_GfxRefreshRate;
	s_DragSmooth = g_Config.m_QmMobileDragSmooth;
	s_DragSpeed = g_Config.m_QmMobileDragSpeed;
#endif
	s_QuickSettings = (g_Config.m_ClShowfps ? QM_MOBILE_QUICK_FPS : 0) |
			  (g_Config.m_SndVolume == 0 ? QM_MOBILE_QUICK_MUTE : 0) |
			  (g_Config.m_ClShowChat ? QM_MOBILE_QUICK_CHAT : 0) |
			  (s_Zen ? QM_MOBILE_QUICK_ZEN : 0) |
			  (g_Config.m_ClSpectateHideTouchControls ? QM_MOBILE_QUICK_HIDE_HUD : 0) |
			  (g_Config.m_GfxVsync ? QM_MOBILE_QUICK_VSYNC : 0) |
			  (g_Config.m_ClSpectateShowCenterCrosshair ? QM_MOBILE_QUICK_CROSSHAIR : 0) |
			  (g_Config.m_ClShowhudScore ? QM_MOBILE_QUICK_SCORE_HUD : 0);
}

int QmMobileQuickSettingsSnapshot()
{
	std::lock_guard<std::mutex> Lock(s_MobileMenuMutex);
	return s_QuickSettings;
}

void QmMobileSetQuickSetting(int Flag, bool Enabled)
{
	if(Flag < QM_MOBILE_QUICK_FPS || Flag > QM_MOBILE_QUICK_SCORE_HUD || (Flag & (Flag - 1)) != 0)
		return;
	const std::lock_guard Lock(s_MobileMenuMutex);
	s_PendingQuickMask |= Flag;
	s_PendingQuickValues = (s_PendingQuickValues & ~Flag) | (Enabled ? Flag : 0);
}

bool QmMobileZenActive()
{
	return s_Zen;
}

// 禅模式只留一个菜单入口：其余 HUD/摇杆在绘制与命中两处统一压掉。
void CQmMobileSpectator::RenderZenMenu(const vec2 &Screen)
{
	Graphics()->MapScreenToSize(Screen.x, Screen.y);
	const CUIRect Menu = SafeControlLayout(Screen, Client()->State() == IClient::STATE_DEMOPLAYBACK).m_aButtons[MENU];
	DrawButtonSurface(Menu, ColorRGBA(0.0f, 0.0f, 0.0f, 0.18f), 12.0f);
	RenderIcon("\xEE\x89\xB0", Menu, 18.0f, SLabelProperties{});
}

int QmMobilePanelOpacity()
{
	std::lock_guard<std::mutex> Lock(s_MobileMenuMutex);
	return s_PanelOpacity;
}

void QmMobileSetPanelOpacity(int Percent)
{
	const std::lock_guard Lock(s_MobileMenuMutex);
	s_PendingPanelOpacity = std::clamp(Percent, 30, 100);
}

#if defined(CONF_PLATFORM_ANDROID)
int QmMobileRenderFps()
{
	std::lock_guard<std::mutex> Lock(s_MobileMenuMutex);
	return s_RenderFps;
}

void QmMobileSetRenderFps(int Fps)
{
	std::lock_guard<std::mutex> Lock(s_MobileMenuMutex);
	s_PendingRenderFps = std::clamp(Fps, 0, 1000);
}

int QmMobileDragSmooth()
{
	std::lock_guard<std::mutex> Lock(s_MobileMenuMutex);
	return s_DragSmooth;
}

void QmMobileSetDragSmooth(int Percent)
{
	std::lock_guard<std::mutex> Lock(s_MobileMenuMutex);
	s_PendingDragSmooth = std::clamp(Percent, 0, 100);
}

int QmMobileDragSpeed()
{
	std::lock_guard<std::mutex> Lock(s_MobileMenuMutex);
	return s_DragSpeed;
}

void QmMobileSetDragSpeed(int Percent)
{
	std::lock_guard<std::mutex> Lock(s_MobileMenuMutex);
	s_PendingDragSpeed = std::clamp(Percent, 50, 300);
}

#endif

void CQmMobileSpectator::ProcessResourceReload()
{
	int Action;
	int64_t Request;
	{
		const std::lock_guard Lock(s_MobileMenuMutex);
		Action = std::exchange(s_ResourceAction, 0);
		Request = s_ResourceRequest;
	}
	if(Action == 0)
		return;
	if(Client()->State() != IClient::STATE_ONLINE && Client()->State() != IClient::STATE_DEMOPLAYBACK)
	{
		QmMobileFinishResourceReload(Request, false);
		return;
	}
	if(Action == QM_MOBILE_MENU_ACTION_RELOAD_SOUNDS)
	{
		GameClient()->m_Sounds.RequestReload(Request);
		return;
	}
	if(Action == QM_MOBILE_MENU_ACTION_RELOAD_ENTITY_BG)
	{
		const char *pPath = "maps/mobile_entity_bg.map";
		const bool Custom = Storage()->FileExists(pPath, IStorage::TYPE_SAVE);
		if(Custom)
		{
			CDataFileReader Reader;
			if(!Reader.Open(Storage(), pPath, IStorage::TYPE_SAVE))
			{
				QmMobileFinishResourceReload(Request, false);
				return;
			}
			Reader.Close();
		}
		const bool Applied = QmMobileBeginResourceCommit(Request);
		if(Applied)
		{
			str_copy(g_Config.m_ClBackgroundEntities, Custom ? "mobile_entity_bg" : "");
			GameClient()->m_Background.LoadBackground();
		}
		QmMobileFinishResourceReload(Request, Applied);
		return;
	}

	const auto Reload = [&](const char *pFolder, int Columns, int Rows, auto &Config, auto Apply) {
		char aPath[IO_MAX_PATH_LENGTH];
		str_format(aPath, sizeof(aPath), "assets/%s/mobile.png", pFolder);
		const bool Custom = Storage()->FileExists(aPath, IStorage::TYPE_SAVE);
		if(Custom)
		{
			CImageInfo Image;
			const bool Valid = Graphics()->LoadPng(Image, aPath, IStorage::TYPE_SAVE) &&
					   Image.m_Width <= 4096 && Image.m_Height <= 4096 &&
					   (Action == QM_MOBILE_MENU_ACTION_RELOAD_ENTITIES || Graphics()->IsImageFormatRgba(aPath, Image)) &&
					   Graphics()->CheckImageDivisibility(aPath, Image, Columns, Rows, false);
			Image.Free();
			if(!Valid)
				return false;
		}
		if(!QmMobileBeginResourceCommit(Request))
			return false;
		str_copy(Config, Custom ? "mobile" : "default");
		Apply(Config);
		return true;
	};
	CGameClient *pGame = GameClient();
	bool Applied = false;
	switch(Action)
	{
	case QM_MOBILE_MENU_ACTION_RELOAD_GAME:
		Applied = Reload("game", 32, 16, g_Config.m_ClAssetGame, [pGame](const char *p) { pGame->LoadGameSkin(p); });
		break;
	case QM_MOBILE_MENU_ACTION_RELOAD_ENTITIES:
		Applied = Reload("entities", 16, 16, g_Config.m_ClAssetsEntities, [pGame](const char *p) { pGame->m_MapImages.ChangeEntitiesPath(p); });
		break;
	case QM_MOBILE_MENU_ACTION_RELOAD_HUD:
		Applied = Reload("hud", 16, 16, g_Config.m_ClAssetHud, [pGame](const char *p) { pGame->LoadHudSkin(p); });
		break;
	case QM_MOBILE_MENU_ACTION_RELOAD_PARTICLES:
		Applied = Reload("particles", 8, 8, g_Config.m_ClAssetParticles, [pGame](const char *p) { pGame->LoadParticlesSkin(p); });
		break;
	case QM_MOBILE_MENU_ACTION_RELOAD_EMOTICONS:
		Applied = Reload("emoticons", 4, 4, g_Config.m_ClAssetEmoticons, [pGame](const char *p) { pGame->LoadEmoticonsSkin(p); });
		break;
	case QM_MOBILE_MENU_ACTION_RELOAD_EXTRAS:
		Applied = Reload("extras", 16, 16, g_Config.m_ClAssetExtras, [pGame](const char *p) { pGame->LoadExtrasSkin(p); });
		break;
	}
	QmMobileFinishResourceReload(Request, Applied);
}

void CQmMobileSpectator::ProcessDemoActions()
{
	std::deque<std::pair<int, float>> Actions;
	{
		std::lock_guard<std::mutex> Lock(s_MobileDemoMutex);
		Actions.swap(s_MobileDemoActions);
	}

	for(const auto &[Action, Value] : Actions)
	{
		if(Client()->State() != IClient::STATE_DEMOPLAYBACK || !DemoPlayer()->IsPlaying())
			continue;

		if(Action == QM_MOBILE_DEMO_ACTION_TOGGLE_PAUSE)
		{
			if(DemoPlayer()->BaseInfo()->m_Paused)
				DemoPlayer()->Unpause();
			else
				DemoPlayer()->Pause();
		}
		else if(Action == QM_MOBILE_DEMO_ACTION_SEEK_PERCENT)
		{
			DemoPlayer()->SeekPercent(std::clamp(Value, 0.0f, 1.0f));
		}
		else if(Action == QM_MOBILE_DEMO_ACTION_ADJUST_SPEED)
		{
			int Steps = static_cast<int>(Value);
			if(Steps == 0)
				Steps = Value < 0.0f ? -1 : 1;
			Steps = std::clamp(Steps, -static_cast<int>(std::size(DEMO_SPEEDS)), static_cast<int>(std::size(DEMO_SPEEDS)));
			const int Direction = Steps < 0 ? -1 : 1;
			for(int i = 0; i < (Steps < 0 ? -Steps : Steps); ++i)
				DemoPlayer()->AdjustSpeedIndex(Direction);
		}
		else if(Action == QM_MOBILE_DEMO_ACTION_CLOSE)
		{
			Client()->Disconnect();
			break;
		}
	}
}

void CQmMobileSpectator::UpdateMobileDemoSnapshot()
{
	SQmMobileDemoSnapshot Snapshot;
	if(Client()->State() == IClient::STATE_DEMOPLAYBACK && DemoPlayer()->IsPlaying())
	{
		const IDemoPlayer::CInfo *pInfo = DemoPlayer()->BaseInfo();
		Snapshot.m_Active = true;
		Snapshot.m_Paused = pInfo->m_Paused;
		Snapshot.m_Speed = pInfo->m_Speed;
		Snapshot.m_FirstTick = pInfo->m_FirstTick;
		Snapshot.m_CurrentTick = pInfo->m_CurrentTick;
		Snapshot.m_LastTick = pInfo->m_LastTick;
		const int TickSpan = pInfo->m_LastTick - pInfo->m_FirstTick;
		if(TickSpan > 0)
		{
			Snapshot.m_Progress = std::clamp((pInfo->m_CurrentTick - pInfo->m_FirstTick) / (float)TickSpan, 0.0f, 1.0f);
			Snapshot.m_TotalSeconds = TickSpan / (double)SERVER_TICK_SPEED;
			Snapshot.m_CurrentSeconds = std::clamp(pInfo->m_CurrentTick - pInfo->m_FirstTick, 0, TickSpan) / (double)SERVER_TICK_SPEED;
		}
		DemoPlayer()->GetDemoName(Snapshot.m_aName, sizeof(Snapshot.m_aName));
	}
	QmMobileDemoUpdateSnapshot(Snapshot);
}

void CQmMobileSpectator::UpdateMobileGameStatus()
{
	SQmMobileGameStatus Status;
	Status.m_State = Client()->State();
	Status.m_LoadingDetail = static_cast<int>(Client()->LoadingStateDetail());
	Status.m_MapDownloadAmount = Client()->MapDownloadAmount();
	Status.m_MapDownloadTotal = Client()->MapDownloadTotalsize();
	Status.m_Demo = Status.m_State == IClient::STATE_DEMOPLAYBACK;
	// The state alone is not enough: wait for the first game info snapshot so
	// the native loading layer does not disappear over an empty map.
	Status.m_Ready = Status.m_Demo ||
			 (Status.m_State == IClient::STATE_ONLINE && GameClient()->m_Snap.m_pGameInfoObj != nullptr);
#if defined(CONF_PLATFORM_ANDROID)
	const auto Previous = QmMobileGameStatusSnapshot();
	if(Status.m_Ready && !Previous.m_Ready)
		QmAndroidMarkSessionReady();
	else if(Status.m_State == IClient::STATE_LOADING &&
		(Status.m_State != Previous.m_State || Status.m_LoadingDetail != Previous.m_LoadingDetail ||
			Status.m_MapDownloadAmount / 4096 > Previous.m_MapDownloadAmount / 4096))
		QmAndroidMarkConnectionProgress();
#endif
	Status.m_Fps = Client()->FrameTimeAverage() > 0.0f ? 1.0f / Client()->FrameTimeAverage() : 0.0f;
	const char *pBackendName = g_Config.m_GfxBackend;
	int BackendMajor = 0, BackendMinor = 0, BackendPatch = 0;
	Graphics()->GetDriverVersion(GRAPHICS_DRIVER_AGE_TYPE_DEFAULT, BackendMajor, BackendMinor, BackendPatch, pBackendName, BACKEND_TYPE_AUTO);
	str_copy(Status.m_aBackend, pBackendName != nullptr ? pBackendName : g_Config.m_GfxBackend, sizeof(Status.m_aBackend));
	QmMobileGameStatusUpdate(Status);
}

void CQmMobileSpectator::OnReset()
{
	QmMobileMenuClearActions();
	QmMobileDemoClearActions();
	QmMobileDemoUpdateSnapshot({});
	m_Touch.Cancel();
	m_vVoteBarFingers.clear();
	m_vPreviousTouchFingers.clear();
	m_ScoreboardSwipeFinger.reset();
	m_ScoreboardOutsideFinger.reset();
	m_EdgeSwipeFinger.reset();
	m_IslandFinger.reset();
	m_IslandRect = {};
	m_LastBackTime = {};
	m_ToastUntil = {};
#if defined(CONF_PLATFORM_ANDROID)
	{
		const std::lock_guard Lock(s_MobileMenuMutex);
		s_PlayerTeams.clear();
	}
	QmMobileResetResourceReload();
#endif
#if defined(CONF_PLATFORM_ANDROID) || defined(CONF_PLATFORM_HARMONYOS) || defined(CONF_PLATFORM_IOS)
	m_vDemoBarPreviousFingers.clear();
	m_vDemoBarFingers.clear();
	m_DemoSeekFinger.reset();
	m_DemoSeekPreview = -1.0f;
#endif
#if defined(CONF_PLATFORM_ANDROID)
	m_vChatPreviousFingers.clear();
	m_ChatScrollFinger.reset();
#endif
}

vec2 CQmMobileSpectator::ScreenSize() const
{
	// 逻辑高度随物理像素增长但封顶：目标密度与 1080p 桌面一致（约 2.75px/单位），
	// 避免平板高分屏按 400 单位映射后字体/控件物理尺寸同比膨胀。
	const float PhysicalHeight = (float)Graphics()->ScreenHeight();
	const float UiHeight = std::clamp(PhysicalHeight / 2.75f, 400.0f, 720.0f);
	return vec2(UiHeight * Graphics()->ScreenAspect(), UiHeight);
}

bool CQmMobileSpectator::BaseControlsAvailable() const
{
	if(!Enabled() || (Client()->State() != IClient::STATE_ONLINE && Client()->State() != IClient::STATE_DEMOPLAYBACK))
		return false;
#if defined(CONF_VIDEORECORDER)
	if(IVideo::Current() != nullptr)
		return false;
#endif
	IEngineGraphics *pEngineGraphics = Kernel()->RequestInterface<IEngineGraphics>();
	const bool WindowActive = pEngineGraphics == nullptr || pEngineGraphics->WindowActive() != 0;
	return WindowActive && !GameClient()->m_Menus.IsActive() &&
	       !GameClient()->m_GameConsole.IsActive() && !GameClient()->m_Spectator.IsActive() &&
	       !GameClient()->m_Emoticon.IsActive() &&
	       !GameClient()->m_Motd.IsActive() &&
	       !GameClient()->m_ImportantAlert.IsActive() && !Ui()->IsPopupOpen();
}

bool CQmMobileSpectator::ControlsAvailable() const
{
	return BaseControlsAvailable() && !GameClient()->m_Chat.IsActive() && !GameClient()->m_Scoreboard.IsActive();
}

#if defined(CONF_PLATFORM_ANDROID)
bool CQmMobileSpectator::OnInput(const IInput::CEvent &Event)
{
	if(!Enabled() || (Client()->State() != IClient::STATE_ONLINE && Client()->State() != IClient::STATE_DEMOPLAYBACK) ||
		Event.m_Key != KEY_ESCAPE || !(Event.m_Flags & IInput::FLAG_PRESS) ||
		GameClient()->m_GameConsole.IsActive() || GameClient()->m_Motd.IsActive() || GameClient()->m_ImportantAlert.IsActive())
		return false;

	PerformBack();
	return true;
}
#endif

void CQmMobileSpectator::PerformBack()
{
	CGameClient *pGameClient = GameClient();
#if defined(CONF_PLATFORM_ANDROID)
	if(pGameClient->m_Chat.IsActive() && Graphics()->IsScreenKeyboardShown())
	{
		Input()->StopTextInput();
		return;
	}
	const bool QuickSecond = false;
#else
	const std::chrono::nanoseconds Now = time_get_nanoseconds();
	const bool QuickSecond = m_LastBackTime != std::chrono::nanoseconds::zero() &&
				 Now - m_LastBackTime < std::chrono::milliseconds(QM_MOBILE_BACK_QUIT_WINDOW_MS);
	m_LastBackTime = Now;
#endif

	switch(QmMobileBackTarget(Ui()->IsPopupOpen(), pGameClient->m_Chat.IsActive(), pGameClient->m_Scoreboard.IsActive(),
		pGameClient->m_Spectator.IsActive(), pGameClient->m_Menus.IsActive(), QuickSecond))
	{
	case EQmMobileBackTarget::POPUP:
		Ui()->ClosePopupMenus();
		break;
	case EQmMobileBackTarget::CHAT:
		pGameClient->m_Chat.DisableMode();
		break;
	case EQmMobileBackTarget::SCOREBOARD:
		pGameClient->m_Scoreboard.SetActive(false);
		break;
	case EQmMobileBackTarget::SPECTATOR:
		pGameClient->m_Spectator.OnRelease();
		break;
	case EQmMobileBackTarget::MENU_CLOSE:
		break;
	case EQmMobileBackTarget::MENU_OPEN:
		QmMobileRequestMenu();
		break;
	case EQmMobileBackTarget::QUIT:
		if(Client()->State() == IClient::STATE_ONLINE || Client()->State() == IClient::STATE_DEMOPLAYBACK)
			Client()->Disconnect();
		break;
	case EQmMobileBackTarget::NONE:
		break;
	}
}

void CQmMobileSpectator::PerformFreeView()
{
	GameClient()->m_MultiView.SetActivated(false);
	GameClient()->m_Spectator.Spectate(SPEC_FREEVIEW);
	ShowToast(Localize("Free-View"));
}

bool CQmMobileSpectator::ScoreboardOnlyControls() const
{
	// 计分板是自己打开的底部面板，触控层这时只留关闭按钮，别的按钮不再叠在面板上。
	return BaseControlsAvailable() && GameClient()->m_Scoreboard.IsActive() && !GameClient()->m_Chat.IsActive();
}

bool CQmMobileSpectator::FreeViewActive() const
{
	if(GameClient()->m_MultiView.IsActivated())
		return false;
	if(Client()->State() == IClient::STATE_DEMOPLAYBACK)
		return GameClient()->m_DemoSpecId == SPEC_FREEVIEW;
	const auto &SpecInfo = GameClient()->m_Snap.m_SpecInfo;
	return SpecInfo.m_Active && SpecInfo.m_SpectatorId == SPEC_FREEVIEW && !SpecInfo.m_UsePosition;
}

void CQmMobileSpectator::PerformAction(int Action)
{
	const char *apCommands[] = {"spectate_previous", "+spectate", "spectate_next"};
	if(Action >= PREVIOUS && Action <= NEXT)
	{
		if(Client()->State() == IClient::STATE_DEMOPLAYBACK && (Action == PREVIOUS || Action == NEXT))
			// Demo 的录制者视角也可直接切换到玩家，复用正常旁观排序。
			GameClient()->m_Spectator.SpectateNext(Action == PREVIOUS);
		else
			Console()->ExecuteLineStroked(1, apCommands[Action], IConsole::CLIENT_ID_UNSPECIFIED);
	}
	else if(Action == NEAREST_TEE)
	{
		// 视野中心最近的 Tee：拖着画面看人时一下就跟上去，不用回列表按 ID 找。
		SQmNearestTeeCandidate aCandidates[MAX_CLIENTS];
		int NumCandidates = 0;
		for(int ClientId = 0; ClientId < MAX_CLIENTS; ClientId++)
		{
			const CGameClient::CClientData &ClientData = GameClient()->m_aClients[ClientId];
			const CNetObj_PlayerInfo *pInfo = GameClient()->m_Snap.m_apPlayerInfos[ClientId];
			if(!ClientData.m_Active || pInfo == nullptr)
				continue;
			SQmNearestTeeCandidate &Candidate = aCandidates[NumCandidates++];
			Candidate.m_ClientId = ClientId;
			Candidate.m_Active = true;
			// 自己与纯旁观者没有实体，不作为「最近的 Tee」候选。
			Candidate.m_Local = ClientId == GameClient()->m_Snap.m_LocalClientId || pInfo->m_Team == TEAM_SPECTATORS;
			Candidate.m_Pos = ClientData.m_RenderPos;
		}
		const int NearestId = QmNearestTeeClientId(aCandidates, NumCandidates, GameClient()->m_Camera.m_Center);
		if(NearestId < 0)
		{
			ShowToast(Localize("No tee nearby"));
		}
		else
		{
			GameClient()->m_Spectator.Spectate(NearestId);
			char aBuf[96];
			str_format(aBuf, sizeof(aBuf), "%s: %s", Localize("Spectate"), GameClient()->m_aClients[NearestId].m_aName);
			ShowToast(aBuf);
		}
	}
	else if(Action == SCOREBOARD)
	{
		// +scoreboard 是 stroke 命令：按下走 1、松开走 0，两者都作用在同一个开关上。
		const bool Open = !GameClient()->m_Scoreboard.IsActive();
		if(Open)
			m_ScoreboardToggleActivationTime = time_get_nanoseconds();
		Console()->ExecuteLineStroked(Open ? 1 : 0, "+scoreboard", IConsole::CLIENT_ID_UNSPECIFIED);
		char aBuf[64];
		str_format(aBuf, sizeof(aBuf), "%s: %s", Localize("Scoreboard"), Localize(Open ? "On" : "Off"));
		ShowToast(aBuf);
	}
	else if(Action == ENTITY_LAYER)
	{
		g_Config.m_ClOverlayEntities = NextEntityLayerValue(g_Config.m_ClOverlayEntities);
		char aBuf[64];
		str_format(aBuf, sizeof(aBuf), "%s %d%%", Localize("Entity layer"), g_Config.m_ClOverlayEntities);
		ShowToast(aBuf);
	}
	else if(Action == MENU)
	{
		QmMobileRequestMenu();
	}
	else if(Action == CHAT)
	{
		m_ChatToggleActivationTime = time_get_nanoseconds();
		GameClient()->m_Chat.EnableMode(0);
	}
	else if(Action == PAUSE && Client()->State() == IClient::STATE_DEMOPLAYBACK)
	{
		if(DemoPlayer()->BaseInfo()->m_Paused)
			DemoPlayer()->Unpause();
		else
			DemoPlayer()->Pause();
	}
}

bool CQmMobileSpectator::OnTouchState(std::vector<IInput::CTouchFingerState> &vFingers)
{
	std::vector<IInput::CTouchFinger> vPreviousFingers;
	vPreviousFingers.swap(m_vPreviousTouchFingers);
	for(const auto &Finger : vFingers)
		m_vPreviousTouchFingers.push_back(Finger.m_Finger);
	const auto IsNewPress = [&](const IInput::CTouchFingerState &Finger) {
		return std::find(vPreviousFingers.begin(), vPreviousFingers.end(), Finger.m_Finger) == vPreviousFingers.end();
	};
#if defined(CONF_PLATFORM_ANDROID)
	if(AndroidLoadingOverlayVisible())
	{
		HandleAndroidLoadingTouch(vFingers, ScreenSize());
		m_Touch.Cancel();
		return false;
	}
#endif
	if(qm_mobile_spectator::Enabled() && GameClient()->m_Chat.IsActive())
	{
		// 活跃聊天独占触控。键盘已收起时，聊天按钮可以恢复输入。
		m_Touch.Cancel();
#if defined(CONF_PLATFORM_ANDROID)
		HandleAndroidChatScroll(vFingers);
#endif
		const vec2 Screen = ScreenSize();
		const auto Geometry = SafeControlLayout(Screen);
		for(auto It = vFingers.begin(); It != vFingers.end(); ++It)
		{
			if(It->m_PressTime <= m_ChatToggleActivationTime)
				continue;
#if defined(CONF_PLATFORM_ANDROID)
			if(GameClient()->m_Chat.MobileHitInput(It->m_Position))
			{
				Input()->EnsureScreenKeyboardShown();
				m_ChatToggleActivationTime = It->m_PressTime;
				vFingers.erase(It);
				break;
			}
#endif
			if(Geometry.m_aButtons[CHAT].Inside(It->m_Position * Screen))
			{
#if defined(CONF_PLATFORM_ANDROID) || defined(CONF_PLATFORM_HARMONYOS) || defined(CONF_PLATFORM_IOS)
				if(!Graphics()->IsScreenKeyboardShown())
				{
					Input()->EnsureScreenKeyboardShown();
					m_ChatToggleActivationTime = It->m_PressTime;
				}
				else
#endif
					GameClient()->m_Chat.DisableMode();
				vFingers.erase(It);
				break;
			}
		}
		return false;
	}
	if(Enabled() && GameClient()->m_Scoreboard.IsActive() && !GameClient()->m_Chat.IsActive())
	{
		// 计分板打开时触控层只保留关闭入口：面板本来就把屏幕占满，别的按钮不该再叠上去。
		m_Touch.Cancel();
		if(Ui()->IsPopupOpen())
		{
			m_ScoreboardOutsideFinger.reset();
			m_ScoreboardSwipeFinger.reset();
			return false;
		}
		if(!ScoreboardOnlyControls())
			return false;
		// 面板外轻点抬起后关闭：位移够小、时间够短才算点击，滑动交给滚动/系统手势。
		if(m_ScoreboardOutsideFinger.has_value())
		{
			const IInput::CTouchFinger OutsideFinger = m_ScoreboardOutsideFinger.value();
			const auto It = std::find_if(vFingers.begin(), vFingers.end(), [&](const IInput::CTouchFingerState &State) { return State.m_Finger == OutsideFinger; });
			if(vFingers.size() > 1)
				m_ScoreboardOutsideFinger.reset();
			else if(It != vFingers.end())
				m_ScoreboardOutsideMaxMove = std::max(m_ScoreboardOutsideMaxMove, distance(It->m_Position, m_ScoreboardOutsideStart));
			else
			{
				const std::chrono::nanoseconds Held = time_get_nanoseconds() - m_ScoreboardOutsidePressTime;
				m_ScoreboardOutsideFinger.reset();
				if(qm_mobile_touch::OutsideTapClosesPanel(m_ScoreboardOutsideMaxMove, std::chrono::duration_cast<std::chrono::milliseconds>(Held).count()))
					GameClient()->m_Scoreboard.SetActive(false);
			}
		}
// 下滑关闭只认从面板顶部起手的手势：列表区域的竖向拖动是滚动，不能当成关闭。
#if !defined(CONF_PLATFORM_ANDROID)
		constexpr float SwipeStartZone = 0.30f;
#endif
		constexpr float SwipeCloseDistance = 0.12f;
		for(auto It = vFingers.begin(); It != vFingers.end();)
		{
			// 打开计分板的那一根手指不能立刻又把面板关掉。
			const bool Fresh = IsNewPress(*It) && It->m_PressTime > m_ScoreboardToggleActivationTime;
			// 点在面板外 = 关掉计分板，但必须是一次「轻点」：按下就关会让三指下滑截图、
			// 从边缘起手的手势全部误触发。这里只记录候选，等它抬起时再判断位移与时长。
			if(Fresh && !m_ScoreboardOutsideFinger.has_value() && qm_mobile_touch::ShouldArmOutsideTap(static_cast<int>(vFingers.size()), GameClient()->m_Scoreboard.MobilePanelContains(It->m_Position)))
			{
				m_ScoreboardOutsideFinger = It->m_Finger;
				m_ScoreboardOutsideStart = It->m_Position;
				m_ScoreboardOutsideMaxMove = 0.0f;
				m_ScoreboardOutsidePressTime = time_get_nanoseconds();
			}
			if(Fresh && !m_ScoreboardSwipeFinger.has_value() && vFingers.size() == 1 &&
#if defined(CONF_PLATFORM_ANDROID)
				GameClient()->m_Scoreboard.MobileHeaderContains(It->m_Position)
#else
				It->m_Position.y < SwipeStartZone
#endif
			)
			{
				m_ScoreboardSwipeFinger = It->m_Finger;
				m_ScoreboardSwipeStartY = It->m_Position.y;
			}
			++It;
		}
		if(m_ScoreboardSwipeFinger.has_value())
		{
			const IInput::CTouchFinger SwipeFinger = m_ScoreboardSwipeFinger.value();
			const auto SwipeIt = std::find_if(vFingers.begin(), vFingers.end(), [&](const IInput::CTouchFingerState &State) { return State.m_Finger == SwipeFinger; });
			if(SwipeIt == vFingers.end() || vFingers.size() != 1)
				m_ScoreboardSwipeFinger.reset();
			else if(SwipeIt->m_Position.y - m_ScoreboardSwipeStartY > SwipeCloseDistance)
			{
				GameClient()->m_Scoreboard.SetActive(false);
				m_ScoreboardSwipeFinger.reset();
			}
		}
		return false;
	}
	if(!ControlsAvailable())
	{
		m_Touch.Cancel();
		return false;
	}
	const vec2 Screen = ScreenSize();
	const bool Demo = Client()->State() == IClient::STATE_DEMOPLAYBACK;
	const bool ShowSpectatorHud = !Demo && !s_Zen;
#if defined(CONF_PLATFORM_ANDROID) || defined(CONF_PLATFORM_HARMONYOS) || defined(CONF_PLATFORM_IOS)
	if(Demo)
	{
		if(GameClient()->m_Spectator.IsActive())
		{
			m_Touch.Cancel();
			return false;
		}
		if(!s_Zen)
			HandleDemoBarTouch(vFingers, Screen);
	}
#endif
#if defined(CONF_PLATFORM_ANDROID)
	HandleAndroidChatScroll(vFingers);
#endif

	// 左边缘右滑 = 返回。手指数不参与镜头：命中的那根手指从列表里摘掉。
	// 从边缘起手、横向位移超过阈值就触发；纵向限位避开底部摇杆。
	if(!Demo)
	{
		constexpr float EdgeBandX = 0.06f;
		constexpr float EdgeSwipeMinX = 0.07f;
		constexpr float EdgeSwipeMinY = 0.10f;
		constexpr float EdgeSwipeMaxY = 0.55f;
		if(m_EdgeSwipeFinger.has_value())
		{
			const IInput::CTouchFinger SwipeFinger = m_EdgeSwipeFinger.value();
			const auto SwipeIt = std::find_if(vFingers.begin(), vFingers.end(), [&](const IInput::CTouchFingerState &State) { return State.m_Finger == SwipeFinger; });
			if(SwipeIt == vFingers.end() || vFingers.size() != 1)
			{
				m_EdgeSwipeFinger.reset();
			}
			else if(SwipeIt->m_Position.x - m_EdgeSwipeStartX >= EdgeSwipeMinX)
			{
				PerformBack();
				m_EdgeSwipeFinger.reset();
				vFingers.erase(SwipeIt);
			}
		}
		if(!m_EdgeSwipeFinger.has_value())
		{
			for(const auto &Finger : vFingers)
			{
				if(Finger.m_Position.x <= EdgeBandX && Finger.m_Position.y >= EdgeSwipeMinY && Finger.m_Position.y <= EdgeSwipeMaxY)
				{
					m_EdgeSwipeFinger = Finger.m_Finger;
					m_EdgeSwipeStartX = Finger.m_Position.x;
					break;
				}
			}
		}
	}

	// 底部灵动岛：点一下回自由视角（原「自由视角」按钮的职责），一次按下只触发一次。
	if(ShowSpectatorHud)
	{
		if(m_IslandFinger.has_value())
		{
			const IInput::CTouchFinger IslandFinger = m_IslandFinger.value();
			const bool StillDown = std::any_of(vFingers.begin(), vFingers.end(), [&](const IInput::CTouchFingerState &State) { return State.m_Finger == IslandFinger; });
			if(!StillDown)
				m_IslandFinger.reset();
		}
		const CUIRect Island = m_IslandRect.w > 0.0f ? m_IslandRect : SafeControlLayout(Screen).m_Island;
		for(auto It = vFingers.begin(); It != vFingers.end();)
		{
			const bool Owned = m_IslandFinger && *m_IslandFinger == It->m_Finger;
			if(!Owned && (!IsNewPress(*It) || !Island.Inside(It->m_Position * Screen)))
			{
				++It;
				continue;
			}
			if(!m_IslandFinger.has_value())
			{
				m_IslandFinger = It->m_Finger;
				PerformFreeView();
			}
			It = vFingers.erase(It);
		}
	}
	else
		m_IslandFinger.reset();

	// 顶部投票条：两个大按钮优先命中。落在横幅上的手指归投票条，
	// 不再参与镜头拖动；只在新按下那一帧投票，长按不会连发。
	m_vVoteBarFingers.erase(std::remove_if(m_vVoteBarFingers.begin(), m_vVoteBarFingers.end(), [&](const IInput::CTouchFinger &Finger) {
		return std::none_of(vFingers.begin(), vFingers.end(), [&](const IInput::CTouchFingerState &State) { return State.m_Finger == Finger; });
	}),
		m_vVoteBarFingers.end());
	if(ShowSpectatorHud && MobileVoteBarVisible())
	{
		const SQmMobileVoteBarLayout VoteLayout = QmMobileVoteBarLayout(MobileSafeArea(Screen));
		for(auto It = vFingers.begin(); It != vFingers.end();)
		{
			const vec2 Position = It->m_Position * Screen;
			const bool Owned = std::find(m_vVoteBarFingers.begin(), m_vVoteBarFingers.end(), It->m_Finger) != m_vVoteBarFingers.end();
			if(!Owned && (!IsNewPress(*It) || !VoteLayout.m_Panel.Inside(Position)))
			{
				++It;
				continue;
			}
			if(!Owned)
			{
				m_vVoteBarFingers.push_back(It->m_Finger);
				if(VoteLayout.m_Yes.Inside(Position))
					GameClient()->m_Voting.Vote(1);
				else if(VoteLayout.m_No.Inside(Position))
					GameClient()->m_Voting.Vote(-1);
			}
			It = vFingers.erase(It);
		}
	}
	else
		m_vVoteBarFingers.clear();

	// 取景统一为拖动：不存在摇杆命中，整块空白画面都是拖面（含左上/左下区域）。
	auto Geometry = SafeControlLayout(Screen, Demo, false);
	if(Demo)
	{
		// 回放没有观战 HUD：只保留画面拖动与捏合缩放。
		Geometry.m_Island = {};
		for(int i = 0; i < NUM_ACTIONS; ++i)
		{
			if(s_Zen && i == MENU)
				continue;
			Geometry.m_aButtons[i] = {};
		}
	}
	if(g_Config.m_ClSpectateHideTouchControls || s_Zen)
	{
		Geometry.m_JoystickActive = false;
		for(int i = 0; i < NUM_ACTIONS; ++i)
			if(i != MENU && i != CLOSE_DEMO)
				Geometry.m_aButtons[i] = {};
	}
	const unsigned Actions = m_Touch.Update(vFingers, Geometry, Screen, Client()->GlobalTime());
	if((Actions & (1U << CLOSE_DEMO)) != 0 && Client()->State() == IClient::STATE_DEMOPLAYBACK)
	{
		Client()->Disconnect();
		return true;
	}
	for(int i = 0; i < NUM_ACTIONS; ++i)
		if((Actions & (1U << i)) != 0)
			PerformAction(i);
	if(!Demo && m_Touch.MapTapped() && FreeViewActive() && ControlsAvailable())
	{
		m_Touch.ResetPanSmoother();
		GameClient()->m_Spectator.SpectateClosest();
	}
	if(m_Touch.ZoomFactor() != 1.0f)
	{
		// 连续倍率转为现有缩放命令的档位，复用自动旁观、多人取景和缩放限制。
		char aCommand[64];
		str_format(aCommand, sizeof(aCommand), "zoom+ %.6f", std::log(m_Touch.ZoomFactor()) / std::log(CCamera::ZOOM_STEP));
		Console()->ExecuteLine(aCommand, IConsole::CLIENT_ID_UNSPECIFIED);
	}
	// 单指拖动直接改 m_aMousePos（位移按当前缩放下的可见世界尺寸换算，1:1 跟手）；
	// 拖拽经平滑器（弹簧追赶 + 松手惯性），平滑度 0 时退化为立即跟手。
	vec2 WorldExtent(0.0f, 0.0f);
	Graphics()->CalcScreenParams(Graphics()->ScreenAspect(), GameClient()->m_Camera.m_Zoom, &WorldExtent.x, &WorldExtent.y);
	const vec2 DragDelta = DragPan(m_Touch.SmoothedPanDelta(Client()->RenderFrameTime(), g_Config.m_QmMobileDragSmooth), WorldExtent, g_Config.m_QmMobileDragSpeed);
	const bool CameraMoving = DragDelta != vec2(0.0f, 0.0f);
	if(CameraMoving && ControlsAvailable() &&
		(Client()->State() == IClient::STATE_DEMOPLAYBACK || GameClient()->m_Snap.m_SpecInfo.m_Active))
	{
		auto &Controls = GameClient()->m_Controls;
		if(!m_DragWasMoving && DragDelta != vec2(0.0f, 0.0f))
		{
			if((Client()->State() == IClient::STATE_DEMOPLAYBACK && GameClient()->m_DemoSpecId != SPEC_FREEVIEW) ||
				GameClient()->m_Snap.m_SpecInfo.m_SpectatorId != SPEC_FREEVIEW)
				GameClient()->m_Spectator.Spectate(SPEC_FREEVIEW);
		}
		// 等旁观目标切换完成，再按自由视角的世界坐标移动，避免跟随期间改变瞄准偏移。
		if(GameClient()->m_Snap.m_SpecInfo.m_Active && !GameClient()->m_Snap.m_SpecInfo.m_UsePosition)
		{
			Controls.m_aMousePos[g_Config.m_ClDummy] += DragDelta;
			Controls.m_aMouseInputType[g_Config.m_ClDummy] = CControls::EMouseInputType::RELATIVE;
			Controls.ClampMousePos();
		}
	}
	m_DragWasMoving = CameraMoving;
	vFingers.clear();
	return true;
}

void CQmMobileSpectator::OnRender()
{
	ProcessMenuActions();
	ProcessResourceReload();
	ProcessDemoActions();
	this->UpdateMobileDemoSnapshot();
	this->UpdateMobileGameStatus();
	SQmMobileMenuSnapshot MenuSnapshot;
	MenuSnapshot.m_ServerAddress = Client()->State() == IClient::STATE_ONLINE ? Client()->ConnectAddressString() : "";
	MenuSnapshot.m_HideHud = g_Config.m_ClSpectateHideTouchControls != 0;
	MenuSnapshot.m_Vsync = g_Config.m_GfxVsync != 0;
#if defined(CONF_PLATFORM_ANDROID)
	if(s_PlayerTeamsRequested.exchange(false))
	{
		std::string Players;
		if(Client()->State() == IClient::STATE_ONLINE)
		{
			Players = Client()->ConnectAddressString();
			Players += '\n';
			for(int Id = 0; Id < MAX_CLIENTS; ++Id)
			{
				const auto &Player = GameClient()->m_aClients[Id];
				if(!Player.m_Active || !GameClient()->m_Snap.m_apPlayerInfos[Id])
					continue;
				Players += std::to_string(Id) + '\t' +
					   std::to_string(Player.m_Team == TEAM_SPECTATORS ? -1 : GameClient()->m_Teams.Team(Id)) +
					   '\t' + Player.m_aName + '\n';
			}
		}
		const std::lock_guard Lock(s_MobileMenuMutex);
		s_PlayerTeams = std::move(Players);
	}
#endif
	char aServerInfo[4096] = "";
	if(Client()->State() == IClient::STATE_ONLINE)
	{
		const CServerInfo &Info = Client()->ServerInfo();
		const char *pAddress = Info.m_aAddress[0] != '\0' ? Info.m_aAddress : Client()->ConnectAddressString();
		const char *pMotd = GameClient()->m_Motd.ServerMotd();
		char aPing[32] = "-";
		if(!Info.m_LatencyIsEstimated)
			str_format(aPing, sizeof(aPing), "%d ms", Info.m_Latency);
		str_format(aServerInfo, sizeof(aServerInfo),
			"%s\n%s: %s\n%s: %s\n%s: %d/%d\n%s: %s\n%s: %s\n\nMOTD:\n%s",
			Info.m_aName,
			Localize("Address"), pAddress,
			Localize("Map"), Info.m_aMap,
			Localize("Players"), GameClient()->m_Snap.m_NumPlayers, Info.m_MaxClients,
			Localize("Ping"), aPing,
			Localize("Version"), Info.m_aVersion,
			pMotd != nullptr ? pMotd : "");
	}
	MenuSnapshot.m_ServerInfo = aServerInfo;
	QmMobileMenuPublish(MenuSnapshot);

#if defined(CONF_PLATFORM_ANDROID)
	if(AndroidLoadingOverlayVisible())
	{
		RenderAndroidLoadingOverlay(ScreenSize());
		return;
	}
#endif

	// The playback bar owns pause, seek, speed and closing.
	if(Client()->State() == IClient::STATE_DEMOPLAYBACK)
	{
#if defined(CONF_PLATFORM_ANDROID) || defined(CONF_PLATFORM_HARMONYOS) || defined(CONF_PLATFORM_IOS)
		if(!ControlsAvailable() || GameClient()->m_Spectator.IsActive())
			return;
		if(s_Zen)
			RenderZenMenu(ScreenSize());
		else
			RenderDemoBar(ScreenSize());
#else
		if(s_Zen && ControlsAvailable() && !GameClient()->m_Spectator.IsActive())
			RenderZenMenu(ScreenSize());
#endif
		return;
	}

	if(qm_mobile_spectator::Enabled() && GameClient()->m_Chat.IsActive())
	{
		// 其它触控按钮隐藏，但仍画出原聊天按钮：它现在就是关闭聊天的入口。
		m_Touch.Cancel();
		const vec2 Screen = ScreenSize();
		Graphics()->MapScreenToSize(Screen.x, Screen.y);
		const auto Geometry = SafeControlLayout(Screen);
		const CUIRect &ChatButton = Geometry.m_aButtons[CHAT];
		DrawButtonSurface(ChatButton, ui_token::color::NEUTRAL_BLACK.WithMultipliedAlpha(0.32f), 12.0f);
		SLabelProperties Props;
		Props.m_StopAtEnd = true;
		Props.m_MinimumFontSize = 6.0f;
		RenderIcon("\xEE\x85\x9C", ChatButton, 18.0f, Props);
		return;
	}
	if(Enabled() && GameClient()->m_Scoreboard.IsActive() && !GameClient()->m_Chat.IsActive())
	{
		// 计分板打开时不画任何按钮：点面板外关闭，面板本身不叠控件。
		m_Touch.Cancel();
		if(!ScoreboardOnlyControls())
			return;
		const vec2 Screen = ScreenSize();
		Graphics()->MapScreenToSize(Screen.x, Screen.y);
		// 面板盖住了普通按钮层，但“计分板: 开”的提示仍要在这一层画出来。
		RenderToast(Screen);
		return;
	}
	if(!ControlsAvailable())
	{
		m_Touch.Cancel();
		return;
	}
	const vec2 Screen = ScreenSize();
	const auto Geometry = SafeControlLayout(Screen, Client()->State() == IClient::STATE_DEMOPLAYBACK);
	Graphics()->MapScreenToSize(Screen.x, Screen.y);
	if(s_Zen)
	{
		RenderZenMenu(Screen);
		return;
	}
	if(FreeViewActive() && g_Config.m_ClSpectateShowCenterCrosshair)
	{
		// 轻点地图以画面中央准星选人，摇杆移动和捏合不会移动该选人基准。
		const vec2 Center = Screen * 0.5f;
		const ColorRGBA Color = ui_token::color::TEXT_SECONDARY;
		Graphics()->DrawRect(Center.x - 5.0f, Center.y - 0.5f, 3.0f, 1.0f, Color, 0, 0.0f);
		Graphics()->DrawRect(Center.x + 2.0f, Center.y - 0.5f, 3.0f, 1.0f, Color, 0, 0.0f);
		Graphics()->DrawRect(Center.x - 0.5f, Center.y - 5.0f, 1.0f, 3.0f, Color, 0, 0.0f);
		Graphics()->DrawRect(Center.x - 0.5f, Center.y + 2.0f, 1.0f, 3.0f, Color, 0, 0.0f);
	}
	// 取景统一为单指拖动：不再绘制摇杆，整块画面都是操作面。
	// 顶部投票条压在触控按钮下方、不抢按钮位置（横幅居中偏上）。
	if(MobileVoteBarVisible())
		RenderMobileVoteBar(QmMobileVoteBarLayout(MobileSafeArea(Screen)));

	RenderIsland(Screen);

	const char *apLabels[NUM_ACTIONS] = {
		"\xEE\x96\xA4", "\xEE\x93\x96", "\xEE\x96\xA6", "\xEE\x88\xA0",
		"\xEE\x8B\xB0", "\xEE\x91\xA6",
		"\xEE\x89\xB0", "\xEE\x85\x9C",
		Client()->State() == IClient::STATE_DEMOPLAYBACK && DemoPlayer()->BaseInfo()->m_Paused ? "\xEE\x8F\x90" : "\xEE\x8E\x9E",
		"\xEE\x93\xB6"};
	for(int i = 0; i < NUM_ACTIONS; ++i)
	{
		if(g_Config.m_ClSpectateHideTouchControls && i != MENU && i != CLOSE_DEMO)
			continue;
		if((i == PAUSE || i == CLOSE_DEMO) && Client()->State() != IClient::STATE_DEMOPLAYBACK)
			continue;
		const auto &Rect = Geometry.m_aButtons[i];
		DrawButtonSurface(Rect, ui_token::color::NEUTRAL_BLACK.WithMultipliedAlpha(0.25f), 12.0f);
		SLabelProperties Props;
		Props.m_StopAtEnd = true;
		Props.m_MinimumFontSize = 6.0f;
		if(i == ENTITY_LAYER)
		{
			// 图标让出下半格写百分比：0 = 只看地图，100 = 实体层铺满，50 = 两者叠加。
			CUIRect IconRect = Rect;
			IconRect.h *= 0.78f;
			IconRect.y -= Rect.h * 0.10f;
			RenderIcon(apLabels[i], IconRect, 15.0f, Props);
			char aBuf[8];
			str_format(aBuf, sizeof(aBuf), "%d%%", g_Config.m_ClOverlayEntities);
			CUIRect TextRect = Rect;
			TextRect.y += Rect.h * 0.56f;
			TextRect.h *= 0.44f;
			Ui()->DoLabel(&TextRect, aBuf, 7.5f, TEXTALIGN_MC);
		}
		else
		{
			RenderIcon(apLabels[i], Rect, 18.0f, Props);
		}
	}
	RenderToast(Screen);
}
