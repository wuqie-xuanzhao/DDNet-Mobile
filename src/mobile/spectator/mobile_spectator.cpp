#include "mobile_spectator.h"

#include "mobile_back.h"
#include "mobile_demo.h"
#include "mobile_menu.h"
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

namespace
{
	CUIRect MobileSafeArea(vec2 Screen)
	{
#if defined(CONF_PLATFORM_ANDROID)
		const auto Insets = AndroidWindowInsets();
		return {Insets.m_Left * Screen.x, Insets.m_Top * Screen.y,
			std::max(0.0f, 1.0f - Insets.m_Left - Insets.m_Right) * Screen.x,
			std::max(0.0f, 1.0f - Insets.m_Top - Insets.m_Bottom) * Screen.y};
#else
		return {0.0f, 0.0f, Screen.x, Screen.y};
#endif
	}

	SLayout SafeControlLayout(vec2 Screen, bool Demo = true, bool JoystickActive = true)
	{
		const CUIRect Area = MobileSafeArea(Screen);
		SLayout Result = Layout(vec2(Area.w, Area.h), Demo, JoystickActive);
		auto Offset = [&](CUIRect &Rect) {
			Rect.x += Area.x;
			Rect.y += Area.y;
		};
		Offset(Result.m_Joystick);
		Offset(Result.m_Island);
		for(auto &Button : Result.m_aButtons)
			Offset(Button);
		return Result;
	}
}

namespace ui_token::color
{
	constexpr ColorRGBA SURFACE_GLASS{0.08f, 0.09f, 0.12f, 0.70f};
	constexpr ColorRGBA SURFACE_OVERLAY{0.0f, 0.0f, 0.0f, 0.40f};
	constexpr ColorRGBA TINT_HUD_BAR{1.0f, 1.0f, 1.0f, 0.10f};
	constexpr ColorRGBA TEXT_SECONDARY{1.0f, 1.0f, 1.0f, 0.72f};
	constexpr ColorRGBA SUCCESS{0.42f, 0.85f, 0.52f, 1.0f};
	constexpr ColorRGBA DANGER{0.95f, 0.41f, 0.38f, 1.0f};
	constexpr ColorRGBA NEUTRAL_BLACK{0.0f, 0.0f, 0.0f, 1.0f};
	constexpr ColorRGBA NEUTRAL_WHITE{1.0f, 1.0f, 1.0f, 1.0f};
}

namespace
{
	constexpr size_t QM_MOBILE_MENU_MAX_PENDING_ACTIONS = 16;

	std::mutex s_MobileMenuMutex;
	std::deque<int> s_MobileMenuActions;
	bool s_MobileMenuHideHud = false;
	bool s_MobileMenuVsync = false;
	std::string s_MobileMenuServerAddress;
	std::string s_MobileMenuServerInfo;
#if defined(CONF_PLATFORM_ANDROID)
	int64_t s_ResourceRequest = 0;
	int s_ResourceAction = 0;
	int s_ResourceResult = -2;
	bool s_ResourceCommitting = false;
	int s_QuickSettings = 0;
	int s_PendingQuickMask = 0;
	int s_PendingQuickValues = 0;
	int s_RenderFps = 0;
	std::optional<int> s_PendingRenderFps;
	int s_PanelOpacity = 70;
	std::optional<int> s_PendingPanelOpacity;
	bool s_Zen = false;
	int s_VolumeBeforeMute = 30;
	std::atomic<bool> s_PlayerTeamsRequested{false};
	std::string s_PlayerTeams;
#endif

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
		       Action == QM_MOBILE_MENU_ACTION_TOGGLE_VSYNC;
	}

	bool IsDemoActionValid(int Action)
	{
		return Action == QM_MOBILE_DEMO_ACTION_TOGGLE_PAUSE ||
		       Action == QM_MOBILE_DEMO_ACTION_SEEK_PERCENT ||
		       Action == QM_MOBILE_DEMO_ACTION_ADJUST_SPEED ||
		       Action == QM_MOBILE_DEMO_ACTION_CLOSE;
	}

#if defined(CONF_PLATFORM_ANDROID)
	void FormatDemoTime(double Seconds, char *pBuf, size_t Size)
	{
		if(!std::isfinite(Seconds) || Seconds < 0.0)
		{
			str_copy(pBuf, "--:--", Size);
			return;
		}
		const int Total = static_cast<int>(Seconds);
		str_format(pBuf, Size, "%d:%02d", Total / 60, Total % 60);
	}

	void FormatDemoSpeed(float Speed, char *pBuf, size_t Size)
	{
		if(!std::isfinite(Speed) || Speed <= 0.0f)
		{
			str_copy(pBuf, "--", Size);
			return;
		}
		str_format(pBuf, Size, "%gx", static_cast<double>(Speed));
	}

	int NextDemoSpeedSteps(float Speed)
	{
		constexpr int s_aCycle[] = {2, 4, 6, 7, 9, 11, 13}; // 0.5x, 1x, 1.5x, 2x, 4x, 8x, 16x
		int CurrentIndex = DEMO_SPEED_INDEX_DEFAULT;
		float BestDistance = std::numeric_limits<float>::max();
		for(int i = 0; i < static_cast<int>(std::size(DEMO_SPEEDS)); ++i)
		{
			const float Distance = std::fabs(DEMO_SPEEDS[i] - Speed);
			if(Distance < BestDistance)
			{
				BestDistance = Distance;
				CurrentIndex = i;
			}
		}

		int NextIndex = s_aCycle[0];
		for(size_t i = 0; i < std::size(s_aCycle); ++i)
		{
			if(s_aCycle[i] == CurrentIndex)
			{
				NextIndex = s_aCycle[(i + 1) % std::size(s_aCycle)];
				break;
			}
		}
		return NextIndex - CurrentIndex;
	}
#endif
}

#if defined(CONF_PLATFORM_ANDROID)
int64_t QmMobileRequestResourceReload(int Action)
{
	if(Action < QM_MOBILE_MENU_ACTION_RELOAD_GAME || Action > QM_MOBILE_MENU_ACTION_RELOAD_SOUNDS)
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
#if defined(CONF_PLATFORM_ANDROID)
	s_PendingRenderFps.reset();
	s_PendingQuickMask = 0;
	s_PendingQuickValues = 0;
	s_ResourceAction = 0;
	if(s_ResourceResult == 0)
		s_ResourceResult = -2;
#endif
}

void QmMobileMenuUpdateSnapshot(const char *pServerAddress, bool HideHud, bool Vsync)
{
	std::lock_guard<std::mutex> Lock(s_MobileMenuMutex);
	s_MobileMenuHideHud = HideHud;
	s_MobileMenuVsync = Vsync;
	s_MobileMenuServerAddress = pServerAddress != nullptr ? pServerAddress : "";
}

