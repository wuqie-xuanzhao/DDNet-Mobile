#include "ios_main.h"

#include <base/dbg.h>
#include <base/fs.h>
#include <base/log.h>
#include <base/io.h>
#include <engine/shared/protocol.h>
#include <mobile/spectator/mobile_menu.h>
#include <mobile/spectator/mobile_status.h>
#include <mobile/spectator/spectator_api.h>
#include <mobile/spectator/spectator_util.h>

// Keep our own main, SDL_main.h would rename it to SDL_main otherwise.
#define SDL_MAIN_HANDLED
#include <SDL3/SDL.h>
#include <SDL3/SDL_main.h>
#import <UIKit/UIKit.h>

#include <algorithm>
#include <cstdio>
#include <cmath>
#include <cstring>
#include <utility>

extern "C" int SDL_main(int argc, char **argv);
extern "C" void DDNetInstallCrashHandlers(void);
extern "C" void *DDNetCreateLobby(void);
extern "C" void DDNetLobbyDidReturn(void *pLobby, const char *pError);
extern "C" void DDNetShowSpectatorOverlay(void);
extern "C" void DDNetHideSpectatorOverlay(void);

static CIosSession gs_PendingSession;
// Latest drag wire values (ids 17/18); copied into the pending session.
static int32_t gs_DragSmooth = -1;
static int32_t gs_DragSpeed = -1;
static int32_t gs_PanelOpacity = -1;
static SDL_Window *gs_pGameWindow;
static UIWindow *gs_pLobbyWindow;

static QmSpectator *gs_pLobbySpectator = nullptr;

static QmSpectatorStatus ApplyLobbySettings(QmSpectator *pHandle, int32_t FrameRate, bool AutoSpectate, bool HideHud, bool Vsync,
	const char *pLanguageFile, bool AutoDemoRecord, int32_t AutoDemoMax)
{
	QmSpectatorSettingsSnapshot Snapshot{};
	Snapshot.struct_size = sizeof(Snapshot);
	const QmSpectatorStatus Status = qm_spectator_settings_snapshot(pHandle, &Snapshot);
	if(Status != QM_SPECTATOR_STATUS_OK)
	{
		return Status;
	}
	Snapshot.frame_rate = FrameRate;
	Snapshot.auto_spectate = AutoSpectate ? 1u : 0u;
	Snapshot.hide_hud = HideHud ? 1u : 0u;
	Snapshot.vsync = Vsync ? 1u : 0u;
	Snapshot.auto_demo_record = AutoDemoRecord ? 1u : 0u;
	Snapshot.auto_demo_max = AutoDemoMax;
	std::snprintf(Snapshot.language_file, sizeof(Snapshot.language_file), "%s", pLanguageFile != nullptr ? pLanguageFile : "");
	return qm_spectator_settings_apply(pHandle, &Snapshot);
}

static int LegacyFrameRate()
{
	const NSInteger Maximum = [UIScreen mainScreen].maximumFramesPerSecond;
	const NSInteger Saved = [[NSUserDefaults standardUserDefaults] integerForKey:@"frameRate"];
	if(Saved >= 30)
		return static_cast<int>(Saved > Maximum ? Maximum : Saved);
	return Maximum > 0 ? static_cast<int>(Maximum) : 60;
}

