import { common } from '@kit.AbilityKit';
import { clearPendingCrashLog } from '../CrashLogs';
import { autoExportCrashLogs, exportCrashLogs, shareLatestCrashLog } from '../components/LogExport';

@Entry
@Component
struct CrashExport {
  @State private status: string = '正在保存崩溃日志…';

  aboutToAppear(): void {
    this.prepareCrashDialog();
  }

  private prepareCrashDialog(): void {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      void autoExportCrashLogs(context).then((message: string) => {
        this.status = message;
        if (message === '暂无崩溃日志') {
          this.showNoLogDialog();
        } else if (message.length > 0) {
          this.showSavedDialog();
        } else {
          this.status = '自动保存失败';
          this.showExportDialog();
        }
      }).catch(() => {
        this.status = '自动保存失败';
        this.showExportDialog();
      });
    } catch {
      this.status = '自动保存失败';
      this.showExportDialog();
    }
  }

  private showSavedDialog(): void {
    AlertDialog.show({
      title: '检测到上次崩溃',
      message: '应用上次异常退出，可能是崩溃导致的。崩溃日志已保存到系统“下载”目录的本应用文件夹，请将该日志发送给开发者以便定位问题。',
      autoCancel: false,
      primaryButton: {
        value: '分享日志',
        action: () => {
          this.shareSavedLog();
        },
      },
      secondaryButton: {
        value: '进入大厅',
        action: () => {
          this.enterLobby();
        },
      },
    });
  }

  private shareSavedLog(): void {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      void shareLatestCrashLog(context, () => {
        this.showSavedDialog();
      }).then((shared: boolean) => {
        if (!shared) {
          this.status = '无法分享崩溃日志';
          this.showSavedDialog();
        }
      }).catch(() => {
        this.status = '无法分享崩溃日志';
        this.showSavedDialog();
      });
    } catch {
      this.status = '无法分享崩溃日志';
      this.showSavedDialog();
    }
  }

  private showNoLogDialog(): void {
    AlertDialog.show({
      title: '检测到上次崩溃',
      message: '应用上次异常退出，但未发现可导出的崩溃日志。',
      autoCancel: false,
      primaryButton: {
        value: '进入大厅',
        action: () => {
          this.enterLobby();
        },
      },
    });
  }

  private showExportDialog(): void {
    AlertDialog.show({
      title: '检测到上次崩溃',
      message: '应用上次异常退出，可能是崩溃导致的。自动保存到“下载”目录失败，请点击“导出崩溃日志”选择保存位置，然后发送给开发者。',
      autoCancel: false,
      primaryButton: {
        value: '导出崩溃日志',
        action: () => {
          this.exportAndShowResult();
        },
      },
      secondaryButton: {
        value: '进入大厅',
        action: () => {
          this.enterLobby();
        },
      },
    });
  }

  private showResultDialog(message: string): void {
    AlertDialog.show({
      title: '导出崩溃日志',
      message,
      autoCancel: false,
      primaryButton: {
        value: '进入大厅',
        action: () => {
          this.enterLobby();
        },
      },
    });
  }

  private exportAndShowResult(): void {
    this.status = '正在导出崩溃日志…';
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      void exportCrashLogs(context, true).then((message: string) => {
        this.status = message;
        this.showResultDialog(message);
      }).catch(() => {
        this.status = '无法导出崩溃日志';
        this.showResultDialog('无法导出崩溃日志');
      });
    } catch {
      this.status = '无法导出崩溃日志';
      this.showResultDialog('无法导出崩溃日志');
    }
  }

  private enterLobby(): void {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      clearPendingCrashLog(context);
    } catch {
    }
    void this.getUIContext().getRouter().replaceUrl({ url: 'pages/Index' }).catch(() => {
    });
  }

  build() {
    Column({ space: 16 }) {
      Text('DDNet Mobile')
        .fontSize(24)
        .fontWeight(FontWeight.Bold)
      Text('上次运行可能发生崩溃')
        .fontSize(16)
      Text(this.status)
        .fontSize(14)
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .height('100%')
    .padding(24)
    .justifyContent(FlexAlign.Center)
  }
}