void QmMobileMenuUpdateServerInfo(const char *pServerInfo)
{
	std::lock_guard<std::mutex> Lock(s_MobileMenuMutex);
	s_MobileMenuServerInfo = pServerInfo != nullptr ? pServerInfo : "";
}

bool QmMobileMenuHideHudSnapshot()
{
	std::lock_guard<std::mutex> Lock(s_MobileMenuMutex);
	return s_MobileMenuHideHud;
}

bool QmMobileMenuVsyncSnapshot()
{
	std::lock_guard<std::mutex> Lock(s_MobileMenuMutex);
	return s_MobileMenuVsync;
}

std::string QmMobileMenuServerAddressSnapshot()
{
	std::lock_guard<std::mutex> Lock(s_MobileMenuMutex);
	return s_MobileMenuServerAddress;
}

std::string QmMobileMenuServerInfoSnapshot()
{
	std::lock_guard<std::mutex> Lock(s_MobileMenuMutex);
	return s_MobileMenuServerInfo;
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

		if(Action == QM_MOBILE_MENU_ACTION_TOGGLE_CONSOLE)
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
#if defined(CONF_PLATFORM_ANDROID)
	int Mask;
	int Values;
	std::optional<int> Fps;
	std::optional<int> PanelOpacity;
	{
		const std::lock_guard Lock(s_MobileMenuMutex);
		Mask = std::exchange(s_PendingQuickMask, 0);
		Values = std::exchange(s_PendingQuickValues, 0);
		Fps = std::exchange(s_PendingRenderFps, std::nullopt);
		PanelOpacity = std::exchange(s_PendingPanelOpacity, std::nullopt);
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
		if(Mask & QM_MOBILE_QUICK_VSYNC)
			Console()->ExecuteLine(Values & QM_MOBILE_QUICK_VSYNC ? "gfx_vsync 1" : "gfx_vsync 0", IConsole::CLIENT_ID_UNSPECIFIED);
		if(Fps)
			g_Config.m_GfxRefreshRate = *Fps;
	}
	// 面板不透明度只影响绘制，离线时也要应用，避免开局前设置被丢弃。
	if(PanelOpacity)
		g_Config.m_QmPanelOpacity = *PanelOpacity;
	const std::lock_guard Lock(s_MobileMenuMutex);
	s_RenderFps = g_Config.m_GfxRefreshRate;
	s_PanelOpacity = g_Config.m_QmPanelOpacity;
	s_QuickSettings = (g_Config.m_ClShowfps ? QM_MOBILE_QUICK_FPS : 0) |
			  (g_Config.m_SndVolume == 0 ? QM_MOBILE_QUICK_MUTE : 0) |
			  (g_Config.m_ClShowChat ? QM_MOBILE_QUICK_CHAT : 0) |
			  (s_Zen ? QM_MOBILE_QUICK_ZEN : 0) |
			  (g_Config.m_ClSpectateHideTouchControls ? QM_MOBILE_QUICK_HIDE_HUD : 0) |
			  (g_Config.m_GfxVsync ? QM_MOBILE_QUICK_VSYNC : 0);
#endif
}

#if defined(CONF_PLATFORM_ANDROID)
int QmMobileQuickSettingsSnapshot()
{
	std::lock_guard<std::mutex> Lock(s_MobileMenuMutex);
	return s_QuickSettings;
}

void QmMobileSetQuickSetting(int Flag, bool Enabled)
{
	if(Flag < QM_MOBILE_QUICK_FPS || Flag > QM_MOBILE_QUICK_VSYNC || (Flag & (Flag - 1)) != 0)
		return;
	const std::lock_guard Lock(s_MobileMenuMutex);
	s_PendingQuickMask |= Flag;
	s_PendingQuickValues = (s_PendingQuickValues & ~Flag) | (Enabled ? Flag : 0);
}

bool QmMobileZenActive()
{
	return s_Zen;
}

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

int QmMobilePanelOpacity()
{
	std::lock_guard<std::mutex> Lock(s_MobileMenuMutex);
	return s_PanelOpacity;
}

void QmMobileSetPanelOpacity(int Percent)
{
	std::lock_guard<std::mutex> Lock(s_MobileMenuMutex);
	s_PendingPanelOpacity = std::clamp(Percent, 30, 100);
}

#endif

#if defined(CONF_PLATFORM_ANDROID)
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
#endif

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
	Status.m_LoadingDetail = Client()->LoadingStateDetail();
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

#if defined(CONF_PLATFORM_ANDROID)
CQmMobileSpectator::SQmAndroidDemoBarLayout CQmMobileSpectator::AndroidDemoBarLayout(vec2 Screen) const
{
	SQmAndroidDemoBarLayout Result{};
	constexpr float Margin = 16.0f;
	constexpr float Height = 50.0f;
	constexpr float Gap = 8.0f;
	constexpr float PauseWidth = 48.0f;
	constexpr float TimeWidth = 52.0f;
	constexpr float SpeedWidth = 54.0f;
	constexpr float CloseWidth = 46.0f;

	const CUIRect Area = MobileSafeArea(Screen);
	const float Width = std::max(0.0f, std::min(Area.w - Margin * 2.0f, 760.0f));
	const bool Compact = Width < 440.0f;
	const float BarHeight = Compact ? Height + 42.0f : Height;
	Result.m_Bar = {Area.Center().x - Width * 0.5f, Area.y + Area.h - BarHeight - 22.0f, Width, BarHeight};

	CUIRect Row;
	Result.m_Bar.Margin(9.0f, &Row);
	CUIRect SeekRow;
	if(Compact)
	{
		Row.HSplitTop(36.0f, &SeekRow, &Row);
		Row.HSplitTop(5.0f, nullptr, &Row);
		const float ButtonWidth = Row.w / 4.0f;
		Row.VSplitLeft(ButtonWidth, &Result.m_Pause, &Row);
		Row.VSplitLeft(ButtonWidth, &Result.m_Speed, &Row);
		Row.VSplitMid(&Result.m_More, &Result.m_Close);
	}
	else
	{
		Row.VSplitRight(CloseWidth, &Row, &Result.m_Close);
		Row.VSplitRight(Gap, &Row, nullptr);
		Row.VSplitRight(50.0f, &Row, &Result.m_More);
		Row.VSplitRight(Gap, &Row, nullptr);
		Row.VSplitRight(SpeedWidth, &Row, &Result.m_Speed);
		Row.VSplitRight(Gap, &Row, nullptr);
		Row.VSplitRight(TimeWidth, &Row, &Result.m_TotalTime);
		Row.VSplitRight(Gap, &Row, nullptr);
		Row.VSplitLeft(PauseWidth, &Result.m_Pause, &Row);
		Row.VSplitLeft(Gap, nullptr, &Row);
		SeekRow = Row;
	}
	if(Compact)
		SeekRow.VSplitRight(std::min(TimeWidth, SeekRow.w * 0.22f), &SeekRow, &Result.m_TotalTime);
	SeekRow.VSplitLeft(std::min(TimeWidth, SeekRow.w * 0.28f), &Result.m_CurrentTime, &SeekRow);
	SeekRow.VMargin(std::min(Gap, SeekRow.w * 0.10f), &SeekRow);

	Result.m_Seek = {SeekRow.x, SeekRow.Center().y - 9.0f, SeekRow.w, 18.0f};
	Result.m_SeekHit = {SeekRow.x - 4.0f, SeekRow.y, SeekRow.w + 8.0f, SeekRow.h};
	if(m_DemoStepsVisible)
	{
		const float StepsWidth = std::min(Width, 380.0f);
		Result.m_Steps = {Area.Center().x - StepsWidth * 0.5f, Result.m_Bar.y - 46.0f, StepsWidth, 40.0f};
		const float ItemWidth = (StepsWidth - 24.0f) / 5.0f;
		CUIRect Steps = Result.m_Steps;
		for(CUIRect *pItem : {&Result.m_Backward, &Result.m_Forward, &Result.m_PreviousPlayer, &Result.m_Players})
		{
			Steps.VSplitLeft(ItemWidth, pItem, &Steps);
			Steps.VSplitLeft(6.0f, nullptr, &Steps);
		}
		Result.m_NextPlayer = Steps;
	}
	return Result;
}

