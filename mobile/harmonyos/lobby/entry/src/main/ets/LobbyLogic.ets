import { display } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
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

export type DisplayChangeListener = (displayId: number) => void;

export function registerDisplayRefresh(onChange: () => void): DisplayChangeListener | undefined {
  const listener: DisplayChangeListener = (): void => onChange();
  try {
    display.on('change', listener);
    return listener;
  } catch (error) {
    hilog.warn(0, 'DDNet', 'Could not observe display refresh rate: %{public}s', String(error));
    return undefined;
  }
}

export function unregisterDisplayRefresh(listener: DisplayChangeListener | undefined): void {
  try {
    if (listener !== undefined) {
      display.off('change', listener);
    }
  } catch (error) {
    hilog.warn(0, 'DDNet', 'Could not stop observing display refresh rate: %{public}s', String(error));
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
  return pingMs >= 0 ? `${pingMs} ms` : pingMs === -1 ? '无响应' : '';
}

// 与 Android PingStatusPill 同分界（0..79 / 80..159 / >=160 / -1），
// 但用两套主题都可读的饱和底色（ArkTS 无 Android 式 surface 明暗判定）。
export function pingPillColors(pingMs: number): [string, string] {
  if (pingMs >= 0 && pingMs <= 79) {
    return ['#178A50', '#FFFFFF'];
  }
  if (pingMs >= 80 && pingMs <= 159) {
    return ['#6B7B8C', '#FFFFFF'];
  }
  if (pingMs >= 160) {
    return ['#E08A2E', '#FFFFFF'];
  }
  if (pingMs === -1) {
    return ['#C0392B', '#FFFFFF'];
  }
  return ['#9AA3AD', '#FFFFFF'];
}

export function summarizeFilters(occupied: boolean, communityName: string | undefined, sortLabel: string): string {
  return [occupied ? '仅看有人' : '全部服务器', communityName ?? '全部社区', sortLabel].join(' · ');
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

export interface ServerBookmark {
  address: string;
  name: string;
}

export function bookmarkKey(address: string): string {
  return address.includes('://') ? address.substring(address.indexOf('://') + 3) : address;
}

export function parseBookmarks(raw: string): ServerBookmark[] {
  try {
    const parsed = JSON.parse(raw) as ServerBookmark[];
    if (!Array.isArray(parsed)) {
      return [];
    }
    const out: ServerBookmark[] = [];
    const seen = new Set<string>();
    for (const item of parsed) {
      if (typeof item?.address !== 'string') {
        continue;
      }
      const address = normalizeServerAddress(item.address);
      if (address === null || seen.has(bookmarkKey(address))) {
        continue;
      }
      seen.add(bookmarkKey(address));
      const trimmedName = typeof item.name === 'string' ? item.name.trim() : '';
      out.push({ address, name: trimmedName.length > 0 ? trimmedName : address });
    }
    return out;
  } catch {
    return [];
  }
}

// 与 Android ServerBookmarks.normalizeServerAddress 同口径。
export function normalizeServerAddress(input: string): string | null {
  const raw = input.trim();
  const schemeEnd = raw.indexOf('://');
  const scheme = schemeEnd >= 0 ? raw.substring(0, schemeEnd) : 'tw-0.6+udp';
  if (scheme !== 'tw-0.6+udp' && scheme !== 'tw-0.7+udp') {
    return null;
  }
  const authority = schemeEnd >= 0 ? raw.substring(schemeEnd + 3) : raw;
  if (authority.length === 0 || /[/?#@\s]/.test(authority)) {
    return null;
  }
  const colon = authority.lastIndexOf(':');
  if (colon <= 0 || colon === authority.length - 1) {
    return null;
  }
  const host = authority.substring(0, colon).toLowerCase();
  if (host.startsWith('[')) {
    if (!host.endsWith(']') || host.length <= 2 || !/^[0-9a-f:.]+$/.test(host.substring(1, host.length - 1))) {
      return null;
    }
  } else if (host.length === 0 || /[:\[\]]/.test(host) || !/^[a-z0-9._-]+$/.test(host)) {
    return null;
  }
  const portText = authority.substring(colon + 1);
  if (!/^\d+$/.test(portText)) {
    return null;
  }
  const port = Number(portText);
  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    return null;
  }
  return `${scheme}://${host}:${port}`;
}

export function shortcutServers(bookmarks: ServerBookmark[], servers: LobbyServer[]): LobbyServer[] {
  const byKey = new Map<string, LobbyServer>();
  for (const server of servers) {
    byKey.set(bookmarkKey(server.pingAddress), server);
  }
  const out: LobbyServer[] = [];
  for (const bookmark of bookmarks) {
    const live = byKey.get(bookmarkKey(bookmark.address));
    out.push(live ?? new LobbyServer(bookmark.address, bookmark.name, '', '', 0, 0, [], '', bookmark.address));
  }
  return out;
}

// ABI 设置快照的 ArkTS 镜像（字段与 libmain 的 SettingsSnapshotFull 对齐）。
export interface LobbySettingsSnapshot {
  frameRate: number;
  autoSpectate: boolean;
  hideHud: boolean;
  vsync: boolean;
  skinSource: number;
  showFps: number;
  nameplates: number;
  nameplatesClan: number;
  showGuide: number;
  showOthers: number;
  showOthersAlpha: number;
  showChat: number;
  showKillfeed: number;
  highDetail: number;
  showMotd: number;
  autoDemoRecord: number;
  autoDemoMax: number;
  sndVolume: number;
  sndVolumeAmbient: number;
  sndVolumeEffect: number;
  sndVolumeUi: number;
  revision: number;
  playerName: string;
  playerClan: string;
  skinUrl: string;
  languageFile: string;
  backend: string;
}

export interface LobbySettingsInput {
  frameRate: number;
  autoSpectate: boolean;
  hideHud: boolean;
  vsync: boolean;
  skinSource: number;
  playerName: string;
  playerClan: string;
  skinUrl: string;
  languageFile: string;
  backend: string;
  showFps: boolean;
  nameplates: boolean;
  nameplatesClan: boolean;
  showGuide: boolean;
  showOthers: number;
  showChat: boolean;
  showKillfeed: boolean;
  highDetail: boolean;
  showMotd: boolean;
  autoDemoRecord: boolean;
  autoDemoMax: number;
  sndVolume: number;
  sndVolumeAmbient: number;
  sndVolumeEffect: number;
  sndVolumeUi: number;
}

export function buildSettingsSnapshot(input: LobbySettingsInput): LobbySettingsSnapshot {
  const on = (value: boolean): number => value ? 1 : 0;
  return {
    frameRate: input.frameRate,
    autoSpectate: input.autoSpectate,
    hideHud: input.hideHud,
    vsync: input.vsync,
    skinSource: input.skinSource,
    showFps: on(input.showFps),
    nameplates: on(input.nameplates),
    nameplatesClan: on(input.nameplatesClan),
    showGuide: on(input.showGuide),
    showOthers: input.showOthers,
    showOthersAlpha: 40,
    showChat: on(input.showChat),
    showKillfeed: on(input.showKillfeed),
    highDetail: on(input.highDetail),
    showMotd: on(input.showMotd),
    autoDemoRecord: on(input.autoDemoRecord),
    autoDemoMax: input.autoDemoMax,
    sndVolume: input.sndVolume,
    sndVolumeAmbient: input.sndVolumeAmbient,
    sndVolumeEffect: input.sndVolumeEffect,
    sndVolumeUi: input.sndVolumeUi,
    revision: 0,
    playerName: input.playerName,
    playerClan: input.playerClan,
    skinUrl: input.skinUrl,
    languageFile: input.languageFile,
    backend: input.backend
  };
}

export function buildFriendRowKey(friend: string, profile: FriendProfile | undefined, servers: LobbyServer[],
  pinned: boolean): string {
  const pingKey = servers.map((server: LobbyServer) => `${server.address}:${server.pingMs}`).join(',');
  return [friend, `${profile?.fetchedAt ?? 0}`, profile?.skinName ?? '', profile?.clan ?? '',
    `${profile?.colorBody ?? ''}`, `${profile?.colorFeet ?? ''}`, pinned ? '1' : '0',
    `${servers.length}`, pingKey].join('|');
}
