#include <gtest/gtest.h>
#include <mobile/spectator/friends_profile.h>
#include <mobile/spectator/friends_service.h>
#include <mobile/spectator/lobby_view.h>
#include <mobile/spectator/mobile_touch_rules.h>
#include <mobile/spectator/rcon_status.h>
#include <mobile/spectator/server_list.h>
#include <mobile/spectator/snapshot_json.h>
#include <mobile/spectator/spectator_api.h>
#include <mobile/spectator/spectator_util.h>

#include <cstdint>
#include <cstdio>
#include <cstring>
#include <initializer_list>
#include <limits>
#include <memory>
#include <string>
#include <utility>
#include <vector>

static_assert(QM_SPECTATOR_ABI_VERSION == 5, "The mobile spectator C ABI version must be bumped deliberately");

namespace
{

	size_t CountOccurrences(const std::string &Text, const std::string &Needle)
	{
		size_t Count = 0;
		size_t Offset = 0;
		while(true)
		{
			const size_t Found = Text.find(Needle, Offset);
			if(Found == std::string::npos)
			{
				break;
			}
			Count++;
			Offset = Found + Needle.size();
		}
		return Count;
	}

	const QmSpectatorServerInfo *FindServerInfo(const std::shared_ptr<QmServerListData> &pData, const char *pAddress)
	{
		for(const QmServerListServer &Server : pData->m_Servers)
		{
			if(std::strcmp(Server.m_Info.address, pAddress) == 0)
			{
				return &Server.m_Info;
			}
		}
		return nullptr;
	}

	const QmSpectatorCommunityInfo *FindCommunity(const std::shared_ptr<QmServerListData> &pData, const char *pId)
	{
		for(const QmSpectatorCommunityInfo &Community : pData->m_PublicCommunities)
		{
			if(std::strcmp(Community.id, pId) == 0)
			{
				return &Community;
			}
		}
		return nullptr;
	}

	QmServerListServer MakeSpectatorServer(const char *pAddress, std::initializer_list<std::pair<const char *, const char *>> Clients)
	{
		QmServerListServer Server;
		qm_spectator_api::CopyString(Server.m_Info.address, std::string(pAddress));
		for(const auto &[Name, Clan] : Clients)
		{
			QmServerListClient Client;
			Client.m_Name = Name;
			Client.m_Clan = Clan;
			Server.m_Clients.push_back(Client);
		}
		return Server;
	}

	std::vector<QmSpectatorFriendInfo> CopyFriendEntries(const QmSpectatorFriendsSnapshot &Snapshot)
	{
		if(Snapshot.friends == nullptr || Snapshot.friend_count == 0)
		{
			return {};
		}
		return {Snapshot.friends, Snapshot.friends + Snapshot.friend_count};
	}

} // namespace

TEST(MobileSpectator, NormalizeServerAddress)
{
	std::string Out;
	ASSERT_TRUE(qm_spectator_api::NormalizeServerAddress("tw-0.6+udp://127.0.0.1:8303", &Out));
	EXPECT_EQ(Out, "127.0.0.1:8303");
	ASSERT_TRUE(qm_spectator_api::NormalizeServerAddress("tw-0.7+udp://[::1]:8304", &Out));
	EXPECT_EQ(Out, "[::1]:8304");
	ASSERT_TRUE(qm_spectator_api::NormalizeServerAddress("example.com:8303", &Out));
	EXPECT_EQ(Out, "example.com:8303");
	EXPECT_FALSE(qm_spectator_api::NormalizeServerAddress("https://example.com", &Out));
	EXPECT_FALSE(qm_spectator_api::NormalizeServerAddress("", &Out));
	EXPECT_FALSE(qm_spectator_api::NormalizeServerAddress(nullptr, &Out));
}

TEST(MobileSpectator, ParseRconStatusLine)
{
	SQmRconStatusPlayer Player;
	ASSERT_TRUE(QmRconParseStatusLine("id=7 name='Alice' client=0.6 addr=<{1.2.3.4:1234}> flags=5", &Player));
	EXPECT_EQ(Player.m_Id, 7);
	EXPECT_EQ(Player.m_Name, "Alice");
	EXPECT_EQ(Player.m_Client, "0.6");
	EXPECT_EQ(Player.m_Address, "1.2.3.4:1234");
	EXPECT_EQ(Player.m_Flags, 5u);

	SQmRconStatusPlayer Prefixed;
	ASSERT_TRUE(QmRconParseStatusLine("2026-12-11 10:00:00 id=8 name='Bob Smith' client=0.7 addr=<{5.6.7.8:8303}> flags=0", &Prefixed));
	EXPECT_EQ(Prefixed.m_Id, 8);
	EXPECT_EQ(Prefixed.m_Name, "Bob Smith");
	EXPECT_EQ(Prefixed.m_Client, "0.7");
	EXPECT_EQ(Prefixed.m_Address, "5.6.7.8:8303");
	EXPECT_EQ(Prefixed.m_Flags, 0u);

	SQmRconStatusPlayer Invalid;
	EXPECT_FALSE(QmRconParseStatusLine("id=9 name='NoClient' flags=0", &Invalid));
	EXPECT_FALSE(QmRconParseStatusLine("id= name='Alice' client=0.6", &Invalid));
	EXPECT_FALSE(QmRconParseStatusLine(nullptr, &Invalid));
}

TEST(MobileSpectator, ParseServerList)
{
	const std::string Body = R"({
		"servers": [
			{
				"addresses": ["tw-0.7+udp://127.0.0.1:8304", "tw-0.6+udp://127.0.0.1:8303"],
				"community": "ddnet",
				"info": {
					"max_clients": 16,
					"max_players": 8,
					"passworded": false,
					"game_type": "DDraceNetwork",
					"name": "Test Server",
					"map": {"name": "TestMap"},
					"version": "0.6",
					"clients": [
						{"name": "Alice", "clan": "Clan", "country": 1, "score": 10, "is_player": true, "afk": false},
						{"name": "Bob", "clan": "", "country": 1, "score": 0, "is_player": false, "afk": false}
					]
				}
			},
			{
				"addresses": [],
				"info": {
					"max_clients": 0,
					"max_players": 0,
					"passworded": false,
					"game_type": "Gores",
					"name": "No Address",
					"map": {"name": "Empty"},
					"version": "0.6",
					"clients": []
				}
			}
		]
	})";

	std::shared_ptr<QmServerListData> pData;
	std::string Error;
	ASSERT_TRUE(qm_spectator_api::ParseServerList(Body, &pData, &Error)) << Error;
	ASSERT_NE(pData, nullptr);
	ASSERT_EQ(pData->m_Servers.size(), 1u);
	ASSERT_EQ(pData->m_PublicServers.size(), 1u);

	const QmSpectatorServerInfo &Info = pData->m_Servers[0].m_Info;
	EXPECT_STREQ(Info.address, "127.0.0.1:8303");
	EXPECT_STREQ(Info.connect_address, "tw-0.6+udp://127.0.0.1:8303");
	EXPECT_STREQ(Info.name, "Test Server");
	EXPECT_STREQ(Info.map_name, "TestMap");
	EXPECT_STREQ(Info.game_type, "DDraceNetwork");
	EXPECT_STREQ(Info.community, "ddnet");
	EXPECT_EQ(Info.client_count, 2u);
	EXPECT_EQ(Info.num_players, 1u);
	EXPECT_EQ(Info.max_players, 8u);
	EXPECT_EQ(Info.ping_ms, -2);
	EXPECT_EQ(Info.flags, 0u);

	ASSERT_EQ(pData->m_Servers[0].m_Clients.size(), 2u);
	EXPECT_EQ(pData->m_Servers[0].m_Clients[0].m_Name, "Alice");
	EXPECT_EQ(pData->m_Servers[0].m_Clients[0].m_Clan, "Clan");
	EXPECT_EQ(pData->m_Servers[0].m_Clients[1].m_Name, "Bob");
	ASSERT_NE(pData->m_PublicServers[0].clients, nullptr);
	EXPECT_STREQ(pData->m_PublicServers[0].clients[0].name, "Alice");
	EXPECT_EQ(pData->m_PublicCommunities.size(), 1u);
	EXPECT_STREQ(pData->m_PublicCommunities[0].id, "ddnet");
	EXPECT_EQ(pData->m_PublicCommunities[0].server_count, 1u);

	const std::string Json = qm_spectator_api::BuildServerSnapshotJson(pData.get(), false, 7);
	EXPECT_NE(Json.find("\"connect_address\":\"tw-0.6+udp://127.0.0.1:8303\""), std::string::npos);
	EXPECT_EQ(Json.find("\"client_name\""), std::string::npos) << "server snapshot must not contain friend fields";
	EXPECT_NE(Json.find("\"communities\":[{\"id\":\"ddnet\""), std::string::npos);

	std::shared_ptr<QmServerListData> pInvalid;
	EXPECT_FALSE(qm_spectator_api::ParseServerList("{\"servers\": {}}", &pInvalid, &Error));
	EXPECT_FALSE(Error.empty());
}