void CQmMobileSpectator::RenderZenMenu(const vec2 &Screen)
{
	Graphics()->MapScreenToSize(Screen.x, Screen.y);
	const CUIRect Menu = SafeControlLayout(Screen, Client()->State() == IClient::STATE_DEMOPLAYBACK).m_aButtons[MENU];
	DrawButtonSurface(Menu, ColorRGBA(0.0f, 0.0f, 0.0f, 0.18f), 12.0f);
	RenderIcon("\xEE\x89\xB0", Menu, 18.0f, SLabelProperties{});
}

void CQmMobileSpectator::RenderAndroidDemoBar(const vec2 &Screen)
{
	Graphics()->MapScreenToSize(Screen.x, Screen.y);
	const SQmMobileDemoSnapshot Snapshot = QmMobileDemoSnapshot();
	const SQmAndroidDemoBarLayout Layout = AndroidDemoBarLayout(Screen);

	DrawButtonSurface(Layout.m_Bar, ColorRGBA(0.0f, 0.0f, 0.0f, 0.62f), 16.0f);
	DrawButtonSurface(Layout.m_Pause, ui_token::color::SURFACE_GLASS, 10.0f);
	DrawButtonSurface(Layout.m_Speed, ui_token::color::SURFACE_GLASS, 10.0f);
	DrawButtonSurface(Layout.m_Close, ui_token::color::SURFACE_GLASS, 10.0f);
	DrawButtonSurface(Layout.m_More, ui_token::color::SURFACE_GLASS, 10.0f);
	Ui()->DoLabel(&Layout.m_More, m_DemoStepsVisible ? "−" : "+", 16.0f, TEXTALIGN_MC);
	if(m_DemoStepsVisible)
	{
		const CUIRect aControls[] = {Layout.m_Backward, Layout.m_Forward, Layout.m_PreviousPlayer, Layout.m_Players, Layout.m_NextPlayer};
		const char *apLabels[] = {"−5 s", "+5 s", "◀", Localize("Players"), "▶"};
		for(size_t i = 0; i < std::size(aControls); ++i)
		{
			DrawButtonSurface(aControls[i], ColorRGBA(0.0f, 0.0f, 0.0f, 0.62f), 10.0f);
			Ui()->DoLabel(&aControls[i], apLabels[i], 12.0f, TEXTALIGN_MC);
		}
	}

	SLabelProperties Props;
	Props.m_StopAtEnd = true;
	Props.m_MinimumFontSize = 7.0f;
	RenderIcon(Snapshot.m_Active && Snapshot.m_Paused ? "\xEE\x8F\x90" : "\xEE\x8E\x9E", Layout.m_Pause, 18.0f, Props);
	RenderIcon("\xEE\x93\xB6", Layout.m_Close, 17.0f, Props);

	char aSpeed[16];
	FormatDemoSpeed(Snapshot.m_Active ? Snapshot.m_Speed : 0.0f, aSpeed, sizeof(aSpeed));
	Ui()->DoLabel(&Layout.m_Speed, aSpeed, 12.5f, TEXTALIGN_MC);

	const float Progress = Snapshot.m_Active ? (m_DemoSeekPreview >= 0.0f ? std::clamp(m_DemoSeekPreview, 0.0f, 1.0f) : std::clamp(Snapshot.m_Progress, 0.0f, 1.0f)) : 0.0f;
	const float CurrentSeconds = m_DemoSeekPreview >= 0.0f ? Snapshot.m_TotalSeconds * Progress : Snapshot.m_CurrentSeconds;
	char aCurrent[16];
	char aTotal[16];
	FormatDemoTime(Snapshot.m_Active ? CurrentSeconds : -1.0, aCurrent, sizeof(aCurrent));
	FormatDemoTime(Snapshot.m_Active ? Snapshot.m_TotalSeconds : -1.0, aTotal, sizeof(aTotal));
	Ui()->DoLabel(&Layout.m_CurrentTime, aCurrent, 11.5f, TEXTALIGN_MC);
	Ui()->DoLabel(&Layout.m_TotalTime, aTotal, 11.5f, TEXTALIGN_MC);

	CUIRect Track = {Layout.m_Seek.x, Layout.m_Seek.Center().y - 3.0f, Layout.m_Seek.w, 6.0f};
	Track.Draw(ColorRGBA(1.0f, 1.0f, 1.0f, 0.18f), IGraphics::CORNER_ALL, 3.0f);
	if(Progress > 0.0f)
	{
		CUIRect Fill = Track;
		Fill.w *= Progress;
		Fill.Draw(ColorRGBA(0.35f, 0.59f, 0.89f, 1.0f), IGraphics::CORNER_ALL, 3.0f);
	}
	const vec2 Knob = {Track.x + Track.w * Progress, Track.Center().y};
	const CUIRect KnobRect = {Knob.x - 5.0f, Knob.y - 5.0f, 10.0f, 10.0f};
	KnobRect.Draw(ColorRGBA(1.0f, 1.0f, 1.0f, 0.92f), IGraphics::CORNER_ALL, 5.0f);
}

