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

export async function loadServers(): Promise<LobbyDirectory> {
  const status: number = session.serverBrowserRefresh() as number;
  if (status !== 0) {
    throw new Error('Unable to refresh the server directory');
  }
  const deadline = Date.now() + 30000;
  while (Date.now() < deadline) {
    const snapshot = JSON.parse(session.serverBrowserSnapshot() as string) as AbiSnapshot;
    if (!snapshot.loading) {
      const result: LobbyServer[] = [];
      const addresses = new Set<string>();
      for (const entry of snapshot.servers ?? []) {
        const name = entry.name.trim();
        if (name.length === 0 || addresses.has(entry.address)) {
          continue;
        }
        addresses.add(entry.address);
        result.push(new LobbyServer(entry.connect_address || entry.address, name, entry.map,
          entry.game_type, Math.max(0, entry.players), Math.max(0, entry.max_players),
          parseClients(entry.clients), entry.community, entry.address));
      }
      const communities = (snapshot.communities ?? []).map((item: AbiCommunity): LobbyCommunity =>
        ({ id: item.id, name: item.name, servers: item.servers, players: item.players }));
      if (result.length === 0) {
        throw new Error('Server directory is empty');
      }
      return { communities, servers: result.sort((a: LobbyServer, b: LobbyServer) =>
        b.players - a.players || a.name.localeCompare(b.name)) };
    }
    await new Promise<void>((resolve: () => void) => setTimeout(resolve, 150));
  }
  throw new Error('Server directory request timed out');
}

export async function loadFriendPresence(friends: string[], pinned: string[]): Promise<Map<string, string[]>> {
  const result = new Map<string, string[]>();
  const entries: AbiFriendEntry[] = friends.map((name: string): AbiFriendEntry =>
    ({ name, clan: '', pinned: pinned.includes(name) }));
  const status: number = session.friendsReplace(JSON.stringify(entries)) as number;
  if (status !== 0) {
    return result;
  }
  const snapshot = JSON.parse(session.friendsSnapshot() as string) as AbiFriendsSnapshot;
  for (const friend of snapshot.friends ?? []) {
    if (friend.online === 0 || friend.server_address.length === 0) {
      continue;
    }
    const key = friend.name.toLowerCase();
    const servers = result.get(key) ?? [];
    if (!servers.includes(friend.server_address)) {
      servers.push(friend.server_address);
    }
    result.set(key, servers);
  }
  return result;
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
