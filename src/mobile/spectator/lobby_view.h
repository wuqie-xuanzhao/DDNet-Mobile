#ifndef MOBILE_SPECTATOR_LOBBY_VIEW_H
#define MOBILE_SPECTATOR_LOBBY_VIEW_H

#include "map_difficulty.h"
#include "server_list.h"
#include "spectator_api.h"

#include <cstdint>
#include <map>
#include <string>
#include <vector>

namespace qm_spectator_api
{
	struct SPingCacheSnapshot;

	enum class ELobbyServerSort : uint32_t
	{
		Players = 0,
		Ping = 1,
		PopulationLatency = 2,
	};

	enum class ELobbyFriendFilter : uint32_t
	{
		All = 0,
		Online = 1,
		Offline = 2,
	};

	// 三端共用大厅视图查询：筛选词、社区、排序模式与实测 Ping 全部在 C++ 侧解释，
	// 壳层只负责采集输入（搜索框、开关、Ping 测量结果、好友上次在线日期）并渲染快照。
	// pings 中 >=0 为实测毫秒，-1 为已测无响应；地址缺失表示尚未测量。
	// 输出 ping_ms 进一步区分：-2 = 未测量，-1 = 已测无响应，>=0 = 实测值。
	struct SLobbyQuery
	{
		std::string m_ServerSearch;
		std::string m_ServerCommunity;
		std::string m_ServerCountry;
		std::string m_ServerMode;
		bool m_OnlyNonEmpty = false;
		bool m_IncludeClients = true;
		ELobbyServerSort m_ServerSort = ELobbyServerSort::Players;
		bool m_Reverse = false;
		std::map<std::string, int> m_Pings;
		std::string m_FriendSearch;
		ELobbyFriendFilter m_FriendFilter = ELobbyFriendFilter::All;
		bool m_PresenceKnown = true;
		std::map<std::string, std::string> m_FriendLastSeen;
	};

	// 好友在服务器上的出现位置：同一好友可在多台服务器同时在线，逐台展开。
	struct SLobbyFriendServer
	{
		std::string m_Address;
		std::string m_ClientName;
		std::string m_ClientClan;
		std::string m_ClientSkin;
		int m_ClientCountry = -1;
		bool m_HasColorBody = false;
		uint32_t m_ColorBody = 0;
		bool m_HasColorFeet = false;
		uint32_t m_ColorFeet = 0;
	};

	// 折叠后的好友视图条目：在线匹配已在 C++ 完成，servers 按 Ping 升序（无数据最后）排列。
	struct SLobbyFriend
	{
		std::string m_Name;
		std::string m_Clan;
		std::string m_Note;
		std::string m_Category;
		bool m_Pinned = false;
		bool m_Online = false;
		std::vector<SLobbyFriendServer> m_Servers;
	};

	struct SLobbyFriendGroup
	{
		std::string m_Key;
		std::vector<SLobbyFriend> m_Friends;
	};

	// 将 present 的键合并进 *pQuery（partial update 语义），缺失键保持原值。
	// 未知排序名、类型不符等情况返回 false，错误原因写入 *pError。
	bool ParseLobbyQueryJson(const char *pJson, SLobbyQuery *pQuery, std::string *pError);

	// 服务器筛选：仅看有人、社区（空串或 "all" 表示全部）、搜索词对服务器名/地图/模式做大小写不敏感子串匹配。
	bool LobbyServerMatches(const QmSpectatorServerInfo &Server, const SLobbyQuery &Query);

	// 服务器排序：人数模式按人数降序、名称升序；Ping 模式按实测毫秒升序（无数据与无响应一律最后），
	// 同毫秒按人数降序；人数与延迟模式按「有人优先、百毫秒档、人数降序、毫秒升序」。
	// 反向只翻转有效键的顺序，无数据始终置于末尾。返回 <0/-1 表示 Left 应排在 Right 前。
	int LobbyServerCompare(const QmSpectatorServerInfo &Left, const QmSpectatorServerInfo &Right, const SLobbyQuery &Query, const SPingCacheSnapshot *pPingCache = nullptr);

	int LobbyPingForDisplay(const std::map<std::string, int> &Pings, const char *pAddress, const SPingCacheSnapshot *pPingCache = nullptr);

	// 好友分组规则：pinned（组内置顶在线在前，按名升序）→ online（非置顶在线，按名升序）→
	// offline/pending（非置顶离线，按上次在线日期降序再按名升序；presenceKnown 为假时整组键为 pending 且忽略状态筛选）。
	// 返回的组至多三组，空组不输出；每位好友的 servers 已按 Ping 升序（无数据最后，名称升序破同分）。
	std::vector<SLobbyFriendGroup> BuildLobbyFriendGroups(const std::vector<SLobbyFriend> &Friends, const SLobbyQuery &Query, const SPingCacheSnapshot *pPingCache = nullptr);

	bool LobbyFriendMatches(const SLobbyFriend &Friend, const SLobbyQuery &Query);

	// 输出大厅视图 JSON：筛选排序后的 servers（每台带 ping_ms）、好友分组与好友在线计数。
	// communities 不在此输出，壳层继续使用全量快照的社区列表。
	std::string BuildLobbyViewJson(const QmServerListData *pData, const std::vector<SLobbyFriend> &Friends,
		bool Loading, uint64_t Revision, const SLobbyQuery &Query,
		const SPingCacheSnapshot *pSortCache = nullptr,
		const SPingCacheSnapshot *pDisplayCache = nullptr,
		uint64_t PingRevision = 0,
		bool SortStale = false,
		const SQmMapDifficultySnapshot *pDifficulty = nullptr);

	// Online player search across loaded server clients: case-insensitive substring match
	// on player name, dedupe by lowercase server address + player name, max Limit (0 = 40) entries.
	std::string BuildPlayerSearchJson(const QmServerListData *pData, const char *pSearch, uint32_t Limit = 40);

} // namespace qm_spectator_api

#endif
