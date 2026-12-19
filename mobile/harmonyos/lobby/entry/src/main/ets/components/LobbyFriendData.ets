import session from 'libmain.so';
import { FriendProfile, LobbyClient, LobbyServer, LobbyViewFriend, parseLobbyView } from '../LobbyData';
import { buildFriendRowKey } from '../LobbyLogic';

export function friendProfile(friendProfiles: FriendProfile[], friend: string): FriendProfile | undefined {
  const key = friend.toLowerCase();
  return friendProfiles.find((profile: FriendProfile) => profile.name.toLowerCase() === key);
}

// 按视图给出的服务器地址富化完整服务器对象（含 Ping），仅做渲染数据拼接，
// 在线匹配与顺序已由 C++ 给出。
export function friendServers(viewFriend: LobbyViewFriend, servers: LobbyServer[]): LobbyServer[] {
  const byAddress = new Map<string, LobbyServer>();
  for (const server of servers) {
    byAddress.set(server.pingAddress, server);
  }
  const result: LobbyServer[] = [];
  for (const entry of viewFriend.servers) {
    const server = byAddress.get(entry.address);
    if (server !== undefined) {
      const enriched = new LobbyServer(server.address, server.name, server.map, server.mode,
        server.players, server.capacity, server.clients, server.community, server.pingAddress);
      enriched.pingMs = entry.pingMs;
      enriched.flags = server.flags;
      enriched.location = server.location;
      enriched.displayName = server.displayName;
      enriched.regionCode = server.regionCode;
      enriched.regionLabel = server.regionLabel;
      enriched.mapDifficulty = server.mapDifficulty;
      result.push(enriched);
    }
  }
  return result;
}

export function friendSkin(friendProfiles: FriendProfile[], servers: LobbyServer[], friend: string,
  viewFriend?: LobbyViewFriend): string {
  for (const entry of viewFriend?.servers ?? []) {
    if (entry.clientSkin && entry.clientSkin.trim().length > 0) {
      return entry.clientSkin.trim();
    }
  }
  const profile = friendProfile(friendProfiles, friend);
  const key = friend.toLowerCase();
  for (const server of servers) {
    const client = server.clients.find((entry: LobbyClient) => entry.name.toLowerCase() === key);
    if (client && client.skinName.trim().length > 0) {
      return client.skinName;
    }
  }
  const skin = profile?.skinName.trim() ?? '';
  return skin.length > 0 ? skin : 'default';
}

export function friendColorBody(friendProfiles: FriendProfile[], servers: LobbyServer[], friend: string,
  viewFriend?: LobbyViewFriend): number {
  const profile = friendProfile(friendProfiles, friend);
  for (const entry of viewFriend?.servers ?? []) {
    if (entry.clientColorBody !== undefined) {
      return entry.clientColorBody;
    }
  }
  const key = friend.toLowerCase();
  for (const server of servers) {
    const client = server.clients.find((entry: LobbyClient) => entry.name.toLowerCase() === key);
    if (client) {
      return client.colorBody ?? profile?.colorBody ?? -1;
    }
  }
  return profile?.colorBody ?? -1;
}

export function friendColorFeet(friendProfiles: FriendProfile[], servers: LobbyServer[], friend: string,
  viewFriend?: LobbyViewFriend): number {
  const profile = friendProfile(friendProfiles, friend);
  for (const entry of viewFriend?.servers ?? []) {
    if (entry.clientColorFeet !== undefined) {
      return entry.clientColorFeet;
    }
  }
  const key = friend.toLowerCase();
  for (const server of servers) {
    const client = server.clients.find((entry: LobbyClient) => entry.name.toLowerCase() === key);
    if (client) {
      return client.colorFeet ?? profile?.colorFeet ?? -1;
    }
  }
  return profile?.colorFeet ?? -1;
}

export function friendClan(friendProfiles: FriendProfile[], servers: LobbyServer[], friend: string,
  viewFriend?: LobbyViewFriend): string {
  for (const entry of viewFriend?.servers ?? []) {
    if (entry.clientClan.trim().length > 0) {
      return entry.clientClan.trim();
    }
  }
  const key = friend.toLowerCase();
  for (const server of servers) {
    const client = server.clients.find((entry: LobbyClient) => entry.name.toLowerCase() === key);
    if (client && client.clan.trim().length > 0) {
      return client.clan.trim();
    }
  }
  return friendProfile(friendProfiles, friend)?.clan ?? '';
}

export function friendRowKey(friendProfiles: FriendProfile[], viewFriend: LobbyViewFriend, servers: LobbyServer[]): string {
  const profile = friendProfile(friendProfiles, viewFriend.name);
  return buildFriendRowKey(viewFriend.name, profile, friendServers(viewFriend, servers), viewFriend.pinned);
}

export interface LobbyPlayerMatch {
  server: LobbyServer;
  client: LobbyClient;
}

// 在线玩家搜索由 C ABI 完成（忽略大小写包含、地址+玩家名去重、最多 40 条）；
// 壳层只解码返回的大厅视图服务器与客户端结果。
export function friendPlayerMatches(query: string): LobbyPlayerMatch[] {
  const needle = query.trim();
  if (needle.length === 0) {
    return [];
  }
  try {
    const view = parseLobbyView(session.playerSearch(needle) as string);
    const result: LobbyPlayerMatch[] = [];
    for (const server of view.servers) {
      for (const client of server.clients) {
        result.push({ server: server, client: client });
      }
    }
    return result;
  } catch {
    return [];
  }
}

export function friendIsAdded(friends: string[], name: string): boolean {
  const key = name.toLowerCase();
  return friends.some((friend: string) => friend.toLowerCase() === key);
}
