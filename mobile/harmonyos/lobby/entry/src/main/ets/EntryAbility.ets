import { common, ConfigurationConstant, UIAbility } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { font, window, UIContext } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ensureEngineAssets } from './EngineAssets';
import { installCrashWatcher, hasPendingCrashLog, markSessionRunning, markSessionStopped, wasSessionUnclean, setCrashLogListener } from './CrashLogs';

export default class EntryAbility extends UIAbility {
  private mainWindow?: window.Window;
  private windowStage?: window.WindowStage;
  private crashRecovery: boolean = false;
  private sessionDirty: boolean = false;
  private startPending: boolean = false;
  private pageShown: string = '';
  private startTimer: number = -1;

  onCreate(): void {
    this.sessionDirty = wasSessionUnclean(this.context);
    this.crashRecovery = hasPendingCrashLog(this.context);
    setCrashLogListener(() => {
      this.onCrashReportWritten();
    });
    markSessionRunning(this.context);
    installCrashWatcher(this.context, 'lobby');
    try {
      ensureEngineAssets(this.context);
    } catch (error) {
      hilog.error(0, 'DDNet', 'Could not install engine assets: %{public}s', String(error));
    }
  }

  onDestroy(): void {
    if (this.startTimer >= 0) {
      clearTimeout(this.startTimer);
      this.startTimer = -1;
    }
    setCrashLogListener(null);
    markSessionStopped(this.context);
  }

  private onCrashReportWritten(): void {
    this.crashRecovery = true;
    if (this.startPending) {
      this.startPending = false;
      if (this.startTimer >= 0) {
        clearTimeout(this.startTimer);
        this.startTimer = -1;
      }
    }
    if (this.windowStage !== undefined) {
      this.showStartPage();
    }
  }

  private showStartPage(): void {
    const stage = this.windowStage;
    if (stage === undefined || this.startPending) {
      return;
    }
    const startPage = this.crashRecovery ? 'pages/CrashExport' : 'pages/Index';
    if (this.pageShown === startPage) {
      return;
    }
    this.pageShown = startPage;
    stage.loadContent(startPage, (err) => {
      if (err.code !== 0) {
        this.pageShown = '';
        hilog.error(0, 'DDNet', 'Failed to load %{public}s: %{public}s', startPage, JSON.stringify(err));
        return;
      }
      this.registerFonts();
      // 深浅色须在页面加载完成后于 Ability 层设置（官方范式）：读持久化的 appearance 后
      // 用 UIAbility 级 setColorMode 生效，应用级接口作低版本回退。
      try {
        const store = preferences.getPreferencesSync(this.context as common.UIAbilityContext, { name: 'lobby' });
        const appearance = store.getSync('appearance', 0) as number;
        const modes = [ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET,
          ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT, ConfigurationConstant.ColorMode.COLOR_MODE_DARK];
        const mode = modes[appearance === 1 || appearance === 2 ? appearance : 0];
        try {
          (this.context as common.UIAbilityContext).setColorMode(mode);
        } catch {
          this.context.getApplicationContext().setColorMode(mode);
        }
      } catch (error) {
        hilog.warn(0, 'DDNet', 'Could not apply stored color mode: %{public}s', String(error));
      }
    });
  }

  onWindowStageCreate(stage: window.WindowStage): void {
    this.windowStage = stage;
    try {
      this.mainWindow = stage.getMainWindowSync();
      // 不锁方向：平板横屏用侧边栏布局，手机竖屏用底部浮动栏（见 Index.isExpanded）。
    } catch (error) {
      hilog.warn(0, 'DDNet', 'Could not get main window: %{public}s', String(error));
    }
    // MiSans 与 Android 内置子集同源（GB2312 常用字），缺字系统自动回退。
    // 本 SDK 的 FontOptions 无 weight 字段且同名第二次注册被忽略，故双别名：
    // 常规字重用 MiSans（Regular），Medium 及以上在组件上用 MiSansSemibold 别名指向 Semibold 文件。
    // 字体注册须等 UIContext 就绪（loadContent 成功回调里调 registerFonts）。
    if (this.crashRecovery) {
      this.showStartPage();
    } else if (this.sessionDirty) {
      // 非正常退出可能只是系统回收；等本次 HiAppEvent 崩溃事件投递，只有真正产出日志才进入崩溃页。
      this.startPending = true;
      this.startTimer = setTimeout(() => {
        this.startTimer = -1;
        if (!this.startPending) {
          return;
        }
        this.startPending = false;
        this.showStartPage();
      }, 400);
    } else {
      this.showStartPage();
    }
  }

  private registerFonts(): void {
    try {
      const uiContext: UIContext | undefined = this.mainWindow?.getUIContext();
      if (uiContext !== undefined) {
        uiContext.getFont().registerFont({
          familyName: 'MiSans',
          familySrc: $rawfile('fonts/misans_regular.ttf')
        });
        hilog.info(0, 'DDNet', 'MiSans registered via UIContext');
      } else {
        font.registerFont({
          familyName: 'MiSans',
          familySrc: $rawfile('fonts/misans_regular.ttf')
        });
        hilog.info(0, 'DDNet', 'MiSans registered via module font');
      }
    } catch (error) {
      try {
        font.registerFont({
          familyName: 'MiSans',
          familySrc: $rawfile('fonts/misans_regular.ttf')
        });
        hilog.info(0, 'DDNet', 'MiSans registered via module font after UIContext failure');
      } catch (fallbackError) {
        hilog.warn(0, 'DDNet', 'Could not register MiSans: %{public}s / %{public}s', String(error), String(fallbackError));
      }
    }
    try {
      const uiContext: UIContext | undefined = this.mainWindow?.getUIContext();
      if (uiContext !== undefined) {
        uiContext.getFont().registerFont({
          familyName: 'MiSansSemibold',
          familySrc: $rawfile('fonts/misans_semibold.ttf')
        });
        hilog.info(0, 'DDNet', 'MiSansSemibold registered via UIContext');
      } else {
        font.registerFont({
          familyName: 'MiSansSemibold',
          familySrc: $rawfile('fonts/misans_semibold.ttf')
        });
        hilog.info(0, 'DDNet', 'MiSansSemibold registered via module font');
      }
    } catch (error) {
      try {
        font.registerFont({
          familyName: 'MiSansSemibold',
          familySrc: $rawfile('fonts/misans_semibold.ttf')
        });
        hilog.info(0, 'DDNet', 'MiSansSemibold registered via module font after UIContext failure');
      } catch (fallbackError) {
        hilog.warn(0, 'DDNet', 'Could not register MiSansSemibold: %{public}s / %{public}s', String(error), String(fallbackError));
      }
    }
  }

  onForeground(): void {
    // 方向由窗口尺寸自适应，不强制竖屏。
  }
}
