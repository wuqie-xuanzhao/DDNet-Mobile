#include "lobby_view.h"

#include "lobby_format.h"
#include "ping_cache.h"
#include "snapshot_json.h"
#include "spectator_util.h"

#include <base/str.h>

#include <engine/external/json-parser/json.h>
#include <engine/shared/json.h>

#include <algorithm>
#include <cstdio>
#include <limits>
#include <memory>
#include <set>
#include <utility>

namespace
{

	bool ContainsNoCase(const std::string &Text, const std::string &Needle)
	{
		if(Needle.empty())
		{
			return true;
		}
		return str_utf8_find_nocase(Text.c_str(), Needle.c_str(), nullptr) != nullptr;
	}

	std::string Trimmed(const std::string &Value)
	{
		size_t Begin = 0;
		while(Begin < Value.size() && (Value[Begin] == ' ' || Value[Begin] == '\t' || Value[Begin] == '\r' || Value[Begin] == '\n'))
		{
			Begin++;
		}
		size_t End = Value.size();
		while(End > Begin && (Value[End - 1] == ' ' || Value[End - 1] == '\t' || Value[End - 1] == '\r' || Value[End - 1] == '\n'))
		{
			End--;
		}
		return Value.substr(Begin, End - Begin);
	}

	const json_value *FindKey(const json_value &Object, const char *pKey)
	{
		if(Object.type != json_object)
		{
			return nullptr;
		}
		const json_value *pValue = &Object[pKey];
		// json-parser 对缺失键返回类型为 json_none 的静态值；以此区分「缺失」与「显式空值」。
		return pValue->type == json_none ? nullptr : pValue;
	}

	bool ReadString(const json_value &Root, const char *pKey, std::string *pOut)
	{
		const json_value *pValue = FindKey(Root, pKey);
		if(pValue == nullptr)
		{
			return true;
		}
		if(pValue->type != json_string)
		{
			return false;
		}
		*pOut = json_string_get(pValue);
		return true;
	}

	bool ReadBool(const json_value &Root, const char *pKey, bool *pOut)
	{
		const json_value *pValue = FindKey(Root, pKey);
		if(pValue == nullptr)
		{
			return true;
		}
		if(pValue->type == json_boolean)
		{
			*pOut = pValue->u.boolean != 0;
			return true;
		}
		return false;
	}

	// 排序键：无实测数据（未测或无响应）返回最大值，保证始终沉底。
	int PingSortKey(const std::map<std::string, int> &Pings, const qm_spectator_api::SPingCacheSnapshot *pPingCache, const char *pAddress, bool *pHasData)
	{
		const auto It = Pings.find(pAddress);
		if(It != Pings.end())
		{
			if(It->second < 0)
			{
				*pHasData = false;
				return std::numeric_limits<int>::max();
			}
			*pHasData = true;
			return It->second;
		}
		if(pPingCache != nullptr)
		{
			const int Cached = pPingCache->Lookup(pAddress);
			if(Cached >= 0)
			{
				*pHasData = true;
				return Cached;
			}
		}
		*pHasData = false;
		return std::numeric_limits<int>::max();
	}

	int CompareIntAscending(int Left, int Right)
	{
		if(Left == Right)
		{
			return 0;
		}
		return Left < Right ? -1 : 1;
	}

	int CompareName(const char *pLeft, const char *pRight)
	{
		const int Result = str_utf8_comp_nocase(pLeft, pRight);
		if(Result != 0)
		{
			return Result;
		}
		return str_comp(pLeft, pRight);
	}

	std::string LowerAscii(const std::string &Value)
	{
		std::string Out = Value;
		for(char &Ch : Out)
		{
			if(Ch >= 'A' && Ch <= 'Z')
			{
				Ch = static_cast<char>(Ch - 'A' + 'a');
			}
		}
		return Out;
	}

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
			case '"': pOut->append("\\\""); break;
			case '\\': pOut->append("\\\\"); break;
			case '\n': pOut->append("\\n"); break;
			case '\r': pOut->append("\\r"); break;
			case '\t': pOut->append("\\t"); break;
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

