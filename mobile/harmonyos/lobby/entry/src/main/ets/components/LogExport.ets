import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';

export function collectLogFiles(dir: string, depth: number, out: string[]): void {
  let names: string[] = [];
  try {
    names = fileIo.listFileSync(dir);
  } catch {
    return;
  }
  for (const name of names) {
    const path = `${dir}/${name}`;
    try {
      if (fileIo.statSync(path).isDirectory()) {
        if (depth < 2) {
          collectLogFiles(path, depth + 1, out);
        }
      } else if (name.toLowerCase().includes('log')) {
        out.push(path);
      }
    } catch {
    }
  }
}

export function newestLogPath(context: common.UIAbilityContext): string {
  const candidates: string[] = [];
  collectLogFiles(`${context.filesDir}/user`, 0, candidates);
  collectLogFiles(`${context.filesDir}/engine/user`, 0, candidates);
  let newest = '';
  let newestTime = 0;
  for (const path of candidates) {
    try {
      const modified = fileIo.statSync(path).mtime;
      if (modified > newestTime) {
        newestTime = modified;
        newest = path;
      }
    } catch {
    }
  }
  return newest;
}

export function loadLogContent(context: common.UIAbilityContext): string {
  const path = newestLogPath(context);
  if (path.length === 0) {
    return '暂无日志文件';
  }
  try {
    const stat = fileIo.statSync(path);
    const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
    try {
      const length = Math.min(stat.size, 65536);
      const buffer = new ArrayBuffer(length);
      const bytesRead = fileIo.readSync(file.fd, buffer, { offset: stat.size - length, length });
      const decoder = new util.TextDecoder('utf-8');
      const name = path.substring(path.lastIndexOf('/') + 1);
      return `${name}\n\n${decoder.decode(new Uint8Array(buffer, 0, bytesRead))}`;
    } finally {
      fileIo.closeSync(file);
    }
  } catch {
    return '读取日志失败';
  }
}

export async function copyLogText(text: string): Promise<void> {
  try {
    await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
  } catch {
  }
}
