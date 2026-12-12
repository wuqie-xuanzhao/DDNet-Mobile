#include <mobile/spectator/spectator_api.h>

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <vector>

namespace
{

	QmSpectator *Handle(void *pHandle)
	{
		return static_cast<QmSpectator *>(pHandle);
	}

	void CopyOut(const char *pSource, char *pOut, int Capacity)
	{
		if(pOut == nullptr || Capacity <= 0)
			return;
		const size_t Length = std::min(std::strlen(pSource), static_cast<size_t>(Capacity - 1));
		std::memcpy(pOut, pSource, Length);
		pOut[Length] = '\0';
	}

	// The C ABI fills caller-provided storage. Keep one buffer per UI thread so
	// Swift can read the player list without allocating C memory itself.
	thread_local std::vector<QmSpectatorRconPlayer> s_Players;
	thread_local int s_PlayerCount = 0;

} // namespace

extern "C" {

void *DDNetRconCreate(void)
{
	QmSpectator *pHandle = nullptr;
	if(qm_spectator_create(&pHandle) != QM_SPECTATOR_STATUS_OK)
		return nullptr;
	return pHandle;
}

void DDNetRconDestroy(void *pHandle)
{
	qm_spectator_destroy(Handle(pHandle));
}

int DDNetRconConnect(void *pHandle, const char *pAddress, int TimeoutMs, const char *pPassword)
{
	return static_cast<int>(qm_spectator_rcon_session_connect(Handle(pHandle), pAddress,
		TimeoutMs > 0 ? static_cast<uint32_t>(TimeoutMs) : 0, "", pPassword));
}

int DDNetRconExecute(void *pHandle, const char *pCommand)
{
	return static_cast<int>(qm_spectator_rcon_session_execute(Handle(pHandle), pCommand));
}

int DDNetRconDisconnect(void *pHandle)
{
	return static_cast<int>(qm_spectator_rcon_session_disconnect(Handle(pHandle)));
}

int DDNetRconSnapshot(void *pHandle, int *pState, int *pConnected, char *pAddress, int AddressCapacity,
	char *pError, int ErrorCapacity, uint64_t *pRevision, int *pComplete)
{
	QmSpectatorRconSessionSnapshot Snapshot{};
	Snapshot.struct_size = sizeof(Snapshot);
	if(s_Players.size() < 64)
		s_Players.resize(64);
	QmSpectatorRconPlayersSnapshot PlayersSnapshot{};
	PlayersSnapshot.struct_size = sizeof(PlayersSnapshot);
	PlayersSnapshot.players = s_Players.data();
	PlayersSnapshot.capacity = static_cast<uint32_t>(s_Players.size());
	QmSpectatorStatus Status = qm_spectator_rcon_session_admin_snapshot(Handle(pHandle), &Snapshot, &PlayersSnapshot);
	if(Status == QM_SPECTATOR_STATUS_OK && PlayersSnapshot.player_count > PlayersSnapshot.capacity)
	{
		s_Players.resize(PlayersSnapshot.player_count);
		PlayersSnapshot.players = s_Players.data();
		PlayersSnapshot.capacity = static_cast<uint32_t>(s_Players.size());
		PlayersSnapshot.struct_size = sizeof(PlayersSnapshot);
		Status = qm_spectator_rcon_session_admin_snapshot(Handle(pHandle), &Snapshot, &PlayersSnapshot);
	}
	if(Status != QM_SPECTATOR_STATUS_OK)
		return static_cast<int>(Status);
	if(pState != nullptr)
		*pState = static_cast<int>(Snapshot.state);
	if(pConnected != nullptr)
		*pConnected = static_cast<int>(Snapshot.connected);
	if(pRevision != nullptr)
		*pRevision = Snapshot.revision;
	s_PlayerCount = static_cast<int>(PlayersSnapshot.player_count);
	if(pComplete != nullptr)
		*pComplete = static_cast<int>(PlayersSnapshot.complete);
	CopyOut(Snapshot.server_address, pAddress, AddressCapacity);
	CopyOut(Snapshot.last_error, pError, ErrorCapacity);
	return 0;
}

int DDNetRconPollLog(void *pHandle, char *pOut, int Capacity, int *pLength, int *pDropped)
{
	uint32_t Length = 0;
	uint32_t Dropped = 0;
	const QmSpectatorStatus Status = qm_spectator_rcon_session_poll_log(Handle(pHandle), pOut,
		Capacity > 0 ? static_cast<uint32_t>(Capacity) : 0, &Length, &Dropped);
	if(pLength != nullptr)
		*pLength = static_cast<int>(Length);
	if(pDropped != nullptr)
		*pDropped = static_cast<int>(Dropped);
	return static_cast<int>(Status);
}

// 玩家列表读上一次 DDNetRconSnapshot 填进缓存的同一份数据，不再单独取快照。
int DDNetRconPlayers(void *pHandle, int *pCount, int *pComplete)
{
	(void)pHandle;
	(void)pComplete;
	if(pCount == nullptr)
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	*pCount = s_PlayerCount;
	return 0;
}

int DDNetRconPlayerAt(void *pHandle, int Index, int *pId, char *pName, int NameCapacity,
	char *pAddress, int AddressCapacity, char *pClient, int ClientCapacity, int *pFlags)
{
	if(pHandle == nullptr || Index < 0 || Index >= s_PlayerCount)
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	const QmSpectatorRconPlayer &Player = s_Players[static_cast<size_t>(Index)];
	if(pId != nullptr)
		*pId = Player.id;
	CopyOut(Player.name, pName, NameCapacity);
	CopyOut(Player.address, pAddress, AddressCapacity);
	CopyOut(Player.client, pClient, ClientCapacity);
	if(pFlags != nullptr)
		*pFlags = static_cast<int>(Player.flags);
	return 0;
}

} // extern "C"
