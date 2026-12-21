import { deleteDemoFile } from './DemoFiles';

export function confirmDeleteDemo(path: string, onDeleted: () => void, notify: (message: string) => void): void {
  const name = path.substring(path.lastIndexOf('/') + 1);
  AlertDialog.show({
    title: '删除回放？',
    message: `将删除「${name}」，此操作无法恢复。`,
    primaryButton: {
      value: '删除',
      fontColor: '#FF3B30',
      action: () => {
        if (deleteDemoFile(path)) {
          onDeleted();
          notify('已删除回放');
        } else {
          notify('无法删除回放');
        }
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