	void AppendStringField(std::string *pOut, const char *pValue)
	{
		pOut->push_back('"');
		AppendEscaped(pOut, pValue);
		pOut->push_back('"');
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

	void AppendNumber(std::string *pOut, long long Value)
	{
		char aBuffer[32];
		const int Length = std::snprintf(aBuffer, sizeof(aBuffer), "%lld", Value);
		if(Length > 0)
		{
			pOut->append(aBuffer, static_cast<size_t>(Length));
		}
	}

	class CCountryFilterOption
	{
	public:
		std::string m_Label = "";
		std::set<std::string> m_Codes = {};
		int m_Count = 0;
	};

	class CModeFilterOption
	{
	public:
		std::string m_Display = "";
		int m_Count = 0;
		std::map<std::string, int> m_CaseCounts = {};
	};

	template<typename TOption, typename TKey, typename TMakeOption>
	TOption &FindOrCreateFilterOption(std::vector<TOption> *pOptions, std::map<TKey, size_t> *pIndex, const TKey &Key, TMakeOption MakeOption)
	{
		auto It = pIndex->find(Key);
		if(It == pIndex->end())
		{
			It = pIndex->emplace(Key, pOptions->size()).first;
			pOptions->push_back(MakeOption());
		}
		return (*pOptions)[It->second];
	}

	template<typename TOption>
	void SortFilterOptionsByCount(std::vector<TOption> *pOptions)
	{
		std::stable_sort(pOptions->begin(), pOptions->end(), [](const TOption &Left, const TOption &Right) {
			return Left.m_Count > Right.m_Count;
		});
	}

	std::vector<CCountryFilterOption> BuildCountryFilterOptions(const QmServerListData *pData)
	{
		std::vector<CCountryFilterOption> Options;
		std::map<std::string, size_t> IndexByLabel;
		std::set<std::string> UnknownCodes;
		if(pData != nullptr)
		{
			for(const QmServerListServer &Server : pData->m_Servers)
			{
				const std::string Code = qm_spectator_api::ServerRegionCode(Server.m_Info.location);
				if(Code.empty())
				{
					UnknownCodes.insert("__unknown__");
					continue;
				}
				if(!qm_spectator_api::ServerRegionKnown(Code))
				{
					UnknownCodes.insert(Code);
					continue;
				}
				const std::string Label = qm_spectator_api::ServerRegionLabel(Code);
				CCountryFilterOption &Option = FindOrCreateFilterOption(&Options, &IndexByLabel, Label, [&Label]() {
					CCountryFilterOption Created;
					Created.m_Label = Label;
					return Created;
				});
				Option.m_Codes.insert(Code);
				Option.m_Count++;
			}
		}
		SortFilterOptionsByCount(&Options);
		if(!UnknownCodes.empty())
		{
			CCountryFilterOption UnknownOption;
			UnknownOption.m_Label = "未知";
			UnknownOption.m_Codes = std::move(UnknownCodes);
			Options.push_back(std::move(UnknownOption));
		}
		return Options;
	}

	std::vector<std::string> BuildModeFilterOptions(const QmServerListData *pData)
	{
		std::vector<CModeFilterOption> Options;
		std::map<std::string, size_t> IndexByKey;
		if(pData != nullptr)
		{
			for(const QmServerListServer &Server : pData->m_Servers)
			{
				const std::string Display = Trimmed(Server.m_Info.game_type);
				if(Display.empty())
				{
					continue;
				}
				const std::string Key = LowerAscii(Display);
				CModeFilterOption &Option = FindOrCreateFilterOption(&Options, &IndexByKey, Key, [&Display]() {
					CModeFilterOption Created;
					Created.m_Display = Display;
					return Created;
				});
				Option.m_Count++;
				Option.m_CaseCounts[Display]++;
			}
		}
		for(CModeFilterOption &Option : Options)
		{
			int BestCount = -1;
			for(const auto &Entry : Option.m_CaseCounts)
			{
				if(Entry.second > BestCount)
				{
					BestCount = Entry.second;
					Option.m_Display = Entry.first;
				}
			}
		}
		SortFilterOptionsByCount(&Options);
		std::vector<std::string> Modes;
		for(size_t Index = 0; Index < Options.size() && Index < 8; Index++)
		{
			Modes.push_back(Options[Index].m_Display);
		}
		return Modes;
	}

} // namespace

namespace qm_spectator_api
{

