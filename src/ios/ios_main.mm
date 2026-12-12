#include "ios_main.h"

#include <base/dbg.h>
#include <base/fs.h>
#include <base/log.h>
#include <base/io.h>
#include <engine/shared/protocol.h>
#include <mobile/spectator/mobile_menu.h>
#include <mobile/spectator/lobby_ping.h>
#include <mobile/spectator/spectator_api.h>

// Keep our own main, SDL_main.h would rename it to SDL_main otherwise.
#define SDL_MAIN_HANDLED
#include <SDL3/SDL.h>
#include <SDL3/SDL_main.h>
#import <UIKit/UIKit.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <utility>

extern "C" int SDL_main(int argc, char **argv);
using FIosLaunchSession = bool (*)(const char *, const char *, const char *, int, bool, bool,
	const char *, const char *, int, const char *, bool);
extern "C" void *DDNetCreateLobby(FIosLaunchSession pLaunch);
extern "C" void DDNetLobbyDidReturn(void *pLobby, const char *pError);
extern "C" void DDNetShowSpectatorOverlay(void);
extern "C" void DDNetHideSpectatorOverlay(void);

static CIosSession gs_PendingSession;
static SDL_Window *gs_pGameWindow;
static UIWindow *gs_pLobbyWindow;

extern "C" int DDNetLobbyPing(const char *pAddress)
{
	return MobileLobbyPing(pAddress);
}

static QmSpectator *gs_pLobbySpectator = nullptr;

static QmSpectator *LobbySpectator()
{
	if(gs_pLobbySpectator == nullptr)
	{
		if(qm_spectator_create(&gs_pLobbySpectator) != QM_SPECTATOR_STATUS_OK)
		{
			gs_pLobbySpectator = nullptr;
		}
	}
	return gs_pLobbySpectator;
}

using FLobbyJson = QmSpectatorStatus (*)(const QmSpectator *, char *, uint32_t, uint32_t *);

static int LobbyJson(FLobbyJson Function, char *pOut, int Capacity, int *pLength)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr || pLength == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	uint32_t Length = 0;
	const QmSpectatorStatus Status = Function(pHandle, pOut, Capacity > 0 ? static_cast<uint32_t>(Capacity) : 0, &Length);
	*pLength = static_cast<int>(Length);
	return Status;
}

extern "C" int DDNetLobbyServerRefresh(void)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	QmSpectatorCommand Command{};
	Command.struct_size = sizeof(Command);
	Command.group = QM_SPECTATOR_COMMAND_GROUP_SERVER_BROWSER;
	Command.command = QM_SPECTATOR_SERVER_BROWSER_COMMAND_REFRESH;
	return qm_spectator_server_browser_command(pHandle, &Command);
}

extern "C" int DDNetLobbyServerSnapshot(char *pOut, int Capacity, int *pLength)
{
	return LobbyJson(qm_spectator_server_browser_snapshot_json, pOut, Capacity, pLength);
}

extern "C" int DDNetLobbyFriendsReplace(const char *pJson)
{
	return qm_spectator_friends_replace(LobbySpectator(), pJson);
}

extern "C" int DDNetLobbyQuerySet(const char *pJson)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr || pJson == nullptr || pJson[0] == '\0')
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return qm_spectator_lobby_query_set_json(pHandle, pJson);
}

extern "C" int DDNetLobbyView(char *pOut, int Capacity, int *pLength)
{
	return LobbyJson(qm_spectator_lobby_view_json, pOut, Capacity, pLength);
}

static bool QueueIosSession(const char *pServer, const char *pFollowName, const char *pDemo, int FrameRate,
	bool AutoSpectate, bool HideHud, const char *pPlayerName, const char *pPlayerClan, int SkinSource,
	const char *pSkinUrl, bool Vsync)
{
	if(!IosLobbyVisible() || !gs_PendingSession.m_Server.empty() || !gs_PendingSession.m_Demo.empty())
		return false;
	if((*pServer == '\0') == (*pDemo == '\0') || (!*pServer && *pFollowName) ||
		std::strlen(pServer) >= 256 || std::strlen(pFollowName) >= MAX_NAME_LENGTH || std::strlen(pDemo) >= IO_MAX_PATH_LENGTH ||
		std::strlen(pPlayerName) >= MAX_NAME_LENGTH || std::strlen(pPlayerClan) >= MAX_CLAN_LENGTH ||
		SkinSource < 0 || SkinSource > 3 || std::strlen(pSkinUrl) >= 100)
		return false;
	gs_PendingSession = {pServer, pFollowName, pDemo, pPlayerName, pPlayerClan, pSkinUrl,
		std::clamp(FrameRate, 30, 240), SkinSource, AutoSpectate, HideHud, Vsync};
	return true;
}

void QmIosShowSpectatorMenu()
{
	dispatch_async(dispatch_get_main_queue(), ^{
		DDNetShowSpectatorOverlay();
	});
}

extern "C" void DDNetIosMenuAction(int Action)
{
	QmMobileMenuEnqueueAction(Action);
}

