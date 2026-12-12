#ifndef MOBILE_SPECTATOR_SNAPSHOT_JSON_H
#define MOBILE_SPECTATOR_SNAPSHOT_JSON_H

#include "spectator_api.h"

#include <cstdint>
#include <string>
#include <vector>

struct QmServerListData;

namespace qm_spectator_api
{
	struct SQmFriendEntry
	{
		std::string m_Name;
		std::string m_Clan;
		bool m_Pinned = false;
		std::string m_Note;
		std::string m_Category;
	};

	std::string BuildServerSnapshotJson(const QmServerListData *pData, bool Loading, uint64_t Revision);
	std::string BuildFriendsSnapshotJson(const QmSpectatorFriendInfo *pFriends, uint32_t FriendCount, bool Loading, uint64_t Revision);
	bool ParseFriendsJson(const char *pJson, std::vector<SQmFriendEntry> *pOut, std::string *pError);
} // namespace qm_spectator_api

#endif
