package org.ddnet.client

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LobbyParsingTest {
	private val snapshot = """
		{
			"revision": 4,
			"loading": false,
			"communities": [
				{"id": "ddnet", "name": "DDraceNetwork", "servers": 1, "players": 2},
				{"id": "kog", "name": "King of Gores", "servers": 1, "players": 1}
			],
			"servers": [
				{
					"address": "10.0.0.1:8303",
					"connect_address": "tw-0.6+udp://10.0.0.1:8303",
					"name": "DDNet Test",
					"map": "TestMap",
					"game_type": "DDraceNetwork",
					"community": "ddnet",
					"location": "eu",
					"display_name": "DDNet 测试服",
					"region_code": "eu",
					"region_label": "欧洲",
					"map_difficulty": "高阶 ★★★★☆",
					"players": 2,
					"max_players": 16,
					"ping_ms": -1,
					"flags": 0,
					"clients": [
						{"name": "Alice", "clan": "Clan", "skin": "default", "country": 1, "score": 10,
						 "afk": false, "color_body": 1, "color_feet": 2},
						{"name": "Bob", "clan": "", "skin": "", "country": -1, "score": 0, "afk": true}
					]
				},
				{
					"address": "10.0.0.3:8303",
					"connect_address": "tw-0.6+udp://10.0.0.3:8303",
					"name": "Other Server",
					"map": "OtherMap",
					"game_type": "Gores",
					"community": "kog",
					"location": "",
					"players": 1,
					"max_players": 8,
					"ping_ms": -1,
					"flags": 0,
					"clients": [{"name": "Carol", "clan": "", "skin": "default", "country": -1, "score": 0, "afk": false}]
				}
			]
		}
	""".trimIndent()

	private val friends = """
		{
			"revision": 2,
			"loading": false,
			"friends": [
				{"name": "alice", "clan": "", "server_address": "10.0.0.1:8303",
				 "client_name": "Alice", "client_clan": "Clan", "online": 1, "pinned": 1},
				{"name": "", "clan": "clan", "server_address": "10.0.0.1:8303",
				 "client_name": "Alice", "client_clan": "Clan", "online": 1, "pinned": 0},
				{"name": "Carol", "clan": "", "server_address": "10.0.0.3:8303",
				 "client_name": "Carol", "client_clan": "", "online": 1, "pinned": 0},
				{"name": "Offline", "clan": "", "server_address": "", "client_name": "",
				 "client_clan": "", "online": 0, "pinned": 0}
			]
		}
	""".trimIndent()

	@Test
	fun decodesAbiSnapshotPreservingNativeOrder() {
		val decoded = LobbyRepository.decode(snapshot)

		assertEquals(2, decoded.servers.size)
		val first = decoded.servers[0]
		assertEquals("DDNet Test", first.name)
		assertEquals("10.0.0.1:8303", first.address)
		assertEquals("tw-0.6+udp://10.0.0.1:8303", first.connectAddress)
		assertEquals("TestMap", first.mapName)
		assertEquals("ddnet", first.communityId)
		assertEquals("eu", first.location)
		assertEquals("DDNet 测试服", first.displayName)
		assertEquals("eu", first.regionCode)
		assertEquals("欧洲", first.regionLabel)
		assertEquals("高阶 ★★★★☆", first.mapDifficultyLabel)
		assertEquals(2, first.players)
		assertEquals(16, first.maxPlayers)
		assertEquals(2, first.clients.size)
		assertEquals("default", first.clients[0].skinName)
		assertEquals(1, first.clients[0].colorBody)
		assertEquals(2, first.clients[0].colorFeet)

		val second = decoded.servers[1]
		assertEquals("Other Server", second.name)
		assertEquals("kog", second.communityId)
		assertEquals("", second.mapDifficultyLabel)
		assertEquals(1, second.players)
		assertEquals(8, second.maxPlayers)

		val ddnet = decoded.communities.single { it.id == "ddnet" }
		assertEquals(1, ddnet.serverCount)
		assertEquals(2, ddnet.onlinePlayers)
	}

	@Test
	fun decodesLobbyViewFriendGroups() {
		val viewJson = """
			{
				"revision": 3, "loading": false, "friend_online_count": 3,
				"country_options": [{"label": "欧洲", "codes": "de,fr"}, {"label": "未知", "codes": "__unknown__"}],
				"mode_options": ["DDraceNetwork", "Gores"],
				"servers": [
					{"address": "10.0.0.1:8303", "connect_address": "tw-0.6+udp://10.0.0.1:8303",
					 "name": "DDNet Test", "map": "TestMap", "game_type": "DDraceNetwork",
					 "community": "ddnet", "location": "eu", "map_difficulty": "新手 ★☆☆☆☆",
					 "players": 2, "max_players": 16, "ping_ms": 25, "flags": 0, "clients": []}
				],
				"friend_groups": [
					{"key": "pinned", "friends": [
						{"name": "alice", "clan": "", "pinned": 1, "online": 1, "last_seen": "",
						 "servers": [{"address": "10.0.0.1:8303", "client_name": "Alice", "client_clan": "Clan",
						              "client_skin": "pinky", "client_country": 156,
						              "client_color_body": 111, "client_color_feet": 222, "ping_ms": 25}]}
					]},
					{"key": "online", "friends": [
						{"name": "Carol", "clan": "", "pinned": 0, "online": 1, "last_seen": "",
						 "servers": [{"address": "10.0.0.1:8303", "client_name": "Carol", "client_clan": "", "ping_ms": -2}]}
					]},
					{"key": "offline", "friends": [
						{"name": "Offline", "clan": "", "pinned": 0, "online": 0, "last_seen": "2026-01-03", "servers": []}
					]}
				]
			}
		""".trimIndent()
		val view = LobbyRepository.decodeView(viewJson)

		assertEquals(1, view.servers.size)
		assertEquals(25, view.servers[0].pingMs)
		assertEquals("新手 ★☆☆☆☆", view.servers[0].mapDifficultyLabel)
		assertEquals(0, view.servers[0].clients.size)
		assertEquals(3, view.friendOnlineCount)
		assertEquals(listOf("欧洲" to "de,fr", "未知" to "__unknown__"), view.countryOptions.map { it.label to it.codes })
		assertEquals(listOf("DDraceNetwork", "Gores"), view.modeOptions)
		assertEquals(listOf("pinned", "online", "offline"), view.friendGroups.map { it.key })
		val alice = view.friendGroups[0].friends.single()
		assertEquals("alice", alice.name)
		val aliceServer = alice.servers.single()
		assertEquals("Alice", aliceServer.clientName)
		assertEquals("pinky", aliceServer.clientSkin)
		assertEquals(156, aliceServer.clientCountry)
		assertEquals(111, aliceServer.clientColorBody)
		assertEquals(222, aliceServer.clientColorFeet)
		assertEquals(25, aliceServer.pingMs)
		val offline = view.friendGroups[2].friends.single()
		assertEquals("2026-01-03", offline.lastSeen)
		assertEquals(0, offline.servers.size)
	}

	@Test
	fun omitsNullPingsInQuery() {
		val query = LobbyRepository.buildLobbyQueryJson(
			serverSearch = "",
			serverCommunity = "all",
			onlyNonEmpty = true,
			serverSort = "ping",
			serverReverse = false,
			pings = mapOf("1.1.1.1:8303" to 22, "2.2.2.2:8303" to null, "3.3.3.3:8303" to -1),
			friendSearch = "",
			friendFilter = "all",
			presenceKnown = true,
			friendLastSeen = emptyMap<String, String>(),
		)
		assertTrue(query.contains("\"1.1.1.1:8303\":22"))
		assertTrue(query.contains("\"3.3.3.3:8303\":-1"))
		assertFalse(query.contains("2.2.2.2:8303"))

		val queryWithoutPings = LobbyRepository.buildLobbyQueryJson(
			serverSearch = "ddnet",
			serverCommunity = "ddnet",
			onlyNonEmpty = false,
			serverSort = "players",
			serverReverse = false,
			friendSearch = "",
			friendFilter = "all",
			presenceKnown = true,
			friendLastSeen = emptyMap<String, String>(),
		)
		assertFalse(queryWithoutPings.contains("\"pings\""))
		assertTrue(queryWithoutPings.contains("\"include_clients\":false"))

		val queryWithClients = LobbyRepository.buildLobbyQueryJson(
			serverSearch = "",
			serverCommunity = "all",
			onlyNonEmpty = false,
			serverSort = "players",
			serverReverse = false,
			friendSearch = "",
			friendFilter = "all",
			presenceKnown = true,
			friendLastSeen = emptyMap<String, String>(),
			includeClients = true,
			serverCountry = "de,fr",
			serverMode = "DDraceNetwork",
		)
		assertTrue(queryWithClients.contains("\"include_clients\":true"))
		assertTrue(queryWithClients.contains("\"server_country\":\"de,fr\""))
		assertTrue(queryWithClients.contains("\"server_mode\":\"DDraceNetwork\""))
	}

	@Test
	fun decodesCompactPingsAndSortStaleFlag() {
		val (rev, map) = LobbyRepository.decodePingsJson("""{"revision":7,"pings":{"10.0.0.1:8303":18,"10.0.0.2:8303":-1}}""")
		assertEquals(7L, rev)
		assertEquals(18, map["10.0.0.1:8303"])
		assertEquals(-1, map["10.0.0.2:8303"])

		val staleViewJson = """
			{
				"revision": 3, "loading": false, "ping_revision": 7, "ping_sort_stale": true,
				"friend_online_count": 0, "servers": [], "friend_groups": []
			}
		""".trimIndent()
		val view = LobbyRepository.decodeView(staleViewJson)
		assertTrue(view.pingSortStale)
	}
}