	bool ParseLobbyQueryJson(const char *pJson, SLobbyQuery *pQuery, std::string *pError)
	{
		if(pJson == nullptr || pQuery == nullptr)
		{
			*pError = "lobby query is null";
			return false;
		}
		const size_t Length = std::strlen(pJson);
		std::unique_ptr<json_value, decltype(&json_value_free)> pRoot(
			JsonParse(reinterpret_cast<const json_char *>(pJson), Length),
			json_value_free);
		if(pRoot == nullptr || pRoot->type != json_object)
		{
			*pError = "lobby query is not a JSON object";
			return false;
		}

		const json_value &Root = *pRoot;
		SLobbyQuery Next = *pQuery;
		if(!ReadString(Root, "server_search", &Next.m_ServerSearch) ||
			!ReadString(Root, "server_community", &Next.m_ServerCommunity) ||
			!ReadString(Root, "server_country", &Next.m_ServerCountry) ||
			!ReadString(Root, "server_mode", &Next.m_ServerMode) ||
			!ReadString(Root, "friend_search", &Next.m_FriendSearch))
		{
			*pError = "lobby query field has wrong type";
			return false;
		}
		if(!ReadBool(Root, "only_non_empty", &Next.m_OnlyNonEmpty) ||
			!ReadBool(Root, "include_clients", &Next.m_IncludeClients) ||
			!ReadBool(Root, "server_reverse", &Next.m_Reverse) ||
			!ReadBool(Root, "presence_known", &Next.m_PresenceKnown))
		{
			*pError = "lobby query field has wrong type";
			return false;
		}

		if(const json_value *pSort = FindKey(Root, "server_sort"))
		{
			if(pSort->type != json_string)
			{
				*pError = "server_sort must be a string";
				return false;
			}
			const std::string Value = json_string_get(pSort);
			if(Value == "players")
			{
				Next.m_ServerSort = ELobbyServerSort::Players;
			}
			else if(Value == "ping")
			{
				Next.m_ServerSort = ELobbyServerSort::Ping;
			}
			else if(Value == "population_latency")
			{
				Next.m_ServerSort = ELobbyServerSort::PopulationLatency;
			}
			else
			{
				*pError = "unknown server_sort";
				return false;
			}
		}

		if(const json_value *pFilter = FindKey(Root, "friend_filter"))
		{
			if(pFilter->type != json_string)
			{
				*pError = "friend_filter must be a string";
				return false;
			}
			const std::string Value = json_string_get(pFilter);
			if(Value == "all")
			{
				Next.m_FriendFilter = ELobbyFriendFilter::All;
			}
			else if(Value == "online")
			{
				Next.m_FriendFilter = ELobbyFriendFilter::Online;
			}
			else if(Value == "offline")
			{
				Next.m_FriendFilter = ELobbyFriendFilter::Offline;
			}
			else
			{
				*pError = "unknown friend_filter";
				return false;
			}
		}

		if(const json_value *pPings = FindKey(Root, "pings"))
		{
			if(pPings->type != json_object)
			{
				*pError = "pings must be an object";
				return false;
			}
			std::map<std::string, int> Pings;
			for(unsigned int Index = 0; Index < pPings->u.object.length; Index++)
			{
				const json_object_entry &Entry = pPings->u.object.values[Index];
				if(Entry.value->type == json_integer)
				{
					Pings[Entry.name] = static_cast<int>(Entry.value->u.integer);
				}
				else if(Entry.value->type == json_double)
				{
					Pings[Entry.name] = static_cast<int>(Entry.value->u.dbl);
				}
				else
				{
					*pError = "pings values must be numbers";
					return false;
				}
			}
			Next.m_Pings = std::move(Pings);
		}

		if(const json_value *pLastSeen = FindKey(Root, "friend_last_seen"))
		{
			if(pLastSeen->type != json_object)
			{
				*pError = "friend_last_seen must be an object";
				return false;
			}
			std::map<std::string, std::string> LastSeen;
			for(unsigned int Index = 0; Index < pLastSeen->u.object.length; Index++)
			{
				const json_object_entry &Entry = pLastSeen->u.object.values[Index];
				if(Entry.value->type != json_string)
				{
					*pError = "friend_last_seen values must be strings";
					return false;
				}
				LastSeen[Entry.name] = json_string_get(Entry.value);
			}
			Next.m_FriendLastSeen = std::move(LastSeen);
		}

		*pQuery = std::move(Next);
		return true;
	}