// Runtime settings live in the ABI handle; UserDefaults keys seed it on cold
// start from the shell persistence mirror, mirroring Android SharedPreferences.
static void SeedLobbySettings(QmSpectator *pHandle)
{
	NSUserDefaults *pDefaults = [NSUserDefaults standardUserDefaults];
	NSNumber *pAuto = [pDefaults objectForKey:@"autoSpectate"];
	const bool AutoSpectate = pAuto != nil ? [pAuto boolValue] : true;
	const auto SystemLanguageFile = []() -> NSString * {
		NSString *pPreferred = [NSLocale preferredLanguages].firstObject ?: @"";
		NSString *pLower = [pPreferred lowercaseString];
		if([pLower hasPrefix:@"zh"])
		{
			return ([pPreferred containsString:@"Hant"] || [pPreferred containsString:@"TW"] || [pPreferred containsString:@"HK"] || [pPreferred containsString:@"MO"]) ? @"languages/traditional_chinese.txt" : @"languages/simplified_chinese.txt";
		}
		if([pLower hasPrefix:@"ja"])
			return @"languages/japanese.txt";
		if([pLower hasPrefix:@"ko"])
			return @"languages/korean.txt";
		return @"";
	};
	// The Swift picker stores "system" / "english" / a language path in
	// languageFileSel; legacy installs stored languageFile or languageIndex.
	NSString *pLanguage = nil;
	NSString *pSelection = [pDefaults stringForKey:@"languageFileSel"];
	if(pSelection != nil)
	{
		if([pSelection isEqualToString:@"system"])
			pLanguage = SystemLanguageFile();
		else if([pSelection isEqualToString:@"english"])
			pLanguage = @"";
		else if(pSelection.length > 0)
			pLanguage = pSelection;
	}
	if(pLanguage == nil)
		pLanguage = [pDefaults stringForKey:@"languageFile"];
	if(pLanguage == nil && [pDefaults objectForKey:@"languageIndex"] != nil)
	{
		NSArray<NSString *> *pLegacyFiles = @[
			@"system", @"languages/simplified_chinese.txt", @"languages/traditional_chinese.txt",
			@"english", @"languages/japanese.txt", @"languages/korean.txt"];
		const NSInteger LegacyIndex = [[pDefaults objectForKey:@"languageIndex"] integerValue];
		if(LegacyIndex >= 0 && LegacyIndex < static_cast<NSInteger>(pLegacyFiles.count))
		{
			NSString *pLegacy = pLegacyFiles[LegacyIndex];
			pLanguage = [pLegacy isEqualToString:@"system"] ? SystemLanguageFile() :
				    ([pLegacy isEqualToString:@"english"] ? @"" : pLegacy);
		}
	}
	if(pLanguage == nil)
		pLanguage = SystemLanguageFile();
	NSNumber *pAutoDemo = [pDefaults objectForKey:@"autoDemoRecord"];
	const bool AutoDemoRecord = pAutoDemo != nil ? [pAutoDemo boolValue] : true;
	NSNumber *pAutoDemoMax = [pDefaults objectForKey:@"autoDemoMax"];
	const int32_t AutoDemoMax = pAutoDemoMax != nil ? static_cast<int32_t>([pAutoDemoMax integerValue]) : 20;
	ApplyLobbySettings(pHandle, LegacyFrameRate(), AutoSpectate, [pDefaults boolForKey:@"hideHud"], [pDefaults boolForKey:@"vsync"],
		pLanguage != nil ? pLanguage.UTF8String : "", AutoDemoRecord, AutoDemoMax);
}

static QmSpectator *LobbySpectator()
{
	if(gs_pLobbySpectator == nullptr)
	{
		QmSpectator *pHandle = nullptr;
		if(qm_spectator_create(&pHandle) != QM_SPECTATOR_STATUS_OK)
			return nullptr;
		QmSpectatorVersion Version{};
		Version.struct_size = sizeof(Version);
		if(qm_spectator_get_version(&Version) != QM_SPECTATOR_STATUS_OK || Version.abi_version != QM_SPECTATOR_ABI_VERSION)
		{
			log_error("ios", "spectator ABI version mismatch");
			qm_spectator_destroy(pHandle);
			return nullptr;
		}
		SeedLobbySettings(pHandle);
		NSString *pCaches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
		if(pCaches != nil)
		{
			NSString *pDir = [pCaches stringByAppendingPathComponent:@"lobby-cache"];
			[[NSFileManager defaultManager] createDirectoryAtPath:pDir withIntermediateDirectories:YES attributes:nil error:nil];
			qm_spectator_set_cache_dir(pHandle, pDir.UTF8String);
			NSString *pDocuments = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
			if(pDocuments != nil)
			{
				// Engine save dir on iOS is $HOME/Documents (fs_storage_path).
				qm_spectator_set_user_root(pHandle, pDocuments.UTF8String);
			}
		}
		gs_pLobbySpectator = pHandle;
	}
	return gs_pLobbySpectator;
}

extern "C" int DDNetLobbyAbiVersion(void)
{
	QmSpectatorVersion Version{};
	Version.struct_size = sizeof(Version);
	return qm_spectator_get_version(&Version) == QM_SPECTATOR_STATUS_OK ? static_cast<int>(Version.abi_version) : 0;
}

extern "C" int DDNetLobbyLookupPlayer(const char *pName, char *pOut, int Capacity)
{
	if(pName == nullptr || pOut == nullptr || Capacity <= 0)
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	return qm_spectator_friends_lookup_player_ex(LobbySpectator(), pName, pOut, static_cast<uint32_t>(Capacity));
}

