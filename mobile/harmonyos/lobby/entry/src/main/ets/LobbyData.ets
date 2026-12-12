import { http } from '@kit.NetworkKit';
import session from 'libmain.so';

interface AbiClient {
  name?: string;
  clan?: string;
  skin?: string;
  color_body?: number;
  color_feet?: number;
}

interface AbiServer {
  ping_ms?: number;
  flags?: number;
  address: string;
  connect_address: string;
  name: string;
  map: string;
  game_type: string;
  community: string;
  location: string;
  players: number;
  max_players: number;
  clients?: AbiClient[];
}

interface AbiCommunity {
  id: string;
  name: string;
  servers: number;
  players: number;
}

interface AbiSnapshot {
  revision?: number;
  loading: boolean;
  communities?: AbiCommunity[];
  servers?: AbiServer[];
}

interface AbiFriendEntry {
  name: string;
  clan: string;
  pinned: boolean;
}

interface AbiFriend {
  name: string;
  server_address: string;
  online: number;
}

interface AbiFriendsSnapshot {
  loading: boolean;
  friends?: AbiFriend[];
}

export interface LobbyCommunity {
  id: string;
  name: string;
  servers: number;
  players: number;
}

export interface LobbyDirectory {
  servers: LobbyServer[];
  communities: LobbyCommunity[];
}

export interface LobbyClientSkin {
  name: string;
  colorBody?: number;
  colorFeet?: number;
}

export interface LobbyClient {
  name: string;
  clan: string;
  skinName: string;
  colorBody?: number;
  colorFeet?: number;
}

export class LobbyServer {
  address: string;
  name: string;
  map: string;
  mode: string;
  players: number;
  capacity: number;
  clients: LobbyClient[];
  clientNames: string[];
  community: string;
  pingAddress: string;
  pingMs: number = -2;
  flags: number = 0;
  location: string = '';

  constructor(address: string, name: string, map: string, mode: string, players: number,
    capacity: number, clients: LobbyClient[], community: string, pingAddress: string) {
    this.address = address;
    this.name = name;
    this.map = map;
    this.mode = mode;
    this.players = players;
    this.capacity = capacity;
    this.clients = clients;
    this.clientNames = clients.map((client: LobbyClient) => client.name);
    this.community = community;
    this.pingAddress = pingAddress;
  }
}

function parseColor(value: number | string | null | undefined): number | undefined {
  if (typeof value === 'number') {
    return Number.isFinite(value) ? value : undefined;
  }
  if (typeof value === 'string' && value.trim().length > 0) {
    const parsed = Number(value);
    return Number.isFinite(parsed) ? parsed : undefined;
  }
  return undefined;
}

function parseClientSkin(client: AbiClient): LobbyClientSkin {
  const rawName = typeof client.skin === 'string' ? client.skin.trim() : '';
  return {
    name: rawName.length > 0 ? rawName : 'default',
    colorBody: parseColor(client.color_body),
    colorFeet: parseColor(client.color_feet)
  };
}

function parseClients(clients: AbiClient[] | null | undefined): LobbyClient[] {
  const result: LobbyClient[] = [];
  if (!Array.isArray(clients)) {
    return result;
  }
  for (const client of clients) {
    const name = typeof client?.name === 'string' ? client.name.trim() : '';
    if (name.length === 0) {
      continue;
    }
    const skin = parseClientSkin(client);
    const clan = typeof client?.clan === 'string' ? client.clan.trim() : '';
    result.push({
      name,
      clan,
      skinName: skin.name,
      colorBody: skin.colorBody,
      colorFeet: skin.colorFeet
    });
  }
  return result;
}

// 上次已解析的服务器快照 revision；与新快照相等时跳过整表重组，
// 但仍按 loading 继续轮询直至加载结束（见 docs/ABI 决策 #8）。
let lastServerRevision: number | undefined;