TEST(MobileSpectator, FriendsSnapshot)
{
	CQmFriendsService Friends;
	EXPECT_EQ(Friends.Add("alice", "", true), QM_SPECTATOR_STATUS_OK);
	EXPECT_EQ(Friends.Add("", "CLAN", false), QM_SPECTATOR_STATUS_OK);
	EXPECT_EQ(Friends.Add("carol", "", false), QM_SPECTATOR_STATUS_OK);

	auto pData = std::make_shared<QmServerListData>();
	QmServerListServer Server;
	qm_spectator_api::CopyString(Server.m_Info.address, std::string("1.2.3.4:8303"));
	Server.m_Clients.push_back({"ALICE", ""});
	Server.m_Clients.push_back({"dave", "clan"});
	pData->m_Servers.push_back(Server);

	QmSpectatorFriendsSnapshot Snapshot{};
	Snapshot.struct_size = sizeof(Snapshot);
	Snapshot.abi_version = QM_SPECTATOR_ABI_VERSION;
	ASSERT_EQ(Friends.Snapshot(pData, false, &Snapshot), QM_SPECTATOR_STATUS_OK);

	ASSERT_EQ(Snapshot.friend_count, 3u);
	ASSERT_NE(Snapshot.friends, nullptr);
	EXPECT_STREQ(Snapshot.friends[0].name, "alice");
	EXPECT_STREQ(Snapshot.friends[0].server_address, "1.2.3.4:8303");
	EXPECT_EQ(Snapshot.friends[0].online, 1u);
	EXPECT_EQ(Snapshot.friends[0].pinned, 1u);
	EXPECT_STREQ(Snapshot.friends[0].client_name, "ALICE");
	EXPECT_STREQ(Snapshot.friends[1].clan, "CLAN");
	EXPECT_STREQ(Snapshot.friends[1].server_address, "1.2.3.4:8303");
	EXPECT_EQ(Snapshot.friends[1].online, 1u);
	EXPECT_EQ(Snapshot.friends[1].pinned, 0u);
	EXPECT_STREQ(Snapshot.friends[2].name, "carol");
	EXPECT_EQ(Snapshot.friends[2].online, 0u);

	const std::string FriendsJson = qm_spectator_api::BuildFriendsSnapshotJson(Snapshot.friends, Snapshot.friend_count, false, 3);
	EXPECT_NE(FriendsJson.find("\"client_name\":\"ALICE\""), std::string::npos);
	EXPECT_NE(FriendsJson.find("\"online\":1"), std::string::npos);

	std::vector<qm_spectator_api::SQmFriendEntry> Parsed;
	std::string Error;
	ASSERT_TRUE(qm_spectator_api::ParseFriendsJson(
		R"([{"name":"alice","clan":"","pinned":true},{"name":"","clan":"CLAN","pinned":false}])", &Parsed, &Error))
		<< Error;
	ASSERT_EQ(Parsed.size(), 2u);
	EXPECT_EQ(Parsed[0].m_Name, "alice");
	EXPECT_TRUE(Parsed[0].m_Pinned);
	EXPECT_EQ(Parsed[1].m_Clan, "CLAN");
	EXPECT_FALSE(qm_spectator_api::ParseFriendsJson("{}", &Parsed, &Error));
}

TEST(MobileSpectator, ServerListCollapsesDualProtocolAddressesAndSummarizesCommunities)
{
	// 同一台服务器在 0.6/0.7 两个地址各出现一次时，大厅只应看到一行，
	// 且按 0.6 地址连接。社区汇总应数遍全部公共条目（含空服），人数只数
	// is_player 为真的客户端，密码位只在密码服上出现。
	const std::string Body = R"({
		"servers": [
			{
				"addresses": ["tw-0.7+udp://203.0.113.7:8307", "tw-0.6+udp://203.0.113.7:8303"],
				"community": "ddnet",
				"info": {
					"max_clients": 16, "max_players": 8, "passworded": true,
					"game_type": "DDraceNetwork", "name": "Shared Server",
					"map": {"name": "MapA"}, "version": "0.6",
					"clients": [
						{"name": "Alice", "clan": "", "country": 1, "score": 5, "is_player": true, "afk": false},
						{"name": "Bob", "clan": "", "country": 1, "score": 5, "is_player": true, "afk": false},
						{"name": "CarolWatcher", "clan": "", "country": 1, "score": 0, "is_player": false, "afk": false}
					]
				}
			},
			{
				"addresses": ["tw-0.6+udp://203.0.113.8:8303"],
				"community": "ddnet",
				"info": {
					"max_clients": 16, "max_players": 8, "passworded": false,
					"game_type": "DDraceNetwork", "name": "Empty Server",
					"map": {"name": "MapB"}, "version": "0.6",
					"clients": []
				}
			},
			{
				"addresses": ["tw-0.6+udp://198.51.100.9:8303"],
				"community": "kog",
				"info": {
					"max_clients": 16, "max_players": 4, "passworded": false,
					"game_type": "Gores", "name": "Gores Server",
					"map": {"name": "MapC"}, "version": "0.6",
					"clients": [
						{"name": "Dave", "clan": "", "country": 1, "score": 1, "is_player": true, "afk": false}
					]
				}
			}
		]
	})";

	std::shared_ptr<QmServerListData> pData;
	std::string Error;
	ASSERT_TRUE(qm_spectator_api::ParseServerList(Body, &pData, &Error)) << Error;
	ASSERT_EQ(pData->m_Servers.size(), 3u) << "三台服务器各保留一行，不应因 0.6/0.7 双地址重复出现";
	ASSERT_EQ(pData->m_PublicServers.size(), 3u);

	const QmSpectatorServerInfo *pShared = FindServerInfo(pData, "203.0.113.7:8303");
	ASSERT_NE(pShared, nullptr) << "0.6 地址应作为唯一公共地址";
	EXPECT_STREQ(pShared->connect_address, "tw-0.6+udp://203.0.113.7:8303");
	EXPECT_EQ(pShared->flags & QM_SPECTATOR_SERVER_FLAG_PASSWORD, QM_SPECTATOR_SERVER_FLAG_PASSWORD)
		<< "密码服必须置密码位，其余 flag 位不应被误置";
	EXPECT_EQ(pShared->client_count, 3u);
	EXPECT_EQ(pShared->num_players, 2u) << "2 名真玩家 + 1 名观察者只应数 2";

	const QmSpectatorServerInfo *pEmpty = FindServerInfo(pData, "203.0.113.8:8303");
	ASSERT_NE(pEmpty, nullptr) << "空服不应被丢弃";
	EXPECT_EQ(pEmpty->flags, 0u);
	EXPECT_EQ(pEmpty->num_players, 0u);
	EXPECT_EQ(pEmpty->client_count, 0u);
	EXPECT_EQ(pEmpty->clients, nullptr);

	const QmSpectatorCommunityInfo *pDdnet = FindCommunity(pData, "ddnet");
	ASSERT_NE(pDdnet, nullptr);
	EXPECT_EQ(pDdnet->server_count, 2u) << "ddnet 社区应包含密码服与空服两台";
	EXPECT_EQ(pDdnet->num_players, 2u) << "空服与观察者不计入社区人数";
	const QmSpectatorCommunityInfo *pKog = FindCommunity(pData, "kog");
	ASSERT_NE(pKog, nullptr);
	EXPECT_EQ(pKog->server_count, 1u);
	EXPECT_EQ(pKog->num_players, 1u);
	ASSERT_EQ(pData->m_PublicCommunities.size(), 2u);
	EXPECT_STREQ(pData->m_PublicCommunities[0].id, "ddnet") << "服务器数多的社区应排在前面";

	const std::string Json = qm_spectator_api::BuildServerSnapshotJson(pData.get(), false, 11);
	EXPECT_EQ(CountOccurrences(Json, "\"address\":\"203.0.113.7:8303\""), 1u)
		<< "快照 JSON 中同一服务器地址只应出现一次";
	EXPECT_EQ(Json.find("203.0.113.7:8307"), std::string::npos) << "0.7 侧地址不应再出现在快照中";
	EXPECT_NE(Json.find("\"communities\":[{\"id\":\"ddnet\",\"name\":\"DDraceNetwork\",\"servers\":2,\"players\":2}"), std::string::npos);
}

