#include "snapshot_json.h"

#include "map_difficulty.h"
#include "ping_cache.h"
#include "server_list.h"
#include "spectator_util.h"

#include <base/str.h>

#include <engine/external/json-parser/json.h>
#include <engine/shared/json.h>

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <memory>

namespace
{

	constexpr size_t MAX_FRIEND_NAME = sizeof(((QmSpectatorFriendInfo *)nullptr)->name);
	constexpr size_t MAX_FRIEND_CLAN = sizeof(((QmSpectatorFriendInfo *)nullptr)->clan);

	void AppendEscaped(std::string *pOut, const char *pValue)
	{
		if(pValue == nullptr)
		{
			return;
		}
		static constexpr char HEX[] = "0123456789abcdef";
		for(const unsigned char *pCursor = reinterpret_cast<const unsigned char *>(pValue); *pCursor != '\0'; pCursor++)
		{
			const unsigned char Ch = *pCursor;
			switch(Ch)
			{
			case '"':
				pOut->append("\\\"");
				break;
			case '\\':
				pOut->append("\\\\");
				break;
			case '\n':
				pOut->append("\\n");
				break;
			case '\r':
				pOut->append("\\r");
				break;
			case '\t':
				pOut->append("\\t");
				break;
			default:
				if(Ch < 0x20)
				{
					pOut->append("\\u00");
					pOut->push_back(HEX[Ch >> 4]);
					pOut->push_back(HEX[Ch & 15]);
				}
				else
				{
					pOut->push_back(static_cast<char>(Ch));
				}
				break;
			}
		}
	}

	void AppendString(std::string *pOut, const char *pValue)
	{
		pOut->push_back('"');
		AppendEscaped(pOut, pValue);
		pOut->push_back('"');
	}

	void AppendNumber(std::string *pOut, long long Value)
	{
		char aBuffer[32];
		const int Length = std::snprintf(aBuffer, sizeof(aBuffer), "%lld", Value);
		if(Length > 0)
		{
			pOut->append(aBuffer, static_cast<size_t>(Length));
		}
	}

	void AppendUnsigned(std::string *pOut, unsigned long long Value)
	{
		char aBuffer[32];
		const int Length = std::snprintf(aBuffer, sizeof(aBuffer), "%llu", Value);
		if(Length > 0)
		{
			pOut->append(aBuffer, static_cast<size_t>(Length));
		}
	}

	void AppendBool(std::string *pOut, bool Value)
	{
		pOut->append(Value ? "true" : "false");
	}

} // namespace

void qm_spectator_api::AppendServerClientsJson(std::string *pOut, const QmSpectatorServerInfo &Server)
{
	if(pOut == nullptr)
	{
		return;
	}
	pOut->push_back('[');
	for(uint32_t ClientIndex = 0; ClientIndex < Server.client_count; ClientIndex++)
	{
		if(Server.clients == nullptr)
		{
			break;
		}
		const QmSpectatorServerClient &Client = Server.clients[ClientIndex];
		if(ClientIndex != 0)
		{
			pOut->push_back(',');
		}
		pOut->append("{\"name\":");
		AppendString(pOut, Client.name);
		pOut->append(",\"clan\":");
		AppendString(pOut, Client.clan);
		pOut->append(",\"skin\":");
		AppendString(pOut, Client.skin_name);
		pOut->append(",\"country\":");
		AppendNumber(pOut, Client.country);
		pOut->append(",\"score\":");
		AppendNumber(pOut, Client.score);
		pOut->append(",\"afk\":");
		AppendBool(pOut, (Client.flags & QM_SPECTATOR_SERVER_CLIENT_FLAG_AFK) != 0);
		if(Client.has_color_body != 0)
		{
			pOut->append(",\"color_body\":");
			AppendUnsigned(pOut, Client.color_body);
		}
		if(Client.has_color_feet != 0)
		{
			pOut->append(",\"color_feet\":");
			AppendUnsigned(pOut, Client.color_feet);
		}
		pOut->push_back('}');
	}
	pOut->push_back(']');
}

