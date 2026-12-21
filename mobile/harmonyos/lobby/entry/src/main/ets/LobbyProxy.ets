import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

export interface LobbyProxyEndpoint {
  host: string;
  port: number;
}

export function parseLobbyManualProxy(raw: string): LobbyProxyEndpoint | null {
  let value = raw.trim();
  if (value.startsWith('http://')) {
    value = value.substring(7);
  } else if (value.startsWith('https://')) {
    value = value.substring(8);
  }
  if (value.endsWith('/')) {
    value = value.substring(0, value.length - 1);
  }
  if (value.length === 0 || /\s/.test(value) || value.indexOf('/') >= 0 || value.indexOf('@') >= 0) {
    return null;
  }
  let host = '';
  let portText = '';
  if (value.startsWith('[')) {
    const end = value.indexOf(']');
    if (end <= 1 || end + 1 >= value.length || value.charAt(end + 1) !== ':') {
      return null;
    }
    host = value.substring(1, end);
    portText = value.substring(end + 2);
  } else {
    const colon = value.lastIndexOf(':');
    if (colon <= 0 || value.indexOf(':') !== colon) {
      return null;
    }
    host = value.substring(0, colon);
    portText = value.substring(colon + 1);
  }
  if (host.trim().length === 0) {
    return null;
  }
  if (!/^[0-9]+$/.test(portText)) {
    return null;
  }
  const port = Number(portText);
  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    return null;
  }
  return { host: host.trim(), port };
}

export interface LobbyProxyConfig {
  autoProxy: boolean;
  manualProxy: string;
}

export function loadLobbyProxyConfig(context: common.Context): LobbyProxyConfig {
  try {
    const store = preferences.getPreferencesSync(context, { name: 'lobby' });
    const auto = store.getSync('auto_proxy', true) as boolean;
    const manual = store.getSync('manual_proxy', '') as string;
    return { autoProxy: auto, manualProxy: manual.trim() };
  } catch {
    return { autoProxy: true, manualProxy: '' };
  }
}

export function saveLobbyProxyConfig(context: common.Context, config: LobbyProxyConfig): void {
  try {
    const store = preferences.getPreferencesSync(context, { name: 'lobby' });
    store.putSync('auto_proxy', config.autoProxy);
    store.putSync('manual_proxy', config.manualProxy);
    store.flushSync();
  } catch {
  }
}