void CQmMobileSpectator::HandleAndroidDemoBarTouch(std::vector<IInput::CTouchFingerState> &vFingers, const vec2 &Screen)
{
	const SQmAndroidDemoBarLayout Layout = AndroidDemoBarLayout(Screen);
	const SQmMobileDemoSnapshot Snapshot = QmMobileDemoSnapshot();
	const std::vector<IInput::CTouchFinger> PreviousFingers = m_vDemoBarPreviousFingers;
	m_vDemoBarPreviousFingers.clear();
	for(const auto &Finger : vFingers)
		m_vDemoBarPreviousFingers.push_back(Finger.m_Finger);

	m_vDemoBarFingers.erase(std::remove_if(m_vDemoBarFingers.begin(), m_vDemoBarFingers.end(), [&](const IInput::CTouchFinger &Finger) {
		return std::none_of(vFingers.begin(), vFingers.end(), [&](const IInput::CTouchFingerState &State) { return State.m_Finger == Finger; });
	}),
		m_vDemoBarFingers.end());
	if(m_DemoSeekFinger.has_value())
	{
		const bool StillDown = std::any_of(vFingers.begin(), vFingers.end(), [&](const IInput::CTouchFingerState &State) { return State.m_Finger == *m_DemoSeekFinger; });
		if(!StillDown)
		{
			if(m_DemoSeekPreview >= 0.0f)
				QmMobileDemoEnqueueAction(QM_MOBILE_DEMO_ACTION_SEEK_PERCENT, m_DemoSeekPreview);
			m_DemoSeekFinger.reset();
			m_DemoSeekPreview = -1.0f;
		}
	}

	for(auto It = vFingers.begin(); It != vFingers.end();)
	{
		const vec2 Position = It->m_Position * Screen;
		const bool WasBarFinger = std::find(m_vDemoBarFingers.begin(), m_vDemoBarFingers.end(), It->m_Finger) != m_vDemoBarFingers.end();
		if(WasBarFinger)
		{
			if(m_DemoSeekFinger.has_value() && It->m_Finger == *m_DemoSeekFinger)
			{
				const float Percent = std::clamp((Position.x - Layout.m_Seek.x) / std::max(Layout.m_Seek.w, 1.0f), 0.0f, 1.0f);
				m_DemoSeekPreview = Percent;
			}
			It = vFingers.erase(It);
			continue;
		}

		const bool NewPress = std::find(PreviousFingers.begin(), PreviousFingers.end(), It->m_Finger) == PreviousFingers.end();
		if(!NewPress || (!Layout.m_Bar.Inside(Position) && !(m_DemoStepsVisible && Layout.m_Steps.Inside(Position))))
		{
			++It;
			continue;
		}

		m_vDemoBarFingers.push_back(It->m_Finger);
		if(Layout.m_Pause.Inside(Position))
		{
			QmMobileDemoEnqueueAction(QM_MOBILE_DEMO_ACTION_TOGGLE_PAUSE);
		}
		else if(Layout.m_Speed.Inside(Position))
		{
			if(Snapshot.m_Active)
				QmMobileDemoEnqueueAction(QM_MOBILE_DEMO_ACTION_ADJUST_SPEED, static_cast<float>(NextDemoSpeedSteps(Snapshot.m_Speed)));
		}
		else if(Layout.m_Close.Inside(Position))
		{
			QmMobileDemoEnqueueAction(QM_MOBILE_DEMO_ACTION_CLOSE);
		}
		else if(Layout.m_More.Inside(Position))
		{
			m_DemoStepsVisible = !m_DemoStepsVisible;
		}
		else if(Snapshot.m_Active && (Layout.m_Backward.Inside(Position) || Layout.m_Forward.Inside(Position)))
		{
			DemoPlayer()->SeekTime(Layout.m_Backward.Inside(Position) ? -5.0f : 5.0f);
		}
		else if(Layout.m_Players.Inside(Position))
		{
			GameClient()->m_Spectator.OpenMobileDemoPicker();
		}
		else if(Layout.m_PreviousPlayer.Inside(Position) || Layout.m_NextPlayer.Inside(Position))
		{
			GameClient()->m_Spectator.SpectateNext(Layout.m_PreviousPlayer.Inside(Position));
		}
		else if(Layout.m_SeekHit.Inside(Position))
		{
			m_DemoSeekFinger = It->m_Finger;
			const float Percent = std::clamp((Position.x - Layout.m_Seek.x) / std::max(Layout.m_Seek.w, 1.0f), 0.0f, 1.0f);
			m_DemoSeekPreview = Percent;
		}
		It = vFingers.erase(It);
	}
}

bool CQmMobileSpectator::AndroidLoadingOverlayVisible() const
{
	if(!qm_mobile_spectator::Enabled())
		return false;
	const int State = Client()->State();
	if(State == IClient::STATE_CONNECTING || State == IClient::STATE_LOADING)
		return true;
	return State == IClient::STATE_ONLINE && GameClient()->m_Snap.m_pGameInfoObj == nullptr;
}

CQmMobileSpectator::SQmAndroidLoadingLayout CQmMobileSpectator::AndroidLoadingLayout(vec2 Screen) const
{
	SQmAndroidLoadingLayout Result{};
	const CUIRect Area = MobileSafeArea(Screen);
	const float Width = std::min(Area.w * 0.66f, 480.0f);
	constexpr float Height = 226.0f;
	Result.m_Card = {Area.Center().x - Width * 0.5f, Area.Center().y - Height * 0.5f, Width, Height};
	CUIRect Inner;
	Result.m_Card.Margin(18.0f, &Inner);
	Inner.HSplitBottom(40.0f, &Inner, &Result.m_Return);
	Result.m_Return.VMargin(70.0f, &Result.m_Return);
	return Result;
}

void CQmMobileSpectator::HandleAndroidChatScroll(std::vector<IInput::CTouchFingerState> &vFingers)
{
	const auto vPrevious = std::move(m_vChatPreviousFingers);
	m_vChatPreviousFingers.clear();
	for(const auto &Finger : vFingers)
		m_vChatPreviousFingers.push_back(Finger.m_Finger);
	if(m_ChatScrollFinger && std::find(m_vChatPreviousFingers.begin(), m_vChatPreviousFingers.end(), *m_ChatScrollFinger) == m_vChatPreviousFingers.end())
		m_ChatScrollFinger.reset();
	if(!m_ChatScrollFinger && vFingers.size() == 1)
	{
		const auto &Finger = vFingers.front();
		if(std::find(vPrevious.begin(), vPrevious.end(), Finger.m_Finger) == vPrevious.end() &&
			GameClient()->m_Chat.MobileHitChat(Finger.m_Position))
		{
			m_ChatScrollFinger = Finger.m_Finger;
			m_ChatScrollY = Finger.m_Position.y;
		}
	}
	if(m_ChatScrollFinger)
	{
		auto It = std::find_if(vFingers.begin(), vFingers.end(), [&](const auto &Finger) { return Finger.m_Finger == *m_ChatScrollFinger; });
		if(It != vFingers.end())
		{
			constexpr float STEP = 0.035f;
			const int Delta = static_cast<int>((It->m_Position.y - m_ChatScrollY) / STEP);
			if(Delta != 0)
			{
				GameClient()->m_Chat.MobileScrollChat(Delta);
				m_ChatScrollY += Delta * STEP;
			}
			vFingers.erase(It);
		}
	}
}