TEST(MobileSpectator, FriendsSnapshotGroupsPinnedOnlineOfflineCaseInsensitively)
{
	// 置顶组在最前，同名大小写不敏感命中同一玩家时，在线且在多台服务器
	// 分别展开为多行；非置顶在线排在离线之前。
	CQmFriendsService Friends;
	ASSERT_EQ(Friends.Add("OfflinePin", "", true), QM_SPECTATOR_STATUS_OK);
	ASSERT_EQ(Friends.Add("alice", "", false), QM_SPECTATOR_STATUS_OK);
	ASSERT_EQ(Friends.Add("Bob", "", false), QM_SPECTATOR_STATUS_OK);
	ASSERT_EQ(Friends.Add("Carol", "", true), QM_SPECTATOR_STATUS_OK);
	ASSERT_EQ(Friends.Add("Dave", "", false), QM_SPECTATOR_STATUS_OK);

	auto pData = std::make_shared<QmServerListData>();
	pData->m_Servers.push_back(MakeSpectatorServer("10.0.0.1:8303", {{"ALICE", ""}, {"BOB", ""}}));
	pData->m_Servers.push_back(MakeSpectatorServer("10.0.0.2:8303", {{"Alice", ""}, {"carol", ""}}));
	pData->m_Servers.push_back(MakeSpectatorServer("10.0.0.3:8303", {{"Eve", ""}}));

	QmSpectatorFriendsSnapshot Snapshot{};
	Snapshot.struct_size = sizeof(Snapshot);
	Snapshot.abi_version = QM_SPECTATOR_ABI_VERSION;
	ASSERT_EQ(Friends.Snapshot(pData, false, &Snapshot), QM_SPECTATOR_STATUS_OK);
	const std::vector<QmSpectatorFriendInfo> Entries = CopyFriendEntries(Snapshot);
	ASSERT_EQ(Entries.size(), 6u)
		<< "alice 在两台服务器各展开一行，其余四位好友各一行，共 6 行";

	// 置顶组：carol 在线应排在 OfflinePin 离线之前，组内顺序保留添加顺序。
	EXPECT_STREQ(Entries[0].name, "OfflinePin");
	EXPECT_EQ(Entries[0].pinned, 1u);
	EXPECT_EQ(Entries[0].online, 0u);
	EXPECT_STREQ(Entries[1].name, "Carol");
	EXPECT_EQ(Entries[1].pinned, 1u);
	EXPECT_EQ(Entries[1].online, 1u);
	EXPECT_STREQ(Entries[1].server_address, "10.0.0.2:8303");
	EXPECT_STREQ(Entries[1].client_name, "carol");

	// 非置顶在线：alice 的两行地址顺序跟随服务器数据顺序，大小写差异不影响命中。
	EXPECT_STREQ(Entries[2].name, "alice");
	EXPECT_EQ(Entries[2].pinned, 0u);
	EXPECT_EQ(Entries[2].online, 1u);
	EXPECT_STREQ(Entries[2].server_address, "10.0.0.1:8303");
	EXPECT_STREQ(Entries[2].client_name, "ALICE");
	EXPECT_STREQ(Entries[3].name, "alice");
	EXPECT_STREQ(Entries[3].server_address, "10.0.0.2:8303");
	EXPECT_STREQ(Entries[3].client_name, "Alice");
	EXPECT_STREQ(Entries[4].name, "Bob");
	EXPECT_STREQ(Entries[4].server_address, "10.0.0.1:8303");
	EXPECT_STREQ(Entries[4].client_name, "BOB");

	// 离线组最后：无人命中时只发一行且地址为空，不应伪造服务器。
	EXPECT_STREQ(Entries[5].name, "Dave");
	EXPECT_EQ(Entries[5].online, 0u);
	EXPECT_STREQ(Entries[5].server_address, "");
	EXPECT_STREQ(Entries[5].client_name, "");

	const std::string Json = qm_spectator_api::BuildFriendsSnapshotJson(Entries.data(), static_cast<uint32_t>(Entries.size()), false, Snapshot.revision);
	EXPECT_EQ(CountOccurrences(Json, "\"name\":\"alice\""), 2u) << "同名多服应在快照 JSON 中展开为两行";
	EXPECT_NE(Json.find("\"client_name\":\"ALICE\""), std::string::npos);
	EXPECT_NE(Json.find("\"client_name\":\"carol\""), std::string::npos);
}

