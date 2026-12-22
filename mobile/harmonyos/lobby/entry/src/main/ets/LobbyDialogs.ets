import { deleteDemoFile } from './DemoFiles';

export function confirmDeleteDemos(paths: string[], onDeleted: () => void, notify: (message: string) => void): void {
  if (paths.length === 0) {
    return;
  }
  AlertDialog.show({
    title: '删除所选回放？',
    message: `将删除选中的 ${paths.length} 个回放，此操作无法恢复。`,
    primaryButton: {
      value: '删除',
      fontColor: '#FF3B30',
      action: () => {
        let deleted = 0;
        let failed = false;
        for (const path of paths) {
          if (deleteDemoFile(path)) {
            deleted++;
          } else {
            failed = true;
          }
        }
        onDeleted();
        notify(failed ? `已删除 ${deleted} 个，部分无法删除` : `已删除 ${deleted} 个回放`);
      }
    },
    secondaryButton: {
      value: '取消',
      action: () => {
      }
    }
  });
}

export function confirmClearAutoDemos(paths: string[], onCleared: () => void, notify: (message: string) => void): void {
  AlertDialog.show({
    title: '清理自动录制回放？',
    message: '将删除全部自动录制的 Demo 文件，此操作无法恢复。手动录制与精彩回放不受影响。',
    primaryButton: {
      value: '清理',
      fontColor: '#FF3B30',
      action: () => {
        let failed = false;
        for (const path of paths) {
          if (!deleteDemoFile(path)) {
            failed = true;
          }
        }
        onCleared();
        notify(failed ? '部分自动录制回放无法删除' : '已清理自动录制回放');
      }
    },
    secondaryButton: {
      value: '取消',
      action: () => {
      }
    }
  });
}

export function confirmClearFriends(count: number, onConfirm: () => void): void {
  AlertDialog.show({
    title: '清除全部好友？',
    message: `将移除当前列表中的全部 ${count} 位好友，此操作无法撤销。`,
    primaryButton: {
      value: '清除',
      fontColor: '#FF3B30',
      action: onConfirm
    },
    secondaryButton: {
      value: '取消',
      action: () => {
      }
    }
  });
}
