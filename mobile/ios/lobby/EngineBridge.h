#ifndef IOS_LOBBY_ENGINE_BRIDGE_H
#define IOS_LOBBY_ENGINE_BRIDGE_H

#include "spectator_api.h"

#ifdef __cplusplus
extern "C" {
#endif

void *DDNetRconCreate(void);
void DDNetRconDestroy(void *pHandle);
int DDNetRconNormalizeAddress(const char *pInput, char *pOut, int Capacity);
int DDNetRconConnect(void *pHandle, const char *pAddress, int TimeoutMs, const char *pUsername, const char *pPassword);
int DDNetRconExecute(void *pHandle, const char *pCommand);
int DDNetRconPlayerAction(void *pHandle, int PlayerId, const char *pExpectedName, int Action, int Duration, const char *pReason);
int DDNetRconDisconnect(void *pHandle);
/* 一次取状态+错误+玩家完整性；玩家列表同时填进 DDNetRconPlayers 的缓存。 */
int DDNetRconSnapshot(void *pHandle, int *pState, int *pConnected, char *pAddress, int AddressCapacity,
	char *pError, int ErrorCapacity, uint64_t *pRevision, int *pComplete);
int DDNetRconPollLog(void *pHandle, char *pOut, int Capacity, int *pLength, int *pDropped);
int DDNetRconPlayers(void *pHandle, int *pCount, int *pComplete);
int DDNetRconPlayerAt(void *pHandle, int Index, int *pId, char *pName, int NameCapacity,
	char *pAddress, int AddressCapacity, char *pClient, int ClientCapacity, int *pFlags);

void DDNetIosMenuAction(int Action);
/* 三端通用横屏快捷设置位掩码（1 FPS / 2 静音 / 4 聊天 / 8 禅模式 / 16 隐藏 HUD / 32 垂直同步 / 64 中央准星 / 128 分数 HUD）。 */
int DDNetIosQuickSettingsSnapshot(void);
void DDNetIosSetQuickSetting(int Flag, int Enabled);
int DDNetIosPanelOpacity(void);
void DDNetIosSetPanelOpacity(int Percent);
long long DDNetIosRequestResourceReload(int Action);
int DDNetIosResourceReloadResult(long long Request);
int DDNetIosCancelResourceReload(long long Request);
/* 一次取全菜单状态：地址填入缓冲，HUD/垂直同步经出参返回。 */
int DDNetIosMenuSnapshot(char *pAddress, int AddressCapacity, int *pHideHud, int *pVsync, char *pInfo, int InfoCapacity);
/* Thread-safe loading snapshot for the native connection watchdog. */
int DDNetLobbyGameStatus(int *pState, int *pDetail, int *pDownloadAmount, int *pReady);

int DDNetLobbyNormalizeServerAddress(const char *pInput, char *pOut, int Capacity);
int DDNetLobbyServerRefresh(void);
int DDNetLobbyServerSnapshot(char *pOut, int Capacity, int *pLength);
int DDNetLobbyFriendsReplace(const char *pJson);
int DDNetLobbyQuerySet(const char *pJson);
int DDNetLobbyView(char *pOut, int Capacity, int *pLength);
int DDNetLobbyPlayerSearchJson(const char *pQuery, char *pOut, int Capacity, int *pLength);
/* Cheap struct revision/loading probe so polls can skip JSON rebuilds. */
int DDNetLobbyServerRevision(uint64_t *pRevision, int *pLoading);

/* Official exact-ID player lookup (blocking; call off the main thread).
 * Returns a QM_SPECTATOR_STATUS_* code; on OK pOut holds the canonical name. */
int DDNetLobbyLookupPlayer(const char *pName, char *pOut, int Capacity);
/* DDStats friend profile via the C ABI (blocking; call off the main thread).
 * Returns a QM_SPECTATOR_STATUS_* code; on OK the string buffers hold
 * last_seen / skin_name / clan (empty last_seen means no date), *pFlags
 * carries the profile flags (bit 0: color_body present, bit 1: color_feet
 * present), and the color out-params hold the raw values to take only
 * when their flag bit is set. */
int DDNetLobbyFetchFriendProfile(const char *pName, char *pLastSeen, int LastSeenCapacity,
	char *pSkinName, int SkinCapacity, char *pClan, int ClanCapacity, int *pFlags,
	int *pColorBody, int *pColorFeet);
/* ABI version reported by qm_spectator_get_version, or 0 if unavailable. */
int DDNetLobbyAbiVersion(void);

/* ABI settings (frame rate / auto-spectate / hide HUD / vsync) are the single
 * source of truth; the shell only forwards commands and reads snapshots. */
int DDNetLobbySettingsApply(int FrameRate, int AutoSpectate, int HideHud, int Vsync,
	const char *pLanguageFile, int AutoDemoRecord, int AutoDemoMax);
int DDNetLobbyGameOptionsApply(const int *pWords, int NumWords);
int DDNetLobbySettingsSnapshot(int *pFrameRate, int *pAutoSpectate, int *pHideHud, int *pVsync,
	uint64_t *pRevision);

/* C++ SQLite Ping 缓存与冻结排序调度（三端统一，Swift 不维护 Ping 字典）。 */
int DDNetLobbySetPingTargets(const char *const *pAddresses, int Count);
int DDNetLobbyClearPings(void);
int DDNetLobbyResort(void);
int DDNetLobbyFullRevision(uint64_t *pServerRevision, uint64_t *pPingRevision, int *pLoading);

/* Resource workshop (catalog + local library) via the C ABI. */
int DDNetLobbySetUserRoot(const char *pUserRoot);
int DDNetLobbyResourceRefresh(void);
int DDNetLobbyResourceCatalog(char *pOut, int Capacity, int *pLength);
int DDNetLobbyResourceCatalogQuery(const char *pFolder, const char *pSearch, int Sort, char *pOut, int Capacity, int *pLength);
int DDNetLobbyResourceLibrary(char *pOut, int Capacity, int *pLength);
int DDNetLobbyResourceDownload(const char *pHash);
int DDNetLobbyResourceApply(int SlotIndex, const char *pId);
int DDNetLobbyResourceClearActive(int SlotIndex);
int DDNetLobbyResourceClearPointer(int SlotIndex);
int DDNetLobbyResourcePreviewPath(const char *pHash, const char *pUrl, char *pOut, int Capacity, int *pLength);
int DDNetLobbyResourceLocalPath(int SlotIndex, const char *pId, int Kind, char *pOut, int Capacity, int *pLength);
int DDNetLobbyResourceDelete(int SlotIndex, const char *pId);
/* 导入校验（与 Android/HarmonyOS 共用 ABI）：返回 1 合法、0 不合法。 */
int DDNetLobbyValidateTexture(const void *pData, int Length, int Columns, int Rows, int RequireRgba);
int DDNetLobbyValidateDemo(const char *pPath);
int DDNetLobbyResourceImport(int SlotIndex, const char *pSourcePath, const char *pDisplayName);

int DDNetLobbySoundPackImport(const char *pSourcePath);
int DDNetLobbySoundPackClear(void);
int DDNetLobbySoundPackActive(int *pActive);

/* Spectate session organised through the ABI spectate-session start, then
 * queued for the engine with settings read from the ABI settings snapshot.
 * Return QM_SPECTATOR_STATUS_* codes. */
int DDNetLobbyStartSpectate(const char *pServer, const char *pFollowName, const char *pFollowClan,
	const char *pPlayerName, const char *pPlayerClan, int SkinSource, const char *pSkinUrl);
int DDNetLobbyStartDemo(const char *pDemoPath, const char *pPlayerName, const char *pPlayerClan,
	int SkinSource, const char *pSkinUrl);

#ifdef __cplusplus
}
#endif

#endif