TEST(MobileSpectator, FriendsSnapshotRevisionOnlyAdvancesOnObservableChange)
{
	CQmFriendsService Friends;
	ASSERT_EQ(Friends.Add("alice", "", false), QM_SPECTATOR_STATUS_OK);

	auto pData = std::make_shared<QmServerListData>();
	QmSpectatorFriendsSnapshot First{};
	First.struct_size = sizeof(First);
	First.abi_version = QM_SPECTATOR_ABI_VERSION;
	ASSERT_EQ(Friends.Snapshot(pData, false, &First), QM_SPECTATOR_STATUS_OK);
	const uint64_t FirstRevision = First.revision;

	QmSpectatorFriendsSnapshot Again{};
	Again.struct_size = sizeof(Again);
	Again.abi_version = QM_SPECTATOR_ABI_VERSION;
	ASSERT_EQ(Friends.Snapshot(pData, false, &Again), QM_SPECTATOR_STATUS_OK);
	EXPECT_EQ(Again.revision, FirstRevision) << "无任何变化时重复取快照 revision 不应递增";

	// 失败命令：无效键被拒、删除不存在的好友——快照数值与内容都不应变化。
	EXPECT_EQ(Friends.Add("", "", false), QM_SPECTATOR_STATUS_INVALID_ARGUMENT);
	EXPECT_EQ(Friends.Remove("ghost", ""), QM_SPECTATOR_STATUS_NOT_FOUND);
	EXPECT_EQ(Friends.SetPinned("ghost", "", true), QM_SPECTATOR_STATUS_NOT_FOUND);
	QmSpectatorFriendsSnapshot AfterFailures{};
	AfterFailures.struct_size = sizeof(AfterFailures);
	AfterFailures.abi_version = QM_SPECTATOR_ABI_VERSION;
	ASSERT_EQ(Friends.Snapshot(pData, false, &AfterFailures), QM_SPECTATOR_STATUS_OK);
	EXPECT_EQ(AfterFailures.revision, FirstRevision) << "命令失败不应递增 revision";
	EXPECT_EQ(AfterFailures.friend_count, 1u);

	// 成功命令使 revision 严格递增：新增好友、置顶切换、删除。
	ASSERT_EQ(Friends.Add("bob", "", false), QM_SPECTATOR_STATUS_OK);
	QmSpectatorFriendsSnapshot AfterAdd{};
	AfterAdd.struct_size = sizeof(AfterAdd);
	AfterAdd.abi_version = QM_SPECTATOR_ABI_VERSION;
	ASSERT_EQ(Friends.Snapshot(pData, false, &AfterAdd), QM_SPECTATOR_STATUS_OK);
	EXPECT_GT(AfterAdd.revision, FirstRevision);
	const uint64_t AfterAddRevision = AfterAdd.revision;

	ASSERT_EQ(Friends.SetPinned("bob", "", true), QM_SPECTATOR_STATUS_OK);
	QmSpectatorFriendsSnapshot AfterPin{};
	AfterPin.struct_size = sizeof(AfterPin);
	AfterPin.abi_version = QM_SPECTATOR_ABI_VERSION;
	ASSERT_EQ(Friends.Snapshot(pData, false, &AfterPin), QM_SPECTATOR_STATUS_OK);
	EXPECT_GT(AfterPin.revision, AfterAddRevision);

	ASSERT_EQ(Friends.Remove("bob", ""), QM_SPECTATOR_STATUS_OK);
	QmSpectatorFriendsSnapshot AfterRemove{};
	AfterRemove.struct_size = sizeof(AfterRemove);
	AfterRemove.abi_version = QM_SPECTATOR_ABI_VERSION;
	ASSERT_EQ(Friends.Snapshot(pData, false, &AfterRemove), QM_SPECTATOR_STATUS_OK);
	EXPECT_GT(AfterRemove.revision, AfterPin.revision);
}

namespace
{

	QmServerListServer MakeViewServer(const char *pAddress, const char *pName, const char *pMap, const char *pGameType,
		const char *pCommunity, uint32_t Players)
	{
		QmServerListServer Server;
		qm_spectator_api::CopyString(Server.m_Info.address, std::string(pAddress));
		qm_spectator_api::CopyString(Server.m_Info.connect_address, std::string(pAddress));
		qm_spectator_api::CopyString(Server.m_Info.name, std::string(pName));
		qm_spectator_api::CopyString(Server.m_Info.map_name, std::string(pMap));
		qm_spectator_api::CopyString(Server.m_Info.game_type, std::string(pGameType));
		qm_spectator_api::CopyString(Server.m_Info.community, std::string(pCommunity));
		Server.m_Info.num_players = Players;
		Server.m_Info.max_players = 16;
		Server.m_Info.ping_ms = -2;
		return Server;
	}

	qm_spectator_api::SLobbyFriend MakeViewFriend(const char *pName, bool Pinned, bool Online,
		std::initializer_list<qm_spectator_api::SLobbyFriendServer> Servers)
	{
		qm_spectator_api::SLobbyFriend Friend;
		Friend.m_Name = pName;
		Friend.m_Pinned = Pinned;
		Friend.m_Online = Online;
		Friend.m_Servers = Servers;
		return Friend;
	}

	qm_spectator_api::SLobbyFriendServer MakeFriendServer(const char *pAddress)
	{
		qm_spectator_api::SLobbyFriendServer Entry;
		Entry.m_Address = pAddress;
		Entry.m_ClientName = "client";
		return Entry;
	}

} // namespace

TEST(MobileSpectator, LobbyQueryParsingMergesPartialUpdates)
{
	qm_spectator_api::SLobbyQuery Query;
	std::string Error;
	ASSERT_TRUE(qm_spectator_api::ParseLobbyQueryJson(
		R"({"server_search":"map","only_non_empty":true,"server_sort":"ping","pings":{"10.0.0.1:8303":42,"10.0.0.2:8303":-1},"friend_filter":"online","presence_known":false,"friend_last_seen":{"alice":"2026-01-02"}})",
		&Query, &Error))
		<< Error;
	EXPECT_EQ(Query.m_ServerSearch, "map");
	EXPECT_TRUE(Query.m_OnlyNonEmpty);
	EXPECT_EQ(Query.m_ServerSort, qm_spectator_api::ELobbyServerSort::Ping);
	ASSERT_EQ(Query.m_Pings.size(), 2u);
	EXPECT_EQ(Query.m_Pings.at("10.0.0.1:8303"), 42);
	EXPECT_EQ(Query.m_Pings.at("10.0.0.2:8303"), -1);
	EXPECT_EQ(Query.m_FriendFilter, qm_spectator_api::ELobbyFriendFilter::Online);
	EXPECT_FALSE(Query.m_PresenceKnown);
	EXPECT_EQ(Query.m_FriendLastSeen.at("alice"), "2026-01-02");

	// 缺失键保持原值（partial update），显式键覆盖。
	ASSERT_TRUE(qm_spectator_api::ParseLobbyQueryJson(R"({"server_search":""})", &Query, &Error)) << Error;
	EXPECT_EQ(Query.m_ServerSearch, "");
	EXPECT_TRUE(Query.m_OnlyNonEmpty);
	EXPECT_EQ(Query.m_Pings.size(), 2u);

	EXPECT_FALSE(qm_spectator_api::ParseLobbyQueryJson(R"({"server_sort":"bogus"})", &Query, &Error));
	EXPECT_FALSE(qm_spectator_api::ParseLobbyQueryJson(R"({"pings":{"a":-1},"friend_filter":3})", &Query, &Error));
	EXPECT_EQ(Query.m_Pings.size(), 2u) << "解析失败不应留下半更新状态";
	EXPECT_EQ(qm_spectator_api::LobbyPingForDisplay(Query.m_Pings, "10.0.0.1:8303"), 42);
	EXPECT_EQ(qm_spectator_api::LobbyPingForDisplay(Query.m_Pings, "10.0.0.2:8303"), -1);
	EXPECT_EQ(qm_spectator_api::LobbyPingForDisplay(Query.m_Pings, "10.0.0.9:8303"), -2);
}

