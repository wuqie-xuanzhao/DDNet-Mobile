#ifndef MOBILE_SPECTATOR_FRIENDS_SERVICE_H
#define MOBILE_SPECTATOR_FRIENDS_SERVICE_H

#include "lobby_view.h"
#include "server_browser_service.h"
#include "spectator_api.h"

#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

class CQmFriendsService
{
public:
	struct SFriend
	{
		std::string m_Name;
		std::string m_Clan;
		bool m_Pinned = false;
		uint64_t m_Order = 0;
		std::string m_Note;
		std::string m_Category;
	};

	CQmFriendsService() = default;

	QmSpectatorStatus Add(const std::string &Name, const std::string &Clan, bool Pinned);
	QmSpectatorStatus Remove(const std::string &Name, const std::string &Clan);
	QmSpectatorStatus SetPinned(const std::string &Name, const std::string &Clan, bool Pinned);
	QmSpectatorStatus Replace(const std::vector<SFriend> &Friends);
	QmSpectatorStatus Refresh();

	QmSpectatorStatus Snapshot(const std::shared_ptr<const CQmServerBrowserService::SData> &pData, bool Loading, QmSpectatorFriendsSnapshot *pOut) const;
	// 折叠后的每位好友条目（同名多服逐台 server），不做分组排序，留给 lobby_view 统一规则处理。
	std::vector<qm_spectator_api::SLobbyFriend> CollectFriends(const std::shared_ptr<const CQmServerBrowserService::SData> &pData) const;

private:
	static bool Matches(const SFriend &Friend, const CQmServerBrowserService::SClient &Client);
	static void BuildOutput(const std::vector<SFriend> &Friends, const CQmServerBrowserService::SData *pData, std::vector<QmSpectatorFriendInfo> *pOut);

	mutable std::mutex m_Mutex;
	std::vector<SFriend> m_Friends;
	uint64_t m_NextOrder = 1;
	uint64_t m_Revision = 1;
	mutable uint64_t m_SnapshotRevision = 1;
	mutable std::vector<QmSpectatorFriendInfo> m_PublishedFriends;
	mutable bool m_CacheValid = false;
	mutable uint64_t m_CacheFriendRevision = 0;
	mutable uint64_t m_CacheDataRevision = 0;
	mutable bool m_CacheLoading = false;
};

#endif