	bool LobbyServerMatches(const QmSpectatorServerInfo &Server, const SLobbyQuery &Query)
	{
		if(Query.m_OnlyNonEmpty && Server.num_players == 0)
		{
			return false;
		}
		if(!Query.m_ServerCommunity.empty() && Query.m_ServerCommunity != "all" &&
			Query.m_ServerCommunity != Server.community)
		{
			return false;
		}
		if(!Query.m_ServerMode.empty())
		{
			bool ModeMatches = false;
			size_t ModeStart = 0;
			const std::string GameType = Server.game_type;
			while(ModeStart <= Query.m_ServerMode.size())
			{
				const size_t ModeComma = Query.m_ServerMode.find(',', ModeStart);
				const std::string Entry = Trimmed(Query.m_ServerMode.substr(ModeStart, ModeComma - ModeStart));
				if(!Entry.empty() && Entry == GameType)
				{
					ModeMatches = true;
					break;
				}
				if(ModeComma == std::string::npos)
				{
					break;
				}
				ModeStart = ModeComma + 1;
			}
			if(!ModeMatches)
			{
				return false;
			}
		}
		if(!Query.m_ServerCountry.empty())
		{
			std::string Code = Server.location;
			const size_t Colon = Code.rfind(':');
			if(Colon != std::string::npos)
			{
				Code = Code.substr(Colon + 1);
			}
			Code = LowerAscii(Trimmed(Code));
			bool CountryMatches = false;
			size_t Start = 0;
			while(Start <= Query.m_ServerCountry.size())
			{
				const size_t Comma = Query.m_ServerCountry.find(',', Start);
				const std::string Entry = LowerAscii(Trimmed(Query.m_ServerCountry.substr(Start, Comma == std::string::npos ? std::string::npos : Comma - Start)));
				if(!Entry.empty() && (Entry == Code || (Entry == "__unknown__" && Code.empty())))
				{
					CountryMatches = true;
					break;
				}
				if(Comma == std::string::npos)
				{
					break;
				}
				Start = Comma + 1;
			}
			if(!CountryMatches)
			{
				return false;
			}
		}
		const std::string Needle = Trimmed(Query.m_ServerSearch);
		if(Needle.empty())
		{
			return true;
		}
		return ContainsNoCase(Server.name, Needle) || ContainsNoCase(Server.map_name, Needle) ||
		       ContainsNoCase(Server.game_type, Needle) ||
		       ContainsNoCase(qm_spectator_api::ServerDisplayName(Server.name, Server.game_type), Needle);
	}

	int LobbyPingForDisplay(const std::map<std::string, int> &Pings, const char *pAddress, const SPingCacheSnapshot *pPingCache)
	{
		const auto It = Pings.find(pAddress);
		if(It != Pings.end())
		{
			return It->second < 0 ? -1 : It->second;
		}
		if(pPingCache != nullptr)
		{
			return pPingCache->Lookup(pAddress);
		}
		return -2;
	}

	int LobbyServerCompare(const QmSpectatorServerInfo &Left, const QmSpectatorServerInfo &Right, const SLobbyQuery &Query, const SPingCacheSnapshot *pPingCache)
	{
		bool LeftHasPing = false;
		bool RightHasPing = false;
		const int LeftPing = PingSortKey(Query.m_Pings, pPingCache, Left.address, &LeftHasPing);
		const int RightPing = PingSortKey(Query.m_Pings, pPingCache, Right.address, &RightHasPing);
		// 无实测数据一律沉底，不受反向影响。
		if(LeftHasPing != RightHasPing)
		{
			return LeftHasPing ? -1 : 1;
		}
		const int Direction = Query.m_Reverse ? -1 : 1;
		int Result = 0;
		switch(Query.m_ServerSort)
		{
		case ELobbyServerSort::Players:
			Result = CompareIntAscending(static_cast<int>(Right.num_players), static_cast<int>(Left.num_players));
			break;
		case ELobbyServerSort::Ping:
			Result = CompareIntAscending(LeftPing, RightPing);
			if(Result == 0)
			{
				Result = CompareIntAscending(static_cast<int>(Right.num_players), static_cast<int>(Left.num_players));
			}
			break;
		case ELobbyServerSort::PopulationLatency:
		{
			const int LeftBucket = Left.num_players > 0 ? 0 : 1;
			const int RightBucket = Right.num_players > 0 ? 0 : 1;
			Result = CompareIntAscending(LeftBucket, RightBucket);
			if(Result == 0)
			{
				Result = CompareIntAscending(LeftPing / 100, RightPing / 100);
			}
			if(Result == 0)
			{
				Result = CompareIntAscending(static_cast<int>(Right.num_players), static_cast<int>(Left.num_players));
			}
			if(Result == 0)
			{
				Result = CompareIntAscending(LeftPing, RightPing);
			}
			break;
		}
		}
		if(Result != 0)
		{
			return Result * Direction;
		}
		return CompareName(Left.name, Right.name);
	}