TEST(MobileSpectator, LobbyViewServerFilterAndCanonicalSort)
{
	auto pData = std::make_shared<QmServerListData>();
	pData->m_Servers.push_back(MakeViewServer("10.0.0.1:8303", "Alpha", "MapA", "DDraceNetwork", "ddnet", 5));
	pData->m_Servers.push_back(MakeViewServer("10.0.0.2:8303", "Beta", "MapB", "Gores", "kog", 0));
	pData->m_Servers.push_back(MakeViewServer("10.0.0.3:8303", "Gamma", "MapC", "DDraceNetwork", "ddnet", 9));
	pData->m_Servers.push_back(MakeViewServer("10.0.0.4:8303", "Delta", "MapD", "DDraceNetwork", "ddnet", 5));

	qm_spectator_api::SLobbyQuery Query;
	std::string Error;
	ASSERT_TRUE(qm_spectator_api::ParseLobbyQueryJson(
		R"({"only_non_empty":true,"server_community":"ddnet","server_sort":"ping","pings":{"10.0.0.1:8303":30,"10.0.0.3:8303":-1}})",
		&Query, &Error))
		<< Error;

	EXPECT_TRUE(qm_spectator_api::LobbyServerMatches(pData->m_Servers[0].m_Info, Query));
	EXPECT_FALSE(qm_spectator_api::LobbyServerMatches(pData->m_Servers[1].m_Info, Query)) << "空服与非 ddnet 社区应被过滤";

	const std::string View = qm_spectator_api::BuildLobbyViewJson(pData.get(), {}, false, 1, Query);
	EXPECT_EQ(View.find("\"name\":\"Beta\""), std::string::npos);
	// Ping 模式：已测 30ms 在前；无响应(-1)与未测无数据沉底，同档按人数降序（Gamma 9 > Delta 5）。
	const size_t AlphaPos = View.find("\"name\":\"Alpha\"");
	const size_t GammaPos = View.find("\"name\":\"Gamma\"");
	const size_t DeltaPos = View.find("\"name\":\"Delta\"");
	ASSERT_NE(AlphaPos, std::string::npos);
	ASSERT_NE(GammaPos, std::string::npos);
	ASSERT_NE(DeltaPos, std::string::npos);
	EXPECT_LT(AlphaPos, GammaPos);
	EXPECT_LT(GammaPos, DeltaPos);
	EXPECT_NE(View.find("\"ping_ms\":30"), std::string::npos);
	EXPECT_NE(View.find("\"ping_ms\":-1"), std::string::npos) << "已测无响应输出 -1";
	EXPECT_NE(View.find("\"ping_ms\":-2"), std::string::npos) << "未测量输出 -2";

	// 搜索词大小写不敏感地命中地图名与模式名。
	qm_spectator_api::SLobbyQuery SearchQuery;
	ASSERT_TRUE(qm_spectator_api::ParseLobbyQueryJson(R"({"server_search":"mapc"})", &SearchQuery, &Error));
	EXPECT_TRUE(qm_spectator_api::LobbyServerMatches(pData->m_Servers[2].m_Info, SearchQuery));
	EXPECT_FALSE(qm_spectator_api::LobbyServerMatches(pData->m_Servers[0].m_Info, SearchQuery));
	ASSERT_TRUE(qm_spectator_api::ParseLobbyQueryJson(R"({"server_search":"gores"})", &SearchQuery, &Error));
	EXPECT_TRUE(qm_spectator_api::LobbyServerMatches(pData->m_Servers[1].m_Info, SearchQuery));
}

TEST(MobileSpectator, LobbyViewFriendGroupsFollowCanonicalRules)
{
	const std::vector<qm_spectator_api::SLobbyFriend> Friends = {
		MakeViewFriend("mallory", true, false, {}),
		MakeViewFriend("Carol", true, true, {MakeFriendServer("10.0.0.2:8303")}),
		MakeViewFriend("alice", false, true, {MakeFriendServer("10.0.0.3:8303"), MakeFriendServer("10.0.0.1:8303")}),
		MakeViewFriend("Bob", false, true, {MakeFriendServer("10.0.0.4:8303")}),
		MakeViewFriend("Dave", false, false, {}),
		MakeViewFriend("erin", false, false, {}),
	};

	qm_spectator_api::SLobbyQuery Query;
	Query.m_Pings = {{"10.0.0.1:8303", 20}, {"10.0.0.2:8303", 90}, {"10.0.0.3:8303", 50}};
	Query.m_FriendLastSeen = {{"dave", "2026-01-01"}, {"erin", "2026-02-01"}};

	const auto Groups = qm_spectator_api::BuildLobbyFriendGroups(Friends, Query);
	ASSERT_EQ(Groups.size(), 3u);
	EXPECT_EQ(Groups[0].m_Key, "pinned");
	EXPECT_EQ(Groups[1].m_Key, "online");
	EXPECT_EQ(Groups[2].m_Key, "offline");
	// 置顶组：在线的 Carol 在离线置顶 mallory 之前。
	ASSERT_EQ(Groups[0].m_Friends.size(), 2u);
	EXPECT_EQ(Groups[0].m_Friends[0].m_Name, "Carol");
	EXPECT_EQ(Groups[0].m_Friends[1].m_Name, "mallory");
	// 在线组按名升序。
	ASSERT_EQ(Groups[1].m_Friends.size(), 2u);
	EXPECT_EQ(Groups[1].m_Friends[0].m_Name, "alice");
	EXPECT_EQ(Groups[1].m_Friends[1].m_Name, "Bob");
	// 同名多服按 Ping 升序：20ms 的 .1 在 50ms 的 .3 之前。
	ASSERT_EQ(Groups[1].m_Friends[0].m_Servers.size(), 2u);
	EXPECT_EQ(Groups[1].m_Friends[0].m_Servers[0].m_Address, "10.0.0.1:8303");
	EXPECT_EQ(Groups[1].m_Friends[0].m_Servers[1].m_Address, "10.0.0.3:8303");
	// 离线组按上次在线日期降序：erin(02-01) 在 Dave(01-01) 之前。
	ASSERT_EQ(Groups[2].m_Friends.size(), 2u);
	EXPECT_EQ(Groups[2].m_Friends[0].m_Name, "erin");
	EXPECT_EQ(Groups[2].m_Friends[1].m_Name, "Dave");

	// 状态未知：离线组改键 pending，在线筛选被忽略（presenceKnown 为假时强制全部）。
	qm_spectator_api::SLobbyQuery PendingQuery = Query;
	PendingQuery.m_PresenceKnown = false;
	PendingQuery.m_FriendFilter = qm_spectator_api::ELobbyFriendFilter::Online;
	const auto PendingGroups = qm_spectator_api::BuildLobbyFriendGroups(Friends, PendingQuery);
	ASSERT_EQ(PendingGroups.size(), 3u);
	EXPECT_EQ(PendingGroups[2].m_Key, "pending");
	EXPECT_EQ(PendingGroups[2].m_Friends.size(), 2u) << "状态未知时离线筛选不应生效";

	// 仅看在线：离线组消失，置顶离线好友仍在置顶组（分组优先于筛选维度）。
	qm_spectator_api::SLobbyQuery OnlineQuery = Query;
	OnlineQuery.m_FriendFilter = qm_spectator_api::ELobbyFriendFilter::Online;
	const auto OnlineGroups = qm_spectator_api::BuildLobbyFriendGroups(Friends, OnlineQuery);
	ASSERT_EQ(OnlineGroups.size(), 2u);
	EXPECT_EQ(OnlineGroups[0].m_Friends.size(), 1u);
	EXPECT_EQ(OnlineGroups[0].m_Friends[0].m_Name, "Carol");

	// 搜索：备注/分类参与匹配，大小写不敏感。
	qm_spectator_api::SLobbyFriend Noted = MakeViewFriend("Dave", false, false, {});
	Noted.m_Note = "speedrun buddy";
	qm_spectator_api::SLobbyQuery NoteQuery;
	NoteQuery.m_FriendSearch = "SPEEDRUN";
	EXPECT_TRUE(qm_spectator_api::LobbyFriendMatches(Noted, NoteQuery));
	EXPECT_FALSE(qm_spectator_api::LobbyFriendMatches(Friends[4], NoteQuery));
}
TEST(MobileSpectator, LobbyViewPopulationLatencyAndReverseKeepNoDataLast)
{
	auto pData = std::make_shared<QmServerListData>();
	pData->m_Servers.push_back(MakeViewServer("10.0.0.1:8303", "Alpha", "MapA", "DDraceNetwork", "ddnet", 3));
	pData->m_Servers.push_back(MakeViewServer("10.0.0.2:8303", "Beta", "MapB", "DDraceNetwork", "ddnet", 0));
	pData->m_Servers.push_back(MakeViewServer("10.0.0.3:8303", "Gamma", "MapC", "DDraceNetwork", "ddnet", 8));

	qm_spectator_api::SLobbyQuery Query;
	Query.m_ServerSort = qm_spectator_api::ELobbyServerSort::PopulationLatency;
	Query.m_Pings = {{"10.0.0.1:8303", 250}, {"10.0.0.2:8303", 10}, {"10.0.0.3:8303", 120}};

	// 人数与延迟：有人优先，百毫秒档小者在前 => Gamma(1档) < Alpha(2档) < Beta(空服)。
	EXPECT_LT(qm_spectator_api::LobbyServerCompare(pData->m_Servers[2].m_Info, pData->m_Servers[0].m_Info, Query), 0);
	EXPECT_LT(qm_spectator_api::LobbyServerCompare(pData->m_Servers[0].m_Info, pData->m_Servers[1].m_Info, Query), 0);

	// 反向 Ping：有效值顺序翻转，但无数据（Beta 未测，Gamma 已测无响应）仍沉底。
	qm_spectator_api::SLobbyQuery ReversePing;
	ReversePing.m_ServerSort = qm_spectator_api::ELobbyServerSort::Ping;
	ReversePing.m_Reverse = true;
	ReversePing.m_Pings = {{"10.0.0.1:8303", 10}, {"10.0.0.3:8303", -1}};
	EXPECT_LT(qm_spectator_api::LobbyServerCompare(pData->m_Servers[0].m_Info, pData->m_Servers[2].m_Info, ReversePing), 0)
		<< "有实测应始终排在无响应之前，反向也不例外";
	EXPECT_GT(qm_spectator_api::LobbyServerCompare(pData->m_Servers[2].m_Info, pData->m_Servers[1].m_Info, ReversePing), 0)
		<< "同为无数据时反向翻转人数键：人多的 Gamma 排在空服 Beta 之后，但两者仍在有实测者之后";
}
TEST(MobileSpectator, FriendProfileParsePicksLatestDateThenSeconds)
{
	// 同名多条：日期优先（2026-03-01 胜过同名异大小写与旧日期大秒数），
	// 同日期日期再按 seconds_played 取大；异名条目不参与。
	const std::string Body = R"({
		"recent_player_info": [
			{"name": "Alice", "last_seen": "2026-03-01", "seconds_played": 100,
			 "skin_name": "  skin_a  ", "clan": "  ClanA ", "country": 56,
			 "skin_color_body": 255, "skin_color_feet": "16711680"},
			{"name": "alice", "last_seen": "2026-12-31", "seconds_played": 99999,
			 "skin_name": "skin_wrong_case", "clan": "Wrong", "country": 1},
			{"name": "Alice", "last_seen": "2026-03-01", "seconds_played": 200,
			 "skin_name": "skin_b", "clan": "ClanB", "country": 7,
			 "skin_color_body": "12345", "skin_color_feet": null},
			{"name": "Alice", "last_seen": "2025-01-01", "seconds_played": 999999,
			 "skin_name": "skin_old", "clan": "Old", "country": 1},
			{"name": "Bob", "last_seen": "2027-01-01", "seconds_played": 999999,
			 "skin_name": "skin_bob", "clan": "BobClan", "country": 1}
		]
	})";
	QmSpectatorFriendProfile Profile{};
	Profile.struct_size = sizeof(Profile);
	Profile.abi_version = 99;
	ASSERT_EQ(qm_spectator_api::ParseFriendProfileBody(Body, "Alice", &Profile), QM_SPECTATOR_STATUS_OK);
	EXPECT_EQ(Profile.struct_size, sizeof(Profile));
	EXPECT_EQ(Profile.abi_version, 99u) << "纯解析不应回填";
	EXPECT_STREQ(Profile.last_seen, "2026-03-01");
	EXPECT_STREQ(Profile.skin_name, "skin_b");
	EXPECT_STREQ(Profile.clan, "ClanB");
	EXPECT_EQ(Profile.country, 7);
	EXPECT_EQ(Profile.flags & 1u, 1u);
	EXPECT_EQ(Profile.color_body, 12345);
	EXPECT_EQ(Profile.flags & 2u, 0u) << "null 的 feet 不置位";
	EXPECT_EQ(Profile.color_feet, 0);
}

