#include "server_list.h"
#include "spectator_util.h"

#include <base/net.h>
#include <base/str.h>

#include <engine/external/json-parser/json.h>
#include <engine/shared/json.h>
#include <engine/shared/serverinfo.h>

#include <algorithm>
#include <cstring>
#include <map>
#include <memory>
#include <utility>

namespace
{

	struct SKnownCommunity
	{
		const char *m_pId;
		const char *m_pName;
	};

	constexpr SKnownCommunity KNOWN_COMMUNITIES[] = {
		{"ddnet", "DDraceNetwork"},
		{"kog", "King of Gores"},
		{"blockworlds", "Blockworlds"},
		{"unique", "Unique"},
		{"ntcn", "新中文社区"},
		{"axiom", "Axiom"},
		{"other", "其他社区"},
	};

	std::string InferCommunity(const std::string &Name, const std::string &GameType)
	{
		if(str_startswith_nocase(Name.c_str(), "DDNet") != nullptr)
		{
			return "ddnet";
		}
		if(str_comp_nocase(GameType.c_str(), "Gores") == 0)
		{
			return "kog";
		}
		return "other";
	}

	const char *KnownCommunityName(const std::string &Id)
	{
		for(const SKnownCommunity &Known : KNOWN_COMMUNITIES)
		{
			if(Id == Known.m_pId)
			{
				return Known.m_pName;
			}
		}
		return nullptr;
	}

} // namespace

