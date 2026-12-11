import { FriendProfile, LobbyServer } from './LobbyData';

export interface LegacyFriendHistory {
  name?: string;
  date?: string;
}

export function parseStoredProfiles(raw: string): FriendProfile[] {
  const parsed = JSON.parse(raw) as FriendProfile[];
  if (!Array.isArray(parsed)) {
    return [];
  }
  return parsed.filter((profile: FriendProfile) =>
    typeof profile?.name === 'string' && profile.name.trim().length > 0)
    .map((profile: FriendProfile): FriendProfile => ({
      name: profile.name.trim(),
      lastSeen: typeof profile.lastSeen === 'string' ? profile.lastSeen : '',
      skinName: typeof profile.skinName === 'string' ? profile.skinName : '',
      clan: typeof profile.clan === 'string' ? profile.clan : '',
      country: typeof profile.country === 'number' ? profile.country : -1,
      colorBody: typeof profile.colorBody === 'number' ? profile.colorBody : undefined,
      colorFeet: typeof profile.colorFeet === 'number' ? profile.colorFeet : undefined,
      fetchedAt: typeof profile.fetchedAt === 'number' ? profile.fetchedAt : 0
    }));
}

export function migrateLegacyHistory(raw: string): FriendProfile[] {
  try {
    const legacy = JSON.parse(raw) as LegacyFriendHistory[];
    if (!Array.isArray(legacy)) {
      return [];
    }
    return legacy.filter((item: LegacyFriendHistory) =>
      typeof item?.name === 'string' && item.name.trim().length > 0)
      .map((item: LegacyFriendHistory): FriendProfile => ({
        name: item.name?.trim() ?? '',
        lastSeen: typeof item.date === 'string' ? item.date : '',
        skinName: '',
        clan: '',
        country: -1,
        fetchedAt: 0
      }));
  } catch {
    return [];
  }
}

export function roundRefreshRate(rate: number): number {
  return Number.isFinite(rate) ? Math.round(rate) : 0;
}

export function resolveFrameRate(current: number, rates: number[], manual: boolean, preferred: number): number {
  if (manual && rates.includes(preferred)) {
    return preferred;
  }
  if (current > 0) {
    if (rates.includes(current)) {
      return current;
    }
    let nearest = rates[0];
    for (const rate of rates) {
      if (Math.abs(rate - current) < Math.abs(nearest - current)) {
        nearest = rate;
      }
    }
    return nearest;
  }
  return rates.includes(60) ? 60 : rates[0];
}

export function filterServers(servers: LobbyServer[], occupied: boolean, communityId: string | undefined,
  query: string): LobbyServer[] {
  const normalized = query.trim().toLowerCase();
  return servers.filter((server: LobbyServer) => (!occupied || server.players > 0) &&
    (communityId === undefined || server.community === communityId) &&
    (server.name.toLowerCase().includes(normalized) || server.map.toLowerCase().includes(normalized) ||
      server.mode.toLowerCase().includes(normalized)));
}

export function pingOrder(pings: Map<string, number>, address: string): number {
  const ping = pings.get(address) ?? -1;
  return ping < 0 ? Number.MAX_SAFE_INTEGER : ping;
}

export function formatPing(pings: Map<string, number>, address: string): string {
  const ping = pings.get(address);
  return ping === undefined ? '' : ping < 0 ? '—' : `${ping} ms`;
}

export function sortServersByPing(servers: LobbyServer[], pings: Map<string, number>): LobbyServer[] {
  return servers.sort((a: LobbyServer, b: LobbyServer) =>
    pingOrder(pings, a.pingAddress) - pingOrder(pings, b.pingAddress) || b.players - a.players);
}

export function summarizeFilters(occupied: boolean, communityName: string | undefined, sortByPing: boolean): string {
  return [occupied ? '仅看有人' : '全部服务器', communityName ?? '全部社区',
    sortByPing ? '按 Ping 排序' : '按人数排序'].join(' · ');
}

export function historyDate(profiles: FriendProfile[], friend: string): string {
  const key = friend.toLowerCase();
  return profiles.find((profile: FriendProfile) => profile.name.toLowerCase() === key)?.lastSeen ?? '';
}

export function buildFriendRowKey(friend: string, profile: FriendProfile | undefined, servers: LobbyServer[],
  pings: Map<string, number>, pinned: boolean): string {
  const pingKey = servers.map((server: LobbyServer) =>
    `${server.address}:${pings.get(server.pingAddress) ?? '?'}`).join(',');
  return [friend, `${profile?.fetchedAt ?? 0}`, profile?.skinName ?? '', profile?.clan ?? '',
    `${profile?.colorBody ?? ''}`, `${profile?.colorFeet ?? ''}`, pinned ? '1' : '0',
    `${servers.length}`, pingKey].join('|');
}