TEST(MobileSpectator, FriendProfileParseInvalidDateAndMissingCountry)
{
	// 非法日期置空串但条目仍参与比较（空日期 < 合法日期）；
	// country 缺失为 -1；字符串数字的 seconds 参与决胜；颜色缺失不置位。
	const std::string Body = R"({
		"recent_player_info": [
			{"name": "Carol", "last_seen": "not-a-date", "seconds_played": "5000",
			 "skin_name": "skin_bad_date"},
			{"name": "Carol", "last_seen": "2024-02-03", "seconds_played": "10",
			 "skin_name": "skin_ok", "clan": "  OkClan  ",
			 "skin_color_body": null, "skin_color_feet": "42"}
		]
	})";
	QmSpectatorFriendProfile Profile{};
	Profile.struct_size = sizeof(Profile);
	ASSERT_EQ(qm_spectator_api::ParseFriendProfileBody(Body, "Carol", &Profile), QM_SPECTATOR_STATUS_OK);
	EXPECT_STREQ(Profile.last_seen, "2024-02-03");
	EXPECT_STREQ(Profile.skin_name, "skin_ok");
	EXPECT_STREQ(Profile.clan, "OkClan");
	EXPECT_EQ(Profile.country, -1);
	EXPECT_EQ(Profile.flags & 1u, 0u) << "null 的 body 不置位";
	EXPECT_EQ(Profile.color_body, 0);
	EXPECT_EQ(Profile.flags & 2u, 2u);
	EXPECT_EQ(Profile.color_feet, 42);

	// 只有非法日期的条目也能命中，last_seen 为空串，seconds 字符串决胜。
	const std::string BadDateBody = R"({
		"recent_player_info": [
			{"name": "Dave", "last_seen": "2026/01/01", "seconds_played": 5,
			 "skin_name": "skin_first"},
			{"name": "Dave", "last_seen": "", "seconds_played": "50",
			 "skin_name": "skin_second", "country": "33"}
		]
	})";
	QmSpectatorFriendProfile BadDateProfile{};
	BadDateProfile.struct_size = sizeof(BadDateProfile);
	ASSERT_EQ(qm_spectator_api::ParseFriendProfileBody(BadDateBody, "Dave", &BadDateProfile), QM_SPECTATOR_STATUS_OK);
	EXPECT_STREQ(BadDateProfile.last_seen, "");
	EXPECT_STREQ(BadDateProfile.skin_name, "skin_second");
	EXPECT_EQ(BadDateProfile.country, 33);
}