bool qm_spectator_api::ParseServerList(const std::string &Body, std::shared_ptr<QmServerListData> *ppData, std::string *pError)
{
	std::unique_ptr<json_value, decltype(&json_value_free)> pRoot(
		JsonParse(reinterpret_cast<const json_char *>(Body.data()), Body.size()),
		json_value_free);
	if(pRoot == nullptr)
	{
		*pError = "server list is not valid JSON";
		return false;
	}
	if(pRoot->type != json_object)
	{
		*pError = "server list root is not an object";
		return false;
	}

	const json_value &Servers = (*pRoot)["servers"];
	if(Servers.type != json_array)
	{
		*pError = "server list is missing servers array";
		return false;
	}

	std::map<std::string, std::string> CommunityNames;
	const json_value &Communities = (*pRoot)["communities"];
	if(Communities.type == json_array)
	{
		for(unsigned int CommunityIndex = 0; CommunityIndex < Communities.u.array.length; CommunityIndex++)
		{
			const json_value &Community = Communities[CommunityIndex];
			if(Community.type != json_object)
			{
				continue;
			}
			const json_value &Id = Community["id"];
			if(Id.type != json_string || Id.u.string.length == 0)
			{
				continue;
			}
			std::string CommunityId = json_string_get(&Id);
			const json_value &Name = Community["name"];
			std::string CommunityName = Name.type == json_string ? json_string_get(&Name) : CommunityId;
			if(CommunityId.size() < sizeof(((QmSpectatorCommunityInfo *)nullptr)->id) &&
				CommunityName.size() < sizeof(((QmSpectatorCommunityInfo *)nullptr)->name))
			{
				CommunityNames[CommunityId] = CommunityName;
			}
		}
	}

	std::shared_ptr<QmServerListData> pData = std::make_shared<QmServerListData>();
	pData->m_Servers.reserve(Servers.u.array.length);

	for(unsigned int ServerIndex = 0; ServerIndex < Servers.u.array.length; ServerIndex++)
	{
		const json_value &Server = Servers[ServerIndex];
		if(Server.type != json_object)
		{
			*pError = "server entry is not an object";
			return false;
		}

		const json_value &Addresses = Server["addresses"];
		const json_value &Info = Server["info"];
		if(Addresses.type != json_array)
		{
			*pError = "server entry is missing addresses array";
			return false;
		}

		CServerInfo2 ParsedInfo;
		if(CServerInfo2::FromJson(&ParsedInfo, &Info))
		{
			continue;
		}

		std::string Address6;
		std::string Address7;
		std::string Connect6;
		std::string Connect7;
		for(unsigned int AddressIndex = 0; AddressIndex < Addresses.u.array.length; AddressIndex++)
		{
			const json_value &Address = Addresses[AddressIndex];
			if(Address.type != json_string)
			{
				*pError = "server address is not a string";
				return false;
			}

			const char *pAddress = json_string_get(&Address);
			const bool IsVersion6 = str_startswith(pAddress, "tw-0.6+udp://") != nullptr;
			const bool IsVersion7 = str_startswith(pAddress, "tw-0.7+udp://") != nullptr;
			if(!IsVersion6 && !IsVersion7)
			{
				continue;
			}

			NETADDR NetAddress;
			if(net_addr_from_url(&NetAddress, pAddress, nullptr, 0) != 0 || NetAddress.port == 0)
			{
				continue;
			}

			char aAddress[NETADDR_MAXSTRSIZE];
			net_addr_str(&NetAddress, aAddress, sizeof(aAddress), true);
			if(IsVersion6 && Address6.empty())
			{
				Address6 = aAddress;
				Connect6 = pAddress;
			}
			else if(IsVersion7 && Address7.empty())
			{
				Address7 = aAddress;
				Connect7 = pAddress;
			}
		}

		const std::string &PreferredAddress = !Address6.empty() ? Address6 : Address7;
		if(PreferredAddress.empty())
		{
			continue;
		}
		const std::string &ConnectAddress = !Connect6.empty() ? Connect6 : Connect7;

		QmServerListServer ParsedServer;
		QmSpectatorServerInfo &OutInfo = ParsedServer.m_Info;
		qm_spectator_api::CopyString(OutInfo.address, PreferredAddress);
		qm_spectator_api::CopyString(OutInfo.connect_address, ConnectAddress);
		qm_spectator_api::CopyString(OutInfo.name, ParsedInfo.m_aName);
		qm_spectator_api::CopyString(OutInfo.map_name, ParsedInfo.m_aMapName);
		qm_spectator_api::CopyString(OutInfo.game_type, ParsedInfo.m_aGameType);
		OutInfo.num_players = static_cast<uint32_t>((std::max)(0, ParsedInfo.m_NumPlayers));
		OutInfo.max_players = static_cast<uint32_t>((std::max)(0, ParsedInfo.m_MaxPlayers));
		OutInfo.ping_ms = -2;
		OutInfo.flags = ParsedInfo.m_Passworded ? QM_SPECTATOR_SERVER_FLAG_PASSWORD : 0;

		const json_value &Location = Server["location"];
		if(Location.type == json_string)
		{
			ParsedServer.m_Location = json_string_get(&Location);
			qm_spectator_api::CopyString(OutInfo.location, ParsedServer.m_Location);
		}

		const json_value &Community = Server["community"].type == json_string ? Server["community"] : Info["community"];
		std::string CommunityId;
		if(Community.type == json_string)
		{
			CommunityId = json_string_get(&Community);
		}
		if(CommunityId.empty())
		{
			CommunityId = InferCommunity(ParsedInfo.m_aName, ParsedInfo.m_aGameType);
		}
		qm_spectator_api::CopyString(OutInfo.community, CommunityId);

		const int NumClients = (std::min)(ParsedInfo.m_NumClients, static_cast<int>(SERVERINFO_MAX_CLIENTS));
		ParsedServer.m_Clients.reserve(NumClients > 0 ? NumClients : 0);
		ParsedServer.m_PublicClients.reserve(NumClients > 0 ? NumClients : 0);
		for(int ClientIndex = 0; ClientIndex < NumClients; ClientIndex++)
		{
			const CServerInfo2::CClient &Client = ParsedInfo.m_aClients[ClientIndex];
			QmServerListClient ParsedClient;
			ParsedClient.m_Name = Client.m_aName;
			ParsedClient.m_Clan = Client.m_aClan;
			ParsedClient.m_SkinName = Client.m_aSkin;
			ParsedClient.m_Country = Client.m_Country;
			ParsedClient.m_Score = Client.m_Score;
			ParsedClient.m_IsAfk = Client.m_IsAfk;
			ParsedClient.m_CustomSkinColors = Client.m_CustomSkinColors;
			ParsedClient.m_CustomSkinColorBody = Client.m_CustomSkinColorBody;
			ParsedClient.m_CustomSkinColorFeet = Client.m_CustomSkinColorFeet;

			QmSpectatorServerClient PublicClient{};
			qm_spectator_api::CopyString(PublicClient.name, ParsedClient.m_Name);
			qm_spectator_api::CopyString(PublicClient.clan, ParsedClient.m_Clan);
			qm_spectator_api::CopyString(PublicClient.skin_name, ParsedClient.m_SkinName);
			PublicClient.country = ParsedClient.m_Country;
			PublicClient.score = ParsedClient.m_Score;
			PublicClient.flags = ParsedClient.m_IsAfk ? QM_SPECTATOR_SERVER_CLIENT_FLAG_AFK : 0;
			if(ParsedClient.m_CustomSkinColors)
			{
				PublicClient.has_color_body = 1;
				PublicClient.has_color_feet = 1;
				PublicClient.color_body = static_cast<uint32_t>(ParsedClient.m_CustomSkinColorBody);
				PublicClient.color_feet = static_cast<uint32_t>(ParsedClient.m_CustomSkinColorFeet);
			}

			ParsedServer.m_Clients.push_back(std::move(ParsedClient));
			ParsedServer.m_PublicClients.push_back(PublicClient);
		}
		OutInfo.client_count = static_cast<uint32_t>(ParsedServer.m_PublicClients.size());

		const bool DuplicateAddress = std::any_of(pData->m_Servers.begin(), pData->m_Servers.end(), [&PreferredAddress](const QmServerListServer &Existing) {
			return std::strcmp(Existing.m_Info.address, PreferredAddress.c_str()) == 0;
		});
		if(DuplicateAddress)
		{
			continue;
		}
		pData->m_Servers.push_back(std::move(ParsedServer));
	}

	pData->m_PublicServers.reserve(pData->m_Servers.size());
	std::map<std::string, std::pair<uint32_t, uint32_t>> CommunityTotals;
	for(QmServerListServer &Server : pData->m_Servers)
	{
		Server.m_Info.clients = Server.m_PublicClients.empty() ? nullptr : Server.m_PublicClients.data();
		const std::string CommunityId = Server.m_Info.community;
		auto &Total = CommunityTotals[CommunityId];
		Total.first++;
		Total.second += Server.m_Info.num_players;
		pData->m_PublicServers.push_back(Server.m_Info);
	}

	std::vector<QmSpectatorCommunityInfo> CommunitiesOut;
	CommunitiesOut.reserve(CommunityTotals.size());
	for(const auto &[CommunityId, Total] : CommunityTotals)
	{
		QmSpectatorCommunityInfo Info{};
		qm_spectator_api::CopyString(Info.id, CommunityId);
		const auto It = CommunityNames.find(CommunityId);
		const char *pName = It != CommunityNames.end() ? It->second.c_str() : KnownCommunityName(CommunityId);
		qm_spectator_api::CopyString(Info.name, pName != nullptr ? pName : CommunityId);
		Info.server_count = Total.first;
		Info.num_players = Total.second;
		CommunitiesOut.push_back(Info);
	}
	std::sort(CommunitiesOut.begin(), CommunitiesOut.end(), [](const QmSpectatorCommunityInfo &Left, const QmSpectatorCommunityInfo &Right) {
		if(Left.server_count != Right.server_count)
		{
			return Left.server_count > Right.server_count;
		}
		const int NameResult = str_comp(Left.name, Right.name);
		if(NameResult != 0)
		{
			return NameResult < 0;
		}
		return str_comp(Left.id, Right.id) < 0;
	});
	pData->m_PublicCommunities = std::move(CommunitiesOut);

	*ppData = std::move(pData);
	return true;
}
