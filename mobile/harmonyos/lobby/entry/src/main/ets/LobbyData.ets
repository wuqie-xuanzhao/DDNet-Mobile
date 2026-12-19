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
  map_difficulty?: string;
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

interface AbiFriendProfile {
  country: number;
  colorBody?: number;
  colorFeet?: number;
  lastSeen: string;
  skinName: string;
  clan: string;
}

interface AbiFriendProfileResult {
  ok: boolean;
  notFound: boolean;
  profile?: AbiFriendProfile;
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

// 国服短名：与 Android LobbyModels.shortenChinaServerName 同口径，
// 「DDNet CHN 1 <中段> - <后段>」显示为「CHN 1 <中段>」，其余原名。
const CHINA_SERVER_SHORT_NAME = /^DDNet\s+CHN\s*(\d+)\s+(.+?)\s+[-–—]\s+.+$/i;

export function shortenChinaServerName(name: string): string {
  if (!name.toLowerCase().startsWith('ddnet chn')) {
    return name;
  }
  const match = CHINA_SERVER_SHORT_NAME.exec(name);
  return match ? `CHN ${match[1]} ${match[2]}` : name;
}

// 与 QmClient 菜单 GetServerbrowserDisplayName 的 Axiom 分支同口径（Android 同步）：
// 「Axiom ⌬ 上海 ✦ 困难 - CHN4 钩累死」→「困难 - CHN4 上海」。
function axiomDifficultyKey(name: string): string | null {
  const lower = name.toLowerCase();
  if (lower.includes('ddmax')) {
    if (lower.includes('easy')) { return 'DDmaX Easy'; }
    if (lower.includes('next')) { return 'DDmaX Next'; }
    if (lower.includes('pro')) { return 'DDmaX Pro'; }
    if (lower.includes('nut')) { return 'DDmaX Nut'; }
    return 'DDmaX';
  }
  if (lower.includes('oldschool') || name.includes('传统')) { return 'Oldschool'; }
  if (lower.includes('novice') || name.includes('普通') || name.includes('简单')) { return 'Novice'; }
  if (lower.includes('moderate') || name.includes('中阶')) { return 'Moderate'; }
  if (lower.includes('brutal') || name.includes('高阶') || name.includes('困难')) { return 'Brutal'; }
  if (lower.includes('insane') || name.includes('疯狂')) { return 'Insane'; }
  if (lower.includes('dummy') || name.includes('分身')) { return 'Dummy'; }
  if (lower.includes('solo') || name.includes('单人')) { return 'Solo'; }
  if (lower.includes('event') || name.includes('活动')) { return '活动'; }
  if (name.includes('极限')) { return '极限'; }
  if (name.includes('训练')) { return '训练'; }
  if (name.includes('娱乐')) { return '娱乐'; }
  return null;
}

function axiomShortType(type: string): string {
  switch (type) {
    case 'Novice': return '简单';
    case 'Moderate': return '普通';
    case 'Brutal': return '困难';
    case 'Insane': return '疯狂';
    case 'Solo': return '单人';
    case 'Dummy': return '分身';
    default: return type;
  }
}

function axiomAxraceShortType(type: string): string {
  switch (type) {
    case 'DDmaX Easy': return '古典 Easy';
    case 'DDmaX Next': return '古典 Next';
    case 'DDmaX Pro': return '古典 Pro';
    case 'DDmaX Nut': return '古典 Nut';
    case 'DDmaX': return '古典';
    case 'Oldschool': return '传统';
    default: return axiomShortType(type);
  }
}

function isCjkStart(text: string): boolean {
  if (text.length === 0) { return false; }
  const code = text.charCodeAt(0);
  return code >= 0x4E00 && code <= 0x9FFF;
}

function axiomLocation(name: string): string | null {
  const star = name.indexOf('✦');
  if (star >= 0) {
    let end = star;
    while (end > 0 && name[end - 1] === ' ') { end--; }
    let start = end;
    while (start > 0 && name[start - 1] !== ' ') { start--; }
    const token = name.substring(start, end);
    return token.length > 0 && isCjkStart(token) ? token : null;
  }
  const brand = name.toLowerCase().indexOf('axiom');
  if (brand < 0) { return null; }
  const candidate = name.substring(brand + 5).trimStart();
  if (!isCjkStart(candidate)) { return null; }
  const token = candidate.split(' ')[0];
  return token.length > 0 ? token : null;
}

export function shortenServerDisplayName(name: string, gameType: string): string {
  const lower = name.toLowerCase();
  if (!lower.includes('axiom')) {
    return shortenChinaServerName(name);
  }
  let difficulty = axiomDifficultyKey(name);
  if (difficulty === null) { return name; }
  if (name.includes('普通') && !lower.includes('novice') && !name.includes('简单')) {
    difficulty = 'Moderate';
  }
  const dash = name.indexOf(' - ');
  if (dash < 0) { return name; }
  const tail = name.substring(dash + 3).trimStart();
  if (tail.length === 0) { return name; }
  const tailFirst = tail.split(' ')[0];
  const location = axiomLocation(name);
  const shortDifficulty = gameType.toLowerCase().includes('axrace') ? axiomAxraceShortType(difficulty) : axiomShortType(difficulty);
  return location !== null ? `${shortDifficulty} - ${tailFirst} ${location}` : `${shortDifficulty} - ${tailFirst}`;
}

export class LobbyServer {
  address: string;
  name: string;
  displayName: string;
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
  mapDifficulty: string = '';

