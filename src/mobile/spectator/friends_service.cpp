#include "friends_service.h"

#include "spectator_util.h"

#include <engine/external/json-parser/json.h>
#include <engine/shared/json.h>

#include <algorithm>
#include <cstddef>
#include <utility>

namespace
{

	constexpr size_t MAX_FRIEND_NAME = sizeof(((QmSpectatorFriendInfo *)nullptr)->name);
	constexpr size_t MAX_FRIEND_CLAN = sizeof(((QmSpectatorFriendInfo *)nullptr)->clan);
	constexpr size_t MAX_FRIENDS = 1024;

	bool ValidateFriendKey(const std::string &Name, const std::string &Clan)
	{
		return !(Name.empty() && Clan.empty()) && Name.size() < MAX_FRIEND_NAME && Clan.size() < MAX_FRIEND_CLAN;
	}

} // namespace

QmSpectatorStatus qm_spectator_friends_lookup_player(const char *pName, char *pOut, uint32_t Capacity)
{
	constexpr size_t MAX_NAME = 128;
	const size_t Length = qm_spectator_api::BoundedLength(pName, MAX_NAME + 1);
	if(Length == 0 || Length > MAX_NAME || pOut == nullptr || Capacity == 0)
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	pOut[0] = '\0';

	std::string Url = "https://ddnet.org/players/?json2=";
	constexpr char HEX[] = "0123456789ABCDEF";
	for(size_t Index = 0; Index < Length; ++Index)
	{
		const auto Byte = static_cast<unsigned char>(pName[Index]);
		Url += '%';
		Url += HEX[Byte >> 4];
		Url += HEX[Byte & 15];
	}

	std::string Body, Error;
	if(!qm_spectator_api::FetchJson(Url.c_str(), 2 * 1024 * 1024, 5000, nullptr, &Body, &Error))
		return QM_SPECTATOR_STATUS_NETWORK_ERROR;
	const std::unique_ptr<json_value, decltype(&json_value_free)> pRoot(JsonParse(Body.data(), Body.size()), json_value_free);
	if(!pRoot || pRoot->type != json_object)
		return QM_SPECTATOR_STATUS_INTERNAL_ERROR;
	const json_value &Player = (*pRoot)["player"];
	if(Player.type != json_string || Player.u.string.length == 0 || Player.u.string.length > MAX_NAME)
		return QM_SPECTATOR_STATUS_NOT_FOUND;
	if(Player.u.string.length >= Capacity)
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	std::memcpy(pOut, Player.u.string.ptr, Player.u.string.length);
	pOut[Player.u.string.length] = '\0';
	return QM_SPECTATOR_STATUS_OK;
}

QmSpectatorStatus CQmFriendsService::Add(const std::string &Name, const std::string &Clan, bool Pinned)
{
	if(!ValidateFriendKey(Name, Clan))
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}

	const std::lock_guard<std::mutex> Lock(m_Mutex);
	for(SFriend &Friend : m_Friends)
	{
		if(Friend.m_Name == Name && Friend.m_Clan == Clan)
		{
			if(Pinned && !Friend.m_Pinned)
			{
				Friend.m_Pinned = true;
				m_Revision++;
			}
			return QM_SPECTATOR_STATUS_OK;
		}
	}

	if(m_Friends.size() >= MAX_FRIENDS)
	{
		return QM_SPECTATOR_STATUS_BUSY;
	}

	m_Friends.push_back({Name, Clan, Pinned, m_NextOrder++});
	m_Revision++;
	return QM_SPECTATOR_STATUS_OK;
}

QmSpectatorStatus CQmFriendsService::Remove(const std::string &Name, const std::string &Clan)
{
	if(Name.empty() && Clan.empty())
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}

	const std::lock_guard<std::mutex> Lock(m_Mutex);
	for(auto It = m_Friends.begin(); It != m_Friends.end(); ++It)
	{
		if(It->m_Name == Name && It->m_Clan == Clan)
		{
			m_Friends.erase(It);
			m_Revision++;
			return QM_SPECTATOR_STATUS_OK;
		}
	}
	return QM_SPECTATOR_STATUS_NOT_FOUND;
}