extern "C" int DDNetLobbyFetchFriendProfile(const char *pName, char *pLastSeen, int LastSeenCapacity,
	char *pSkinName, int SkinCapacity, char *pClan, int ClanCapacity, int *pFlags,
	int *pColorBody, int *pColorFeet)
{
	if(pName == nullptr || pLastSeen == nullptr || LastSeenCapacity <= 0 || pSkinName == nullptr || SkinCapacity <= 0 ||
		pClan == nullptr || ClanCapacity <= 0 || pFlags == nullptr || pColorBody == nullptr || pColorFeet == nullptr)
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	QmSpectatorFriendProfile Profile{};
	Profile.struct_size = sizeof(Profile);
	const QmSpectatorStatus Status = qm_spectator_friends_fetch_profile_ex(LobbySpectator(), pName, &Profile);
	if(Status != QM_SPECTATOR_STATUS_OK)
		return Status;
	std::strncpy(pLastSeen, Profile.last_seen, static_cast<size_t>(LastSeenCapacity) - 1);
	pLastSeen[LastSeenCapacity - 1] = '\0';
	std::strncpy(pSkinName, Profile.skin_name, static_cast<size_t>(SkinCapacity) - 1);
	pSkinName[SkinCapacity - 1] = '\0';
	std::strncpy(pClan, Profile.clan, static_cast<size_t>(ClanCapacity) - 1);
	pClan[ClanCapacity - 1] = '\0';
	*pFlags = static_cast<int>(Profile.flags);
	*pColorBody = Profile.color_body;
	*pColorFeet = Profile.color_feet;
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" int DDNetLobbySettingsApply(int FrameRate, int AutoSpectate, int HideHud, int Vsync,
	const char *pLanguageFile, int AutoDemoRecord, int AutoDemoMax)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr)
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	return ApplyLobbySettings(pHandle, FrameRate, AutoSpectate != 0, HideHud != 0, Vsync != 0,
		pLanguageFile, AutoDemoRecord != 0, AutoDemoMax);
}

extern "C" int DDNetLobbyGameOptionsApply(const int *pWords, int NumWords)
{
	if(pWords == nullptr || NumWords < 3 || NumWords > 37 || NumWords % 2 == 0 || pWords[0] != 1)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	QmSpectatorSettingsSnapshot Snapshot{};
	Snapshot.struct_size = sizeof(Snapshot);
	const QmSpectatorStatus Status = qm_spectator_settings_snapshot(pHandle, &Snapshot);
	if(Status != QM_SPECTATOR_STATUS_OK)
	{
		return Status;
	}
	qm_spectator_api::ApplyGameOptionsWire(Snapshot, reinterpret_cast<const int32_t *>(pWords), static_cast<size_t>(NumWords));
	qm_spectator_api::ReadDragOptionsWire(reinterpret_cast<const int32_t *>(pWords), static_cast<size_t>(NumWords), &gs_DragSmooth, &gs_DragSpeed, &gs_PanelOpacity);
	return qm_spectator_settings_apply(pHandle, &Snapshot);
}

extern "C" int DDNetLobbySettingsSnapshot(int *pFrameRate, int *pAutoSpectate, int *pHideHud, int *pVsync, uint64_t *pRevision)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr)
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	QmSpectatorSettingsSnapshot Snapshot{};
	Snapshot.struct_size = sizeof(Snapshot);
	const QmSpectatorStatus Status = qm_spectator_settings_snapshot(pHandle, &Snapshot);
	if(Status != QM_SPECTATOR_STATUS_OK)
		return Status;
	if(pFrameRate != nullptr)
		*pFrameRate = Snapshot.frame_rate;
	if(pAutoSpectate != nullptr)
		*pAutoSpectate = static_cast<int>(Snapshot.auto_spectate);
	if(pHideHud != nullptr)
		*pHideHud = static_cast<int>(Snapshot.hide_hud);
	if(pVsync != nullptr)
		*pVsync = static_cast<int>(Snapshot.vsync);
	if(pRevision != nullptr)
		*pRevision = Snapshot.revision;
	return QM_SPECTATOR_STATUS_OK;
}

extern "C" int DDNetLobbySetPingTargets(const char *const *pAddresses, int Count)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr || Count < 0 || (Count > 0 && pAddresses == nullptr))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return qm_spectator_server_browser_set_ping_targets(pHandle, pAddresses, static_cast<uint32_t>(Count));
}

