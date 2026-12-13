#include "friends_service.h"

#include "spectator_util.h"

#include <base/str.h>

#include <algorithm>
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

QmSpectatorStatus CQmFriendsService::Replace(const std::vector<SFriend> &Friends)
{
	if(Friends.size() > MAX_FRIENDS)
	{
		return QM_SPECTATOR_STATUS_BUSY;
	}
	for(const SFriend &Friend : Friends)
	{
		if(!ValidateFriendKey(Friend.m_Name, Friend.m_Clan))
		{
			return QM_SPECTATOR_STATUS_INVALID_ARGUMENT;
		}
	}

	const std::lock_guard<std::mutex> Lock(m_Mutex);
	std::vector<SFriend> Unique;
	Unique.reserve(Friends.size());
	for(const SFriend &Friend : Friends)
	{
		const bool Duplicate = std::any_of(Unique.begin(), Unique.end(), [&](const SFriend &Existing) {
			return Existing.m_Name == Friend.m_Name && Existing.m_Clan == Friend.m_Clan;
		});
		if(Duplicate)
		{
			continue;
		}
		SFriend Entry = Friend;
		Entry.m_Order = Unique.size() + 1;
		Unique.push_back(std::move(Entry));
	}

	bool Changed = Unique.size() != m_Friends.size();
	if(!Changed)
	{
		for(size_t Index = 0; Index < Unique.size(); Index++)
		{
			if(Unique[Index].m_Name != m_Friends[Index].m_Name || Unique[Index].m_Clan != m_Friends[Index].m_Clan ||
				Unique[Index].m_Pinned != m_Friends[Index].m_Pinned ||
				Unique[Index].m_Note != m_Friends[Index].m_Note ||
				Unique[Index].m_Category != m_Friends[Index].m_Category)
			{
				Changed = true;
				break;
			}
		}
	}
	if(!Changed)
	{
		return QM_SPECTATOR_STATUS_OK;
	}

	m_Friends = std::move(Unique);
	m_NextOrder = m_Friends.size() + 1;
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
	if(!Friend.m_Name.empty() && str_utf8_comp_nocase(Friend.m_Name.c_str(), Client.m_Name.c_str()) != 0)
	{
		return false;
	}
	if(!Friend.m_Clan.empty() && str_utf8_comp_nocase(Friend.m_Clan.c_str(), Client.m_Clan.c_str()) != 0)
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
				for(const CQmServerBrowserService::SClient &Client : Server.m_Clients)
				{
					if(!Matches(Friend, Client))
					{
						continue;
					}
					qm_spectator_api::CopyString(Info.client_name, Client.m_Name);
					qm_spectator_api::CopyString(Info.client_clan, Client.m_Clan);
					break;
				}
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

std::vector<qm_spectator_api::SLobbyFriend> CQmFriendsService::CollectFriends(const std::shared_ptr<const CQmServerBrowserService::SData> &pData) const
{
	const std::lock_guard<std::mutex> Lock(m_Mutex);
	std::vector<qm_spectator_api::SLobbyFriend> Out;
	Out.reserve(m_Friends.size());
	for(const SFriend &Friend : m_Friends)
	{
		qm_spectator_api::SLobbyFriend Entry;
		Entry.m_Name = Friend.m_Name;
		Entry.m_Clan = Friend.m_Clan;
		Entry.m_Note = Friend.m_Note;
		Entry.m_Category = Friend.m_Category;
		Entry.m_Pinned = Friend.m_Pinned;
		if(pData != nullptr)
		{
			for(const CQmServerBrowserService::SServer &Server : pData->m_Servers)
			{
				for(const CQmServerBrowserService::SClient &Client : Server.m_Clients)
				{
					if(!Matches(Friend, Client))
					{
						continue;
					}
					qm_spectator_api::SLobbyFriendServer Found;
					Found.m_Address = Server.m_Info.address;
					Found.m_ClientName = Client.m_Name;
					Found.m_ClientClan = Client.m_Clan;
					Found.m_ClientSkin = Client.m_SkinName;
					Found.m_ClientCountry = Client.m_Country;
					Found.m_HasColorBody = Client.m_CustomSkinColors;
					Found.m_ColorBody = static_cast<uint32_t>(Client.m_CustomSkinColorBody);
					Found.m_HasColorFeet = Client.m_CustomSkinColors;
					Found.m_ColorFeet = static_cast<uint32_t>(Client.m_CustomSkinColorFeet);
					Entry.m_Servers.push_back(std::move(Found));
					break;
				}
			}
		}
		Entry.m_Online = !Entry.m_Servers.empty();
		Out.push_back(std::move(Entry));
	}
	return Out;
}