QmSpectatorStatus CQmFriendsService::SetPinned(const std::string &Name, const std::string &Clan, bool Pinned)
{
	if(Name.empty() && Clan.empty())
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}

	const std::lock_guard<std::mutex> Lock(m_Mutex);
	for(SFriend &Friend : m_Friends)
	{
		if(Friend.m_Name == Name && Friend.m_Clan == Clan)
		{
			if(Friend.m_Pinned != Pinned)
			{
				Friend.m_Pinned = Pinned;
				m_Revision++;
			}
			return QM_SPECTATOR_STATUS_OK;
		}
	}
	return QM_SPECTATOR_STATUS_NOT_FOUND;
}

QmSpectatorStatus CQmFriendsService::Refresh()
{
	const std::lock_guard<std::mutex> Lock(m_Mutex);
	m_Revision++;
	return QM_SPECTATOR_STATUS_OK;
}

QmSpectatorStatus CQmFriendsService::Snapshot(const std::shared_ptr<const CQmServerBrowserService::SData> &pData, bool Loading, QmSpectatorFriendsSnapshot *pOut) const
{
	if(pOut == nullptr)
	{
		return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
	}

	const uint64_t DataRevision = pData != nullptr ? pData->m_Revision : 0;
	const std::lock_guard<std::mutex> Lock(m_Mutex);
	if(!m_CacheValid || m_CacheFriendRevision != m_Revision || m_CacheDataRevision != DataRevision || m_CacheLoading != Loading)
	{
		std::vector<SFriend> SortedFriends = m_Friends;
		std::stable_sort(SortedFriends.begin(), SortedFriends.end(), [](const SFriend &Left, const SFriend &Right) {
			if(Left.m_Pinned != Right.m_Pinned)
			{
				return Left.m_Pinned;
			}
			return Left.m_Order < Right.m_Order;
		});

		m_PublishedFriends.clear();
		BuildOutput(SortedFriends, pData.get(), &m_PublishedFriends);
		m_CacheValid = true;
		m_CacheFriendRevision = m_Revision;
		m_CacheDataRevision = DataRevision;
		m_CacheLoading = Loading;
		m_SnapshotRevision++;
	}

	pOut->revision = m_SnapshotRevision;
	pOut->friend_count = static_cast<uint32_t>(m_PublishedFriends.size());
	pOut->loading = Loading ? 1u : 0u;
	pOut->friends = m_PublishedFriends.empty() ? nullptr : m_PublishedFriends.data();
	return QM_SPECTATOR_STATUS_OK;
}

bool CQmFriendsService::Matches(const SFriend &Friend, const CQmServerBrowserService::SClient &Client)
{
	if(Friend.m_Name.empty() && Friend.m_Clan.empty())
	{
		return false;
	}
	if(!Friend.m_Name.empty() && Friend.m_Name != Client.m_Name)
	{
		return false;
	}
	if(!Friend.m_Clan.empty() && Friend.m_Clan != Client.m_Clan)
	{
		return false;
	}
	return true;
}

void CQmFriendsService::BuildOutput(const std::vector<SFriend> &Friends, const CQmServerBrowserService::SData *pData, std::vector<QmSpectatorFriendInfo> *pOut)
{
	for(const SFriend &Friend : Friends)
	{
		bool AnyMatch = false;
		if(pData != nullptr)
		{
			for(const CQmServerBrowserService::SServer &Server : pData->m_Servers)
			{
				bool ServerMatch = false;
				for(const CQmServerBrowserService::SClient &Client : Server.m_Clients)
				{
					if(Matches(Friend, Client))
					{
						ServerMatch = true;
						break;
					}
				}
				if(!ServerMatch)
				{
					continue;
				}

				QmSpectatorFriendInfo Info{};
				qm_spectator_api::CopyString(Info.name, Friend.m_Name);
				qm_spectator_api::CopyString(Info.clan, Friend.m_Clan);
				qm_spectator_api::CopyString(Info.server_address, Server.m_Info.address);
				Info.online = 1;
				Info.pinned = Friend.m_Pinned ? 1u : 0u;
				pOut->push_back(Info);
				AnyMatch = true;
			}
		}

		if(!AnyMatch)
		{
			QmSpectatorFriendInfo Info{};
			qm_spectator_api::CopyString(Info.name, Friend.m_Name);
			qm_spectator_api::CopyString(Info.clan, Friend.m_Clan);
			Info.online = 0;
			Info.pinned = Friend.m_Pinned ? 1u : 0u;
			pOut->push_back(Info);
		}
	}
}
