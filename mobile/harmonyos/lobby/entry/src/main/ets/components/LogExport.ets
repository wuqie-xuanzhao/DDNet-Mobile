import { common } from '@kit.AbilityKit';
import { uniformTypeDescriptor as utd } from '@kit.ArkData';
import { systemShare } from '@kit.ShareKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { listCrashLogFiles, clearPendingCrashLog } from '../CrashLogs';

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
      } else if (name.toLowerCase().includes('log') || name.startsWith('DDNet-crash-')) {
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
  collectLogFiles(`${context.filesDir}/crash`, 0, candidates);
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

let activeShareController: systemShare.ShareController | null = null;

export async function shareLatestCrashLog(context: common.UIAbilityContext, onDismiss: () => void): Promise<boolean> {
  const paths = listCrashLogFiles(context);
  if (paths.length === 0) {
    return false;
  }
  let newest = paths[0];
  let newestTime = -1;
  for (const path of paths) {
    try {
      const modified = fileIo.statSync(path).mtime;
      if (modified > newestTime) {
        newestTime = modified;
        newest = path;
      }
    } catch {
    }
  }
  try {
    const name = newest.substring(newest.lastIndexOf('/') + 1);
    const data = new systemShare.SharedData({
      utd: utd.UniformDataType.FILE,
      uri: fileUri.getUriFromPath(newest),
      title: name,
    });
    const controller = new systemShare.ShareController(data);
    activeShareController = controller;
    controller.on('dismiss', () => {
      activeShareController = null;
      onDismiss();
    });
    await controller.show(context, {
      previewMode: systemShare.SharePreviewMode.DEFAULT,
    });
    return true;
  } catch {
    activeShareController = null;
    return false;
  }
}

async function copyCrashLogsToDownload(context: common.UIAbilityContext, paths: string[]): Promise<string | null> {
  try {
    const options = new picker.DocumentSaveOptions();
    options.pickerMode = picker.DocumentPickerMode.DOWNLOAD;
    const selection = await new picker.DocumentViewPicker(context).save(options);
    if (selection.length === 0) {
      return null;
    }
    const directoryUri = selection[0];
    const baseUri = directoryUri.endsWith('/') ? directoryUri.substring(0, directoryUri.length - 1) : directoryUri;
    let exported = 0;
    for (const path of paths) {
      const name = path.substring(path.lastIndexOf('/') + 1);
      const targetPath = new fileUri.FileUri(`${baseUri}/${name}`).path;
      const output = await fileIo.open(targetPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        await fileIo.copyFile(path, output.fd);
        exported++;
      } finally {
        await fileIo.close(output);
      }
    }
    return `已导出 ${exported} 个崩溃日志到系统“下载”目录的应用文件夹`;
  } catch {
    return null;
  }
}

async function waitForCrashLogFiles(context: common.UIAbilityContext, waitForLogs: boolean): Promise<string[]> {
  let paths = listCrashLogFiles(context);
  if (waitForLogs) {
    for (let attempt = 0; attempt < 10 && paths.length === 0; attempt++) {
      await new Promise<void>((resolve: () => void) => {
        setTimeout(() => {
          resolve();
        }, 300);
      });
      paths = listCrashLogFiles(context);
    }
  }
  return paths;
}

export async function autoExportCrashLogs(context: common.UIAbilityContext): Promise<string> {
  const paths = await waitForCrashLogFiles(context, true);
  if (paths.length === 0) {
    return '暂无崩溃日志';
  }
  const downloadResult = await copyCrashLogsToDownload(context, paths);
  if (downloadResult !== null) {
    clearPendingCrashLog(context);
    return downloadResult;
  }
  return '';
}

export async function exportCrashLogs(context: common.UIAbilityContext, waitForLogs: boolean = false): Promise<string> {
  const paths = await waitForCrashLogFiles(context, waitForLogs);
  if (paths.length === 0) {
    return '暂无崩溃日志';
  }
  const downloadResult = await copyCrashLogsToDownload(context, paths);
  if (downloadResult !== null) {
    clearPendingCrashLog(context);
    return downloadResult;
  }
  try {
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = paths.map((path: string): string => path.substring(path.lastIndexOf('/') + 1));
    const selection = await new picker.DocumentViewPicker(context).save(options);
    if (selection.length === 0) {
      return '已取消导出';
    }
    let exported = 0;
    const count = Math.min(paths.length, selection.length);
    for (let index = 0; index < count; index++) {
      const output = await fileIo.open(selection[index], fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        await fileIo.copyFile(paths[index], output.fd);
        exported++;
      } finally {
        await fileIo.close(output);
      }
    }
    clearPendingCrashLog(context);
    return `已导出 ${exported} 个崩溃日志，保存位置为所选目录`;
  } catch {
    return '无法导出崩溃日志';
  }
}