	bool LobbyFriendMatches(const SLobbyFriend &Friend, const SLobbyQuery &Query)
	{
		const std::string Needle = Trimmed(Query.m_FriendSearch);
		if(!Needle.empty() && !ContainsNoCase(Friend.m_Name, Needle) && !ContainsNoCase(Friend.m_Clan, Needle) &&
			!ContainsNoCase(Friend.m_Note, Needle) && !ContainsNoCase(Friend.m_Category, Needle))
		{
			return false;
		}
		if(!Query.m_PresenceKnown || Query.m_FriendFilter == ELobbyFriendFilter::All)
		{
			return true;
		}
		const bool WantOnline = Query.m_FriendFilter == ELobbyFriendFilter::Online;
		return Friend.m_Online == WantOnline;
	}

	std::vector<SLobbyFriendGroup> BuildLobbyFriendGroups(const std::vector<SLobbyFriend> &Friends, const SLobbyQuery &Query, const SPingCacheSnapshot *pPingCache)
	{
		std::vector<SLobbyFriend> Pinned;
		std::vector<SLobbyFriend> Online;
		std::vector<SLobbyFriend> Offline;
		for(const SLobbyFriend &Friend : Friends)
		{
			if(!LobbyFriendMatches(Friend, Query))
			{
				continue;
			}
			SLobbyFriend Copy = Friend;
			std::stable_sort(Copy.m_Servers.begin(), Copy.m_Servers.end(),
				[&Query, pPingCache](const SLobbyFriendServer &Left, const SLobbyFriendServer &Right) {
					bool LeftHasPing = false;
					bool RightHasPing = false;
					const int LeftPing = PingSortKey(Query.m_Pings, pPingCache, Left.m_Address.c_str(), &LeftHasPing);
					const int RightPing = PingSortKey(Query.m_Pings, pPingCache, Right.m_Address.c_str(), &RightHasPing);
					if(LeftHasPing != RightHasPing)
					{
						return LeftHasPing;
					}
					if(LeftPing != RightPing)
					{
						return LeftPing < RightPing;
					}
					return CompareName(Left.m_Address.c_str(), Right.m_Address.c_str()) < 0;
				});
			if(Copy.m_Pinned)
			{
				Pinned.push_back(std::move(Copy));
			}
			else if(Copy.m_Online)
			{
				Online.push_back(std::move(Copy));
			}
			else
			{
				Offline.push_back(std::move(Copy));
			}
		}

		const auto ByName = [](const SLobbyFriend &Left, const SLobbyFriend &Right) {
			const int Result = CompareName(Left.m_Name.c_str(), Right.m_Name.c_str());
			if(Result != 0)
			{
				return Result < 0;
			}
			return CompareName(Left.m_Clan.c_str(), Right.m_Clan.c_str()) < 0;
		};
		std::stable_sort(Pinned.begin(), Pinned.end(), [&ByName](const SLobbyFriend &Left, const SLobbyFriend &Right) {
			if(Left.m_Online != Right.m_Online)
			{
				return Left.m_Online;
			}
			return ByName(Left, Right);
		});
		std::stable_sort(Online.begin(), Online.end(), ByName);
		std::stable_sort(Offline.begin(), Offline.end(), [&Query, &ByName](const SLobbyFriend &Left, const SLobbyFriend &Right) {
			const auto LeftIt = Query.m_FriendLastSeen.find(LowerAscii(Left.m_Name));
			const auto RightIt = Query.m_FriendLastSeen.find(LowerAscii(Right.m_Name));
			const std::string LeftDate = LeftIt != Query.m_FriendLastSeen.end() ? LeftIt->second : "";
			const std::string RightDate = RightIt != Query.m_FriendLastSeen.end() ? RightIt->second : "";
			if(LeftDate != RightDate)
			{
				return LeftDate > RightDate;
			}
			return ByName(Left, Right);
		});

		std::vector<SLobbyFriendGroup> Groups;
		if(!Pinned.empty())
		{
			Groups.push_back({"pinned", std::move(Pinned)});
		}
		if(!Online.empty())
		{
			Groups.push_back({"online", std::move(Online)});
		}
		if(!Offline.empty())
		{
			Groups.push_back({Query.m_PresenceKnown ? "offline" : "pending", std::move(Offline)});
		}
		return Groups;
	}

} // namespace qm_spectator_api

namespace qm_spectator_api
{