extern "C" int DDNetLobbyClearPings(void)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return qm_spectator_server_browser_clear_pings(pHandle);
}

extern "C" int DDNetLobbyResort(void)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return qm_spectator_server_browser_resort(pHandle);
}

extern "C" int DDNetLobbyFullRevision(uint64_t *pServerRevision, uint64_t *pPingRevision, int *pLoading)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr || pServerRevision == nullptr || pPingRevision == nullptr || pLoading == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	uint32_t Loading = 0;
	const QmSpectatorStatus Status = qm_spectator_lobby_revision(pHandle, pServerRevision, pPingRevision, &Loading);
	if(Status != QM_SPECTATOR_STATUS_OK)
	{
		return Status;
	}
	*pLoading = static_cast<int>(Loading);
	return QM_SPECTATOR_STATUS_OK;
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

extern "C" int DDNetLobbyNormalizeServerAddress(const char *pInput, char *pOut, int Capacity)
{
	if(pInput == nullptr || pOut == nullptr || Capacity <= 0)
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	return qm_spectator_normalize_server_address(pInput, pOut, static_cast<uint32_t>(Capacity));
}

extern "C" int DDNetLobbyServerRefresh(void)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return qm_spectator_server_browser_refresh(pHandle);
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

extern "C" int DDNetLobbyPlayerSearchJson(const char *pQuery, char *pOut, int Capacity, int *pLength)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr || pQuery == nullptr || pLength == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	uint32_t Length = 0;
	const QmSpectatorStatus Status = qm_spectator_player_search_json(pHandle, pQuery, pOut, Capacity > 0 ? static_cast<uint32_t>(Capacity) : 0, &Length);
	*pLength = static_cast<int>(Length);
	return Status;
}

extern "C" int DDNetLobbyView(char *pOut, int Capacity, int *pLength)
{
	return LobbyJson(qm_spectator_lobby_view_json, pOut, Capacity, pLength);
}

extern "C" int DDNetLobbySetUserRoot(const char *pUserRoot)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr || pUserRoot == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return qm_spectator_set_user_root(pHandle, pUserRoot);
}

extern "C" int DDNetLobbyResourceRefresh(void)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return qm_spectator_resource_refresh(pHandle);
}

extern "C" int DDNetLobbyResourceCatalog(char *pOut, int Capacity, int *pLength)
{
	return LobbyJson(qm_spectator_resource_catalog_json, pOut, Capacity, pLength);
}

extern "C" int DDNetLobbyResourceCatalogQuery(const char *pFolder, const char *pSearch, int Sort, char *pOut, int Capacity, int *pLength)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr || pLength == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	uint32_t Length = 0;
	const QmSpectatorStatus Status = qm_spectator_resource_catalog_query_json(pHandle, pFolder == nullptr ? "" : pFolder, pSearch == nullptr ? "" : pSearch, Sort, pOut, Capacity > 0 ? static_cast<uint32_t>(Capacity) : 0, &Length);
	*pLength = static_cast<int>(Length);
	return Status;
}

extern "C" int DDNetLobbyResourceLibrary(char *pOut, int Capacity, int *pLength)
{
	return LobbyJson(qm_spectator_resource_library_json, pOut, Capacity, pLength);
}

extern "C" int DDNetLobbyResourceDownload(const char *pHash)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr || pHash == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return qm_spectator_resource_download(pHandle, pHash);
}

extern "C" int DDNetLobbyResourceApply(int SlotIndex, const char *pId)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr || pId == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return qm_spectator_resource_apply(pHandle, SlotIndex, pId);
}

extern "C" int DDNetLobbyResourceClearActive(int SlotIndex)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return qm_spectator_resource_clear_active(pHandle, SlotIndex);
}

extern "C" int DDNetLobbyResourceClearPointer(int SlotIndex)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return qm_spectator_resource_clear_pointer(pHandle, SlotIndex);
}

extern "C" int DDNetLobbyResourcePreviewPath(const char *pHash, const char *pUrl, char *pOut, int Capacity, int *pLength)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr || pHash == nullptr || pUrl == nullptr || pLength == nullptr || (Capacity > 0 && pOut == nullptr))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	uint32_t Length = 0;
	const QmSpectatorStatus Status = qm_spectator_resource_preview_path(pHandle, pHash, pUrl, pOut, Capacity > 0 ? static_cast<uint32_t>(Capacity) : 0, &Length);
	*pLength = static_cast<int>(Length);
	return Status;
}