export async function loadServers(): Promise<LobbyDirectory> {
  const status: number = session.serverBrowserRefresh() as number;
  if (status !== 0) {
    throw new Error('Unable to refresh the server directory');
  }
  lastServerRevision = undefined;
  const deadline = Date.now() + 30000;
  while (Date.now() < deadline) {
    const raw: string = session.serverBrowserSnapshot() as string;
    // revision 短路：只读头部 revision/loading，相等且仍在加载时不做全表
    // JSON.parse 与列表重组，继续轮询等 loading 变为 false 后再完整解析。
    const header = /^\{"revision":(\d+),"loading":(true|false)/.exec(raw);
    const revision: number | undefined = header !== null ? Number(header[1]) : undefined;
    if (header !== null && revision !== undefined && header[2] === 'true' && revision === lastServerRevision) {
      await new Promise<void>((resolve: () => void) => setTimeout(resolve, 150));
      continue;
    }
    if (revision !== undefined) {
      lastServerRevision = revision;
    }
    const snapshot = JSON.parse(raw) as AbiSnapshot;
    if (!snapshot.loading) {
      const result: LobbyServer[] = [];
      for (const entry of snapshot.servers ?? []) {
        const name = entry.name.trim();
        if (name.length === 0) {
          continue;
        }
        const server = new LobbyServer(entry.connect_address || entry.address, name, entry.map,
          entry.game_type, Math.max(0, entry.players), Math.max(0, entry.max_players),
          parseClients(entry.clients), entry.community, entry.address);
        server.pingMs = typeof entry.ping_ms === 'number' ? entry.ping_ms : -2;
        server.flags = typeof entry.flags === 'number' ? entry.flags : 0;
        server.location = typeof entry.location === 'string' ? entry.location : '';
        result.push(server);
      }
      const communities = (snapshot.communities ?? []).map((item: AbiCommunity): LobbyCommunity =>
        ({ id: item.id, name: item.name, servers: item.servers, players: item.players }));
      if (result.length === 0) {
        throw new Error('Server directory is empty');
      }
      return { communities, servers: result };
    }
    await new Promise<void>((resolve: () => void) => setTimeout(resolve, 150));
  }
  throw new Error('Server directory request timed out');
}

export interface LobbyViewFriendServer {
  address: string;
  clientName: string;
  clientClan: string;
  pingMs: number;
}

export interface LobbyViewFriend {
  name: string;
  clan: string;
  pinned: boolean;
  online: boolean;
  lastSeen: string;
  servers: LobbyViewFriendServer[];
}

export interface LobbyViewGroup {
  key: string;
  friends: LobbyViewFriend[];
}

export interface LobbyView {
  revision: number;
  loading: boolean;
  servers: LobbyServer[];
  friendGroups: LobbyViewGroup[];
  friendOnlineCount: number;
}

interface AbiViewFriendServer {
  address?: string;
  client_name?: string;
  client_clan?: string;
  ping_ms?: number;
}

interface AbiViewFriend {
  name?: string;
  clan?: string;
  pinned?: number;
  online?: number;
  last_seen?: string;
  servers?: AbiViewFriendServer[];
}

interface AbiViewGroup {
  key?: string;
  friends?: AbiViewFriend[];
}

interface AbiView {
  revision?: number;
  loading?: boolean;
  servers?: AbiServer[];
  friend_groups?: AbiViewGroup[];
  friend_online_count?: number;
}

export function parseLobbyView(raw: string): LobbyView {
  const view = JSON.parse(raw) as AbiView;
  const servers: LobbyServer[] = [];
  for (const entry of view.servers ?? []) {
    const name = entry.name.trim();
    if (name.length === 0) {
      continue;
    }
    const server = new LobbyServer(entry.connect_address || entry.address, name, entry.map,
      entry.game_type, Math.max(0, entry.players), Math.max(0, entry.max_players),
      parseClients(entry.clients), entry.community, entry.address);
    server.pingMs = typeof entry.ping_ms === 'number' ? entry.ping_ms : -2;
    server.flags = typeof entry.flags === 'number' ? entry.flags : 0;
    server.location = typeof entry.location === 'string' ? entry.location : '';
    servers.push(server);
  }
  const friendGroups: LobbyViewGroup[] = [];
  for (const group of view.friend_groups ?? []) {
    const key = typeof group.key === 'string' ? group.key : '';
    if (key.length === 0) {
      continue;
    }
    const friends: LobbyViewFriend[] = [];
    for (const friend of group.friends ?? []) {
      const serversInGroup: LobbyViewFriendServer[] = [];
      for (const entry of friend.servers ?? []) {
        const address = typeof entry.address === 'string' ? entry.address.trim() : '';
        if (address.length === 0) {
          continue;
        }
        serversInGroup.push({
          address,
          clientName: typeof entry.client_name === 'string' ? entry.client_name : '',
          clientClan: typeof entry.client_clan === 'string' ? entry.client_clan : '',
          pingMs: typeof entry.ping_ms === 'number' ? entry.ping_ms : -2
        });
      }
      friends.push({
        name: typeof friend.name === 'string' ? friend.name : '',
        clan: typeof friend.clan === 'string' ? friend.clan : '',
        pinned: friend.pinned !== 0,
        online: friend.online !== 0,
        lastSeen: typeof friend.last_seen === 'string' ? friend.last_seen : '',
        servers: serversInGroup
      });
    }
    friendGroups.push({ key, friends });
  }
  return {
    revision: typeof view.revision === 'number' ? view.revision : -1,
    loading: view.loading === true,
    servers,
    friendGroups,
    friendOnlineCount: typeof view.friend_online_count === 'number' ? view.friend_online_count : 0
  };
}

export interface LobbyQueryInput {
  serverSearch: string;
  serverCommunity: string;
  onlyNonEmpty: boolean;
  serverSort: string;
  pings: Map<string, number>;
  friendSearch: string;
  friendFilter: string;
  presenceKnown: boolean;
  friendLastSeen: Map<string, string>;
}

export function buildLobbyQueryJson(query: LobbyQueryInput): string {
  const pings: Record<string, number> = {};
  query.pings.forEach((value: number, key: string) => {
    pings[key] = value;
  });
  const lastSeen: Record<string, string> = {};
  query.friendLastSeen.forEach((value: string, key: string) => {
    lastSeen[key] = value;
  });
  return JSON.stringify({
    server_search: query.serverSearch,
    server_community: query.serverCommunity,
    only_non_empty: query.onlyNonEmpty,
    server_sort: query.serverSort,
    pings,
    friend_search: query.friendSearch,
    friend_filter: query.friendFilter,
    presence_known: query.presenceKnown,
    friend_last_seen: lastSeen
  });
}

export function replaceFriends(friends: string[], pinned: string[]): number {
  const entries: AbiFriendEntry[] = friends.map((name: string): AbiFriendEntry =>
    ({ name, clan: '', pinned: pinned.includes(name) }));
  return session.friendsReplace(JSON.stringify(entries)) as number;
}
export interface FriendProfile {
  name: string;
  lastSeen: string;
  skinName: string;
  clan: string;
  country: number;
  colorBody?: number;
  colorFeet?: number;
  fetchedAt: number;
}

export interface FriendProfileResult {
  profile?: FriendProfile;
  ok: boolean;
}

interface DdStatsPlayerInfo {
  name?: string | null;
  last_seen?: string | null;
  skin_name?: string | null;
  skin_color_body?: number | string | null;
  skin_color_feet?: number | string | null;
  clan?: string | null;
  country?: number | string | null;
  seconds_played?: number | string | null;
}

interface DdStatsPlayerResponse {
  recent_player_info?: DdStatsPlayerInfo[] | null;
}

const PLAYER_DATE_PATTERN = /^\d{4}-\d{2}-\d{2}$/;

function parsePlayerSeconds(value: number | string | null | undefined): number {
  if (typeof value === 'number') {
    return Number.isFinite(value) ? value : 0;
  }
  if (typeof value === 'string' && value.trim().length > 0) {
    const parsed = Number(value);
    return Number.isFinite(parsed) ? parsed : 0;
  }
  return 0;
}

function parsePlayerInteger(value: number | string | null | undefined, fallback: number): number {
  const parsed = parseColor(value);
  return parsed !== undefined && Number.isInteger(parsed) ? parsed : fallback;
}

function parseFriendProfile(body: string, name: string): FriendProfileResult {
  try {
    const root = JSON.parse(body) as DdStatsPlayerResponse;
    const entries = root.recent_player_info;
    if (!Array.isArray(entries)) {
      return { ok: false };
    }
    let best: DdStatsPlayerInfo | undefined;
    let bestDate = '';
    let bestSeconds = -1;
    for (const entry of entries) {
      const entryName = typeof entry?.name === 'string' ? entry.name : '';
      if (entryName !== name) {
        continue;
      }
      const date = typeof entry?.last_seen === 'string' ? entry.last_seen : '';
      if (!PLAYER_DATE_PATTERN.test(date)) {
        continue;
      }
      const seconds = parsePlayerSeconds(entry?.seconds_played);
      if (best === undefined || date > bestDate || (date === bestDate && seconds > bestSeconds)) {
        best = entry;
        bestDate = date;
        bestSeconds = seconds;
      }
    }
    if (best === undefined) {
      return {
        ok: true,
        profile: {
          name, lastSeen: '', skinName: '', clan: '', country: -1, fetchedAt: Date.now()
        }
      };
    }
    return {
      ok: true,
      profile: {
        name,
        lastSeen: bestDate,
        skinName: typeof best.skin_name === 'string' ? best.skin_name.trim() : '',
        clan: typeof best.clan === 'string' ? best.clan.trim() : '',
        country: parsePlayerInteger(best.country, -1),
        colorBody: parseColor(best.skin_color_body),
        colorFeet: parseColor(best.skin_color_feet),
        fetchedAt: Date.now()
      }
    };
  } catch {
    return { ok: false };
  }
}

// 官方精确好友查询：转发 C ABI qm_spectator_friends_lookup_player，
// 返回官方档案中的规范玩家名；查无此人返回空字符串，网络/内部错误抛错。
export async function lookupPlayer(name: string): Promise<string> {
  const player = name.trim();
  if (player.length === 0) {
    return '';
  }
  return session.lookupPlayer(player) as Promise<string>;
}

// TODO(ABI 收敛): DDStats 离线资料仍由本文件的 loadFriendProfile 直连
// ddstats.tw；C++ 端尚无对应好友资料接口（仅 qm_spectator_friends_lookup_player
// 提供官方精确名查询），待 C ABI 补资料接口后再收敛，壳内不得新造协议。
export async function loadFriendProfile(name: string): Promise<FriendProfileResult> {
  const player = name.trim();
  if (player.length === 0) {
    return { ok: false };
  }
  const request = http.createHttp();
  try {
    const response = await request.request(`https://ddstats.tw/player/json?player=${encodeURIComponent(player)}`, {
      method: http.RequestMethod.GET,
      header: { 'Accept': 'application/json', 'User-Agent': 'DDNet-Mobile-MVP/0.3' },
      expectDataType: http.HttpDataType.STRING, connectTimeout: 8000, readTimeout: 15000
    });
    if (response.responseCode < 200 || response.responseCode >= 300 ||
      typeof response.result !== 'string') {
      return { ok: false };
    }
    return parseFriendProfile(response.result, player);
  } catch {
    return { ok: false };
  } finally {
    request.destroy();
  }
}