std::string qm_spectator_api::BuildServerClientsJson(const QmServerListData *pData, const char *pAddress)
{
	if(pData == nullptr || pAddress == nullptr || pAddress[0] == '\0')
	{
		return "{\"found\":false,\"clients\":[]}";
	}
	std::string Normalized;
	NormalizeServerAddress(pAddress, &Normalized);
	for(const QmServerListServer &Server : pData->m_Servers)
	{
		if(std::strcmp(Server.m_Info.address, pAddress) == 0 ||
			(!Normalized.empty() && std::strcmp(Server.m_Info.address, Normalized.c_str()) == 0))
		{
			std::string Out = "{\"found\":true,\"clients\":";
			AppendServerClientsJson(&Out, Server.m_Info);
			Out.push_back('}');
			return Out;
		}
	}
	return "{\"found\":false,\"clients\":[]}";
}

std::string qm_spectator_api::BuildServerSnapshotJson(const QmServerListData *pData, bool Loading, uint64_t Revision,
	const SPingCacheSnapshot *pPingCache, const SQmMapDifficultySnapshot *pDifficulty)
{
	std::string Out;
	Out.reserve(pData != nullptr ? pData->m_PublicServers.size() * 320 + 256 : 128);
	Out.append("{\"revision\":");
	AppendUnsigned(&Out, Revision);
	Out.append(",\"loading\":");
	AppendBool(&Out, Loading);
	Out.append(",\"communities\":[");
	if(pData != nullptr)
	{
		for(size_t Index = 0; Index < pData->m_PublicCommunities.size(); Index++)
		{
			const QmSpectatorCommunityInfo &Community = pData->m_PublicCommunities[Index];
			if(Index != 0)
			{
				Out.push_back(',');
			}
			Out.append("{\"id\":");
			AppendString(&Out, Community.id);
			Out.append(",\"name\":");
			AppendString(&Out, Community.name);
			Out.append(",\"servers\":");
			AppendUnsigned(&Out, Community.server_count);
			Out.append(",\"players\":");
			AppendUnsigned(&Out, Community.num_players);
			Out.push_back('}');
		}
	}
	Out.append("],\"servers\":[");
	if(pData != nullptr)
	{
		// 全量快照的默认顺序在 C++ 统一定义：人数降序、名称升序，三端不再各自本地排序。
		std::vector<const QmSpectatorServerInfo *> OrderedServers;
		OrderedServers.reserve(pData->m_PublicServers.size());
		for(const QmSpectatorServerInfo &Server : pData->m_PublicServers)
		{
			OrderedServers.push_back(&Server);
		}
		std::stable_sort(OrderedServers.begin(), OrderedServers.end(), [](const QmSpectatorServerInfo *pLeft, const QmSpectatorServerInfo *pRight) {
			if(pLeft->num_players != pRight->num_players)
			{
				return pLeft->num_players > pRight->num_players;
			}
			const int NameResult = str_utf8_comp_nocase(pLeft->name, pRight->name);
			if(NameResult != 0)
			{
				return NameResult < 0;
			}
			return str_comp(pLeft->address, pRight->address) < 0;
		});
		for(size_t ServerIndex = 0; ServerIndex < OrderedServers.size(); ServerIndex++)
		{
			const QmSpectatorServerInfo &Server = *OrderedServers[ServerIndex];
			if(ServerIndex != 0)
			{
				Out.push_back(',');
			}
			Out.append("{\"address\":");
			AppendString(&Out, Server.address);
			Out.append(",\"connect_address\":");
			AppendString(&Out, Server.connect_address);
			Out.append(",\"name\":");
			AppendString(&Out, Server.name);
			Out.append(",\"map\":");
			AppendString(&Out, Server.map_name);
			Out.append(",\"game_type\":");
			AppendString(&Out, Server.game_type);
			Out.append(",\"community\":");
			AppendString(&Out, Server.community);
			Out.append(",\"location\":");
			AppendString(&Out, Server.location);
			Out.append(",\"players\":");
			AppendUnsigned(&Out, Server.num_players);
			Out.append(",\"max_players\":");
			AppendUnsigned(&Out, Server.max_players);
			Out.append(",\"ping_ms\":");
			const int PingMs = pPingCache != nullptr ? pPingCache->Lookup(Server.address) : Server.ping_ms;
			AppendNumber(&Out, PingMs);
			Out.append(",\"flags\":");
			AppendUnsigned(&Out, Server.flags);
			if(pDifficulty != nullptr && std::strcmp(Server.community, "ddnet") == 0)
			{
				const std::string Diff = ResolveMapDifficultyLabel(*pDifficulty, Server.map_name, Server.name);
				if(!Diff.empty())
				{
					Out.append(",\"map_difficulty\":");
					AppendString(&Out, Diff.c_str());
				}
			}
			Out.append(",\"clients\":");
			AppendServerClientsJson(&Out, Server);
			Out.push_back('}');
		}
	}
	Out.append("]}");
	return Out;
}

