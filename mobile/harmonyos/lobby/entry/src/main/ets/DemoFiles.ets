import { common } from '@kit.AbilityKit';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import session from 'libmain.so';

// Demo 路径计算与导入/导出（从 Index.ets 拆出以守 1500 行门禁）。
export interface DemoCollections {
  recordings: string[];
  automatic: string[];
  replays: string[];
}

export function demoDirectoryFor(context: common.UIAbilityContext): string {
  return `${context.filesDir}/engine/user/demos`;
}

function demosIn(directory: string): string[] {
  return fileIo.accessSync(directory) ? fileIo.listFileSync(directory)
    .filter((name: string) => name.toLowerCase().endsWith('.demo'))
    .map((name: string): string => `${directory}/${name}`) : [];
}

function sortDemoPaths(paths: string[]): string[] {
  const dates = new Map<string, number>();
  for (const path of paths) {
    try {
      const stat = fileIo.statSync(path);
      if (stat.isFile()) {
        dates.set(path, stat.mtime);
      }
    } catch {
      // The engine may remove an automatic recording during enumeration.
    }
  }
  return Array.from(dates.keys()).sort((first: string, second: string): number =>
    (dates.get(second) ?? 0) - (dates.get(first) ?? 0) || first.localeCompare(second));
}

export function collectDemos(context: common.UIAbilityContext): DemoCollections {
  const directory = demoDirectoryFor(context);
  return {
    recordings: sortDemoPaths([...demosIn(directory), ...demosIn(`${context.filesDir}/demos`)]),
    automatic: sortDemoPaths(demosIn(`${directory}/auto`)),
    replays: sortDemoPaths(demosIn(`${directory}/replays`))
  };
}

export async function exportDemoFiles(context: common.UIAbilityContext, paths: string[],
  notify: (message: string) => void, setBusy: (busy: boolean) => void): Promise<void> {
  if (paths.length === 0) {
    return;
  }
  setBusy(true);
  try {
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = paths.map((path: string): string => path.substring(path.lastIndexOf('/') + 1));
    const selection = await new picker.DocumentViewPicker(context).save(options);
    if (selection.length === 0) {
      return;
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
    notify(`已导出 ${exported} 个回放`);
  } catch {
    notify('无法导出回放');
  } finally {
    setBusy(false);
  }
}

export function deleteDemoFile(path: string): boolean {
  try {
    if (fileIo.accessSync(path)) {
      fileIo.unlinkSync(path);
    }
    return true;
  } catch {
    return false;
  }
}

async function importSingleDemo(context: common.UIAbilityContext, uri: string, directory: string): Promise<void> {
  if (Number(fileIo.statSync(uri).size) > 512 * 1024 * 1024) {
    throw new Error('回放文件超过 512 MiB');
  }
  const name = new fileUri.FileUri(uri).name;
  if (!name.toLowerCase().endsWith('.demo') || name.includes('/') || name.includes('\\')) {
    throw new Error('请选择 DDNet Demo 文件');
  }
  const input = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
  try {
    const magic = new Uint8Array(7);
    const length = await fileIo.read(input.fd, magic.buffer, { offset: 0, length: magic.length });
    const expected = [84, 87, 68, 69, 77, 79, 0];
    if (length !== expected.length || expected.some((value: number, index: number) => value !== magic[index])) {
      throw new Error('请选择有效的 DDNet Demo 文件');
    }
    const stem = name.slice(0, -5);
    let target = `${directory}/${name}`;
    let suffix = 2;
    while (fileIo.accessSync(target)) {
      target = `${directory}/${stem} (${suffix}).demo`;
      suffix++;
    }
    try {
      await fileIo.copyFile(input.fd, target);
      if (!(session.validateDemo(target) as boolean)) {
        fileIo.unlinkSync(target);
        throw new Error('回放文件不完整或版本不受支持');
      }
    } catch (error) {
      if (fileIo.accessSync(target)) {
        fileIo.unlinkSync(target);
      }
      throw new Error((error as Error).message);
    }
  } finally {
    await fileIo.close(input);
  }
}

export async function importDemoFiles(context: common.UIAbilityContext,
  notify: (message: string) => void, setBusy: (busy: boolean) => void, onImported: () => void): Promise<void> {
  setBusy(true);
  try {
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 20;
    options.fileSuffixFilters = ['DDNet Demo|.demo'];
    const selection = await new picker.DocumentViewPicker(context).select(options);
    if (selection.length === 0) {
      return;
    }
    const directory = demoDirectoryFor(context);
    if (!fileIo.accessSync(directory)) {
      fileIo.mkdirSync(directory, true);
    }
    let imported = 0;
    let firstError = '';
    for (const uri of selection) {
      try {
        await importSingleDemo(context, uri, directory);
        imported++;
      } catch (error) {
        if (firstError.length === 0) {
          firstError = (error as Error).message ?? '无法导入回放';
        }
      }
    }
    if (imported > 0) {
      onImported();
    }
    if (firstError.length === 0) {
      notify(`已导入 ${imported} 个回放`);
    } else if (imported > 0) {
      notify(`已导入 ${imported} 个，${selection.length - imported} 个失败：${firstError}`);
    } else {
      notify(firstError);
    }
  } catch {
    notify('无法导入回放');
  } finally {
    setBusy(false);
  }
}