extern "C" int DDNetIosMenuHideHud(void)
{
	return QmMobileMenuHideHudSnapshot() ? 1 : 0;
}

extern "C" int DDNetIosMenuVsync(void)
{
	return QmMobileMenuVsyncSnapshot() ? 1 : 0;
}

extern "C" const char *DDNetIosMenuServerAddress(void)
{
	static thread_local std::string s_Address;
	s_Address = QmMobileMenuServerAddressSnapshot();
	return s_Address.c_str();
}

bool InitIosLobby(bool ShowLobby)
{
	if(!ShowLobby)
		return false;
	int Count = 0;
	SDL_Window **ppWindows = SDL_GetWindows(&Count);
	gs_pGameWindow = Count > 0 ? ppWindows[0] : nullptr;
	SDL_free(ppWindows);
	if(!gs_pGameWindow)
		return false;
	UIWindow *pGameWindow = (__bridge UIWindow *)SDL_GetPointerProperty(SDL_GetWindowProperties(gs_pGameWindow), SDL_PROP_WINDOW_UIKIT_WINDOW_POINTER, nullptr);
	if(!pGameWindow)
		return false;
	if(pGameWindow.windowScene)
		gs_pLobbyWindow = [[UIWindow alloc] initWithWindowScene:pGameWindow.windowScene];
	else
		gs_pLobbyWindow = [[UIWindow alloc] initWithFrame:pGameWindow.frame];
	gs_pLobbyWindow.rootViewController = (__bridge_transfer UIViewController *)DDNetCreateLobby(QueueIosSession);
	gs_pLobbyWindow.hidden = YES;
	EndIosSession("");
	log_info("ios", "Native lobby is visible");
	return true;
}

bool TakeIosSession(CIosSession &Session)
{
	if(gs_PendingSession.m_Server.empty() && gs_PendingSession.m_Demo.empty())
		return false;
	Session = std::exchange(gs_PendingSession, CIosSession{});
	DDNetHideSpectatorOverlay();
	SDL_ShowWindow(gs_pGameWindow);
	gs_pLobbyWindow.hidden = YES;
	if(@available(iOS 16.0, *))
		[gs_pLobbyWindow.windowScene requestGeometryUpdateWithPreferences:
			[[UIWindowSceneGeometryPreferencesIOS alloc] initWithInterfaceOrientations:UIInterfaceOrientationMaskLandscape] errorHandler:nil];
	return true;
}

void EndIosSession(const char *pError)
{
	if(!gs_pLobbyWindow || IosLobbyVisible())
		return;
	DDNetHideSpectatorOverlay();
	[gs_pLobbyWindow makeKeyAndVisible];
	SDL_HideWindow(gs_pGameWindow);
	if(@available(iOS 16.0, *))
		[gs_pLobbyWindow.windowScene requestGeometryUpdateWithPreferences:
			[[UIWindowSceneGeometryPreferencesIOS alloc] initWithInterfaceOrientations:UIInterfaceOrientationMaskPortrait] errorHandler:nil];
	DDNetLobbyDidReturn((__bridge void *)gs_pLobbyWindow.rootViewController, pError);
}

bool IosLobbyVisible()
{
	return gs_pLobbyWindow && !gs_pLobbyWindow.hidden;
}

int main(int argc, char **argv)
{
	SDL_SetHint(SDL_HINT_ORIENTATIONS, "LandscapeLeft LandscapeRight");
	return SDL_RunApp(argc, argv, SDL_main, nullptr);
}

void IosDisplayCutoutInsets(SDL_Window *pWindow, int *pLeft, int *pRight)
{
	*pLeft = 0;
	*pRight = 0;

	UIWindow *pUiWindow = (__bridge UIWindow *)SDL_GetPointerProperty(SDL_GetWindowProperties(pWindow), SDL_PROP_WINDOW_UIKIT_WINDOW_POINTER, nullptr);
	dbg_assert(pUiWindow != nil, "Failed to determine window information: %s", SDL_GetError());

	// SDL uses the root view controller's view to render to, so its scale factor
	// converts the insets from points to the pixels of the drawable area.
	UIView *pView = pUiWindow.rootViewController.view;
	const UIEdgeInsets Insets = pView.safeAreaInsets;
	const CGFloat Scale = pView.contentScaleFactor;

	// The same inset is reported for both sides so that content stays centered, but
	// only the side that the cutout is on actually hides content.
	if(pUiWindow.windowScene.interfaceOrientation == UIInterfaceOrientationLandscapeRight)
	{
		*pLeft = std::ceil(Insets.left * Scale);
	}
	else
	{
		*pRight = std::ceil(Insets.right * Scale);
	}
}

const char *InitIos()
{
	const char *pBasePath = SDL_GetBasePath();
	if(!pBasePath)
	{
		return "Failed to determine the app base path.";
	}
	if(fs_chdir(pBasePath) != 0)
	{
		return "Failed to change current directory to the app bundle.";
	}
	log_info("ios", "Changed current directory to '%s'", pBasePath);

	if(!fs_is_dir("data"))
	{
		return "Missing data directory in app bundle. Ensure data is packaged into the app.";
	}

	return nullptr;
}