void CQmMobileSpectator::RenderAndroidLoadingStage(const char *pCaption, const char *pContent, std::optional<float> Progress)
{
	if(Client()->State() == IClient::STATE_LOADING)
		RenderAndroidLoadingOverlay(ScreenSize(), pCaption, pContent, Progress);
}

void CQmMobileSpectator::RenderAndroidLoadingOverlay(const vec2 &Screen, const char *pCaption, const char *pContent, std::optional<float> StageProgress)
{
	Graphics()->MapScreenToSize(Screen.x, Screen.y);
	Graphics()->TextureClear();
	Graphics()->QuadsBegin();
	Graphics()->SetColor4(
		ColorRGBA(0.05f, 0.18f, 0.21f, 1.0f), ColorRGBA(0.11f, 0.12f, 0.26f, 1.0f),
		ColorRGBA(0.03f, 0.09f, 0.14f, 1.0f), ColorRGBA(0.04f, 0.07f, 0.14f, 1.0f));
	const IGraphics::CQuadItem Background(0.0f, 0.0f, Screen.x, Screen.y);
	Graphics()->QuadsDrawTL(&Background, 1);
	Graphics()->QuadsEnd();

	const SQmAndroidLoadingLayout Layout = AndroidLoadingLayout(Screen);
	DrawButtonSurface(Layout.m_Card, ColorRGBA(0.06f, 0.10f, 0.17f, 1.0f), 18.0f);

	char aTitle[192] = "";
	char aDetail[256] = "";
	char aHint[128] = "";
	float Progress = -1.0f;
	const int State = Client()->State();
	const int Total = Client()->MapDownloadTotalsize();
	const int Amount = std::max(0, Client()->MapDownloadAmount());
	const int ElapsedSeconds = std::max(0, static_cast<int>((time_get() - Client()->StateStartTime()) / (double)time_freq()));

	if(pCaption != nullptr)
	{
		str_copy(aTitle, pCaption);
		if(pContent != nullptr)
			str_copy(aDetail, pContent);
		if(StageProgress)
			Progress = std::clamp(*StageProgress, 0.0f, 1.0f);
	}
	else if(Total > 0)
	{
		Progress = std::clamp(Amount / (float)Total, 0.0f, 1.0f);
		str_copy(aTitle, Localize("Downloading map"), sizeof(aTitle));
		const char *pMapName = Client()->MapDownloadName();
		str_format(aDetail, sizeof(aDetail), "%s", pMapName != nullptr ? pMapName : "");
		str_format(aHint, sizeof(aHint), "%d%%  %d / %d KiB", static_cast<int>(Progress * 100.0f), Amount / 1024, Total / 1024);
	}
	else if(State == IClient::STATE_CONNECTING)
	{
		str_copy(aTitle, Localize("Connecting to"), sizeof(aTitle));
		const char *pAddress = Client()->ConnectAddressString();
		const char *pEndpoint = str_find(pAddress, "://");
		str_copy(aDetail, pEndpoint ? pEndpoint + 3 : pAddress);
		if(ElapsedSeconds >= 4)
			str_copy(aHint, Localize("No answer from server yet."), sizeof(aHint));
	}
	else if(State == IClient::STATE_LOADING)
	{
		switch(Client()->LoadingStateDetail())
		{
		case IClient::LOADING_STATE_DETAIL_INITIAL:
			str_copy(aTitle, Localize("Getting game info"), sizeof(aTitle));
			break;
		case IClient::LOADING_STATE_DETAIL_LOADING_MAP:
			str_copy(aTitle, Localize("Loading map file from storage"), sizeof(aTitle));
			break;
		case IClient::LOADING_STATE_DETAIL_LOADING_DEMO:
			str_copy(aTitle, Localize("Loading demo file from storage"), sizeof(aTitle));
			break;
		case IClient::LOADING_STATE_DETAIL_SENDING_READY:
			str_copy(aTitle, Localize("Requesting to join the game"), sizeof(aTitle));
			break;
		case IClient::LOADING_STATE_DETAIL_GETTING_READY:
			str_copy(aTitle, Localize("Sending initial client info"), sizeof(aTitle));
			break;
		}
		const char *pAddress = Client()->ConnectAddressString();
		const char *pEndpoint = str_find(pAddress, "://");
		str_copy(aDetail, pEndpoint ? pEndpoint + 3 : pAddress);
	}
	else
	{
		str_copy(aTitle, Localize("Connected"), sizeof(aTitle));
		str_copy(aDetail, Localize("Getting game info"), sizeof(aDetail));
	}

	CUIRect Inner;
	Layout.m_Card.Margin(18.0f, &Inner);
	CUIRect Button;
	Inner.HSplitBottom(40.0f, &Inner, &Button);

	CUIRect Line;
	Inner.HSplitTop(28.0f, &Line, &Inner);
	Ui()->DoLabel(&Line, aTitle, 19.0f, TEXTALIGN_MC);
	Inner.HSplitTop(8.0f, nullptr, &Inner);
	Inner.HSplitTop(22.0f, &Line, &Inner);
	SLabelProperties Props;
	Props.m_EllipsisAtEnd = true;
	Props.m_MaxWidth = Line.w;
	Ui()->DoLabel(&Line, aDetail, 14.0f, TEXTALIGN_MC, Props);

	if(Progress >= 0.0f)
	{
		Inner.HSplitTop(12.0f, nullptr, &Inner);
		CUIRect Track;
		Inner.HSplitTop(8.0f, &Track, &Inner);
		Track.VMargin(40.0f, &Track);
		Track.Draw(ColorRGBA(1.0f, 1.0f, 1.0f, 0.16f), IGraphics::CORNER_ALL, 4.0f);
		CUIRect Fill = Track;
		Fill.w *= Progress;
		Fill.Draw(ColorRGBA(0.35f, 0.59f, 0.89f, 1.0f), IGraphics::CORNER_ALL, 4.0f);
	}

	if(aHint[0] != '\0' || ((State == IClient::STATE_CONNECTING || State == IClient::STATE_LOADING) && ElapsedSeconds >= 3))
	{
		Inner.HSplitTop(10.0f, nullptr, &Inner);
		Inner.HSplitTop(18.0f, &Line, &Inner);
		if(aHint[0] != '\0' && ElapsedSeconds >= 3)
		{
			char aTimedHint[192];
			str_format(aTimedHint, sizeof(aTimedHint), "%s  |  %d s", aHint, ElapsedSeconds);
			str_copy(aHint, aTimedHint);
		}
		else if(aHint[0] == '\0')
			str_format(aHint, sizeof(aHint), "%d s", ElapsedSeconds);
		Ui()->DoLabel(&Line, aHint, 12.0f, TEXTALIGN_MC);
	}

	DrawButtonSurface(Layout.m_Return, ui_token::color::SURFACE_GLASS, 10.0f);
	Ui()->DoLabel(&Layout.m_Return, Localize("Disconnect"), 13.0f, TEXTALIGN_MC);
}