TEST(MobileSpectator, FriendProfileParseNotFoundAndInvalidBody)
{
	QmSpectatorFriendProfile Profile{};
	Profile.struct_size = sizeof(Profile);
	// 无同名候选、recent_player_info 缺失/非数组 -> NOT_FOUND 且不改输出。
	EXPECT_EQ(qm_spectator_api::ParseFriendProfileBody(
			  R"({"recent_player_info":[{"name":"Eve","last_seen":"2026-01-01"}]})", "Alice", &Profile),
		QM_SPECTATOR_STATUS_NOT_FOUND);
	EXPECT_EQ(qm_spectator_api::ParseFriendProfileBody(R"({})", "Alice", &Profile), QM_SPECTATOR_STATUS_NOT_FOUND);
	EXPECT_EQ(qm_spectator_api::ParseFriendProfileBody(R"({"recent_player_info":{}})", "Alice", &Profile), QM_SPECTATOR_STATUS_NOT_FOUND);
	// 根非对象 / 解析失败 -> INTERNAL_ERROR。
	EXPECT_EQ(qm_spectator_api::ParseFriendProfileBody(R"([1,2,3])", "Alice", &Profile), QM_SPECTATOR_STATUS_INTERNAL_ERROR);
	EXPECT_EQ(qm_spectator_api::ParseFriendProfileBody("not json", "Alice", &Profile), QM_SPECTATOR_STATUS_INTERNAL_ERROR);
	EXPECT_EQ(qm_spectator_api::ParseFriendProfileBody("{}", "Alice", nullptr), QM_SPECTATOR_STATUS_INVALID_ARGUMENT);
}

TEST(MobileSpectator, AbiVersionAndSettingsApplyRoundTrip)
{
	QmSpectatorVersion Version{};
	Version.struct_size = sizeof(Version);
	ASSERT_EQ(qm_spectator_get_version(&Version), QM_SPECTATOR_STATUS_OK);
	EXPECT_EQ(Version.abi_version, 5u);
	EXPECT_EQ(qm_spectator_get_version(nullptr), QM_SPECTATOR_STATUS_INVALID_ARGUMENT);

	QmSpectator *pHandle = nullptr;
	ASSERT_EQ(qm_spectator_create(&pHandle), QM_SPECTATOR_STATUS_OK);
	ASSERT_NE(pHandle, nullptr);

	QmSpectatorSettingsSnapshot Snapshot{};
	Snapshot.struct_size = sizeof(Snapshot);
	ASSERT_EQ(qm_spectator_settings_snapshot(pHandle, &Snapshot), QM_SPECTATOR_STATUS_OK);
	EXPECT_EQ(Snapshot.frame_rate, 0);
	EXPECT_EQ(Snapshot.auto_spectate, 1u);
	// 尾字段默认值与引擎配置默认值同口径：未播种的字段不改变行为。
	EXPECT_EQ(Snapshot.skin_source, 0);
	EXPECT_EQ(Snapshot.nameplates, 1);
	EXPECT_EQ(Snapshot.show_others, 0);
	EXPECT_EQ(Snapshot.show_others_alpha, 40);
	EXPECT_EQ(Snapshot.auto_demo_max, 10);
	EXPECT_EQ(Snapshot.snd_volume, 30);
	EXPECT_STREQ(Snapshot.skin_url, "https://skins.ddnet.org/skin/");
	const uint64_t InitialRevision = Snapshot.revision;

	// 一次写入整份设置，只推一次 revision。
	Snapshot.frame_rate = 120;
	Snapshot.auto_spectate = 0;
	Snapshot.hide_hud = 1;
	Snapshot.vsync = 1;
	Snapshot.skin_source = 3;
	Snapshot.snd_volume = 55;
	std::snprintf(Snapshot.player_name, sizeof(Snapshot.player_name), "%s", "Alice");
	ASSERT_EQ(qm_spectator_settings_apply(pHandle, &Snapshot), QM_SPECTATOR_STATUS_OK);
	ASSERT_EQ(qm_spectator_settings_snapshot(pHandle, &Snapshot), QM_SPECTATOR_STATUS_OK);
	EXPECT_EQ(Snapshot.frame_rate, 120);
	EXPECT_EQ(Snapshot.auto_spectate, 0u);
	EXPECT_EQ(Snapshot.hide_hud, 1u);
	EXPECT_EQ(Snapshot.vsync, 1u);
	EXPECT_EQ(Snapshot.skin_source, 3);
	EXPECT_EQ(Snapshot.snd_volume, 55);
	EXPECT_STREQ(Snapshot.player_name, "Alice");
	EXPECT_EQ(Snapshot.revision, InitialRevision + 1);

	// 越界值被拒，且不留下半更新状态。
	Snapshot.frame_rate = 1001;
	EXPECT_EQ(qm_spectator_settings_apply(pHandle, &Snapshot), QM_SPECTATOR_STATUS_INVALID_ARGUMENT);
	Snapshot.frame_rate = 120;
	Snapshot.skin_source = 9;
	EXPECT_EQ(qm_spectator_settings_apply(pHandle, &Snapshot), QM_SPECTATOR_STATUS_INVALID_ARGUMENT);
	ASSERT_EQ(qm_spectator_settings_snapshot(pHandle, &Snapshot), QM_SPECTATOR_STATUS_OK);
	EXPECT_EQ(Snapshot.frame_rate, 120);
	EXPECT_EQ(Snapshot.skin_source, 3);
	EXPECT_EQ(Snapshot.revision, InitialRevision + 1);
	EXPECT_EQ(qm_spectator_settings_apply(pHandle, nullptr), QM_SPECTATOR_STATUS_INVALID_ARGUMENT);
	EXPECT_EQ(qm_spectator_settings_apply(nullptr, &Snapshot), QM_SPECTATOR_STATUS_INVALID_ARGUMENT);

	qm_spectator_destroy(pHandle);
}

TEST(MobileSpectator, AbiServerBrowserRefreshAndRevisionProbe)
{
	QmSpectator *pHandle = nullptr;
	ASSERT_EQ(qm_spectator_create(&pHandle), QM_SPECTATOR_STATUS_OK);
	ASSERT_NE(pHandle, nullptr);

	uint64_t Revision = 0;
	uint32_t Loading = 1;
	ASSERT_EQ(qm_spectator_server_browser_revision(pHandle, &Revision, &Loading), QM_SPECTATOR_STATUS_OK);
	EXPECT_GE(Revision, 1u);
	EXPECT_EQ(Loading, 0u);
	EXPECT_EQ(qm_spectator_server_browser_revision(pHandle, nullptr, &Loading), QM_SPECTATOR_STATUS_INVALID_ARGUMENT);
	EXPECT_EQ(qm_spectator_server_browser_revision(nullptr, &Revision, &Loading), QM_SPECTATOR_STATUS_INVALID_ARGUMENT);

	// Refresh 的成功路径会真的起后台线程拉服务器列表，测试构建里 curl 是桩，
	// 不能在单测里触发；这里只验空指针拒绝，成功路径由三端构建覆盖。
	EXPECT_EQ(qm_spectator_server_browser_refresh(nullptr), QM_SPECTATOR_STATUS_INVALID_ARGUMENT);

	qm_spectator_destroy(pHandle);
}

TEST(MobileSpectator, DragSmootherZeroIsInstantFollow)
{
	// 平滑度 0 必须与旧 1:1 一致：喂多少应用多少，且立即停稳。
	qm_mobile_touch::CDragSmoother Smoother;
	float Dx = 0.0f;
	float Dy = 0.0f;
	Smoother.AddDelta(0.25f, -0.1f);
	Smoother.Update(1.0f / 60.0f, 0, true, Dx, Dy);
	EXPECT_FLOAT_EQ(Dx, 0.25f);
	EXPECT_FLOAT_EQ(Dy, -0.1f);
	EXPECT_TRUE(Smoother.Settled());
	Smoother.Update(1.0f / 60.0f, 0, false, Dx, Dy);
	EXPECT_FLOAT_EQ(Dx, 0.0f);
	EXPECT_FLOAT_EQ(Dy, 0.0f);
}