extern "C" int DDNetLobbyResourceLocalPath(int SlotIndex, const char *pId, int Kind, char *pOut, int Capacity, int *pLength)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr || pId == nullptr || pLength == nullptr || (Capacity > 0 && pOut == nullptr))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	uint32_t Length = 0;
	const QmSpectatorStatus Status = qm_spectator_resource_local_path(pHandle, SlotIndex, pId, Kind, pOut, Capacity > 0 ? static_cast<uint32_t>(Capacity) : 0, &Length);
	*pLength = static_cast<int>(Length);
	return Status;
}

extern "C" int DDNetLobbyValidateTexture(const void *pData, int Length, int Columns, int Rows, int RequireRgba)
{
	int32_t Valid = 0;
	if(pData == nullptr || Length <= 0)
	{
		return 0;
	}
	return qm_spectator_validate_texture(pData, static_cast<uint32_t>(Length), Columns, Rows, RequireRgba, &Valid) == QM_SPECTATOR_STATUS_OK && Valid != 0 ? 1 : 0;
}

extern "C" int DDNetLobbyValidateDemo(const char *pPath)
{
	int32_t Valid = 0;
	if(pPath == nullptr)
	{
		return 0;
	}
	return qm_spectator_validate_demo(pPath, &Valid) == QM_SPECTATOR_STATUS_OK && Valid != 0 ? 1 : 0;
}

extern "C" int DDNetLobbyResourceDelete(int SlotIndex, const char *pId)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr || pId == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return qm_spectator_resource_delete(pHandle, SlotIndex, pId);
}

extern "C" int DDNetLobbySoundPackImport(const char *pSourcePath)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr || pSourcePath == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return qm_spectator_sound_pack_import(pHandle, pSourcePath);
}

extern "C" int DDNetLobbySoundPackClear(void)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return qm_spectator_sound_pack_clear(pHandle);
}

extern "C" int DDNetLobbySoundPackActive(int *pActive)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr || pActive == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	int32_t Active = 0;
	const QmSpectatorStatus Status = qm_spectator_sound_pack_active(pHandle, &Active);
	if(Status == QM_SPECTATOR_STATUS_OK)
	{
		*pActive = Active;
	}
	return Status;
}

extern "C" int DDNetLobbyResourceImport(int SlotIndex, const char *pSourcePath, const char *pDisplayName)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr || pSourcePath == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}
	return qm_spectator_resource_import(pHandle, SlotIndex, pSourcePath, pDisplayName != nullptr ? pDisplayName : "");
}

extern "C" int DDNetLobbyServerRevision(uint64_t *pRevision, int *pLoading)
{
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr || pRevision == nullptr || pLoading == nullptr)
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	uint32_t Loading = 0;
	const QmSpectatorStatus Status = qm_spectator_server_browser_revision(pHandle, pRevision, &Loading);
	if(Status != QM_SPECTATOR_STATUS_OK)
		return Status;
	*pLoading = static_cast<int>(Loading);
	return QM_SPECTATOR_STATUS_OK;
}

