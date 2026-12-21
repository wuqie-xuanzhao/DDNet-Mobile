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

export async function exportDemoFile(context: common.UIAbilityContext, path: string,
  notify: (message: string) => void, setBusy: (busy: boolean) => void): Promise<void> {
  setBusy(true);
  try {
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [path.substring(path.lastIndexOf('/') + 1)];
    const selection = await new picker.DocumentViewPicker(context).save(options);
    if (selection.length === 0) {
      return;
    }
    const output = await fileIo.open(selection[0], fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
    try {
      await fileIo.copyFile(path, output.fd);
    } finally {
      await fileIo.close(output);
    }
    notify('已导出回放');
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

export async function importDemoFile(context: common.UIAbilityContext,
  notify: (message: string) => void, setBusy: (busy: boolean) => void, onImported: () => void): Promise<void> {
  setBusy(true);
  try {
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['DDNet Demo|.demo'];
    const selection = await new picker.DocumentViewPicker(context).select(options);
    if (selection.length === 0) {
      return;
    }
    if (Number(fileIo.statSync(selection[0]).size) > 512 * 1024 * 1024) {
      notify('回放文件超过 512 MiB');
      return;
    }
    const name = new fileUri.FileUri(selection[0]).name;
    if (!name.toLowerCase().endsWith('.demo') || name.includes('/') || name.includes('\\')) {
      notify('请选择 DDNet Demo 文件');
      return;
    }
    const input = await fileIo.open(selection[0], fileIo.OpenMode.READ_ONLY);
    try {
      const magic = new Uint8Array(7);
      const length = await fileIo.read(input.fd, magic.buffer, { offset: 0, length: magic.length });
      const expected = [84, 87, 68, 69, 77, 79, 0];
      if (length !== expected.length || expected.some((value: number, index: number) => value !== magic[index])) {
        notify('请选择有效的 DDNet Demo 文件');
        return;
      }
      const directory = demoDirectoryFor(context);
      if (!fileIo.accessSync(directory)) {
        fileIo.mkdirSync(directory, true);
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
          notify('回放文件不完整或版本不受支持');
          return;
        }
      } catch {
        if (fileIo.accessSync(target)) {
          fileIo.unlinkSync(target);
        }
        throw new Error('Could not import demo');
      }
      onImported();
    } finally {
      await fileIo.close(input);
    }
  } catch {
    notify('无法导入回放');
  } finally {
    setBusy(false);
  }
}
