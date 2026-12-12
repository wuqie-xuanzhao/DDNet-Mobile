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
	char *pError, int ErrorCapacity);
int DDNetRconPollLog(void *pHandle, char *pOut, int Capacity, int *pLength, int *pDropped);
int DDNetRconPlayers(void *pHandle, int *pCount, int *pComplete);
int DDNetRconPlayerAt(void *pHandle, int Index, int *pId, char *pName, int NameCapacity,
	char *pAddress, int AddressCapacity, char *pClient, int ClientCapacity);

void DDNetIosMenuAction(int Action);
int DDNetIosMenuHideHud(void);
int DDNetIosMenuVsync(void);
const char *DDNetIosMenuServerAddress(void);

int DDNetLobbyServerRefresh(void);
int DDNetLobbyServerSnapshot(char *pOut, int Capacity, int *pLength);
int DDNetLobbyFriendsReplace(const char *pJson);
int DDNetLobbyQuerySet(const char *pJson);
int DDNetLobbyView(char *pOut, int Capacity, int *pLength);

#ifdef __cplusplus
}
#endif

#endif