std::string qm_spectator_api::BuildFriendsSnapshotJson(const QmSpectatorFriendInfo *pFriends, uint32_t FriendCount, bool Loading, uint64_t Revision)
{
	std::string Out;
	Out.reserve(pFriends != nullptr ? static_cast<size_t>(FriendCount) * 192 + 128 : 128);
	Out.append("{\"revision\":");
	AppendUnsigned(&Out, Revision);
	Out.append(",\"loading\":");
	AppendBool(&Out, Loading);
	Out.append(",\"friends\":[");
	for(uint32_t Index = 0; Index < FriendCount && pFriends != nullptr; Index++)
	{
		const QmSpectatorFriendInfo &Friend = pFriends[Index];
		if(Index != 0)
		{
			Out.push_back(',');
		}
		Out.append("{\"name\":");
		AppendString(&Out, Friend.name);
		Out.append(",\"clan\":");
		AppendString(&Out, Friend.clan);
		Out.append(",\"server_address\":");
		AppendString(&Out, Friend.server_address);
		Out.append(",\"client_name\":");
		AppendString(&Out, Friend.client_name);
		Out.append(",\"client_clan\":");
		AppendString(&Out, Friend.client_clan);
		Out.append(",\"online\":");
		AppendUnsigned(&Out, Friend.online);
		Out.append(",\"pinned\":");
		AppendUnsigned(&Out, Friend.pinned);
		Out.push_back('}');
	}
	Out.append("]}");
	return Out;
}

bool qm_spectator_api::ParseFriendsJson(const char *pJson, std::vector<SQmFriendEntry> *pOut, std::string *pError)
{
	if(pJson == nullptr)
	{
		*pError = "friend list is null";
		return false;
	}
	const size_t Length = std::strlen(pJson);
	std::unique_ptr<json_value, decltype(&json_value_free)> pRoot(
		JsonParse(reinterpret_cast<const json_char *>(pJson), Length),
		json_value_free);
	if(pRoot == nullptr || pRoot->type != json_array)
	{
		*pError = "friend list is not a JSON array";
		return false;
	}

	std::vector<SQmFriendEntry> Entries;
	Entries.reserve(pRoot->u.array.length);
	for(unsigned int Index = 0; Index < pRoot->u.array.length; Index++)
	{
		const json_value &Entry = *pRoot->u.array.values[Index];
		if(Entry.type != json_object)
		{
			*pError = "friend entry is not an object";
			return false;
		}
		const json_value &Name = Entry["name"];
		const json_value &Clan = Entry["clan"];
		const json_value &Pinned = Entry["pinned"];
		const std::string NameValue = Name.type == json_string ? json_string_get(&Name) : "";
		const std::string ClanValue = Clan.type == json_string ? json_string_get(&Clan) : "";
		if(NameValue.empty() && ClanValue.empty())
		{
			continue;
		}
		if(NameValue.size() >= MAX_FRIEND_NAME || ClanValue.size() >= MAX_FRIEND_CLAN)
		{
			*pError = "friend entry is too long";
			return false;
		}
		SQmFriendEntry Parsed;
		Parsed.m_Name = NameValue;
		Parsed.m_Clan = ClanValue;
		Parsed.m_Pinned = Pinned.type == json_boolean ? Pinned.u.boolean != 0 : false;
		const json_value &Note = Entry["note"];
		Parsed.m_Note = Note.type == json_string ? json_string_get(&Note) : "";
		const json_value &Category = Entry["category"];
		Parsed.m_Category = Category.type == json_string ? json_string_get(&Category) : "";
		Entries.push_back(std::move(Parsed));
	}
	*pOut = std::move(Entries);
	return true;
}
