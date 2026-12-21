import { common, Want } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { window } from '@kit.ArkUI';
import { persistPendingGameRetry } from '../GameRetry';
import { accentHexFor } from '../LobbyTheme';
import { hilog } from '@kit.PerformanceAnalysisKit';
import pointer from '@ohos.multimodalInput.pointer';
import session from 'libmain.so';
import { RconAdmin } from '../components/RconAdmin';
import { LobbyWorkshopPage } from '../components/LobbyWorkshopPage';

interface DemoSnapshotValue {
  active: boolean;
  paused: boolean;
  speed: number;
  firstTick: number;
  currentTick: number;
  lastTick: number;
  currentSeconds: number;
  totalSeconds: number;
  progress: number;
  name: string;
}

interface GameStatusValue {
  state: number;
  loadingDetail: number;
  downloadAmount: number;
  downloadTotal: number;
  ready: boolean;
  demo: boolean;
  fps: number;
  backend: string;
}

interface SpectatorMenuSnapshotValue {
  address: string;
  info: string;
  hideHud: boolean;
  vsync: boolean;
}

const STATE_OFFLINE = 0;
const STATE_CONNECTING = 1;
const STATE_LOADING = 2;
const STATE_ONLINE = 3;
const STATE_DEMOPLAYBACK = 4;
const SPECTATOR_ACTION_HIDE_KEYBOARD = 5;
const STATE_QUITTING = 5;
const STATE_RESTARTING = 6;

const LOADING_MAP = 1;
const LOADING_DEMO = 2;
const LOADING_SENDING_READY = 3;
const LOADING_GETTING_READY = 4;

@Component
struct QuickSettingRow {
  @Prop title: string = '';
  @Prop detail: string = '';
  @Prop value: boolean = false;
  @Prop toggleEnabled: boolean = true;
  @StorageProp('lobbyAccent') accentIndex: number = 0;
  @StorageProp('lobbyUseMisans') useMisans: boolean = true;
  onChange: (value: boolean) => void = () => {
  };

  build() {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text(this.title)
          .fontFamily((this.useMisans ? 'MiSansSemibold' : ''))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
        Text(this.detail)
          .fontFamily((this.useMisans ? 'MiSans' : ''))
          .fontSize(12)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.value })
        .selectedColor(accentHexFor(this.accentIndex))
        .enabled(this.toggleEnabled)
        .onChange((value: boolean) => {
          if (this.toggleEnabled) {
            this.onChange(value);
          }
        })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 10, bottom: 10 })
    .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
    .borderRadius(14)
    .opacity(this.toggleEnabled ? 1 : 0.45)
  }
}

@Entry
@Component
struct Game {
  @StorageProp('lobbyAccent') accentIndex: number = 0;
  @StorageProp('lobbyUseMisans') useMisans: boolean = true;
  @State private status: GameStatusValue = {
    state: -1, loadingDetail: 0, downloadAmount: -1, downloadTotal: -1,
    ready: false, demo: false, fps: 0, backend: ''
  };
  @State private demo: DemoSnapshotValue = {
    active: false, paused: false, speed: 1, firstTick: -1, currentTick: -1,
    lastTick: -1, currentSeconds: 0, totalSeconds: 0, progress: 0, name: ''
  };
  @State private ready: boolean = false;
  @State private returning: boolean = false;
  @State private loadingText: string = '正在启动观战引擎…';
  @State private loadingHint: string = '';
  @State private loadingProgress: number = -1;
  @State private loadingSeconds: number = 0;
  @State private menuOpen: boolean = false;
  @State private rconOpen: boolean = false;
  @State private workshopOpen: boolean = false;
  @State private menuVsync: boolean = false;
  @State private quickFps: boolean = false;
  @State private quickMute: boolean = false;
  @State private quickChat: boolean = true;
  @State private quickZen: boolean = false;
  @State private quickHideHud: boolean = false;
  @State private quickCrosshair: boolean = true;
  @State private quickScoreHud: boolean = false;
  @State private menuPanelOpacity: number = 70;
  @State private spectatorAddress: string = '';
  @State private spectatorInfo: string = '';
  @State private rconPassword: string = '';
  @State private timeoutReached: boolean = false;