	std::string BuildLobbyViewJson(const QmServerListData *pData, const std::vector<SLobbyFriend> &Friends,
		bool Loading, uint64_t Revision, const SLobbyQuery &Query,
		const SPingCacheSnapshot *pSortCache, const SPingCacheSnapshot *pDisplayCache,
		uint64_t PingRevision, bool SortStale, const SQmMapDifficultySnapshot *pDifficulty)
	{
		std::vector<const QmSpectatorServerInfo *> Servers;
		if(pData != nullptr)
		{
			Servers.reserve(pData->m_Servers.size());
			for(const QmServerListServer &Server : pData->m_Servers)
			{
				if(LobbyServerMatches(Server.m_Info, Query))
				{
					Servers.push_back(&Server.m_Info);
				}
			}
		}
		std::stable_sort(Servers.begin(), Servers.end(), [&Query, pSortCache](const QmSpectatorServerInfo *pLeft, const QmSpectatorServerInfo *pRight) {
			return LobbyServerCompare(*pLeft, *pRight, Query, pSortCache) < 0;
		});

		const std::vector<SLobbyFriendGroup> Groups = BuildLobbyFriendGroups(Friends, Query, pDisplayCache);
		uint32_t OnlineCount = 0;
		for(const SLobbyFriend &Friend : Friends)
		{
			if(Friend.m_Online)
			{
				OnlineCount++;
			}
		}

		std::string Out;
		Out.reserve(Servers.size() * (Query.m_IncludeClients ? 320 : 192) + Friends.size() * 192 + 256);
		Out.append("{\"revision\":");
		AppendUnsigned(&Out, Revision);
		Out.append(",\"loading\":");
		Out.append(Loading ? "true" : "false");
		Out.append(",\"ping_revision\":");
		AppendUnsigned(&Out, PingRevision);
		Out.append(",\"ping_sort_stale\":");
		Out.append(SortStale ? "true" : "false");
		Out.append(",\"friend_online_count\":");
		AppendUnsigned(&Out, OnlineCount);
		const std::vector<CCountryFilterOption> CountryOptions = BuildCountryFilterOptions(pData);
		Out.append(",\"country_options\":[");
		for(size_t OptionIndex = 0; OptionIndex < CountryOptions.size(); OptionIndex++)
		{
			const CCountryFilterOption &Option = CountryOptions[OptionIndex];
			if(OptionIndex != 0)
			{
				Out.push_back(',');
			}
			Out.append("{\"label\":");
			AppendStringField(&Out, Option.m_Label.c_str());
			Out.append(",\"codes\":");
			std::string Codes;
			for(const std::string &Code : Option.m_Codes)
			{
				if(!Codes.empty())
				{
					Codes.push_back(',');
				}
				Codes.append(Code);
			}
			AppendStringField(&Out, Codes.c_str());
			Out.push_back('}');
		}
		Out.append("],\"mode_options\":[");
		const std::vector<std::string> ModeOptions = BuildModeFilterOptions(pData);
		for(size_t OptionIndex = 0; OptionIndex < ModeOptions.size(); OptionIndex++)
		{
			if(OptionIndex != 0)
			{
				Out.push_back(',');
			}
			AppendStringField(&Out, ModeOptions[OptionIndex].c_str());
		}
		Out.append("],\"servers\":[");
		for(size_t ServerIndex = 0; ServerIndex < Servers.size(); ServerIndex++)
		{
			const QmSpectatorServerInfo &Server = *Servers[ServerIndex];
			if(ServerIndex != 0)
			{
				Out.push_back(',');
			}
			Out.append("{\"address\":");
			AppendStringField(&Out, Server.address);
			Out.append(",\"connect_address\":");
			AppendStringField(&Out, Server.connect_address);
			Out.append(",\"name\":");
			AppendStringField(&Out, Server.name);
			Out.append(",\"map\":");
			AppendStringField(&Out, Server.map_name);
			Out.append(",\"game_type\":");
			AppendStringField(&Out, Server.game_type);
			Out.append(",\"community\":");
			AppendStringField(&Out, Server.community);
			Out.append(",\"location\":");
			AppendStringField(&Out, Server.location);
			const std::string DisplayName = qm_spectator_api::ServerDisplayName(Server.name, Server.game_type);
			const std::string RegionCode = qm_spectator_api::ServerRegionCode(Server.location);
			const std::string RegionLabel = qm_spectator_api::ServerRegionLabel(RegionCode);
			Out.append(",\"display_name\":");
			AppendStringField(&Out, DisplayName.c_str());
			Out.append(",\"region_code\":");
			AppendStringField(&Out, RegionCode.c_str());
			Out.append(",\"region_label\":");
			AppendStringField(&Out, RegionLabel.c_str());
			Out.append(",\"players\":");
			AppendUnsigned(&Out, Server.num_players);
			Out.append(",\"max_players\":");
			AppendUnsigned(&Out, Server.max_players);
			Out.append(",\"ping_ms\":");
			AppendNumber(&Out, LobbyPingForDisplay(Query.m_Pings, Server.address, pDisplayCache));
			Out.append(",\"flags\":");
			AppendUnsigned(&Out, Server.flags);
			if(pDifficulty != nullptr && std::strcmp(Server.community, "ddnet") == 0)
			{
				const std::string Diff = ResolveMapDifficultyLabel(*pDifficulty, Server.map_name, Server.name);
				if(!Diff.empty())
				{
					Out.append(",\"map_difficulty\":");
					AppendStringField(&Out, Diff.c_str());
				}
			}
			if(Query.m_IncludeClients)
			{
				Out.append(",\"clients\":");
				AppendServerClientsJson(&Out, Server);
			}
			else
			{
				Out.append(",\"clients\":[]");
			}
			Out.push_back('}');
		}
		Out.append("],\"friend_groups\":[");
		for(size_t GroupIndex = 0; GroupIndex < Groups.size(); GroupIndex++)
		{
			const SLobbyFriendGroup &Group = Groups[GroupIndex];
			if(GroupIndex != 0)
			{
				Out.push_back(',');
			}
			Out.append("{\"key\":");
			AppendStringField(&Out, Group.m_Key.c_str());
			Out.append(",\"friends\":[");
			for(size_t FriendIndex = 0; FriendIndex < Group.m_Friends.size(); FriendIndex++)
			{
				const SLobbyFriend &Friend = Group.m_Friends[FriendIndex];
				if(FriendIndex != 0)
				{
					Out.push_back(',');
				}
				std::string LastSeen;
				const auto LastSeenIt = Query.m_FriendLastSeen.find(LowerAscii(Friend.m_Name));
				if(LastSeenIt != Query.m_FriendLastSeen.end())
				{
					LastSeen = LastSeenIt->second;
				}
				Out.append("{\"name\":");
				AppendStringField(&Out, Friend.m_Name.c_str());
				Out.append(",\"clan\":");
				AppendStringField(&Out, Friend.m_Clan.c_str());
				Out.append(",\"pinned\":");
				AppendUnsigned(&Out, Friend.m_Pinned ? 1 : 0);
				Out.append(",\"online\":");
				AppendUnsigned(&Out, Friend.m_Online ? 1 : 0);
				Out.append(",\"last_seen\":");
				AppendStringField(&Out, LastSeen.c_str());
				Out.append(",\"servers\":[");
				for(size_t ServerIndex = 0; ServerIndex < Friend.m_Servers.size(); ServerIndex++)
				{
					const SLobbyFriendServer &Entry = Friend.m_Servers[ServerIndex];
					if(ServerIndex != 0)
					{
						Out.push_back(',');
					}
					Out.append("{\"address\":");
					AppendStringField(&Out, Entry.m_Address.c_str());
					Out.append(",\"client_name\":");
					AppendStringField(&Out, Entry.m_ClientName.c_str());
					Out.append(",\"client_clan\":");
					AppendStringField(&Out, Entry.m_ClientClan.c_str());
					if(!Entry.m_ClientSkin.empty())
					{
						Out.append(",\"client_skin\":");
						AppendStringField(&Out, Entry.m_ClientSkin.c_str());
					}
					Out.append(",\"client_country\":");
					AppendNumber(&Out, Entry.m_ClientCountry);
					if(Entry.m_HasColorBody)
					{
						Out.append(",\"client_color_body\":");
						AppendUnsigned(&Out, Entry.m_ColorBody);
					}
					if(Entry.m_HasColorFeet)
					{
						Out.append(",\"client_color_feet\":");
						AppendUnsigned(&Out, Entry.m_ColorFeet);
					}
					Out.append(",\"ping_ms\":");
					AppendNumber(&Out, LobbyPingForDisplay(Query.m_Pings, Entry.m_Address.c_str(), pDisplayCache));
					Out.push_back('}');
				}
				Out.append("]}");
			}
			Out.append("]}");
		}
		Out.append("]}");
		return Out;
	}

