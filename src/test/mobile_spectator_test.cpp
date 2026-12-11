#include <gtest/gtest.h>
#include <mobile/spectator/friends_service.h>
#include <mobile/spectator/rcon_status.h>
#include <mobile/spectator/server_list.h>
#include <mobile/spectator/snapshot_json.h>
#include <mobile/spectator/spectator_util.h>

#include <memory>
#include <string>

static_assert(QM_SPECTATOR_ABI_VERSION == 2, "The mobile spectator C ABI version must be bumped deliberately");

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
	EXPECT_EQ(Info.ping_ms, -1);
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