  private context?: common.UIAbilityContext;
  private timer: number = -1;
  private mainWindow?: window.Window;
  private keyboardVisible: boolean = false;
  private loadingStart: number = Date.now();
  private lastProgressAt: number = Date.now();
  private lastStatusState: number = -1;
  private lastLoadingDetail: number = -1;
  private lastDownloadBucket: number = -1;
  private retrying: boolean = false;
  private endHandled: boolean = false;

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      this.rconPassword = AppStorage.get<string>('gameRconPassword') ?? '';
      AppStorage.setOrCreate('gameRconPassword', '');
    } catch (error) {
    }
    try {
      const uiFont = this.getUIContext().getFont();
      uiFont.registerFont({ familyName: 'MiSans', familySrc: $rawfile('fonts/misans_regular.ttf') });
      uiFont.registerFont({ familyName: 'MiSansSemibold', familySrc: $rawfile('fonts/misans_semibold.ttf') });
    } catch (error) {
      hilog.warn(0, 'DDNet', 'Could not register game fonts: %{public}s', String(error));
    }
    try {
      pointer.setPointerVisibleSync(false);
    } catch (error) {
      hilog.warn(0, 'DDNet', 'Could not hide the pointer: %{public}s', String(error));
    }
    this.observeKeyboard();
    this.timer = setInterval(() => {
      this.poll();
    }, 120);
  }

  aboutToDisappear(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
    try {
      this.mainWindow?.off('avoidAreaChange');
    } catch (error) {
    }
    try {
      pointer.setPointerVisibleSync(true);
    } catch (error) {
    }
  }

  private observeKeyboard(): void {
    if (this.context === undefined) {
      return;
    }
    window.getLastWindow(this.context).then((win: window.Window) => {
      this.mainWindow = win;
      try {
        this.keyboardVisible = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_KEYBOARD).bottomRect.height > 0;
      } catch (error) {
      }
      try {
        win.on('avoidAreaChange', (data: window.AvoidAreaOptions) => {
          if (data.type === window.AvoidAreaType.TYPE_KEYBOARD) {
            this.keyboardVisible = data.area.bottomRect.height > 0;
          }
        });
      } catch (error) {
      }
    }).catch((error: Error) => {
      hilog.warn(0, 'DDNet', 'Could not observe keyboard avoid area: %{public}s', String(error));
    });
  }

  onBackPress(): boolean {
    if (this.workshopOpen) {
      this.workshopOpen = false;
      return true;
    }
    if (this.rconOpen) {
      this.rconOpen = false;
      return true;
    }
    if (this.keyboardVisible) {
      this.keyboardVisible = false;
      try {
        session.spectatorMenuAction(SPECTATOR_ACTION_HIDE_KEYBOARD);
      } catch (error) {
      }
      return true;
    }
    if (this.menuOpen) {
      this.menuOpen = false;
      return true;
    }
    if (!this.ready && !this.returning) {
      session.spectatorMenuAction(2);
      return true;
    }
    this.openMenu();
    return true;
  }

  private poll(): void {
    if (!this.endHandled) {
      try {
        const reason: string | null = session.consumeSessionEnd() as string | null;
        if (reason !== null) {
          this.endHandled = true;
          this.loadingText = reason.length > 0 ? `已断开：${reason}` : '正在返回大厅…';
          this.loadingHint = '';
          this.loadingProgress = -1;
          void this.returnToLobby();
          return;
        }
      } catch (error) {
      }
    }

    if (!this.endHandled && !this.menuOpen && !this.rconOpen) {
      try {
        if (session.consumeSpectatorMenuRequest()) {
          const menu = session.spectatorMenuSnapshot() as SpectatorMenuSnapshotValue;
          this.spectatorAddress = menu.address;
          this.spectatorInfo = menu.info;
          this.menuVsync = menu.vsync;
          this.refreshQuickSettings();
          this.menuOpen = true;
        }
      } catch (error) {
      }
    }

    try {
      const status = session.gameStatus() as GameStatusValue;
      this.status = status;
      this.updateLoading(status);
    } catch (error) {
    }

    try {
      // 只读快照供菜单区分回放/观战；回放控制条由引擎共用 DemoBar 绘制触控（与安卓同一套）。
      this.demo = session.demoSnapshot() as DemoSnapshotValue;
    } catch (error) {
    }

    if (this.menuOpen && !this.rconOpen) {
      this.refreshQuickSettings();
    }
  }

  private updateLoading(status: GameStatusValue): void {
    if (this.returning) {
      return;
    }
    if (status.ready) {
      this.ready = true;
      this.timeoutReached = false;
      this.loadingProgress = -1;
      this.loadingHint = '';
      return;
    }
    this.ready = false;
    const now = Date.now();
    const downloadBucket = status.downloadTotal > 0 ? Math.floor(Math.max(0, status.downloadAmount) / 4096) : -1;
    if (status.state !== this.lastStatusState || status.loadingDetail !== this.lastLoadingDetail ||
      downloadBucket !== this.lastDownloadBucket) {
      this.lastStatusState = status.state;
      this.lastLoadingDetail = status.loadingDetail;
      this.lastDownloadBucket = downloadBucket;
      this.lastProgressAt = now;
    }
    this.loadingSeconds = Math.max(0, Math.floor((now - this.loadingStart) / 1000));
    if (!this.timeoutReached && this.isServerSession() && now - this.lastProgressAt >= 15000) {
      this.timeoutReached = true;
    }

    if (status.downloadTotal > 0) {
      const amount = Math.max(0, status.downloadAmount);
      const total = status.downloadTotal;
      this.loadingText = `正在下载地图 ${Math.min(100, Math.round(amount * 100 / total))}%`;
      this.loadingHint = `${Math.round(amount / 1024)} / ${Math.round(total / 1024)} KiB`;
      this.loadingProgress = Math.min(1, amount / total);
    } else if (status.state === STATE_CONNECTING) {
      this.loadingText = '正在连接服务器…';
      this.loadingHint = this.loadingSeconds >= 4 ? '正在等待服务器响应' : '';
      this.loadingProgress = -1;
    } else if (status.state === STATE_LOADING) {
      this.loadingProgress = -1;
      if (status.loadingDetail === LOADING_MAP) {
        this.loadingText = '正在加载地图…';
        this.loadingHint = '地图较大时需要一点时间';
      } else if (status.loadingDetail === LOADING_DEMO) {
        this.loadingText = '正在加载回放…';
        this.loadingHint = '正在解析回放与地图数据';
      } else if (status.loadingDetail === LOADING_SENDING_READY) {
        this.loadingText = '正在加入游戏…';
        this.loadingHint = '已收到地图，正在请求观战位';
      } else if (status.loadingDetail === LOADING_GETTING_READY) {
        this.loadingText = '正在同步游戏状态…';
        this.loadingHint = '正在等待服务器初始快照';
      } else {
        this.loadingText = '正在获取服务器信息…';
        this.loadingHint = '';
      }
    } else if (status.state === STATE_ONLINE) {
      this.loadingText = '正在同步游戏画面…';
      this.loadingHint = '服务器已连接，等待首个快照';
      this.loadingProgress = -1;
    } else if (status.state === STATE_DEMOPLAYBACK) {
      this.loadingText = '正在准备回放画面…';
      this.loadingHint = '';
      this.loadingProgress = -1;
    } else if (status.state === STATE_QUITTING || status.state === STATE_RESTARTING) {
      this.loadingText = '正在关闭观战…';
      this.loadingHint = '';
      this.loadingProgress = -1;
    } else {
      this.loadingText = '正在启动观战引擎…';
      this.loadingHint = '正在初始化渲染与游戏组件';
      this.loadingProgress = -1;
    }
  }

  private isServerSession(): boolean {
    try {
      const raw = AppStorage.get<string>('gameLaunchParams') ?? '';
      if (raw.length === 0) {
        return false;
      }
      const params = JSON.parse(raw) as Record<string, Object>;
      const server = typeof params['server'] === 'string' ? params['server'] as string : '';
      const demo = typeof params['demo'] === 'string' ? params['demo'] as string : '';
      return server.length > 0 && demo.length === 0;
    } catch (error) {
      return false;
    }
  }

  private retrySession(): void {
    if (this.retrying) {
      return;
    }
    this.retrying = true;
    const raw = AppStorage.get<string>('gameLaunchParams') ?? '';
    if (raw.length === 0) {
      void this.returnToLobby();
      return;
    }
    try {
      const store = preferences.getPreferencesSync(this.context as common.UIAbilityContext, { name: 'lobby' });
      persistPendingGameRetry(store, raw);
    } catch (error) {
      hilog.error(0, 'DDNet', 'Could not persist game retry: %{public}s', String(error));
    }
    void this.returnToLobby();
  }

  private async returnToLobby(): Promise<void> {
    this.returning = true;
    this.ready = false;
    this.menuOpen = false;
    this.rconOpen = false;
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
    try {
      if (this.context !== undefined) {
        const want: Want = {
          bundleName: this.context.abilityInfo.bundleName,
          abilityName: 'EntryAbility'
        };
        await this.context.startAbility(want);
      }
    } catch (error) {
      hilog.error(0, 'DDNet', 'Could not return to lobby: %{public}s', String(error));
    }
    setTimeout(() => {
      try {
        session.finishSession();
      } catch (error) {
      }
    }, 500);
  }

  private openMenu(): void {
    try {
      const menu = session.spectatorMenuSnapshot() as SpectatorMenuSnapshotValue;
      this.spectatorAddress = menu.address;
      this.spectatorInfo = menu.info;
      this.menuVsync = menu.vsync;
      this.menuPanelOpacity = session.panelOpacity() as number;
    } catch (error) {
    }
    this.refreshQuickSettings();
    this.menuOpen = true;
  }

  private refreshQuickSettings(): void {
    try {
      const mask = session.quickSettingsSnapshot() as number;
      this.quickFps = (mask & 1) !== 0;
      this.quickMute = (mask & 2) !== 0;
      this.quickChat = (mask & 4) !== 0;
      this.quickZen = (mask & 8) !== 0;
      this.quickHideHud = (mask & 16) !== 0;
      this.quickCrosshair = (mask & 64) !== 0;
      this.quickScoreHud = (mask & 128) !== 0;
    } catch (error) {
    }
  }

  private setQuickSetting(flag: number, enabled: boolean): void {
    if (flag === 1) {
      this.quickFps = enabled;
    } else if (flag === 2) {
      this.quickMute = enabled;
    } else if (flag === 4) {
      this.quickChat = enabled;
    } else if (flag === 8) {
      this.quickZen = enabled;
    } else if (flag === 16) {
      this.quickHideHud = enabled;
    } else if (flag === 64) {
      this.quickCrosshair = enabled;
    } else if (flag === 128) {
      this.quickScoreHud = enabled;
    }
    try {
      session.setQuickSetting(flag, enabled);
    } catch (error) {
    }
  }

  @Builder
  private loadingOverlay() {
    if (this.timeoutReached) {
      Column({ space: 14 }) {
        Text('连接超时')
          .fontFamily((this.useMisans ? 'MiSansSemibold' : ''))
          .fontSize(20)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
        Text('连接或加载已停滞 15 秒。请检查网络后重试。')
          .fontFamily((this.useMisans ? 'MiSans' : ''))
          .fontSize(14)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .textAlign(TextAlign.Center)
        Row({ space: 12 }) {
          Button('重试', { buttonStyle: ButtonStyleMode.EMPHASIZED })
            .height(40)
            .backgroundColor(accentHexFor(this.accentIndex))
            .onClick(() => {
              this.retrySession();
            })
          Button('返回大厅', { buttonStyle: ButtonStyleMode.NORMAL })
            .height(40)
            .fontColor($r('sys.color.ohos_id_color_text_primary'))
            .onClick(() => {
              void this.returnToLobby();
            })
        }
        .margin({ top: 6 })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .backgroundColor('#CC000000')
      .backgroundBlurStyle(BlurStyle.BACKGROUND_THICK)
    } else {
      Column({ space: 14 }) {
      LoadingProgress()
        .width(48)
        .height(48)
        .color(accentHexFor(this.accentIndex))
      Text(this.loadingText)
        .fontFamily((this.useMisans ? 'MiSansSemibold' : ''))
        .fontSize(20)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.ohos_id_color_text_primary'))
        .textAlign(TextAlign.Center)
      if (this.loadingProgress >= 0) {
        Progress({ value: this.loadingProgress * 100, total: 100, type: ProgressType.Linear })
          .width(280)
          .height(4)
          .color(accentHexFor(this.accentIndex))
      }
      if (this.loadingHint.length > 0) {
        Text(this.loadingHint)
          .fontFamily((this.useMisans ? 'MiSans' : ''))
          .fontSize(13)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .textAlign(TextAlign.Center)
      }
      if (this.loadingSeconds >= 3 && !this.returning) {
        Text(`已等待 ${this.loadingSeconds} 秒`)
          .fontFamily((this.useMisans ? 'MiSans' : ''))
          .fontSize(12)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
      }
      if (!this.returning && (this.status.state === STATE_CONNECTING || this.status.state === STATE_LOADING)) {
        Button('取消并返回大厅', { buttonStyle: ButtonStyleMode.NORMAL })
          .height(40) .fontColor($r('sys.color.ohos_id_color_text_primary'))
          .margin({ top: 6 })
          .onClick(() => {
            session.spectatorMenuAction(2);
            this.loadingText = '正在取消…';
          })
      }
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#CC000000')
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THICK)
    }
  }

  @Builder
  private menuRow(title: string, detail: string, danger: boolean, action: () => void) {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text(title)
          .fontFamily((this.useMisans ? 'MiSansSemibold' : ''))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(danger ? $r('sys.color.ohos_id_color_alert') : $r('sys.color.ohos_id_color_text_primary'))
        if (detail.length > 0) {
          Text(detail)
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(12)
            .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(16)
        .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
    .borderRadius(14)
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
    .onClick(action)
  }

  @Builder
  private spectatorMenu() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.menuOpen = false;
        })
      Scroll() {
        Column({ space: 8 }) {
        Row() {
          Column({ space: 2 }) {
            Text('观战菜单')
              .fontFamily((this.useMisans ? 'MiSansSemibold' : ''))
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
            if (this.status.fps > 0) {
              Text(`${this.status.backend.length > 0 ? this.status.backend : '渲染'} · ${Math.round(this.status.fps)} FPS · ${this.status.demo ? '回放' : '观战'}`)
                .fontFamily((this.useMisans ? 'MiSans' : ''))
                .fontSize(12)
                .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            }
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Button('关闭', { buttonStyle: ButtonStyleMode.NORMAL })
            .height(36) .fontColor($r('sys.color.ohos_id_color_text_primary'))
            .onClick(() => {
              this.menuOpen = false;
            })
        }
        .width('100%')
        .padding({ bottom: 6 })
        this.menuRow('继续观战', this.demo.active ? '回到当前回放' : '回到当前画面', false, () => {
          this.menuOpen = false;
        })
        this.menuRow('RCON 管理', this.spectatorAddress.length > 0 ? this.spectatorAddress : '输入服务器地址和密码',
          false, () => {
            this.menuOpen = false;
            this.rconOpen = true;
          })
        this.menuRow('资源与工坊', '贴图工坊、本地导入并实时重载', false, () => {
          this.menuOpen = false;
          this.workshopOpen = true;
        })
        QuickSettingRow({
          title: '显示触控 HUD', detail: '触控按钮与灵动岛', value: !this.quickHideHud,
          onChange: (value: boolean) => {
            this.setQuickSetting(16, !value);
          }
        })
        QuickSettingRow({
          title: '中央准星', detail: '自由视角轻点选人参考', value: this.quickCrosshair,
          onChange: (value: boolean) => {
            this.setQuickSetting(64, value);
          }
        })
        QuickSettingRow({
          title: '显示 FPS', detail: '在画面左上角显示帧率', value: this.quickFps,
          onChange: (value: boolean) => {
            this.setQuickSetting(1, value);
          }
        })
        QuickSettingRow({
          title: '静音', detail: '临时关闭游戏声音', value: this.quickMute,
          onChange: (value: boolean) => {
            this.setQuickSetting(2, value);
          }
        })
        QuickSettingRow({
          title: '聊天框', detail: '显示或隐藏聊天区域', value: this.quickChat,
          onChange: (value: boolean) => {
            this.setQuickSetting(4, value);
          }
        })
        QuickSettingRow({
          title: '显示分数 HUD',
          detail: this.quickZen ? '禅模式中自动隐藏' : '右下角排名与用时',
          value: this.quickScoreHud && !this.quickZen,
          toggleEnabled: !this.quickZen,
          onChange: (value: boolean) => {
            this.setQuickSetting(128, value);
          }
        })
        QuickSettingRow({
          title: '禅模式', detail: '隐藏触控控件与 HUD，只留菜单入口', value: this.quickZen,
          onChange: (value: boolean) => {
            this.setQuickSetting(8, value);
          }
        })
        Row({ space: 12 }) {
          Column({ space: 2 }) {
            Text('垂直同步')
              .fontFamily((this.useMisans ? 'MiSansSemibold' : ''))
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
            Text('立即切换呈现节奏；关闭可降低输入延迟')
              .fontFamily((this.useMisans ? 'MiSans' : ''))
              .fontSize(12)
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.menuVsync })
            .selectedColor(accentHexFor(this.accentIndex))
            .onChange((value: boolean) => {
              this.menuVsync = value;
              session.spectatorMenuAction(4);
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 10, bottom: 10 })
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(14)
        Row({ space: 12 }) {
          Text('面板不透明度')
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(16)
            .fontColor($r('sys.color.ohos_id_color_text_primary'))
            .width(110)
          Slider({ value: this.menuPanelOpacity, min: 30, max: 100, step: 1 })
            .selectedColor(accentHexFor(this.accentIndex))
            .layoutWeight(1)
            .onChange((value: number) => {
              const rounded = Math.round(value);
              this.menuPanelOpacity = rounded;
              try {
                session.setPanelOpacity(rounded);
              } catch (error) {
              }
            })
          Text(`${Math.round(this.menuPanelOpacity)}%`)
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(14)
            .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            .width(40)
            .textAlign(TextAlign.End)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 10, bottom: 10 })
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(14)
        if (!this.demo.active) {
          Text('服务器信息')
            .fontFamily((this.useMisans ? 'MiSansSemibold' : ''))
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            .width('100%')
            .padding({ left: 4, top: 2 })
          Text(this.spectatorInfo.length > 0 ? this.spectatorInfo : '尚未收到服务器信息…')
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(13)
            .fontColor($r('sys.color.ohos_id_color_text_primary'))
            .width('100%')
            .padding(14)
            .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
            .borderRadius(14)
        }
        this.menuRow('断开并返回大厅', '结束当前观战或回放', true, () => {
          this.menuOpen = false;
          this.loadingText = '正在断开连接…';
          this.loadingHint = '';
          this.loadingProgress = -1;
          this.ready = false;
          session.spectatorMenuAction(2);
        })
        }
        .width('100%')
        .padding(18)
      }
      .width('92%')
      .constraintSize({ maxWidth: 560, maxHeight: '92%' })
      .margin({ bottom: 18 })
      .backgroundColor($r('sys.color.ohos_id_color_dialog_bg'))
      .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
      .borderRadius(24)
      .scrollBar(BarState.Auto)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private rconPage() {
    Column({ space: 0 }) {
      Row({ space: 12 }) {
        Button('返回', { buttonStyle: ButtonStyleMode.NORMAL })
          .height(38) .fontColor($r('sys.color.ohos_id_color_text_primary'))
          .onClick(() => {
            this.rconOpen = false;
          })
        Text('RCON 管理')
          .fontFamily((this.useMisans ? 'MiSansSemibold' : ''))
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
        Blank()
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 12, bottom: 6 })
      Column() {
        RconAdmin({
          initialAddress: this.spectatorAddress,
          initialPassword: this.rconPassword,
          autoConnect: this.rconPassword.length > 0
        })
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
  }

  @Builder
  private workshopPage() {
    Column() {
      LobbyWorkshopPage({
        isWide: false,
        liveSession: true,
        contentPadding: 16,
        contentMaxWidth: 720,
        onBackToSettings: () => {
          this.workshopOpen = false;
        }
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      XComponent({ id: 'SDL_XComponent', type: XComponentType.SURFACE, libraryname: 'SDL3' })
        .width('100%')
        .height('100%')

      if (!this.ready) {
        this.loadingOverlay()
      }

      if (this.menuOpen) {
        this.spectatorMenu()
      }

      if (this.rconOpen) {
        this.rconPage()
      }

      if (this.workshopOpen) {
        this.workshopPage()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Black)
  }
}