	std::string BuildPlayerSearchJson(const QmServerListData *pData, const char *pSearch, uint32_t Limit)
	{
		const uint32_t MaxMatches = Limit == 0 ? 40 : Limit;
		std::string Out;
		Out.reserve(1024);
		Out.append("{\"revision\":0,\"loading\":false,\"ping_revision\":0,\"ping_sort_stale\":false,\"friend_online_count\":0,\"servers\":[");
		if(pData != nullptr && pSearch != nullptr)
		{
			const std::string Needle = LowerAscii(Trimmed(pSearch));
			if(!Needle.empty())
			{
				std::set<std::string> Seen;
				uint32_t Count = 0;
				for(const QmServerListServer &Server : pData->m_Servers)
				{
					if(Count >= MaxMatches)
					{
						break;
					}
					const QmSpectatorServerInfo &Info = Server.m_Info;
					if(Info.clients == nullptr)
					{
						continue;
					}
					for(uint32_t ClientIndex = 0; ClientIndex < Info.client_count && Count < MaxMatches; ClientIndex++)
					{
						const QmSpectatorServerClient &Client = Info.clients[ClientIndex];
						if(!ContainsNoCase(Client.name, Needle))
						{
							continue;
						}
						const std::string Key = LowerAscii(Info.address) + "|" + LowerAscii(Client.name);
						if(!Seen.insert(Key).second)
						{
							continue;
						}
						if(Count != 0)
						{
							Out.push_back(',');
						}
						Count++;
						const std::string DisplayName = qm_spectator_api::ServerDisplayName(Info.name, Info.game_type);
						const std::string RegionCode = qm_spectator_api::ServerRegionCode(Info.location);
						const std::string RegionLabel = qm_spectator_api::ServerRegionLabel(RegionCode);
						Out.append("{\"address\":");
						AppendStringField(&Out, Info.address);
						Out.append(",\"connect_address\":");
						AppendStringField(&Out, Info.connect_address);
						Out.append(",\"name\":");
						AppendStringField(&Out, Info.name);
						Out.append(",\"map\":");
						AppendStringField(&Out, Info.map_name);
						Out.append(",\"game_type\":");
						AppendStringField(&Out, Info.game_type);
						Out.append(",\"community\":");
						AppendStringField(&Out, Info.community);
						Out.append(",\"location\":");
						AppendStringField(&Out, Info.location);
						Out.append(",\"display_name\":");
						AppendStringField(&Out, DisplayName.c_str());
						Out.append(",\"region_code\":");
						AppendStringField(&Out, RegionCode.c_str());
						Out.append(",\"region_label\":");
						AppendStringField(&Out, RegionLabel.c_str());
						Out.append(",\"players\":");
						AppendUnsigned(&Out, Info.num_players);
						Out.append(",\"max_players\":");
						AppendUnsigned(&Out, Info.max_players);
						Out.append(",\"ping_ms\":");
						AppendNumber(&Out, Info.ping_ms);
						Out.append(",\"flags\":");
						AppendUnsigned(&Out, Info.flags);
						QmSpectatorServerInfo Single = Info;
						Single.clients = &Client;
						Single.client_count = 1;
						Out.append(",\"clients\":");
						AppendServerClientsJson(&Out, Single);
						Out.push_back('}');
					}
				}
			}
		}
		Out.append("],\"friend_groups\":[]}");
		return Out;
	}

} // namespace qm_spectator_api