void CQmMobileSpectator::HandleAndroidLoadingTouch(std::vector<IInput::CTouchFingerState> &vFingers, const vec2 &Screen)
{
	const SQmAndroidLoadingLayout Layout = AndroidLoadingLayout(Screen);
	for(const auto &Finger : vFingers)
	{
		if(Layout.m_Return.Inside(Finger.m_Position * Screen))
		{
			Client()->Disconnect();
			return;
		}
	}
}
#endif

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
	m_vDemoBarPreviousFingers.clear();
	m_vDemoBarFingers.clear();
	m_DemoSeekFinger.reset();
	m_DemoSeekPreview = -1.0f;
	m_vChatPreviousFingers.clear();
	m_ChatScrollFinger.reset();
#endif
}

vec2 CQmMobileSpectator::ScreenSize() const
{
	return vec2(400.0f * Graphics()->ScreenAspect(), 400.0f);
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
	GameClient()->m_Spectator.Spectate(SPEC_FREEVIEW);
	ShowToast(Localize("Free-View"));
}

void CQmMobileSpectator::ShowToast(const char *pText)
{
	str_copy(m_aToastText, pText, sizeof(m_aToastText));
	m_ToastUntil = time_get_nanoseconds() + std::chrono::milliseconds(2400);
}

void CQmMobileSpectator::DrawButtonSurface(const CUIRect &Rect, const ColorRGBA &Color, float Rounding)
{
	Rect.Draw(Color, IGraphics::CORNER_ALL, Rounding);
}

void CQmMobileSpectator::RenderIcon(const char *pIcon, const CUIRect &Rect, float Size, const SLabelProperties &Props)
{
	TextRender()->SetFontPreset(EFontPreset::MOBILE_SPECTATOR_ICONS);
	Ui()->DoLabel(&Rect, pIcon, Size, TEXTALIGN_MC, Props);
	TextRender()->SetFontPreset(EFontPreset::DEFAULT_FONT);
}

void CQmMobileSpectator::RenderIsland(const vec2 &Screen)
{
	// 底部观战灵动岛：常驻显示当前取景对象（相当于不会消失的提示），点一下回自由视角。
	// 宽度跟着文字走，两侧不留空白；命中判定用同一矩形，避免和显示错位。
	// HUD 编辑器里它也是一个元素：BeginTransform 让用户能移动/缩放，跑完后命中区跟着走。
	char aBuf[128];
	const int SpectatorId = GameClient()->m_Snap.m_SpecInfo.m_SpectatorId;
	if(GameClient()->m_Snap.m_SpecInfo.m_Active && SpectatorId >= 0 && SpectatorId < MAX_CLIENTS && GameClient()->m_aClients[SpectatorId].m_Active)
		str_format(aBuf, sizeof(aBuf), Localize("Following: %s"), GameClient()->m_aClients[SpectatorId].m_aName);
	else
		str_copy(aBuf, Localize("Free-View"));
	constexpr float IslandFontSize = 10.0f;
	const float TextWidth = TextRender()->TextWidth(IslandFontSize, aBuf);
	const float IslandWidth = std::clamp(TextWidth + 30.0f, 120.0f, Screen.x * 0.6f);
	const CUIRect Nominal = {(Screen.x - IslandWidth) * 0.5f, Screen.y - 46.0f, IslandWidth, 32.0f};

	DrawButtonSurface(Nominal, ui_token::color::SURFACE_OVERLAY, Nominal.h * 0.5f);
	SLabelProperties IslandProps;
	IslandProps.m_EllipsisAtEnd = true;
	IslandProps.m_MaxWidth = Nominal.w - 16.0f;
	CUIRect Label = Nominal;
	Ui()->DoLabel(&Label, aBuf, IslandFontSize, TEXTALIGN_MC, IslandProps);

	m_IslandRect = Nominal;
}

void CQmMobileSpectator::RenderToast(const vec2 &Screen)
{
	if(m_aToastText[0] == '\0' || m_ToastUntil == std::chrono::nanoseconds::zero())
		return;
	const std::chrono::nanoseconds Now = time_get_nanoseconds();
	if(Now >= m_ToastUntil)
	{
		m_aToastText[0] = '\0';
		m_ToastUntil = std::chrono::nanoseconds::zero();
		return;
	}
	// 最后 400ms 淡出，避免提示突然消失。
	const float Remaining = std::chrono::duration<float>(m_ToastUntil - Now).count();
	const float Alpha = std::clamp(Remaining / 0.4f, 0.0f, 1.0f);

	// 只包住文字：不做固定宽度的大底板，字号也比按钮标签小一号。
	const float FontSize = 10.0f;
	const float TextWidth = TextRender()->TextWidth(FontSize, m_aToastText);
	const CUIRect Area = MobileSafeArea(Screen);
	const float ToastWidth = std::min(std::max(TextWidth + 26.0f, 96.0f), Area.w * 0.6f);
	CUIRect Toast = {Area.Center().x - ToastWidth * 0.5f, Area.y + 12.0f, ToastWidth, 28.0f};
	// 顶部投票条占着中间时把提示让到它下面。
	if(MobileVoteBarVisible())
		Toast.y = Area.y + 96.0f;

	DrawButtonSurface(Toast, ColorRGBA(0.0f, 0.0f, 0.0f, 0.55f * Alpha), 10.0f);
	TextRender()->TextColor(ColorRGBA(1.0f, 1.0f, 1.0f, Alpha));
	Ui()->DoLabel(&Toast, m_aToastText, FontSize, TEXTALIGN_MC);
	TextRender()->TextColor(TextRender()->DefaultTextColor());
}

bool CQmMobileSpectator::MobileVoteBarVisible() const
{
	// 计分板打开时投票面板由计分板自己画（且那一层本来就可交互），不重复叠一条。
	return QmMobileVoteBarVisible(Enabled(), Client()->State() == IClient::STATE_ONLINE,
		       GameClient()->m_Voting.IsVoting(), GameClient()->m_Menus.IsActive(), GameClient()->m_GameConsole.IsActive(),
		       false) &&
	       !GameClient()->m_Chat.IsActive() && !GameClient()->m_Scoreboard.IsActive() && !GameClient()->m_Spectator.IsActive();
}

