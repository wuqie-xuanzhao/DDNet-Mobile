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

// Ping 仅做展示格式化：>=0 显示毫秒，-1（已测无响应）显示破折号，-2（未测量）不显示。
// 筛选、排序与「无数据沉底」规则已统一在 C++ 大厅视图中，壳层不再计算。
export function formatPingMs(pingMs: number): string {
  return pingMs >= 0 ? `${pingMs} ms` : pingMs === -1 ? '—' : '';
}

export function summarizeFilters(occupied: boolean, communityName: string | undefined, sortByPing: boolean): string {
  return [occupied ? '仅看有人' : '全部服务器', communityName ?? '全部社区',
    sortByPing ? '按 Ping 排序' : '按人数排序'].join(' · ');
}

const COUNTRY_LABELS = new Map<string, string>([
  ['cn', '中国'], ['hk', '香港'], ['tw', '台湾'], ['mo', '澳门'], ['jp', '日本'], ['kr', '韩国'], ['sg', '新加坡'],
  ['de', '德国'], ['fr', '法国'], ['nl', '荷兰'], ['fi', '芬兰'], ['pl', '波兰'], ['ru', '俄罗斯'], ['tr', '土耳其'],
  ['gb', '英国'], ['uk', '英国'], ['us', '美国'], ['ca', '加拿大'], ['br', '巴西'], ['cl', '智利'], ['ar', '阿根廷'],
  ['au', '澳大利亚'], ['za', '南非'], ['ua', '乌克兰'], ['se', '瑞典'], ['es', '西班牙'], ['it', '意大利'],
  ['cz', '捷克'], ['at', '奥地利'], ['ch', '瑞士'], ['be', '比利时'], ['dk', '丹麦'], ['no', '挪威'],
]);

export function countryLabelForCode(code: string): string {
  const normalized = code.trim().toLowerCase();
  if (normalized.length === 0) {
    return '';
  }
  const known = COUNTRY_LABELS.get(normalized);
  if (known !== undefined) {
    return known;
  }
  return normalized.toUpperCase();
}

export function formatServerLocation(location: string): string {
  const trimmed = location.trim();
  if (trimmed.length === 0) {
    return '';
  }
  const sep = trimmed.lastIndexOf(':');
  const rawCode = (sep >= 0 ? trimmed.substring(sep + 1) : trimmed).trim().toLowerCase();
  if (rawCode.length === 0) {
    return '';
  }
  if (rawCode === 'eu') {
    return '欧洲';
  }
  if (rawCode === 'as') {
    return '亚洲';
  }
  if (rawCode === 'na') {
    return '北美洲';
  }
  if (rawCode === 'sa') {
    return '南美洲';
  }
  if (rawCode === 'af') {
    return '非洲';
  }
  if (rawCode === 'oc') {
    return '大洋洲';
  }
  return countryLabelForCode(rawCode);
}

export function buildFriendRowKey(friend: string, profile: FriendProfile | undefined, servers: LobbyServer[],
  pinned: boolean): string {
  const pingKey = servers.map((server: LobbyServer) => `${server.address}:${server.pingMs}`).join(',');
  return [friend, `${profile?.fetchedAt ?? 0}`, profile?.skinName ?? '', profile?.clan ?? '',
    `${profile?.colorBody ?? ''}`, `${profile?.colorFeet ?? ''}`, pinned ? '1' : '0',
    `${servers.length}`, pingKey].join('|');
}
