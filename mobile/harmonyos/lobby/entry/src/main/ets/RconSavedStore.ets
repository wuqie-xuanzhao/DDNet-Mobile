import { asset } from '@kit.AssetStoreKit';
import { preferences } from '@kit.ArkData';
import { util } from '@kit.ArkTS';

export interface RconSavedServer {
  alias: string;
  address: string;
  username: string;
}

const SERVERS_KEY = 'savedAdminServers';
const ASSET_ALIAS_PREFIX = 'ddnet-rcon:';

function encodeText(value: string): Uint8Array {
  return new util.TextEncoder().encodeInto(value);
}

function decodeText(value: Uint8Array): string {
  try {
    return util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(value);
  } catch {
    return '';
  }
}

function assetQuery(address: string): Map<asset.Tag, asset.Value> {
  const query = new Map<asset.Tag, asset.Value>();
  query.set(asset.Tag.ALIAS, encodeText(ASSET_ALIAS_PREFIX + address));
  return query;
}

// 常用管理服务器元数据存放在 preferences，密码只进系统 Asset Store（等价 Android Keystore / iOS Keychain）。
export class RconSavedStore {
  private store: preferences.Preferences;

  constructor(store: preferences.Preferences) {
    this.store = store;
  }

  load(): RconSavedServer[] {
    try {
      const raw = this.store.getSync(SERVERS_KEY, '[]') as string;
      const parsed = JSON.parse(raw) as RconSavedServer[];
      if (!Array.isArray(parsed)) {
        return [];
      }
      const result: RconSavedServer[] = [];
      for (const item of parsed) {
        if (item === null || item === undefined ||
          typeof item.address !== 'string' || typeof item.alias !== 'string') {
          continue;
        }
        const address = item.address.trim();
        if (address.length === 0) {
          continue;
        }
        const alias = item.alias.trim().length > 0 ? item.alias.trim() : address;
        const username = typeof item.username === 'string' ? item.username.trim() : '';
        const entry: RconSavedServer = { alias: alias, address: address, username: username };
        result.push(entry);
      }
      return result;
    } catch {
      return [];
    }
  }

  save(servers: RconSavedServer[]): boolean {
    try {
      this.store.putSync(SERVERS_KEY, JSON.stringify(servers));
      this.store.flushSync();
      return true;
    } catch {
      return false;
    }
  }

  async savePassword(address: string, password: string): Promise<boolean> {
    const query = assetQuery(address);
    try {
      await asset.remove(query);
    } catch {
    }
    if (password.length === 0) {
      return true;
    }
    const attributes = new Map<asset.Tag, asset.Value>();
    attributes.set(asset.Tag.ALIAS, encodeText(ASSET_ALIAS_PREFIX + address));
    attributes.set(asset.Tag.SECRET, encodeText(password));
    attributes.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
    try {
      await asset.add(attributes);
      return true;
    } catch {
      return false;
    }
  }

  async password(address: string): Promise<string> {
    const query = assetQuery(address);
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const results = await asset.query(query);
      if (results.length === 0) {
        return '';
      }
      const secret = results[0].get(asset.Tag.SECRET);
      if (secret === undefined || !(secret instanceof Uint8Array)) {
        return '';
      }
      return decodeText(secret);
    } catch {
      return '';
    }
  }

  async deletePassword(address: string): Promise<void> {
    try {
      await asset.remove(assetQuery(address));
    } catch {
    }
  }
}
