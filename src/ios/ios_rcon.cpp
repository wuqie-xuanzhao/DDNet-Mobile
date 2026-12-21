#include <mobile/spectator/spectator_api.h>

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <vector>

namespace
{

	class CIosRcon
	{
	public:
		QmSpectator *m_pHandle = nullptr;
		std::vector<QmSpectatorRconPlayer> m_Players;
		int m_PlayerCount = 0;
		int m_PlayersComplete = 0;
	};

	CIosRcon *Handle(void *pHandle)
	{
		return static_cast<CIosRcon *>(pHandle);
	}

	void CopyOut(const char *pSource, char *pOut, int Capacity)
	{
		if(pOut == nullptr || Capacity <= 0)
			return;
		const size_t Length = std::min(std::strlen(pSource), static_cast<size_t>(Capacity - 1));
		std::memcpy(pOut, pSource, Length);
		pOut[Length] = '\0';
	}

} // namespace

extern "C" {

void *DDNetRconCreate(void)
{
	QmSpectatorVersion Version{};
	Version.struct_size = sizeof(Version);
	if(qm_spectator_get_version(&Version) != QM_SPECTATOR_STATUS_OK || Version.abi_version != QM_SPECTATOR_ABI_VERSION)
	{
		return nullptr;
	}
	CIosRcon *pRcon = new CIosRcon();
	if(qm_spectator_create(&pRcon->m_pHandle) != QM_SPECTATOR_STATUS_OK)
	{
		delete pRcon;
		return nullptr;
	}
	return pRcon;
}

void DDNetRconDestroy(void *pHandle)
{
	CIosRcon *pRcon = Handle(pHandle);
	if(pRcon == nullptr)
		return;
	qm_spectator_destroy(pRcon->m_pHandle);
	delete pRcon;
}

int DDNetRconNormalizeAddress(const char *pInput, char *pOut, int Capacity)
{
	if(pOut == nullptr || Capacity <= 0)
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	return static_cast<int>(qm_spectator_rcon_normalize_address(pInput, pOut, static_cast<uint32_t>(Capacity)));
}

int DDNetRconConnect(void *pHandle, const char *pAddress, int TimeoutMs, const char *pUsername, const char *pPassword)
{
	CIosRcon *pRcon = Handle(pHandle);
	if(pRcon == nullptr)
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	return static_cast<int>(qm_spectator_rcon_session_connect(pRcon->m_pHandle, pAddress,
		TimeoutMs > 0 ? static_cast<uint32_t>(TimeoutMs) : 0, pUsername, pPassword));
}

int DDNetRconExecute(void *pHandle, const char *pCommand)
{
	CIosRcon *pRcon = Handle(pHandle);
	if(pRcon == nullptr)
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	return static_cast<int>(qm_spectator_rcon_session_execute(pRcon->m_pHandle, pCommand));
}

int DDNetRconPlayerAction(void *pHandle, int PlayerId, const char *pExpectedName, int Action, int Duration, const char *pReason)
{
	CIosRcon *pRcon = Handle(pHandle);
	if(pRcon == nullptr || Duration < 0)
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	return static_cast<int>(qm_spectator_rcon_session_player_action(pRcon->m_pHandle, PlayerId, pExpectedName,
		static_cast<uint32_t>(Action), static_cast<uint32_t>(Duration), pReason));
}

int DDNetRconDisconnect(void *pHandle)
{
	CIosRcon *pRcon = Handle(pHandle);
	if(pRcon == nullptr)
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	return static_cast<int>(qm_spectator_rcon_session_disconnect(pRcon->m_pHandle));
}

int DDNetRconSnapshot(void *pHandle, int *pState, int *pConnected, char *pAddress, int AddressCapacity,
	char *pError, int ErrorCapacity, uint64_t *pRevision, int *pComplete)
{
	CIosRcon *pRcon = Handle(pHandle);
	if(pRcon == nullptr)
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	QmSpectatorRconSessionSnapshot Snapshot{};
	Snapshot.struct_size = sizeof(Snapshot);
	if(pRcon->m_Players.size() < 64)
		pRcon->m_Players.resize(64);
	QmSpectatorRconPlayersSnapshot PlayersSnapshot{};
	PlayersSnapshot.struct_size = sizeof(PlayersSnapshot);
	PlayersSnapshot.players = pRcon->m_Players.data();
	PlayersSnapshot.capacity = static_cast<uint32_t>(pRcon->m_Players.size());
	QmSpectatorStatus Status = qm_spectator_rcon_session_admin_snapshot(
		pRcon->m_pHandle, &Snapshot, &PlayersSnapshot);
	if(Status == QM_SPECTATOR_STATUS_OK && PlayersSnapshot.player_count > PlayersSnapshot.capacity)
	{
		pRcon->m_Players.resize(PlayersSnapshot.player_count);
		PlayersSnapshot.players = pRcon->m_Players.data();
		PlayersSnapshot.capacity = static_cast<uint32_t>(pRcon->m_Players.size());
		PlayersSnapshot.struct_size = sizeof(PlayersSnapshot);
		Status = qm_spectator_rcon_session_admin_snapshot(
			pRcon->m_pHandle, &Snapshot, &PlayersSnapshot);
	}
	if(Status != QM_SPECTATOR_STATUS_OK)
		return static_cast<int>(Status);
	if(pState != nullptr)
		*pState = static_cast<int>(Snapshot.state);
	if(pConnected != nullptr)
		*pConnected = static_cast<int>(Snapshot.connected);
	if(pRevision != nullptr)
		*pRevision = Snapshot.revision;
	pRcon->m_PlayerCount = static_cast<int>(PlayersSnapshot.player_count);
	pRcon->m_PlayersComplete = static_cast<int>(PlayersSnapshot.complete);
	if(pComplete != nullptr)
		*pComplete = pRcon->m_PlayersComplete;
	CopyOut(Snapshot.server_address, pAddress, AddressCapacity);
	CopyOut(Snapshot.last_error, pError, ErrorCapacity);
	return 0;
}

int DDNetRconPollLog(void *pHandle, char *pOut, int Capacity, int *pLength, int *pDropped)
{
	CIosRcon *pRcon = Handle(pHandle);
	if(pRcon == nullptr)
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	uint32_t Length = 0;
	uint32_t Dropped = 0;
	const QmSpectatorStatus Status = qm_spectator_rcon_session_poll_log(pRcon->m_pHandle, pOut,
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
	CIosRcon *pRcon = Handle(pHandle);
	if(pRcon == nullptr || pCount == nullptr)
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	*pCount = pRcon->m_PlayerCount;
	if(pComplete != nullptr)
		*pComplete = pRcon->m_PlayersComplete;
	return 0;
}

int DDNetRconPlayerAt(void *pHandle, int Index, int *pId, char *pName, int NameCapacity,
	char *pAddress, int AddressCapacity, char *pClient, int ClientCapacity, int *pFlags)
{
	CIosRcon *pRcon = Handle(pHandle);
	if(pRcon == nullptr || Index < 0 || Index >= pRcon->m_PlayerCount ||
		static_cast<size_t>(Index) >= pRcon->m_Players.size())
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	const QmSpectatorRconPlayer &Player = pRcon->m_Players[static_cast<size_t>(Index)];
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