// The ABI session snapshot organises server/follow, the ABI settings snapshot
// supplies frame rate & flags, and the engine queue is filled from those.
// Skin/player identity stay platform-session parameters (AGENTS.md: Session
// parameters remain in the platform layer), passed only for that purpose.
static bool QueueIosSession(const char *pServer, const char *pFollowName, const char *pFollowClan,
	const char *pDemo, const char *pPlayerName, const char *pPlayerClan, int SkinSource, const char *pSkinUrl)
{
	if(!IosLobbyVisible() || !gs_PendingSession.m_Server.empty() || !gs_PendingSession.m_Demo.empty())
		return false;
	if(pServer == nullptr || pFollowName == nullptr || pFollowClan == nullptr || pDemo == nullptr ||
		pPlayerName == nullptr || pPlayerClan == nullptr || pSkinUrl == nullptr)
		return false;
	if((*pServer == '\0') == (*pDemo == '\0') || (!*pServer && *pFollowName) ||
		std::strlen(pServer) >= 256 || std::strlen(pFollowName) >= MAX_NAME_LENGTH || std::strlen(pFollowClan) >= MAX_CLAN_LENGTH || std::strlen(pDemo) >= IO_MAX_PATH_LENGTH ||
		std::strlen(pPlayerName) >= MAX_NAME_LENGTH || std::strlen(pPlayerClan) >= MAX_CLAN_LENGTH ||
		SkinSource < 0 || SkinSource > 4 || std::strlen(pSkinUrl) >= 100)
		return false;
	QmSpectator *pHandle = LobbySpectator();
	if(pHandle == nullptr)
		return false;
	if(*pServer != '\0' && qm_spectator_spectate_session_start(pHandle, pServer, pFollowName, pFollowClan) != QM_SPECTATOR_STATUS_OK)
		return false;
	QmSpectatorSpectateSessionSnapshot Session{};
	Session.struct_size = sizeof(Session);
	if(*pServer != '\0' && (qm_spectator_spectate_session_snapshot(pHandle, &Session) != QM_SPECTATOR_STATUS_OK ||
		    Session.state != QM_SPECTATOR_SPECTATE_SESSION_STATE_CONNECTING))
		return false;
	QmSpectatorSettingsSnapshot Settings{};
	Settings.struct_size = sizeof(Settings);
	if(qm_spectator_settings_snapshot(pHandle, &Settings) != QM_SPECTATOR_STATUS_OK)
		return false;
	const std::string FollowName = *pServer != '\0' ? Session.follow_name : pFollowName;
	gs_PendingSession = CIosSession{};
	gs_PendingSession.m_Server = pServer;
	gs_PendingSession.m_FollowName = FollowName;
	gs_PendingSession.m_Demo = pDemo;
	// 设置真值来自 ABI 快照；玩家名/战队/皮肤来源仍是平台会话参数，覆盖进快照。
	gs_PendingSession.m_Settings = Settings;
	gs_PendingSession.m_Settings.frame_rate = std::clamp(Settings.frame_rate, 30, 240);
	qm_spectator_api::CopyString(gs_PendingSession.m_Settings.player_name, std::string(pPlayerName));
	qm_spectator_api::CopyString(gs_PendingSession.m_Settings.player_clan, std::string(pPlayerClan));
	qm_spectator_api::CopyString(gs_PendingSession.m_Settings.skin_url, std::string(pSkinUrl));
	gs_PendingSession.m_Settings.skin_source = SkinSource;
	gs_PendingSession.m_DragSmooth = gs_DragSmooth;
	gs_PendingSession.m_DragSpeed = gs_DragSpeed;
	gs_PendingSession.m_PanelOpacity = gs_PanelOpacity;
	return true;
}

extern "C" int DDNetLobbyStartSpectate(const char *pServer, const char *pFollowName, const char *pFollowClan,
	const char *pPlayerName, const char *pPlayerClan, int SkinSource, const char *pSkinUrl)
{
	if(pServer == nullptr || pFollowName == nullptr || pFollowClan == nullptr)
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	return QueueIosSession(pServer, pFollowName, pFollowClan, "", pPlayerName, pPlayerClan, SkinSource, pSkinUrl) ? QM_SPECTATOR_STATUS_OK : QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
}

