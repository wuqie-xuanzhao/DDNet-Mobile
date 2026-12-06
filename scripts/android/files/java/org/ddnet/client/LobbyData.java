package org.ddnet.client;

import java.util.List;

public final class LobbyData {
	private LobbyData() {
	}

	public static final class Server {
		public final String address;
		public final String name;
		public final String mapName;
		public final String gameType;
		public final String communityId;
		public final String location;
		public final int players;
		public final int maxPlayers;

		public Server(String address, String name, String mapName, String gameType, String communityId, String location, int players, int maxPlayers) {
			this.address = address;
			this.name = name;
			this.mapName = mapName;
			this.gameType = gameType;
			this.communityId = communityId;
			this.location = location;
			this.players = players;
			this.maxPlayers = maxPlayers;
		}
	}

	public static final class Community {
		public final String id;
		public final String name;
		public final int serverCount;

		public Community(String id, String name, int serverCount) {
			this.id = id;
			this.name = name;
			this.serverCount = serverCount;
		}
	}

	public static final class Snapshot {
		public final List<Community> communities;
		public final List<Server> servers;

		public Snapshot(List<Community> communities, List<Server> servers) {
			this.communities = communities;
			this.servers = servers;
		}
	}
}