void CQmMobileSpectator::RenderMobileVoteBar(const SQmMobileVoteBarLayout &Layout)
{
	CVoting &Voting = GameClient()->m_Voting;
	DrawButtonSurface(Layout.m_Panel, ui_token::color::NEUTRAL_BLACK.WithMultipliedAlpha(0.45f), 10.0f);

	char aBuf[256];
	str_format(aBuf, sizeof(aBuf), Localize("%ds left"), std::max(0, Voting.SecondsLeft()));
	CUIRect Description = Layout.m_Description;
	CUIRect Time;
	const float TimeWidth = std::min(80.0f, TextRender()->TextWidth(Layout.m_FontSize, aBuf));
	Description.VSplitRight(TimeWidth, &Description, &Time);
	SLabelProperties Props;
	Props.m_EllipsisAtEnd = true;
	Props.m_MaxWidth = Description.w;
	Ui()->DoLabel(&Description, Voting.VoteDescription(), Layout.m_FontSize, TEXTALIGN_ML, Props);
	Ui()->DoLabel(&Time, aBuf, Layout.m_FontSize, TEXTALIGN_MR);

	str_format(aBuf, sizeof(aBuf), "%s %s", Localize("Reason:"), Voting.VoteReason());
	Props.m_MaxWidth = Layout.m_Reason.w;
	Ui()->DoLabel(&Layout.m_Reason, aBuf, Layout.m_SmallFontSize, TEXTALIGN_ML, Props);

	// 进度条：是和否按票数比例铺满，和计分板里的投票面板同一语义。
	Layout.m_Bars.Draw(ui_token::color::TINT_HUD_BAR, IGraphics::CORNER_ALL, Layout.m_Bars.h / 2.0f);
	const int Total = Voting.TotalCount();
	if(Total > 0)
	{
		if(Voting.YesCount() > 0)
		{
			CUIRect YesArea;
			Layout.m_Bars.VSplitLeft(Layout.m_Bars.w * Voting.YesCount() / Total, &YesArea, nullptr);
			YesArea.Draw(ui_token::color::SUCCESS.WithMultipliedAlpha(0.85f), IGraphics::CORNER_ALL, YesArea.h / 2.0f);
		}
		if(Voting.NoCount() > 0)
		{
			CUIRect NoArea;
			Layout.m_Bars.VSplitRight(Layout.m_Bars.w * Voting.NoCount() / Total, nullptr, &NoArea);
			NoArea.Draw(ui_token::color::DANGER.WithMultipliedAlpha(0.85f), IGraphics::CORNER_ALL, NoArea.h / 2.0f);
		}
	}

	for(int Index = 0; Index < 2; ++Index)
	{
		const int Choice = Index == 0 ? 1 : -1;
		const CUIRect &Button = Index == 0 ? Layout.m_Yes : Layout.m_No;
		const bool Selected = Voting.TakenChoice() == Choice;
		const ColorRGBA ChoiceColor = Choice == 1 ? ui_token::color::SUCCESS : ui_token::color::DANGER;
		DrawButtonSurface(Button, Selected ? ChoiceColor.WithAlpha(0.35f) : ui_token::color::SURFACE_GLASS, 8.0f);
		TextRender()->TextColor(Selected ? ChoiceColor : TextRender()->DefaultTextColor());
		Ui()->DoLabel(&Button, Choice == 1 ? Localize("Vote yes") : Localize("Vote no"), Layout.m_ButtonFontSize, TEXTALIGN_MC);
		TextRender()->TextColor(TextRender()->DefaultTextColor());
	}
}

bool CQmMobileSpectator::ScoreboardOnlyControls() const
{
	// 计分板是自己打开的底部面板，触控层这时只留关闭按钮，别的按钮不再叠在面板上。
	return BaseControlsAvailable() && GameClient()->m_Scoreboard.IsActive() && !GameClient()->m_Chat.IsActive();
}