TEST(MobileSpectator, DragSmootherConvergesToFedDelta)
{
	// 平滑开启时不丢位移：持续喂入后逐帧追赶，总应用量回到总喂入量。
	qm_mobile_touch::CDragSmoother Smoother;
	float Dx = 0.0f;
	float Dy = 0.0f;
	float TotalX = 0.0f;
	float TotalY = 0.0f;
	for(int i = 0; i < 30; ++i)
	{
		Smoother.AddDelta(0.02f, 0.01f);
		Smoother.Update(1.0f / 120.0f, 60, true, Dx, Dy);
		TotalX += Dx;
		TotalY += Dy;
	}
	for(int i = 0; i < 600 && !Smoother.Settled(); ++i)
	{
		Smoother.Update(1.0f / 120.0f, 60, false, Dx, Dy);
		TotalX += Dx;
		TotalY += Dy;
	}
	EXPECT_TRUE(Smoother.Settled());
	// 松手沿速度滑行：总量必然越过喂入量 0.6，但不得超过喂入 + 滑行上限 0.8。
	EXPECT_GE(TotalX, 0.6f);
	EXPECT_LE(TotalX, 1.45f);
	EXPECT_GE(TotalY, 0.3f);
}

TEST(MobileSpectator, DragSmootherFlingsPastReleasePoint)
{
	// 快速拖拽后松手：画面应带着速度越过释放位置再停，惯性方向与拖拽一致。
	qm_mobile_touch::CDragSmoother Smoother;
	float Dx = 0.0f;
	float Dy = 0.0f;
	float TotalX = 0.0f;
	for(int i = 0; i < 24; ++i)
	{
		Smoother.AddDelta(0.03f, 0.0f);
		Smoother.Update(1.0f / 120.0f, 80, true, Dx, Dy);
		TotalX += Dx;
	}
	const float AtRelease = TotalX;
	for(int i = 0; i < 900 && !Smoother.Settled(); ++i)
	{
		Smoother.Update(1.0f / 120.0f, 80, false, Dx, Dy);
		TotalX += Dx;
	}
	EXPECT_TRUE(Smoother.Settled());
	EXPECT_GT(TotalX, AtRelease + 0.02f) << "松手后应继续滑行";
	EXPECT_GT(TotalX, 0.72f) << "惯性不应吞掉喂入位移";
}

TEST(MobileSpectator, DragSmootherRejectsNonFiniteInput)
{
	qm_mobile_touch::CDragSmoother Smoother;
	float Dx = 1.0f;
	float Dy = 1.0f;
	Smoother.AddDelta(std::numeric_limits<float>::quiet_NaN(), 0.0f);
	Smoother.AddDelta(0.0f, std::numeric_limits<float>::infinity());
	Smoother.Update(std::numeric_limits<float>::quiet_NaN(), 60, true, Dx, Dy);
	EXPECT_FLOAT_EQ(Dx, 0.0f);
	EXPECT_FLOAT_EQ(Dy, 0.0f);
	EXPECT_TRUE(Smoother.Settled());
}

TEST(MobileSpectator, AbiRconAdminSnapshotAndConnectValidation)
{
	QmSpectator *pHandle = nullptr;
	ASSERT_EQ(qm_spectator_create(&pHandle), QM_SPECTATOR_STATUS_OK);
	ASSERT_NE(pHandle, nullptr);

	// 未连接时一致快照可读：Idle、玩家为空、complete 为假。
	QmSpectatorRconSessionSnapshot Session{};
	Session.struct_size = sizeof(Session);
	QmSpectatorRconPlayer Players[4];
	QmSpectatorRconPlayersSnapshot PlayersSnapshot{};
	PlayersSnapshot.struct_size = sizeof(PlayersSnapshot);
	PlayersSnapshot.players = Players;
	PlayersSnapshot.capacity = 4;
	ASSERT_EQ(qm_spectator_rcon_session_admin_snapshot(pHandle, &Session, &PlayersSnapshot), QM_SPECTATOR_STATUS_OK);
	EXPECT_EQ(Session.state, QM_SPECTATOR_RCON_STATE_IDLE);
	EXPECT_EQ(PlayersSnapshot.player_count, 0u);
	EXPECT_EQ(PlayersSnapshot.complete, 0u);
	EXPECT_EQ(Session.revision, PlayersSnapshot.revision);

	// 参数校验：空地址/坏超时/超长密码被拒，空快照双指针被拒。
	EXPECT_EQ(qm_spectator_rcon_session_connect(pHandle, "", 5000, "", ""), QM_SPECTATOR_STATUS_INVALID_ARGUMENT);
	EXPECT_EQ(qm_spectator_rcon_session_connect(pHandle, "1.2.3.4:8303", 60001, "", ""), QM_SPECTATOR_STATUS_INVALID_ARGUMENT);
	EXPECT_EQ(qm_spectator_rcon_session_connect(pHandle, "1.2.3.4:8303", 5000, "", std::string(256, 'x').c_str()), QM_SPECTATOR_STATUS_INVALID_ARGUMENT);
	EXPECT_EQ(qm_spectator_rcon_session_admin_snapshot(pHandle, nullptr, nullptr), QM_SPECTATOR_STATUS_INVALID_ARGUMENT);
	EXPECT_EQ(qm_spectator_rcon_session_admin_snapshot(nullptr, &Session, &PlayersSnapshot), QM_SPECTATOR_STATUS_INVALID_ARGUMENT);

	qm_spectator_destroy(pHandle);
}

TEST(MobileSpectator, AbiPingMeasureValidation)
{
	QmSpectator *pHandle = nullptr;
	ASSERT_EQ(qm_spectator_create(&pHandle), QM_SPECTATOR_STATUS_OK);
	ASSERT_NE(pHandle, nullptr);

	int32_t Latencies[2] = {7, 7};
	QmSpectatorPingResultsSnapshot Snapshot{};
	Snapshot.struct_size = sizeof(Snapshot);
	Snapshot.latencies_ms = Latencies;
	Snapshot.capacity = 2;
	const char *Addresses[2] = {"", "256.256.256.256:8303"};
	// 空地址与不可达地址都只记 -1，不报错；整批返回成功。
	EXPECT_EQ(qm_spectator_server_browser_ping_measure(pHandle, Addresses, 2, 100, &Snapshot), QM_SPECTATOR_STATUS_OK);
	EXPECT_EQ(Snapshot.count, 2u);
	EXPECT_EQ(Latencies[0], -1);
	EXPECT_EQ(Latencies[1], -1);

	// 参数校验。
	EXPECT_EQ(qm_spectator_server_browser_ping_measure(pHandle, nullptr, 1, 100, &Snapshot), QM_SPECTATOR_STATUS_INVALID_ARGUMENT);
	EXPECT_EQ(qm_spectator_server_browser_ping_measure(pHandle, Addresses, 0, 100, &Snapshot), QM_SPECTATOR_STATUS_INVALID_ARGUMENT);
	EXPECT_EQ(qm_spectator_server_browser_ping_measure(pHandle, Addresses, 2, 60001, &Snapshot), QM_SPECTATOR_STATUS_INVALID_ARGUMENT);
	Snapshot.capacity = 1;
	EXPECT_EQ(qm_spectator_server_browser_ping_measure(pHandle, Addresses, 2, 100, &Snapshot), QM_SPECTATOR_STATUS_INVALID_ARGUMENT);
	Snapshot.capacity = 2;
	Snapshot.latencies_ms = nullptr;
	EXPECT_EQ(qm_spectator_server_browser_ping_measure(pHandle, Addresses, 2, 100, &Snapshot), QM_SPECTATOR_STATUS_INVALID_ARGUMENT);

	qm_spectator_destroy(pHandle);
}
