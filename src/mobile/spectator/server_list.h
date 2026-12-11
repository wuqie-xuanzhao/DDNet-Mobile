#ifndef MOBILE_SPECTATOR_SERVER_LIST_H
#define MOBILE_SPECTATOR_SERVER_LIST_H

#include "spectator_api.h"

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

struct QmServerListClient
{
	std::string m_Name;
	std::string m_Clan;
	std::string m_SkinName;
	int m_Country = -1;
	int m_Score = 0;
	bool m_IsAfk = false;
	bool m_CustomSkinColors = false;
	int m_CustomSkinColorBody = 0;
	int m_CustomSkinColorFeet = 0;
};

struct QmServerListCommunity
{
	std::string m_Id;
	std::string m_Name;
};

struct QmServerListServer
{
	QmSpectatorServerInfo m_Info{};
	std::vector<QmServerListClient> m_Clients;
	std::vector<QmSpectatorServerClient> m_PublicClients;
	std::string m_Location;
	std::string m_ConnectAddress;
};

struct QmServerListData
{
	uint64_t m_Revision = 0;
	std::vector<QmServerListServer> m_Servers;
	std::vector<QmSpectatorServerInfo> m_PublicServers;
	std::vector<QmSpectatorCommunityInfo> m_PublicCommunities;
};

namespace qm_spectator_api
{
	bool ParseServerList(const std::string &Body, std::shared_ptr<QmServerListData> *ppData, std::string *pError);
}

#endif
