package org.ddnet.client

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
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
		val decoded = LobbyRepository.decode(snapshot, null)

		assertEquals(2, decoded.servers.size)
		val first = decoded.servers[0]
		assertEquals("DDNet Test", first.name)
		assertEquals("10.0.0.1:8303", first.address)
		assertEquals("tw-0.6+udp://10.0.0.1:8303", first.connectAddress)
		assertEquals("TestMap", first.mapName)
		assertEquals("ddnet", first.communityId)
		assertEquals("eu", first.location)
		assertEquals(2, first.players)
		assertEquals(16, first.maxPlayers)
		assertEquals(2, first.clients.size)
		assertEquals("default", first.clients[0].skinName)
		assertEquals(1, first.clients[0].colorBody)
		assertEquals(2, first.clients[0].colorFeet)
		assertNull(first.mapDifficulty)

		val second = decoded.servers[1]
		assertEquals("Other Server", second.name)
		assertEquals("kog", second.communityId)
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
				"servers": [
					{"address": "10.0.0.1:8303", "connect_address": "tw-0.6+udp://10.0.0.1:8303",
					 "name": "DDNet Test", "map": "TestMap", "game_type": "DDraceNetwork",
					 "community": "ddnet", "location": "eu", "players": 2, "max_players": 16,
					 "ping_ms": 25, "flags": 0, "clients": []}
				],
				"friend_groups": [
					{"key": "pinned", "friends": [
						{"name": "alice", "clan": "", "pinned": 1, "online": 1, "last_seen": "",
						 "servers": [{"address": "10.0.0.1:8303", "client_name": "Alice", "client_clan": "Clan", "ping_ms": 25}]}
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
		val view = LobbyRepository.decodeView(viewJson, null)

		assertEquals(1, view.servers.size)
		assertEquals(25, view.servers[0].pingMs)
		assertEquals(3, view.friendOnlineCount)
		assertEquals(listOf("pinned", "online", "offline"), view.friendGroups.map { it.key })
		val alice = view.friendGroups[0].friends.single()
		assertEquals("alice", alice.name)
		assertEquals("Alice", alice.servers.single().clientName)
		assertEquals(25, alice.servers.single().pingMs)
		val offline = view.friendGroups[2].friends.single()
		assertEquals("2026-01-03", offline.lastSeen)
		assertEquals(0, offline.servers.size)
	}
}
