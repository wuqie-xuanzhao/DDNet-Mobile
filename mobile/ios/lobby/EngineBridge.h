#ifndef IOS_LOBBY_ENGINE_BRIDGE_H
#define IOS_LOBBY_ENGINE_BRIDGE_H

#include "spectator_api.h"

#ifdef __cplusplus
extern "C" {
#endif

void *DDNetRconCreate(void);
void DDNetRconDestroy(void *pHandle);
int DDNetRconConnect(void *pHandle, const char *pAddress, int TimeoutMs);
int DDNetRconAuth(void *pHandle, const char *pPassword);
int DDNetRconExecute(void *pHandle, const char *pCommand);
int DDNetRconStatus(void *pHandle);
int DDNetRconDisconnect(void *pHandle);
int DDNetRconSnapshot(void *pHandle, int *pState, int *pConnected, char *pAddress, int AddressCapacity,
	char *pError, int ErrorCapacity, uint64_t *pRevision);
int DDNetRconPollLog(void *pHandle, char *pOut, int Capacity, int *pLength, int *pDropped);
int DDNetRconPlayers(void *pHandle, int *pCount, int *pComplete);
int DDNetRconPlayerAt(void *pHandle, int Index, int *pId, char *pName, int NameCapacity,
	char *pAddress, int AddressCapacity, char *pClient, int ClientCapacity, int *pFlags);

void DDNetIosMenuAction(int Action);
int DDNetIosMenuHideHud(void);
int DDNetIosMenuVsync(void);
const char *DDNetIosMenuServerAddress(void);

int DDNetLobbyServerRefresh(void);
int DDNetLobbyServerSnapshot(char *pOut, int Capacity, int *pLength);
int DDNetLobbyFriendsReplace(const char *pJson);
int DDNetLobbyQuerySet(const char *pJson);
int DDNetLobbyView(char *pOut, int Capacity, int *pLength);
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
int DDNetLobbySettingsApply(int FrameRate, int AutoSpectate, int HideHud, int Vsync);
int DDNetLobbySettingsSnapshot(int *pFrameRate, int *pAutoSpectate, int *pHideHud, int *pVsync,
	uint64_t *pRevision);

/* ABI async ping handle (start/poll/cancel/destroy). */
void *DDNetLobbyPingStart(const char *pAddress, int TimeoutMs);
int DDNetLobbyPingPoll(void *pRequest, int *pState, int *pLatencyMs);
int DDNetLobbyPingCancel(void *pRequest);
void DDNetLobbyPingDestroy(void *pRequest);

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