extern "C" int DDNetLobbyStartDemo(const char *pDemoPath, const char *pPlayerName, const char *pPlayerClan, int SkinSource, const char *pSkinUrl)
{
	if(pDemoPath == nullptr)
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	return QueueIosSession("", "", "", pDemoPath, pPlayerName, pPlayerClan, SkinSource, pSkinUrl) ? QM_SPECTATOR_STATUS_OK : QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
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

// 三端通用横屏快捷设置位掩码（FPS/静音/聊天/禅模式/隐藏 HUD/垂直同步/准星/分数 HUD）。
extern "C" int DDNetIosQuickSettingsSnapshot(void)
{
	return QmMobileQuickSettingsSnapshot();
}

extern "C" void DDNetIosSetQuickSetting(int Flag, int Enabled)
{
	QmMobileSetQuickSetting(Flag, Enabled != 0);
}

extern "C" int DDNetIosPanelOpacity(void)
{
	return QmMobilePanelOpacity();
}

extern "C" void DDNetIosSetPanelOpacity(int Percent)
{
	QmMobileSetPanelOpacity(Percent);
}

extern "C" long long DDNetIosRequestResourceReload(int Action)
{
	return QmMobileRequestResourceReload(Action);
}

extern "C" int DDNetIosResourceReloadResult(long long Request)
{
	return QmMobileResourceReloadResult(Request);
}

extern "C" int DDNetIosCancelResourceReload(long long Request)
{
	return QmMobileCancelResourceReload(Request) ? 1 : 0;
}

// Thread-safe game loading snapshot for the native connection watchdog.
extern "C" int DDNetLobbyGameStatus(int *pState, int *pDetail, int *pDownloadAmount, int *pReady)
{
	const SQmMobileGameStatus Status = QmMobileGameStatusSnapshot();
	if(pState != nullptr)
		*pState = Status.m_State;
	if(pDetail != nullptr)
		*pDetail = Status.m_LoadingDetail;
	if(pDownloadAmount != nullptr)
		*pDownloadAmount = Status.m_MapDownloadAmount;
	if(pReady != nullptr)
		*pReady = Status.m_Ready ? 1 : 0;
	return QM_SPECTATOR_STATUS_OK;
}

// 一次锁取全：地址与服务器信息文本填进调用方缓冲，HUD/垂直同步经出参返回。
extern "C" int DDNetIosMenuSnapshot(char *pAddress, int AddressCapacity, int *pHideHud, int *pVsync, char *pInfo, int InfoCapacity)
{
	const SQmMobileMenuSnapshot Snapshot = QmMobileMenuSnapshot();
	if(pAddress != nullptr && AddressCapacity > 0)
	{
		const size_t Length = std::min(Snapshot.m_ServerAddress.size(), static_cast<size_t>(AddressCapacity - 1));
		std::memcpy(pAddress, Snapshot.m_ServerAddress.data(), Length);
		pAddress[Length] = '\0';
	}
	if(pInfo != nullptr && InfoCapacity > 0)
	{
		const size_t Length = std::min(Snapshot.m_ServerInfo.size(), static_cast<size_t>(InfoCapacity - 1));
		std::memcpy(pInfo, Snapshot.m_ServerInfo.data(), Length);
		pInfo[Length] = '\0';
	}
	if(pHideHud != nullptr)
		*pHideHud = Snapshot.m_HideHud ? 1 : 0;
	if(pVsync != nullptr)
		*pVsync = Snapshot.m_Vsync ? 1 : 0;
	return 0;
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
	gs_pLobbyWindow.rootViewController = (__bridge_transfer UIViewController *)DDNetCreateLobby();
	gs_pLobbyWindow.hidden = YES;
	EndIosSession("");
	log_info("ios", "Native lobby is visible");
	return true;
}

static void SyncIosGameWindowView()
{
	UIWindow *pWindow = gs_pGameWindow ? (__bridge UIWindow *)SDL_GetPointerProperty(SDL_GetWindowProperties(gs_pGameWindow), SDL_PROP_WINDOW_UIKIT_WINDOW_POINTER, nullptr) : nil;
	if(pWindow == nil)
		return;
	UIView *pView = pWindow.rootViewController.view;
	if(CGRectEqualToRect(pView.frame, pWindow.bounds))
		return;
	// 隐藏期间游戏窗口保留横屏尺寸；re-show 时 UIKit 会把窗口改成大厅竖屏尺寸，
	// 但不会自动缩放根视图。先同步根视图，否则随后的横屏切换会按错误的
	// autoresize 增量算出 1378x0 之类的脏 frame 导致黑屏。
	pView.frame = pWindow.bounds;
	[pView setNeedsLayout];
	[pWindow layoutIfNeeded];
}

bool TakeIosSession(CIosSession &Session)
{
	if(gs_PendingSession.m_Server.empty() && gs_PendingSession.m_Demo.empty())
		return false;
	Session = std::exchange(gs_PendingSession, CIosSession{});
	DDNetHideSpectatorOverlay();
	SDL_ShowWindow(gs_pGameWindow);
	SyncIosGameWindowView();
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
	DDNetInstallCrashHandlers();
	SDL_SetHint(SDL_HINT_ORIENTATIONS, "LandscapeLeft LandscapeRight");
	return SDL_RunApp(argc, argv, SDL_main, nullptr);
}

void IosDisplayCutoutInsets(SDL_Window *pWindow, int *pLeft, int *pRight)
{
	*pLeft = 0;
	*pRight = 0;

	// 键盘弹起时 SDL 把游戏视图上推、键盘盖住下半屏；此时渲染边距会露成
	// 键盘上方的空带，所以键盘可见期间挖孔边距归零、画面铺满整宽。
	// Swap() 每帧重查边距，变化时自动触发一次 GotResized。
	if(SDL_ScreenKeyboardShown(pWindow))
		return;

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
