import { bundleManager, common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { hiAppEvent, hilog } from '@kit.PerformanceAnalysisKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';

const CRASH_DIR = 'crash';
const FILE_PREFIX = 'DDNet-crash-';
const SESSION_MARKER = '.session-running';
const PENDING_MARKER = '.crash-pending';
const MAX_REPORTS = 30;
const MAX_LOG_BYTES = 256 * 1024;
const LOG_TAG = 'DDNetCrash';

let crashLogListener: (() => void) | null = null;

export function setCrashLogListener(listener: (() => void) | null): void {
  crashLogListener = listener;
}

export function crashLogDirectory(context: common.UIAbilityContext): string {
  return `${context.filesDir}/${CRASH_DIR}`;
}

export function crashLogCount(context: common.UIAbilityContext): number {
  return listCrashLogFiles(context).length;
}

export function wasSessionUnclean(context: common.UIAbilityContext): boolean {
  try {
    return fileIo.accessSync(`${context.filesDir}/${SESSION_MARKER}`);
  } catch {
    return false;
  }
}

export function markSessionRunning(context: common.UIAbilityContext): void {
  try {
    const file = fileIo.openSync(`${context.filesDir}/${SESSION_MARKER}`,
      fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
    fileIo.closeSync(file);
  } catch {
  }
}

export function markSessionStopped(context: common.UIAbilityContext): void {
  try {
    const path = `${context.filesDir}/${SESSION_MARKER}`;
    if (fileIo.accessSync(path)) {
      fileIo.unlinkSync(path);
    }
  } catch {
  }
}

export function hasPendingCrashLog(context: common.UIAbilityContext): boolean {
  try {
    return fileIo.accessSync(`${crashLogDirectory(context)}/${PENDING_MARKER}`);
  } catch {
    return false;
  }
}

export function clearPendingCrashLog(context: common.UIAbilityContext): void {
  try {
    const path = `${crashLogDirectory(context)}/${PENDING_MARKER}`;
    if (fileIo.accessSync(path)) {
      fileIo.unlinkSync(path);
    }
  } catch {
  }
}

export function listCrashLogFiles(context: common.UIAbilityContext): string[] {
  const dir = crashLogDirectory(context);
  try {
    return fileIo.listFileSync(dir)
      .filter((name: string): boolean => name.startsWith(FILE_PREFIX) && name.endsWith('.txt'))
      .map((name: string): string => `${dir}/${name}`);
  } catch {
    return [];
  }
}

function ensureCrashDir(context: common.UIAbilityContext): string {
  const dir = crashLogDirectory(context);
  if (!fileIo.accessSync(dir)) {
    fileIo.mkdirSync(dir, true);
  }
  return dir;
}

function pruneCrashLogs(context: common.UIAbilityContext): void {
  const dir = crashLogDirectory(context);
  try {
    const entries: [string, number][] = [];
    for (const name of fileIo.listFileSync(dir)) {
      if (!name.startsWith(FILE_PREFIX) || !name.endsWith('.txt')) {
        continue;
      }
      const path = `${dir}/${name}`;
      try {
        entries.push([path, fileIo.statSync(path).mtime]);
      } catch {
      }
    }
    entries.sort((first: [string, number], second: [string, number]): number => second[1] - first[1]);
    for (let index = MAX_REPORTS; index < entries.length; index++) {
      try {
        fileIo.unlinkSync(entries[index][0]);
      } catch {
      }
    }
  } catch {
  }
}

function readTextFile(path: string, maxBytes: number): string {
  try {
    if (path.length === 0 || !fileIo.accessSync(path)) {
      return '';
    }
    const stat = fileIo.statSync(path);
    const length = Math.min(stat.size, maxBytes);
    const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
    try {
      const buffer = new ArrayBuffer(length);
      const bytesRead = fileIo.readSync(file.fd, buffer, { offset: 0, length });
      const text = new util.TextDecoder('utf-8').decode(new Uint8Array(buffer, 0, bytesRead));
      return stat.size > length ? `${text}\n...[truncated]` : text;
    } finally {
      fileIo.closeSync(file);
    }
  } catch {
    return '';
  }
}

function writeCrashLog(context: common.UIAbilityContext, fileName: string, content: string): void {
  try {
    const dir = ensureCrashDir(context);
    const path = `${dir}/${fileName}`;
    const temporary = `${path}.${Date.now()}.tmp`;
    const file = fileIo.openSync(temporary,
      fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
    try {
      fileIo.writeSync(file.fd, content);
    } finally {
      fileIo.closeSync(file);
    }
    if (fileIo.accessSync(path)) {
      fileIo.unlinkSync(path);
    }
    fileIo.renameSync(temporary, path);
    const pending = fileIo.openSync(`${dir}/${PENDING_MARKER}`,
      fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
    try {
      fileIo.writeSync(pending.fd, '1');
    } finally {
      fileIo.closeSync(pending);
    }
    pruneCrashLogs(context);
    if (crashLogListener !== null) {
      try {
        crashLogListener();
      } catch {
      }
    }
  } catch (error) {
    hilog.warn(0, LOG_TAG, 'Could not write crash log: %{public}s', String(error));
  }
}

function paramText(params: Record<string, hiAppEvent.ParamType>, key: string): string {
  const value = params[key];
  if (value === undefined) {
    return '';
  }
  if (typeof value === 'string') {
    return value;
  }
  if (typeof value === 'number' || typeof value === 'boolean') {
    return `${value}`;
  }
  try {
    return JSON.stringify(value);
  } catch {
    return '';
  }
}

function externalLogPaths(params: Record<string, hiAppEvent.ParamType>): string[] {
  const value = params['external_log'];
  if (value === undefined) {
    return [];
  }
  const paths: string[] = [];
  if (typeof value === 'string' && value.length > 0) {
    paths.push(value);
  } else if (Array.isArray(value)) {
    for (const item of value) {
      if (typeof item === 'string' && item.length > 0) {
        paths.push(item);
      }
    }
  }
  return paths;
}

function safeFilePart(value: string, fallback: string): string {
  const cleaned = value.replace(/[^A-Za-z0-9_-]/g, '_');
  return cleaned.length > 0 ? cleaned.substring(0, 48) : fallback;
}

function writeEventReport(context: common.UIAbilityContext, eventInfo: hiAppEvent.AppEventInfo): void {
  try {
    const params = eventInfo.params as Record<string, hiAppEvent.ParamType>;
    const crashType = paramText(params, 'crash_type');
    const time = paramText(params, 'time');
    const pid = paramText(params, 'pid');
    const uuid = paramText(params, 'uuid');
    const fileName = `${FILE_PREFIX}${safeFilePart(crashType, 'unknown')}-${safeFilePart(time, `${Date.now()}`)}-` +
      `${safeFilePart(pid, '0')}${uuid.length > 0 ? `-${safeFilePart(uuid.substring(0, 8), 'u')}` : ''}.txt`;

    let versionName = '?';
    let versionCode = 0;
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      versionName = info.versionName.length > 0 ? info.versionName : '?';
      versionCode = info.versionCode;
    } catch {
    }

    const lines: string[] = [
      `time=${new Date().toISOString()}`,
      'platform=HarmonyOS',
      `app=${versionName} (${versionCode})`,
      `device=${deviceInfo.marketName} ${deviceInfo.productModel}`,
      `os=${deviceInfo.osFullName} (SDK ${deviceInfo.sdkApiVersion})`,
      `abi=${deviceInfo.abiList}`,
      `event=${eventInfo.domain}/${eventInfo.name} (type ${eventInfo.eventType})`
    ];
    const keys = Object.keys(params);
    for (const key of keys) {
      if (key === 'external_log') {
        continue;
      }
      const text = paramText(params, key);
      if (text.length === 0) {
        continue;
      }
      lines.push(`${key}=${text.length > 32768 ? `${text.substring(0, 32768)}...[truncated]` : text}`);
    }

    const paths = externalLogPaths(params);
    if (paths.length > 0) {
      lines.push(`external_log=${JSON.stringify(paths)}`);
    }
    for (const path of paths) {
      const content = readTextFile(path, MAX_LOG_BYTES);
      try {
        if (fileIo.accessSync(path)) {
          fileIo.unlinkSync(path);
        }
      } catch {
      }
      lines.push(`--- external log: ${path} ---`);
      lines.push(content.length > 0 ? content : '(unavailable)');
    }
    writeCrashLog(context, fileName, `${lines.join('\n')}\n`);
  } catch (error) {
    hilog.warn(0, LOG_TAG, 'Could not process crash event: %{public}s', String(error));
  }
}

export function installCrashWatcher(context: common.UIAbilityContext, processTag: string): void {
  try {
    const watcher: hiAppEvent.Watcher = {
      name: `ddnet_crash_${processTag}`,
      appEventFilters: [
        {
          domain: hiAppEvent.domain.OS,
          names: [hiAppEvent.event.APP_CRASH]
        }
      ],
      onReceive: (domain: string, appEventGroups: Array<hiAppEvent.AppEventGroup>): void => {
        try {
          for (const group of appEventGroups) {
            for (const eventInfo of group.appEventInfos) {
              writeEventReport(context, eventInfo);
            }
          }
        } catch (error) {
          hilog.warn(0, LOG_TAG, 'Could not read crash events: %{public}s', String(error));
        }
      }
    };
    hiAppEvent.addWatcher(watcher);
  } catch (error) {
    hilog.warn(0, LOG_TAG, 'Could not install crash watcher: %{public}s', String(error));
  }
}
