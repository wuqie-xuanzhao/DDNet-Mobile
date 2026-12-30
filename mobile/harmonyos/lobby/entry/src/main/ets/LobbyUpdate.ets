import { preferences } from '@kit.ArkData';
import { common, bundleManager } from '@kit.AbilityKit';
import { connection, http } from '@kit.NetworkKit';
import { loadLobbyProxyConfig, parseLobbyManualProxy } from './LobbyProxy';

export type LobbyUpdateSource = 'direct' | 'gh_proxy' | 'ghfast' | 'custom';

export const LOBBY_UPDATE_SOURCES: LobbyUpdateSource[] = ['direct', 'gh_proxy', 'ghfast', 'custom'];
export const LOBBY_UPDATE_INTERVALS: string[] = ['launch', '6h', '24h'];
export const LOBBY_UPDATE_API_URL = 'https://api.github.com/repos/wuqie-xuanzhao/DDNet-Mobile/releases?per_page=30';

export interface LobbyUpdateConfig {
  autoCheck: boolean;
  interval: string;
  source: LobbyUpdateSource;
  customMirror: string;
}

export interface LobbyUpdateRelease {
  tag: string;
  date: string;
  body: string;
  url: string;
  source: string;
}

export function isValidLobbyMirrorPrefix(raw: string): boolean {
  const trimmed = raw.trim();
  if (trimmed.length === 0) {
    return true;
  }
  return /^https:\/\/[^/\s?#@]+(:\d+)?(\/[^\s?#]*)?$/.test(trimmed);
}

export function resolveLobbyMirrorPrefix(source: LobbyUpdateSource, customMirror: string): string | null {
  if (source === 'gh_proxy') {
    return 'https://gh-proxy.org';
  }
  if (source === 'ghfast') {
    return 'https://ghfast.top';
  }
  if (source === 'custom') {
    const trimmed = customMirror.trim().replace(/\/+$/, '');
    return trimmed.length > 0 && isValidLobbyMirrorPrefix(trimmed) ? trimmed : null;
  }
  return null;
}

export function lobbyUpdateSourceLabel(source: LobbyUpdateSource, customMirror: string): string {
  if (source === 'gh_proxy') {
    return 'gh-proxy.org 镜像';
  }
  if (source === 'ghfast') {
    return 'ghfast.top 镜像';
  }
  if (source === 'custom') {
    const trimmed = customMirror.trim();
    return trimmed.length > 0 ? trimmed : '自定义（未填写）';
  }
  return 'GitHub 直连';
}

export function rewriteLobbyUpdateUrl(rawUrl: string, mirrorPrefix: string | null): string {
  if (mirrorPrefix === null || mirrorPrefix.length === 0) {
    return rawUrl;
  }
  const prefix = mirrorPrefix.replace(/\/+$/, '');
  const match = /^https?:\/\/([^/]+)/i.exec(rawUrl);
  const host = match === null ? '' : match[1].toLowerCase();
  if (host === 'github.com' || host === 'api.github.com' || host === 'raw.githubusercontent.com') {
    return `${prefix}/${rawUrl}`;
  }
  return rawUrl;
}

export function lobbyUpdateIntervalLabel(interval: string): string {
  if (interval === 'launch') {
    return '每次打开';
  }
  if (interval === '6h') {
    return '每 6 小时';
  }
  return '每 24 小时';
}

export function lobbyUpdateSummary(config: LobbyUpdateConfig): string {
  const source = lobbyUpdateSourceLabel(config.source, config.customMirror);
  return config.autoCheck ? `${lobbyUpdateIntervalLabel(config.interval)} · ${source}` : `自动检查已关闭 · ${source}`;
}

export function shouldRunLobbyUpdateCheck(lastCheckedMs: number, nowMs: number, interval: string): boolean {
  if (interval === 'launch') {
    return true;
  }
  const intervalMs = interval === '6h' ? 6 * 60 * 60 * 1000 : 24 * 60 * 60 * 1000;
  const elapsed = nowMs - lastCheckedMs;
  return elapsed < 0 || elapsed >= intervalMs;
}

function lobbyStore(context: common.Context): preferences.Preferences {
  return preferences.getPreferencesSync(context, { name: 'lobby' });
}

export function loadLobbyUpdateConfig(context: common.Context): LobbyUpdateConfig {
  try {
    const store = lobbyStore(context);
    const autoCheck = store.getSync('update_auto_check', true) as boolean;
    const intervalRaw = store.getSync('update_check_interval', '24h') as string;
    const interval = LOBBY_UPDATE_INTERVALS.indexOf(intervalRaw) >= 0 ? intervalRaw : '24h';
    const sourceRaw = store.getSync('update_source', 'direct') as string;
    const source = LOBBY_UPDATE_SOURCES.indexOf(sourceRaw as LobbyUpdateSource) >= 0
      ? sourceRaw as LobbyUpdateSource : 'direct';
    const customMirror = store.getSync('update_custom_mirror', '') as string;
    return { autoCheck, interval, source, customMirror };
  } catch {
    return { autoCheck: true, interval: '24h', source: 'direct', customMirror: '' };
  }
}

export function saveLobbyUpdateConfig(context: common.Context, config: LobbyUpdateConfig): void {
  try {
    const store = lobbyStore(context);
    store.putSync('update_auto_check', config.autoCheck);
    store.putSync('update_check_interval', config.interval);
    store.putSync('update_source', config.source);
    store.putSync('update_custom_mirror', config.customMirror);
    store.flushSync();
  } catch {
  }
}

export function markLobbyUpdateChecked(context: common.Context): void {
  try {
    const store = lobbyStore(context);
    store.putSync('update_last_check', Date.now());
    store.flushSync();
  } catch {
  }
}

export function ignoreLobbyUpdateVersion(context: common.Context, tag: string): void {
  try {
    const store = lobbyStore(context);
    store.putSync('update_ignored_version', tag);
    store.flushSync();
  } catch {
  }
}

export function compareLobbyReleaseVersions(a: string, b: string): number {
  interface ParsedVersion {
    core: string[];
    suffix: string[];
  }
  const parseVersion = (value: string): ParsedVersion | null => {
    const raw = value.startsWith('v') ? value.substring(1) : value;
    const dash = raw.indexOf('-');
    const coreText = dash >= 0 ? raw.substring(0, dash) : raw;
    if (!/^[0-9]+(\.[0-9]+)*$/.test(coreText)) {
      return null;
    }
    const core = coreText.split('.');
    if (dash < 0) {
      return { core, suffix: [] };
    }
    const suffixText = raw.substring(dash + 1);
    if (!/^[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*$/.test(suffixText)) {
      return null;
    }
    return { core, suffix: suffixText.split('.') };
  };
  const compareNumbers = (x: string, y: string): number => {
    const left = x.replace(/^0+/, '');
    const right = y.replace(/^0+/, '');
    if (left.length !== right.length) {
      return left.length > right.length ? 1 : -1;
    }
    if (left === right) {
      return 0;
    }
    return left > right ? 1 : -1;
  };
  const left = parseVersion(a);
  const right = parseVersion(b);
  if (left === null || right === null) {
    return (left !== null ? 1 : 0) - (right !== null ? 1 : 0);
  }
  const coreSize = Math.max(left.core.length, right.core.length);
  for (let i = 0; i < coreSize; i++) {
    const difference = compareNumbers(left.core[i] ?? '0', right.core[i] ?? '0');
    if (difference !== 0) {
      return difference;
    }
  }
  if (left.suffix.length === 0 || right.suffix.length === 0) {
    if (left.suffix.length === 0 && right.suffix.length === 0) {
      return 0;
    }
    return left.suffix.length === 0 ? 1 : -1;
  }
  const suffixSize = Math.min(left.suffix.length, right.suffix.length);
  for (let i = 0; i < suffixSize; i++) {
    const x = left.suffix[i];
    const y = right.suffix[i];
    const xNumeric = /^[0-9]+$/.test(x);
    const yNumeric = /^[0-9]+$/.test(y);
    let difference = 0;
    if (xNumeric && yNumeric) {
      difference = compareNumbers(x, y);
    } else if (xNumeric) {
      difference = -1;
    } else if (yNumeric) {
      difference = 1;
    } else {
      difference = x === y ? 0 : (x > y ? 1 : -1);
    }
    if (difference !== 0) {
      return difference;
    }
  }
  if (left.suffix.length === right.suffix.length) {
    return 0;
  }
  return left.suffix.length > right.suffix.length ? 1 : -1;
}

async function detectLobbySystemProxy(): Promise<connection.HttpProxy | null> {
  try {
    const proxy = await connection.getDefaultHttpProxy();
    if (proxy && proxy.host.length > 0 && proxy.port > 0 && proxy.port <= 65535) {
      return proxy;
    }
  } catch {
  }
  return null;
}

async function lobbyProxyAttempts(context: common.Context): Promise<(boolean | connection.HttpProxy)[]> {
  const config = loadLobbyProxyConfig(context);
  const manual = parseLobbyManualProxy(config.manualProxy);
  const manualProxy: connection.HttpProxy | null = manual === null ? null :
    { host: manual.host, port: manual.port, exclusionList: [] };
  if (config.autoProxy) {
    const system = await detectLobbySystemProxy();
    if (system !== null) {
      const attempts: (boolean | connection.HttpProxy)[] = [true];
      if (manualProxy !== null) {
        attempts.push(manualProxy);
      }
      return attempts;
    }
    return manualProxy === null ? [false] : [manualProxy];
  }
  return manualProxy === null ? [false] : [manualProxy];
}

async function fetchLobbyJsonText(
  url: string,
  limit: number,
  usingProxy: boolean | connection.HttpProxy,
): Promise<string> {
  const client = http.createHttp();
  try {
    const response = await client.request(url, {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 8000,
      readTimeout: 15000,
      usingProxy: usingProxy,
    });
    if (response.responseCode !== 200) {
      throw new Error(`HTTP ${response.responseCode}`);
    }
    const text = response.result as string;
    return text.length > limit ? text.substring(0, limit) : text;
  } finally {
    client.destroy();
  }
}

export async function fetchLobbyUpdateText(context: common.Context, url: string, limit: number): Promise<string> {
  const attempts = await lobbyProxyAttempts(context);
  let lastError = '';
  for (const usingProxy of attempts) {
    try {
      return await fetchLobbyJsonText(url, limit, usingProxy);
    } catch (error) {
      lastError = `${error}`;
    }
  }
  throw new Error(lastError.length > 0 ? lastError : 'fetch failed');
}

function updateSourceOrder(config: LobbyUpdateConfig): LobbyUpdateSource[] {
  if (config.source === 'direct') {
    return ['direct', 'gh_proxy', 'ghfast'];
  }
  const order: LobbyUpdateSource[] = [config.source, 'direct'];
  if (config.source !== 'gh_proxy') {
    order.push('gh_proxy');
  }
  return order;
}

export async function fetchLobbyUpdateTextWithSource(
  context: common.Context,
  url: string,
  limit: number,
): Promise<string> {
  const config = loadLobbyUpdateConfig(context);
  let lastError = '';
  for (const source of updateSourceOrder(config)) {
    const prefix = resolveLobbyMirrorPrefix(source, config.customMirror);
    if (source === 'custom' && prefix === null) {
      continue;
    }
    try {
      return await fetchLobbyUpdateText(context, rewriteLobbyUpdateUrl(url, prefix), limit);
    } catch (error) {
      lastError = `${error}`;
    }
  }
  throw new Error(lastError.length > 0 ? lastError : 'fetch failed');
}

export async function checkLobbyUpdateRelease(context: common.Context): Promise<LobbyUpdateRelease | null> {
  const config = loadLobbyUpdateConfig(context);
  let lastError = '';
  for (const source of updateSourceOrder(config)) {
    const prefix = resolveLobbyMirrorPrefix(source, config.customMirror);
    if (source === 'custom' && prefix === null) {
      continue;
    }
    let raw = '';
    try {
      raw = await fetchLobbyUpdateText(context, rewriteLobbyUpdateUrl(LOBBY_UPDATE_API_URL, prefix), 1024 * 1024);
    } catch (error) {
      lastError = `${error}`;
      continue;
    }
    const releases = JSON.parse(raw) as Record<string, Object>[];
    let item: Record<string, Object> | null = null;
    let tag = '';
    for (const release of releases) {
      if (release['draft'] === true) {
        continue;
      }
      const candidate = `${release['tag_name'] ?? ''}`;
      if (candidate.length === 0) {
        continue;
      }
      if (item === null || compareLobbyReleaseVersions(candidate, tag) > 0) {
        item = release;
        tag = candidate;
      }
    }
    if (item === null) {
      return null;
    }
    const pageUrl = `${item['html_url'] ?? 'https://github.com/wuqie-xuanzhao/DDNet-Mobile/releases'}`;
    const sourceLabel = prefix === null ? 'GitHub 直连' : lobbyUpdateSourceLabel(source, config.customMirror);
    return {
      tag,
      date: `${item['published_at'] ?? ''}`.substring(0, 10),
      body: `${item['body'] ?? ''}`,
      url: pageUrl,
      source: sourceLabel,
    };
  }
  throw new Error(lastError.length > 0 ? lastError : 'fetch failed');
}

export async function checkLobbyStartupUpdate(context: common.Context): Promise<LobbyUpdateRelease | null> {
  const config = loadLobbyUpdateConfig(context);
  if (!config.autoCheck) {
    return null;
  }
  let lastChecked = 0;
  let ignored = '';
  try {
    const store = lobbyStore(context);
    lastChecked = store.getSync('update_last_check', 0) as number;
    ignored = store.getSync('update_ignored_version', '') as string;
  } catch {
    return null;
  }
  if (!shouldRunLobbyUpdateCheck(lastChecked, Date.now(), config.interval)) {
    return null;
  }
  let version = '';
  try {
    const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
    version = info.versionName.length > 0 ? info.versionName : `${info.versionCode}`;
  } catch {
  }
  try {
    const release = await checkLobbyUpdateRelease(context);
    markLobbyUpdateChecked(context);
    if (release === null) {
      return null;
    }
    if (release.tag === ignored) {
      return null;
    }
    if (version.length > 0 && compareLobbyReleaseVersions(release.tag, version) <= 0) {
      return null;
    }
    return release;
  } catch {
    return null;
  }
}

export function promptLobbyStartupUpdate(
  context: common.Context,
  onView: (release: LobbyUpdateRelease) => void,
): void {
  void checkLobbyStartupUpdate(context).then((release: LobbyUpdateRelease | null) => {
    if (release === null) {
      return;
    }
    AlertDialog.show({
      title: `发现新版本 ${release.tag}`,
      message: release.date.length > 0 ? release.date : '已发布新版本',
      primaryButton: {
        value: '查看更新',
        action: () => {
          onView(release);
        },
      },
      secondaryButton: {
        value: '忽略',
        action: () => {
          ignoreLobbyUpdateVersion(context, release.tag);
        },
      },
    });
  });
}