bool CQmMobileSpectator::FreeViewActive() const
{
	if(GameClient()->m_MultiViewActivated)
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
	else if(Action == CAMERA_MODE)
	{
		g_Config.m_QmMobileCameraMode = g_Config.m_QmMobileCameraMode == CAMERA_MODE_DRAG ? CAMERA_MODE_JOYSTICK : CAMERA_MODE_DRAG;
		char aBuf[64];
		str_format(aBuf, sizeof(aBuf), "%s: %s", Localize("Camera"),
			Localize(g_Config.m_QmMobileCameraMode == CAMERA_MODE_DRAG ? "Drag" : "Joystick"));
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
#if defined(CONF_PLATFORM_ANDROID)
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
	const bool ShowSpectatorHud = !Demo
#if defined(CONF_PLATFORM_ANDROID)
				      && !s_Zen
#endif
		;
#if defined(CONF_PLATFORM_ANDROID)
	if(Demo)
	{
		if(GameClient()->m_Spectator.IsActive())
		{
			m_Touch.Cancel();
			return false;
		}
		if(!s_Zen)
			HandleAndroidDemoBarTouch(vFingers, Screen);
	}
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

	const bool WasMoving = m_Touch.JoystickDirection() != vec2(0.0f, 0.0f);
	// 拖动取景时摇杆不参与命中：左上/左下的大片空白都应该是可以拖画面的地方。
	const bool DragCameraActive = g_Config.m_QmMobileCameraMode == CAMERA_MODE_DRAG;
	auto Geometry = SafeControlLayout(Screen, Demo, !Demo && !DragCameraActive);
#if defined(CONF_PLATFORM_ANDROID)
	Geometry.m_aButtons[CAMERA_MODE] = {};
#endif
	if(Demo)
	{
		// 回放没有观战 HUD：只保留画面拖动与捏合缩放。
		Geometry.m_Island = {};
		for(int i = 0; i < NUM_ACTIONS; ++i)
		{
#if defined(CONF_PLATFORM_ANDROID)
			if(s_Zen && i == MENU)
				continue;
#endif
			Geometry.m_aButtons[i] = {};
		}
	}
	if(g_Config.m_ClSpectateHideTouchControls
#if defined(CONF_PLATFORM_ANDROID)
		|| s_Zen
#endif
	)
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
		GameClient()->m_Spectator.SpectateClosest();
	if(m_Touch.ZoomFactor() != 1.0f)
	{
		// 连续倍率转为现有缩放命令的档位，复用自动旁观、多人取景和缩放限制。
		char aCommand[64];
		str_format(aCommand, sizeof(aCommand), "zoom+ %.6f", std::log(m_Touch.ZoomFactor()) / std::log(CCamera::ZOOM_STEP));
		Console()->ExecuteLine(aCommand, IConsole::CLIENT_ID_UNSPECIFIED);
	}
	// 取景方式：轮盘用左下摇杆推进，拖动用空白区域单指拖画面；两种都直接改 m_aMousePos。
	const vec2 Direction = DragCameraActive ? vec2(0.0f, 0.0f) : m_Touch.JoystickDirection();
	// 1:1 跟手：位移按当前缩放下的可见世界尺寸换算（CalcScreenParams 与摄像机渲染同一来源）。
	vec2 WorldExtent(0.0f, 0.0f);
	Graphics()->CalcScreenParams(Graphics()->ScreenAspect(), GameClient()->m_Camera.m_Zoom, &WorldExtent.x, &WorldExtent.y);
	const vec2 DragDelta = DragCameraActive ? DragPan(m_Touch.PanDelta(), WorldExtent) : vec2(0.0f, 0.0f);
	const bool CameraMoving = Direction != vec2(0.0f, 0.0f) || DragDelta != vec2(0.0f, 0.0f);
	if(CameraMoving && ControlsAvailable() &&
		(Client()->State() == IClient::STATE_DEMOPLAYBACK || GameClient()->m_Snap.m_SpecInfo.m_Active))
	{
		auto &Controls = GameClient()->m_Controls;
		if(!WasMoving)
		{
			if((Client()->State() == IClient::STATE_DEMOPLAYBACK && GameClient()->m_DemoSpecId != SPEC_FREEVIEW) ||
				GameClient()->m_Snap.m_SpecInfo.m_SpectatorId != SPEC_FREEVIEW)
				GameClient()->m_Spectator.Spectate(SPEC_FREEVIEW);
		}
		// 等旁观目标切换完成，再按自由视角的世界坐标移动，避免跟随期间改变瞄准偏移。
		if(GameClient()->m_Snap.m_SpecInfo.m_Active && !GameClient()->m_Snap.m_SpecInfo.m_UsePosition)
		{
			if(DragCameraActive)
				Controls.m_aMousePos[g_Config.m_ClDummy] += DragDelta;
			else
				Controls.m_aMousePos[g_Config.m_ClDummy] += Movement(Direction, WorldExtent, Client()->RenderFrameTime());
			Controls.m_aMouseInputType[g_Config.m_ClDummy] = CControls::EMouseInputType::RELATIVE;
			Controls.ClampMousePos();
		}
	}
	vFingers.clear();
	return true;
}

void CQmMobileSpectator::OnRender()
{
	ProcessMenuActions();
#if defined(CONF_PLATFORM_ANDROID)
	ProcessResourceReload();
#endif
	ProcessDemoActions();
	this->UpdateMobileDemoSnapshot();
	this->UpdateMobileGameStatus();
	QmMobileMenuUpdateSnapshot(Client()->State() == IClient::STATE_ONLINE ? Client()->ConnectAddressString() : nullptr,
		g_Config.m_ClSpectateHideTouchControls != 0, g_Config.m_GfxVsync != 0);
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
	QmMobileMenuUpdateServerInfo(aServerInfo);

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
#if defined(CONF_PLATFORM_ANDROID)
		if(!ControlsAvailable() || GameClient()->m_Spectator.IsActive())
			return;
		if(s_Zen)
			RenderZenMenu(ScreenSize());
		else
			RenderAndroidDemoBar(ScreenSize());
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
#if defined(CONF_PLATFORM_ANDROID)
	if(s_Zen)
	{
		RenderZenMenu(Screen);
		return;
	}
#endif
	const bool DragCamera = g_Config.m_QmMobileCameraMode == CAMERA_MODE_DRAG;
	if(FreeViewActive())
	{
		// 轻点地图以画面中央准星选人，摇杆移动和捏合不会移动该选人基准。
		const vec2 Center = Screen * 0.5f;
		const ColorRGBA Color = ui_token::color::TEXT_SECONDARY;
		Graphics()->DrawRect(Center.x - 5.0f, Center.y - 0.5f, 3.0f, 1.0f, Color, 0, 0.0f);
		Graphics()->DrawRect(Center.x + 2.0f, Center.y - 0.5f, 3.0f, 1.0f, Color, 0, 0.0f);
		Graphics()->DrawRect(Center.x - 0.5f, Center.y - 5.0f, 1.0f, 3.0f, Color, 0, 0.0f);
		Graphics()->DrawRect(Center.x - 0.5f, Center.y + 2.0f, 1.0f, 3.0f, Color, 0, 0.0f);
	}
	// 拖动取景时整块画面都是操作面，摇杆不再绘制，也避免误以为只能推摇杆。
	if(!DragCamera && !g_Config.m_ClSpectateHideTouchControls)
	{
		DrawButtonSurface(Geometry.m_Joystick, ui_token::color::NEUTRAL_BLACK.WithMultipliedAlpha(0.18f), 52.0f);
		const vec2 Knob = Geometry.m_Joystick.Center() + m_Touch.JoystickDirection() * 34.0f;
		const CUIRect KnobRect = {Knob.x - 18.0f, Knob.y - 18.0f, 36.0f, 36.0f};
		KnobRect.Draw(ui_token::color::NEUTRAL_WHITE.WithMultipliedAlpha(0.32f), IGraphics::CORNER_ALL, 18.0f);
	}
	// 顶部投票条压在触控按钮下方、不抢按钮位置（横幅居中偏上）。
	if(MobileVoteBarVisible())
		RenderMobileVoteBar(QmMobileVoteBarLayout(MobileSafeArea(Screen)));

	RenderIsland(Screen);

	const char *apLabels[NUM_ACTIONS] = {
		"\xEE\x96\xA4", "\xEE\x93\x96", "\xEE\x96\xA6", "\xEE\x88\xA0",
		"\xEE\x8B\xB0", "\xEE\x91\xA6", "\xEE\xAC\x84",
		"\xEE\x89\xB0", "\xEE\x85\x9C",
		Client()->State() == IClient::STATE_DEMOPLAYBACK && DemoPlayer()->BaseInfo()->m_Paused ? "\xEE\x8F\x90" : "\xEE\x8E\x9E",
		"\xEE\x93\xB6"};
	const ColorRGBA Accent = ColorRGBA(0.35f, 0.59f, 0.89f, 1.0f);
	for(int i = 0; i < NUM_ACTIONS; ++i)
	{
#if defined(CONF_PLATFORM_ANDROID)
		if(i == CAMERA_MODE)
			continue;
#endif
		if(g_Config.m_ClSpectateHideTouchControls && i != MENU && i != CLOSE_DEMO)
			continue;
		if((i == PAUSE || i == CLOSE_DEMO) && Client()->State() != IClient::STATE_DEMOPLAYBACK)
			continue;
		const auto &Rect = Geometry.m_aButtons[i];
		// 取景按钮在拖动模式下点亮，等同于“当前状态”指示，不额外加文案。
		const bool ActiveButton = i == CAMERA_MODE && DragCamera;
		DrawButtonSurface(Rect, ActiveButton ? Accent.WithAlpha(0.45f) : ui_token::color::NEUTRAL_BLACK.WithMultipliedAlpha(0.25f), 12.0f);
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
