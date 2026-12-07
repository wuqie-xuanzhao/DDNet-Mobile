import { http } from '@kit.NetworkKit';

interface MasterSkin {
  name?: string | null;
  color_body?: number | string | null;
  color_feet?: number | string | null;
}

interface MasterClient {
  name?: string | null;
  clan?: string | null;
  skin?: MasterSkin | null;
}

interface MasterMap {
  name?: string;
}

interface MasterInfo {
  name?: string;
  map?: MasterMap;
  game_type?: string;
  max_players?: number;
  max_clients?: number;
  num_players?: number;
  clients?: MasterClient[] | null;
}

interface MasterServer {
  addresses?: string[];
  info?: MasterInfo;
  community?: string;
}

interface MasterList {
  servers: MasterServer[];
  communities?: MasterCommunity[];
}

interface MasterCommunity {
  id: string;
  name: string;
}

export interface LobbyCommunity extends MasterCommunity {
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

const communityNames = new Map<string, string>([
  ['ddnet', 'DDraceNetwork'], ['kog', 'King of Gores'], ['blockworlds', 'Blockworlds'],
  ['unique', 'Unique'], ['ntcn', '新中文社区'], ['axiom', 'Axiom'], ['other', '其他社区']
]);

function pickServerAddress(addresses: string[] | undefined): string | undefined {
  let fallback: string | undefined;
  (addresses ?? []).forEach((value: string) => {
    const address = value.trim();
    if (address.length === 0) {
      return;
    }
    if (address.startsWith('tw-0.6+udp://')) {
      fallback = address;
      return;
    }
    if (!fallback && address.startsWith('tw-0.7+udp://')) {
      fallback = address;
    }
  });
  return fallback;
}

function serverAddressKey(address: string): string {
  return address.substring(address.indexOf('://') + 3);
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

function parseClientSkin(client: MasterClient): LobbyClientSkin {
  const skin = client.skin;
  const rawName = skin && typeof skin === 'object' && typeof skin.name === 'string' ?
    skin.name.trim() : '';
  return {
    name: rawName.length > 0 ? rawName : 'default',
    colorBody: skin && typeof skin === 'object' ? parseColor(skin.color_body) : undefined,
    colorFeet: skin && typeof skin === 'object' ? parseColor(skin.color_feet) : undefined
  };
}

function parseClients(clients: MasterClient[] | null | undefined): LobbyClient[] {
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
  const request = http.createHttp();
  try {
    const response = await request.request('https://master1.ddnet.org/ddnet/15/servers.json', {
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 10000,
      readTimeout: 20000
    });
    if (response.responseCode !== 200 || typeof response.result !== 'string') {
      throw new Error('Server directory request failed');
    }
    const directory = JSON.parse(response.result) as MasterList;
    if (!Array.isArray(directory.servers)) {
      throw new Error('Invalid server directory');
    }
    const result: LobbyServer[] = [];
    const addresses = new Set<string>();
    const names = new Map<string, string>(communityNames);
    (directory.communities ?? []).forEach((community: MasterCommunity) => {
      if (community.id) {
        names.set(community.id, community.name || community.id);
      }
    });
    const counts = new Map<string, number>();
    const online = new Map<string, number>();
    directory.servers.forEach((entry: MasterServer) => {
      const info = entry?.info;
      const name = info?.name;
      // Match the desktop server browser: prefer the 0.6 address, but keep a
      // 0.7-only endpoint so the engine can use its sixup path.
      const address = pickServerAddress(entry?.addresses);
      if (!info || !name || !address || addresses.has(serverAddressKey(address))) {
        return;
      }
      addresses.add(serverAddressKey(address));
      const players = Math.max(0, info.num_players ?? info.clients?.length ?? 0);
      const community = entry.community?.trim() || (name.toLowerCase().startsWith('ddnet') ? 'ddnet' :
        info.game_type?.toLowerCase() === 'gores' ? 'kog' : 'other');
      counts.set(community, (counts.get(community) ?? 0) + 1);
      online.set(community, (online.get(community) ?? 0) + players);
      const clients = parseClients(info.clients);
      result.push(new LobbyServer(address, name, info.map?.name ?? '', info.game_type ?? '',
        players, Math.max(0, info.max_players ?? info.max_clients ?? 0),
        clients, community, address));
    });
    const communities = Array.from(counts.keys()).map((id: string): LobbyCommunity =>
      ({ id, name: names.get(id) ?? id, servers: counts.get(id) ?? 0, players: online.get(id) ?? 0 }));
    communities.sort((a: LobbyCommunity, b: LobbyCommunity): number =>
      b.servers - a.servers || a.name.localeCompare(b.name));
    return { communities, servers: result.sort((a: LobbyServer, b: LobbyServer) =>
      b.players - a.players || a.name.localeCompare(b.name)) };
  } finally {
    request.destroy();
  }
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