  constructor(address: string, name: string, map: string, mode: string, players: number,
    capacity: number, clients: LobbyClient[], community: string, pingAddress: string) {
    this.address = address;
    this.name = name;
    this.map = map;
    this.mode = mode;
    this.displayName = shortenServerDisplayName(name, mode);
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

function decodeDirectorySnapshot(snapshot: AbiSnapshot): LobbyDirectory {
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
    server.mapDifficulty = typeof entry.map_difficulty === 'string' ? entry.map_difficulty.trim() : '';
    result.push(server);
  }
  const communities = (snapshot.communities ?? []).map((item: AbiCommunity): LobbyCommunity =>
    ({ id: item.id, name: item.name, servers: item.servers, players: item.players }));
  return { communities, servers: result };
}

export function loadCachedServers(): LobbyDirectory | undefined {
  try {
    const raw: string = session.serverBrowserSnapshot() as string;
    const snapshot = JSON.parse(raw) as AbiSnapshot;
    if (snapshot.loading) {
      return undefined;
    }
    const directory = decodeDirectorySnapshot(snapshot);
    return directory.servers.length > 0 ? directory : undefined;
  } catch {
    return undefined;
  }
}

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
      const directory = decodeDirectorySnapshot(snapshot);
      if (directory.servers.length === 0) {
        throw new Error('Server directory is empty');
      }
      return directory;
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
  clientSkin?: string;
  clientCountry?: number;
  clientColorBody?: number;
  clientColorFeet?: number;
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
  client_skin?: string;
  client_country?: number;
  client_color_body?: number;
  client_color_feet?: number;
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
    server.mapDifficulty = typeof entry.map_difficulty === 'string' ? entry.map_difficulty.trim() : '';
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
          pingMs: typeof entry.ping_ms === 'number' ? entry.ping_ms : -2,
          clientSkin: typeof entry.client_skin === 'string' ? entry.client_skin.trim() : undefined,
          clientCountry: typeof entry.client_country === 'number' ? entry.client_country : undefined,
          clientColorBody: parseColor(entry.client_color_body),
          clientColorFeet: parseColor(entry.client_color_feet)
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

export interface GameLanguageOption {
  file: string;
  label: string;
}

export interface CountryFilterOption {
  label: string;
  codes: string;
}

export interface PinnedChip {
  key: string;
  label: string;
  selected: boolean;
}

export interface LobbyQueryInput {
  serverSearch: string;
  serverCommunity: string;
  serverCountry?: string;
  serverMode?: string;
  onlyNonEmpty: boolean;
  includeClients?: boolean;
  serverSort: string;
  serverReverse?: boolean;
  friendSearch: string;
  friendFilter: string;
  presenceKnown: boolean;
  friendLastSeen: Map<string, string>;
}

export type ServerSortMode = 'players' | 'ping' | 'population_latency';

export function buildLobbyQueryJson(query: LobbyQueryInput): string {
  const lastSeen: Record<string, string> = {};
  query.friendLastSeen.forEach((value: string, key: string) => {
    lastSeen[key] = value;
  });
  return JSON.stringify({
    server_search: query.serverSearch,
    server_community: query.serverCommunity,
    server_country: query.serverCountry ?? '',
    server_mode: query.serverMode ?? '',
    only_non_empty: query.onlyNonEmpty,
    include_clients: query.includeClients ?? false,
    server_sort: query.serverSort,
    server_reverse: query.serverReverse ?? false,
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
  notFound?: boolean;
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

// 好友离线资料经 C ABI qm_spectator_friends_fetch_profile 获取（NAPI fetchFriendProfile），
// 壳内不再直连第三方数据源。查无此人与无匹配记录一致：返回 ok=true 的空资料
// （沿用此前语义，大厅侧据此标记已取过并回退默认皮肤）；网络/内部错误 ok=false。
export async function loadFriendProfile(name: string): Promise<FriendProfileResult> {
  const player = name.trim();
  if (player.length === 0) {
    return { ok: false };
  }
  try {
    const result: AbiFriendProfileResult =
      await (session.fetchFriendProfile(player) as Promise<AbiFriendProfileResult>);
    if (result.ok) {
      const profile = result.profile;
      if (profile === undefined) {
        return { ok: false };
      }
      return {
        ok: true,
        notFound: false,
        profile: {
          name: player,
          lastSeen: profile.lastSeen,
          skinName: profile.skinName.trim(),
          clan: profile.clan.trim(),
          country: profile.country,
          colorBody: profile.colorBody,
          colorFeet: profile.colorFeet,
          fetchedAt: Date.now()
        }
      };
    }
    if (result.notFound) {
      return {
        ok: true,
        notFound: true,
        profile: {
          name: player, lastSeen: '', skinName: '', clan: '', country: -1, fetchedAt: Date.now()
        }
      };
    }
    return { ok: false };
  } catch {
    return { ok: false };
  }
}
