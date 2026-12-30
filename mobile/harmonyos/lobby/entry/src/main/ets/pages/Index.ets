import { common, ConfigurationConstant, Want } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { display, window } from '@kit.ArkUI';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import session from 'libmain.so';
import { buildLobbyQueryJson, CountryFilterOption, FriendProfile, LobbyClient, LobbyCommunity, LobbyServer, LobbyView,
  LobbyViewFriend, LobbyViewGroup, GameLanguageOption, loadCachedServers, loadFriendProfile, loadServers, lookupPlayer, PinnedChip,
  parseLobbyView, replaceFriends } from '../LobbyData';
import { languageLabelFor, loadGameLanguageOptions, resolveLanguageFile } from '../LobbyLanguage';
import { startGameWithParameters, takePendingGameRetry } from '../GameRetry';
import { bookmarkKey, buildSettingsSnapshot, DisplayChangeListener, fitGameUtf8, migrateLegacyHistory,
  normalizeServerAddress, parseBookmarks, parseStoredProfiles, registerDisplayRefresh, resolveFrameRate,
  roundRefreshRate, ServerBookmark, unregisterDisplayRefresh } from '../LobbyLogic';
import { collectDemos, demoDirectoryFor, exportDemoFiles, importDemoFiles } from '../DemoFiles';
import { confirmClearAutoDemos, confirmClearFriends, confirmDeleteDemos } from '../LobbyDialogs';
import { LobbyFriendPage } from '../components/LobbyFriendPage';
import { EMPTY_FRIEND_SEARCH_SNAPSHOT, FriendPlayerController, FriendPlayerSearchSnapshot } from '../FriendPlayerSearch';
import { LobbyTabBar, LobbyTabBarItem } from '../components/LobbyTabBar';
import { RconAdmin } from '../components/RconAdmin';
import { LobbySettingsPage } from '../components/LobbySettingsPage';
import { LobbyUpdateRelease, promptLobbyStartupUpdate } from '../LobbyUpdate';
import { LobbyDemoPage } from '../components/LobbyDemoPage';
import { LobbyServerPage } from '../components/LobbyServerPage';
import { accentSelectedIndex, setAccentIndex, setOledDark, setUseMisans, TOKEN_CONTENT_MAX_WIDTH } from '../LobbyTheme';

const PROFILE_TTL_MS = 24 * 60 * 60 * 1000;
const PROFILE_RETRY_MS = 30 * 60 * 1000;

interface LobbyRevisionValue {
  serverRevision: number;
  pingRevision: number;
  loading: boolean;
}

@Entry
@Component
struct Index {
  @State private servers: LobbyServer[] = [];
  @State private countryOptions: CountryFilterOption[] = [];
  @State private modeOptions: string[] = [];
  @State private communities: LobbyCommunity[] = [];
  @State private communityIndex: number = 0;
  @State private sortByPing: boolean = false;
  @State private populationSort: boolean = true;
  @State private reverseSort: boolean = false;
  @State private friendProfiles: FriendProfile[] = [];
  @State private appearance: number = 0;
  @StorageProp('lobbyOledDark') oledDarkFlag: boolean = false;

  // OLED 纯黑：本设备系统深色子背景本身即纯黑，开/关无可见差异；
  // 非 OLED 的强制深色改用抬升灰底（#17171A），与纯黑拉开可见差距。
  private systemDarkMode(): boolean {
    try {
      return (this.getUIContext().getHostContext() as common.UIAbilityContext).config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    } catch { return false; }
  }

  private rootBackground(): Resource | string {
    const dark = this.appearance === 2 || (this.appearance !== 1 && this.systemDarkMode());
    if (dark && this.oledDarkFlag) return '#000000';
    return this.appearance === 2 ? '#17171A' : $r('sys.color.ohos_id_color_sub_background');
  }

  @State private languageFileSel: string = 'system';
  @State private languageOptions: GameLanguageOption[] = [];
  @State private frameRates: number[] = [60, 30];
  @State private frameRate: number = 60;
  @State private currentRefreshRate: number = 0;
  @State private autoSpectate: boolean = true;
  @State private hideHud: boolean = false;
  @State private vsync: boolean = false;
  @State private playerName: string = '';
  @State private playerClan: string = '';
  @State private skinSource: number = 0;
  @State private skinUrl: string = 'https://skins.ddnet.org/skin/';
  @State private query: string = '';
  @State private friends: string[] = [];
  @State private pinnedFriends: string[] = [];
  @State private friendServerAddresses: Map<string, string[]> = new Map<string, string[]>();
  @State private displayedServers: LobbyServer[] = [];
  @State private friendGroups: LobbyViewGroup[] = [];
  private viewGeneration: number = 0;
  @State private friendPresence: number = 0;
  @State private recordings: string[] = [];
  @State private automaticDemos: string[] = [];
  @State private replayDemos: string[] = [];
  @State private name: string = '';
  @State private friendQuery: string = '';
  // 搜索玩家名快照（官方精确查询/DDStats 档案），与好友列表筛选并行展示。
  @State private friendSearchSnapshot: FriendPlayerSearchSnapshot = EMPTY_FRIEND_SEARCH_SNAPSHOT;
  @State private busy: boolean = false;
  @State private failed: boolean = false;
  @State private loaded: boolean = false;
  @State private occupied: boolean = true;
  @State private serverCountry: string = '';
  @State private autoDemoRecord: boolean = true;
  @State private autoDemoMax: number = 20;
  @State private favoriteServers: ServerBookmark[] = [];
  @State private recentServers: ServerBookmark[] = [];
  @State private serverShortcut: string = '';
  private settingsInitialized: boolean = false;
  // Game options shared with Android (GamePreferences wire ids 1..18,
  // minus 9/10/16 which travel as explicit session parameters above).
  @State private gameShowFps: boolean = false;
  @State private gameNameplates: boolean = true;
  @State private gameNameplatesClan: boolean = false;
  @State private gameHookGuide: boolean = true;
  @State private gameOtherTeams: number = 1;
  @State private gameShowChat: boolean = true;
  @State private gameShowKillfeed: boolean = true;
  @State private gameHighDetail: boolean = true;
  @State private gameShowMotd: boolean = true;
  @State private gameShowScoreHud: boolean = false;
  @State private gameMainVolume: number = 30;
  @State private gameAmbientVolume: number = 100;
  @State private gameEffectsVolume: number = 100;
  @State private gameUiVolume: number = 100;
  @State private gameDragSmooth: number = 60;
  @State private gameDragSpeed: number = 100;
  @State private gamePanelOpacity: number = 70;
  @State private backend: string = 'GLES';
  @State private serverMode: string = '';
  @State private pinnedFiltersCsv: string = '';
  @State private tab: number = 0;
  @State private selectedTab: number = 0;
  @State private dest: string = '';
  @State private pendingReleaseJson: string = '';
  @State private importing: boolean = false;
  @State private profileWarning: string = '';
  @State private viewportWidth: number = 360;
  @State private viewportHeight: number = 800;
  private paths: NavPathStack = new NavPathStack();
  private tabsController: TabsController = new TabsController();
  private lobbyWindow?: window.Window;
  private windowSizeListener?: (size: window.Size) => void;
  private windowEventListener?: (event: window.WindowEventType) => void;
  private windowVisibilityListener?: (visible: boolean) => void;
  private displayChangeListener?: DisplayChangeListener;
  private store?: preferences.Preferences;
  private frameRateManual: boolean = false;
  private preferredFrameRate: number = 0;
  private launching: boolean = false;
  private pingPolling: boolean = false;
  private lastPingRevision: number = 0;
  private loadingProfiles: boolean = false;
  private profilePending: boolean = false;
  private active: boolean = false;
  private friendRefreshGeneration: number = 0;
  private lastViewKey: string = '';
  private friendPlayerController: FriendPlayerController = new FriendPlayerController();

  aboutToAppear(): void {
    this.active = true;
    this.friendPlayerController.bindHandlers({
      onSnapshot: (snapshot: FriendPlayerSearchSnapshot) => { this.friendSearchSnapshot = snapshot; },
      getFriends: () => this.friends,
      saveFriends: (friends: string[]) => this.saveFriends(friends),
      notify: (message: string) => this.notify(message),
      clearManualName: () => { this.name = ''; }
    });
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      this.store = preferences.getPreferencesSync(context, { name: 'lobby' });
      this.occupied = this.store.getSync('occupied', true) as boolean;
      const saved = this.store.getSync('friends', '') as string;
      this.friends = saved.length > 0 ? saved.split('\n') : [];
      const pins = this.store.getSync('pinnedFriends', '') as string;
      this.pinnedFriends = pins.length > 0 ? pins.split('\n') : [];
      this.pinnedFiltersCsv = this.store.getSync('pinnedFilters', '') as string;
      this.autoDemoRecord = this.store.getSync('autoDemo', true) as boolean;
      const savedAutoDemoMax = this.store.getSync('autoDemoMax', 20) as number;
      this.autoDemoMax = savedAutoDemoMax >= 0 && savedAutoDemoMax <= 1000 ? savedAutoDemoMax : 20;
      this.favoriteServers = parseBookmarks(this.store.getSync('favoriteServers', '[]') as string);
      this.recentServers = parseBookmarks(this.store.getSync('recentServers', '[]') as string);
      this.gameShowFps = this.store.getSync('gameFps', false) as boolean;
      this.gameNameplates = this.store.getSync('gameNameplates', true) as boolean;
      this.gameNameplatesClan = this.store.getSync('gameClan', false) as boolean;
      this.gameHookGuide = this.store.getSync('gameHookGuide', true) as boolean;
      const savedOtherTeams = this.store.getSync('gameOtherTeams', 1) as number;
      this.gameOtherTeams = savedOtherTeams >= 0 && savedOtherTeams <= 2 ? savedOtherTeams : 1;
      this.gameShowChat = this.store.getSync('gameChat', true) as boolean;
      this.gameShowKillfeed = this.store.getSync('gameKillFeed', true) as boolean;
      this.gameHighDetail = this.store.getSync('gameHighDetail', true) as boolean;
      this.gameShowMotd = this.store.getSync('gameMotd', true) as boolean; this.gameShowScoreHud = this.store.getSync('gameScoreHud', false) as boolean;
      const clampVolume = (value: number, fallback: number): number => value >= 0 && value <= 100 ? value : fallback;
      this.gameMainVolume = clampVolume(this.store.getSync('gameMainVol', 30) as number, 30);
      this.gameAmbientVolume = clampVolume(this.store.getSync('gameAmbientVol', 100) as number, 100);
      this.gameEffectsVolume = clampVolume(this.store.getSync('gameEffectsVol', 100) as number, 100);
      this.gameUiVolume = clampVolume(this.store.getSync('gameUiVol', 100) as number, 100);
      const savedDragSmooth = this.store.getSync('gameDragSmooth', 60) as number;
      this.gameDragSmooth = savedDragSmooth >= 0 && savedDragSmooth <= 100 ? savedDragSmooth : 60;
      const savedDragSpeed = this.store.getSync('gameDragSpeed', 100) as number;
      this.gameDragSpeed = savedDragSpeed >= 50 && savedDragSpeed <= 300 ? savedDragSpeed : 100;
      const savedPanelOpacity = this.store.getSync('gamePanelOpacity', 70) as number;
      this.gamePanelOpacity = savedPanelOpacity >= 30 && savedPanelOpacity <= 100 ? savedPanelOpacity : 70;
      const savedBackend = this.store.getSync('backend', 'GLES') as string;
      this.backend = savedBackend === 'Vulkan' ? 'Vulkan' : 'GLES';
      this.sortByPing = this.store.getSync('sortByPing', false) as boolean;
      this.populationSort = !this.sortByPing;
      this.autoSpectate = this.store.getSync('autoSpectate', true) as boolean;
      this.hideHud = this.store.getSync('hideHud', false) as boolean;
      this.vsync = this.store.getSync('vsync', false) as boolean;
      this.playerName = this.store.getSync('playerName', '') as string;
      this.playerClan = this.store.getSync('playerClan', '') as string;
      this.skinSource = this.store.getSync('skinSource', 0) as number;
      this.skinUrl = this.store.getSync('skinUrl', 'https://skins.ddnet.org/skin/') as string;
      const savedAppearance = this.store.getSync('appearance', 0) as number;
      this.appearance = savedAppearance === 1 || savedAppearance === 2 ? savedAppearance : 0;
      const savedAccent = this.store.getSync('accent', 0) as number;
      setAccentIndex(savedAccent >= 0 && savedAccent <= 4 ? savedAccent : 0);
      setUseMisans(this.store.getSync('useMisans', true) as boolean);
      setOledDark(this.store.getSync('oledDark', false) as boolean);
      const savedLanguage = this.store.getSync('language', 0) as number;
      const legacyLanguage = savedLanguage >= 0 && savedLanguage <= 5 ? savedLanguage : 0;
      const savedLanguageSel = this.store.getSync('languageFileSel', '') as string;
      const legacyFiles: string[] = ['system', 'languages/simplified_chinese.txt',
        'languages/traditional_chinese.txt', 'english', 'languages/japanese.txt', 'languages/korean.txt'];
      this.languageFileSel = savedLanguageSel === 'english' ? '' :
        (savedLanguageSel.length > 0 ? savedLanguageSel : legacyFiles[legacyLanguage]);
      this.languageOptions = loadGameLanguageOptions(context);
      this.friendProfiles = this.loadStoredProfiles(this.store.getSync('friendProfiles', '[]') as string);
      if (this.friendProfiles.length === 0) {
        this.friendProfiles = migrateLegacyHistory(this.store.getSync('friendLastSeen', '[]') as string);
        if (this.friendProfiles.length > 0) {
          void this.persistProfiles();
        }
      }
    } catch {
      this.notify('无法读取本地数据');
    }
    this.applyAppearance();
    if ((session.getAbiVersion() as number) !== 6) {
      this.notify('大厅与引擎版本不匹配，请更新应用');
      this.failed = true;
      hilog.error(0, 'DDNet', 'Spectator ABI version mismatch: %{public}d', session.getAbiVersion() as number);
      return;
    }
    try {
      const cacheDir = `${context.filesDir}/lobby-cache`;
      if (!fileIo.accessSync(cacheDir)) {
        fileIo.mkdirSync(cacheDir);
      }
      session.setCacheDir(cacheDir);
      session.setUserRoot(`${context.filesDir}/engine/user`);
      this.initializeSettings();
      const cached = loadCachedServers();
      if (cached !== undefined && !this.loaded) {
        this.communities = cached.communities;
        this.servers = cached.servers;
        this.loaded = true;
        this.refreshView();
      }
    } catch (error) {
      hilog.warn(0, 'DDNet', 'Could not init ping cache dir: %{public}s', String(error));
    }
    try {
      const screen = display.getDefaultDisplaySync();
      this.applyViewportSize(screen.width, screen.height);
    } catch (error) {
      hilog.warn(0, 'DDNet', 'Could not read lobby display size: %{public}s', String(error));
    }
    this.readFrameRatePreference();
    this.refreshFrameRateOptions();
    this.registerDisplayRefresh();
    this.registerWindowSize();
    this.refreshServers();
    this.promptStartupUpdate();
  }

  private promptStartupUpdate(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    promptLobbyStartupUpdate(context, (release: LobbyUpdateRelease) => {
      this.pendingReleaseJson = JSON.stringify({
        tag: release.tag, date: release.date, body: release.body, url: release.url, source: release.source
      });
      this.tabsController.changeIndex(4);
      this.dest = 'newRelease';
    });
  }

  onBackPress(): boolean {
    if (this.selectedTab !== 4 || this.dest.length === 0) { return false; }
    // 只改 dest；转场动画由 LobbySettingsPage 的 dest @Watch 统一触发。
    if (this.dest === 'changelog' || this.dest === 'newRelease' || this.dest === 'update') { this.dest = 'about'; return true; }
    if (this.viewportWidth >= 600) { return false; }
    this.dest = ''; return true;
  }

  aboutToDisappear(): void {
    this.active = false;
    this.stopFriendRefresh();
    this.friendPlayerController.cancel();
    this.unregisterDisplayRefresh();
    this.unregisterWindowSize();
  }

  onPageShow(): void {
    this.active = true;
    this.refreshFrameRateOptions();
    this.registerDisplayRefresh();
    this.updatePings();
    this.updateHistory();
    try {
      this.refreshDemos();
    } catch {
      this.notify('无法读取回放库');
    }
    if (this.tab === 1) {
      this.startFriendRefresh();
    } else if (!this.busy) {
      void this.refreshServers();
    }
    this.tryResumePendingGameRetry();
  }
  private tryResumePendingGameRetry(): void {
    if (this.store === undefined || this.launching) {
      return;
    }
    // Wait for the previous GameAbility process to finish tearing down, then
    // consume the pending retry only if no other launch started meanwhile.
    setTimeout(() => {
      if (this.store === undefined || this.launching) {
        return;
      }
      const parameters = takePendingGameRetry(this.store);
      if (parameters !== undefined) {
        void this.launchGameWithParameters(parameters);
      }
    }, 1500);
  }
  private async launchGameWithParameters(parameters: Record<string, Object>): Promise<void> {
    if (this.launching) {
      return;
    }
    this.launching = true;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      await startGameWithParameters(context, parameters);
      const server = typeof parameters['server'] === 'string' ? parameters['server'] as string : '';
      if (server.length > 0) {
        const live = this.findLiveServer(server);
        this.recordRecentServer(server, live?.name ?? '');
      }
    } catch (error) {
      this.notify('无法启动观战引擎');
    } finally {
      this.launching = false;
    }
  }
  onPageHide(): void {
    this.active = false;
    this.stopFriendRefresh();
    this.unregisterDisplayRefresh();
  }
  private readFrameRatePreference(): void {
    try {
      const saved = (this.store?.getSync('frameRate', 0) ?? 0) as number;
      if (Number.isInteger(saved) && saved >= 30 && saved <= 240) {
        this.frameRateManual = true;
        this.preferredFrameRate = saved;
      } else {
        this.frameRateManual = false;
        this.preferredFrameRate = 0;
      }
    } catch {
      this.frameRateManual = false;
      this.preferredFrameRate = 0;
    }
  }
  private refreshFrameRateOptions(): void {
    let current = 0;
    let rates: number[] = [];
    try {
      const screen = display.getDefaultDisplaySync();
      current = roundRefreshRate(screen.refreshRate);
      const supported = (screen.supportedRefreshRates ?? []) .map((rate: number): number => roundRefreshRate(rate)) .filter((rate: number): boolean => rate >= 30 && rate <= 240);
      rates = supported.length > 0 ? supported : [30, 60, 90, 120, 144, 165, 240];
      rates.push(30);
      rates = Array.from(new Set<number>(rates)).sort((a: number, b: number) => a - b);
    } catch (error) {
      rates = [30, 60, 90, 120, 144, 165, 240];
      hilog.warn(0, 'DDNet', 'Could not read display refresh rate: %{public}s', String(error));
    }
    this.currentRefreshRate = current >= 30 && current <= 240 ? current : 0;
    this.frameRates = rates;
    this.frameRate = resolveFrameRate(this.currentRefreshRate, rates, this.frameRateManual, this.preferredFrameRate);
    hilog.info(0, 'DDNet', 'Frame rate options: screen=%{public}d selected=%{public}d manual=%{public}d rates=%{public}s',
      this.currentRefreshRate, this.frameRate, this.frameRateManual ? 1 : 0, JSON.stringify(rates));
  }
  private registerDisplayRefresh(): void {
    this.unregisterDisplayRefresh();
    this.displayChangeListener = registerDisplayRefresh(() => {
      if (this.active) {
        this.refreshFrameRateOptions();
      }
    });
  }
  private unregisterDisplayRefresh(): void {
    unregisterDisplayRefresh(this.displayChangeListener);
    this.displayChangeListener = undefined;
  }
  private registerWindowSize(): void {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      window.getLastWindow(context).then((mainWindow: window.Window) => {
        if (!this.active) {
          return;
        }
        this.lobbyWindow = mainWindow;
        const rect = mainWindow.getWindowProperties().windowRect;
        this.applyViewportSize(rect.width, rect.height);
        this.windowSizeListener = (size: window.Size): void => {
          this.applyViewportSize(size.width, size.height);
        };
        mainWindow.on('windowSizeChange', this.windowSizeListener);
        this.windowEventListener = (event: window.WindowEventType): void => {
          if (event === window.WindowEventType.WINDOW_ACTIVE) {
            this.refreshFrameRateOptions();
          }
        };
        mainWindow.on('windowEvent', this.windowEventListener);
        this.windowVisibilityListener = (visible: boolean): void => {
          if (visible && this.active) {
            this.refreshFrameRateOptions();
          }
        };
        mainWindow.on('windowVisibilityChange', this.windowVisibilityListener);
      }).catch((error: Error) => {
        hilog.warn(0, 'DDNet', 'Could not observe lobby window size: %{public}s', String(error));
      });
    } catch (error) {
      hilog.warn(0, 'DDNet', 'Could not read lobby window size: %{public}s', String(error));
    }
  }
  private unregisterWindowSize(): void {
    try {
      if (this.lobbyWindow !== undefined && this.windowSizeListener !== undefined) {
        this.lobbyWindow.off('windowSizeChange', this.windowSizeListener);
      }
      if (this.lobbyWindow !== undefined && this.windowEventListener !== undefined) {
        this.lobbyWindow.off('windowEvent', this.windowEventListener);
      }
      if (this.lobbyWindow !== undefined && this.windowVisibilityListener !== undefined) {
        this.lobbyWindow.off('windowVisibilityChange', this.windowVisibilityListener);
      }
    } catch (error) {
      hilog.warn(0, 'DDNet', 'Could not stop observing lobby window size: %{public}s', String(error));
    }
    this.windowSizeListener = undefined;
    this.windowEventListener = undefined;
    this.windowVisibilityListener = undefined;
    this.lobbyWindow = undefined;
  }
  private applyViewportSize(widthPx: number, heightPx: number): void {
    const width = this.getUIContext().px2vp(widthPx);
    const height = this.getUIContext().px2vp(heightPx);
    if (Number.isFinite(width) && width > 0) {
      this.viewportWidth = width;
    }
    if (Number.isFinite(height) && height > 0) {
      this.viewportHeight = height;
    }
  }
  private isLandscape(): boolean { return this.viewportWidth > this.viewportHeight; }
  private isExpanded(): boolean {
    // 竖屏一律底部浮动页签；横屏且宽>=600vp 才走左侧栏（见 EntryAbility 方向跟随桌面）。
    return this.isLandscape() && this.viewportWidth >= 600;
  }
  // 设置以 ABI 快照为运行时真值；preferences 只做持久化镜像（与 Android/iOS 同模式）。
  private applySettingsToAbi(): boolean {
    try {
      return (session.settingsApply(buildSettingsSnapshot({
        frameRate: this.frameRate, autoSpectate: this.autoSpectate, hideHud: this.hideHud, vsync: this.vsync,
        skinSource: this.skinSource, playerName: fitGameUtf8(this.playerName, 15), playerClan: fitGameUtf8(this.playerClan, 11),
        skinUrl: this.skinUrl, languageFile: resolveLanguageFile(this.languageFileSel), backend: this.backend,
        showFps: this.gameShowFps, nameplates: this.gameNameplates, nameplatesClan: this.gameNameplatesClan,
        showGuide: this.gameHookGuide, showOthers: this.gameOtherTeams, showChat: this.gameShowChat,
        showKillfeed: this.gameShowKillfeed, highDetail: this.gameHighDetail, showMotd: this.gameShowMotd,
        showHudScore: this.gameShowScoreHud, autoDemoRecord: this.autoDemoRecord, autoDemoMax: this.autoDemoMax,
        sndVolume: this.gameMainVolume, sndVolumeAmbient: this.gameAmbientVolume,
        sndVolumeEffect: this.gameEffectsVolume, sndVolumeUi: this.gameUiVolume
      })) as number) === 0;
    } catch {
      return false;
    }
  }
  private initializeSettings(): void {
    if (!this.settingsInitialized) {
      this.settingsInitialized = this.applySettingsToAbi();
    }
  }
  private syncSettings(): void {
    this.settingsInitialized = this.applySettingsToAbi();
  }
  private isCompact(): boolean { return this.viewportWidth < 600; }
  private contentPadding(): number {
    if (this.isExpanded()) {
      return 32;
    }
    return this.isCompact() ? 16 : 24;
  }
  private pageTopPadding(): number { return this.viewportHeight < 600 ? 4 : 8; }

  private serverColumns(): string {
    if (this.viewportWidth >= 1200) {
      return 'repeat(3, 1fr)';
    }
    return this.viewportWidth >= 600 ? 'repeat(2, 1fr)' : '1fr';
  }

  private pinnedKeysList(): string[] {
    return this.pinnedFiltersCsv.split('\n').map((key: string) => key.trim()).filter((key: string) => key.length > 0);
  }

  private togglePinnedFilter(key: string): void {
    const next = this.pinnedKeysList();
    const index = next.indexOf(key);
    if (index >= 0) {
      next.splice(index, 1);
    } else {
      next.push(key);
    }
    this.pinnedFiltersCsv = next.join('\n');
    this.store?.putSync('pinnedFilters', this.pinnedFiltersCsv);
  }

  private toggleCountryCodes(codesCsv: string): void {
    const codes = codesCsv.split(',').map((code: string) => code.trim()).filter((code: string) => code.length > 0);
    const current = new Set<string>(this.serverCountry.split(',').map((code: string) => code.trim()).filter((code: string) => code.length > 0));
    if (codes.every((code: string) => current.has(code))) {
      codes.forEach((code: string) => current.delete(code));
    } else {
      codes.forEach((code: string) => current.add(code));
    }
    this.serverCountry = Array.from(current).sort().join(',');
    this.refreshView();
  }

  private toggleModeType(type: string): void {
    const current = new Set<string>(this.serverMode.split(',').map((mode: string) => mode.trim()).filter((mode: string) => mode.length > 0));
    if (current.has(type)) {
      current.delete(type);
    } else {
      current.add(type);
    }
    this.serverMode = Array.from(current).join(',');
    this.refreshView();
  }

  private handlePinnedChip(key: string): void {
    if (key.startsWith('community:')) {
      const id = key.substring('community:'.length);
      const index = this.communities.findIndex((community: LobbyCommunity) => community.id === id);
      this.communityIndex = this.communityIndex === index + 1 ? 0 : index + 1;
      this.refreshView();
    } else if (key.startsWith('country:')) {
      this.toggleCountryCodes(key.substring('country:'.length));
    } else if (key.startsWith('mode:')) {
      this.toggleModeType(key.substring('mode:'.length));
    }
  }

  private pinnedChips(): PinnedChip[] {
    const chips: PinnedChip[] = [];
    const countrySelected = new Set<string>(this.serverCountry.split(',').map((code: string) => code.trim()).filter((code: string) => code.length > 0));
    const modeSelected = new Set<string>(this.serverMode.split(',').map((mode: string) => mode.trim()).filter((mode: string) => mode.length > 0));
    for (const key of this.pinnedKeysList()) {
      if (key.startsWith('community:')) {
        const id = key.substring('community:'.length);
        const community = this.communities.find((item: LobbyCommunity) => item.id === id);
        if (community !== undefined) {
          chips.push({ key, label: community.name, selected: this.communityIndex === this.communities.indexOf(community) + 1 });
        }
      } else if (key.startsWith('country:')) {
        const codes = key.substring('country:'.length);
        const label = this.countryOptions.find((option: CountryFilterOption) => option.codes === codes)?.label ?? codes;
        chips.push({ key, label, selected: codes.split(',').every((code: string) => countrySelected.has(code.trim())) });
      } else if (key.startsWith('mode:')) {
        const type = key.substring('mode:'.length);
        chips.push({ key, label: type, selected: modeSelected.has(type) });
      }
    }
    return chips;
  }

  private currentTitle(): string {
    return ['服务器', '好友', '回放', '管理', '设置'][this.selectedTab] ?? '大厅';
  }

  @Builder
  private tabBarItem(index: number, title: string, symbol: Resource) {
    LobbyTabBarItem({
      index: index,
      title: title,
      symbol: symbol,
      selected: this.selectedTab === index
    })
  }

  @Builder
  private floatingTabBar() {
    LobbyTabBar({
      selectedTab: this.selectedTab,
      onSelect: (index: number) => {
        this.tabsController.changeIndex(index);
      }
    })
  }

  @Builder
  private tabContents() {
    TabContent() { this.serverPage() }
      .tabBar(this.tabBarItem(0, '服务器', $r('app.media.ph_list_bullets')))
    TabContent() { this.friendPage() }
      .tabBar(this.tabBarItem(1, '好友', $r('app.media.ph_users')))
    TabContent() { this.demoPage() }
      .tabBar(this.tabBarItem(2, '回放', $r('app.media.ph_play_circle')))
    TabContent() { this.adminPage() }
      .tabBar(this.tabBarItem(3, '管理', $r('app.media.ph_wrench')))
    TabContent() { this.settingsPage() }
      .tabBar(this.tabBarItem(4, '设置', $r('app.media.ph_gear_six')))
  }

  private selectTab(index: number): void {
    this.tab = index;
    this.selectedTab = index;
    this.updatePings();
    this.updateHistory();
    if (index === 2) {
      try {
        this.refreshDemos();
      } catch {
        this.notify('无法读取回放库');
      }
    }
    if (index === 1) {
      this.startFriendRefresh();
    } else {
      this.stopFriendRefresh();
    }
  }

  private startFriendRefresh(): void {
    const generation = ++this.friendRefreshGeneration;
    if (!this.busy) {
      void this.refreshServers();
    }
    void (async () => {
      let nextAt = Date.now() + 60000;
      while (this.active && this.tab === 1 && generation === this.friendRefreshGeneration) {
        const wait = nextAt - Date.now();
        if (wait > 0) {
          await new Promise<void>((resolve: () => void) => setTimeout(resolve, wait));
        }
        if (!this.active || this.tab !== 1 || generation !== this.friendRefreshGeneration) {
          break;
        }
        nextAt += 60000;
        if (nextAt < Date.now()) {
          nextAt = Date.now() + 60000;
        }
        if (!this.busy) {
          void this.refreshServers();
        }
      }
    })();
  }

  private stopFriendRefresh(): void {
    this.friendRefreshGeneration++;
  }

  private async refreshServers(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const selected = this.communities[this.communityIndex - 1]?.id;
      const directory = await loadServers();
      this.communities = directory.communities;
      this.communityIndex = this.communities.findIndex((item: LobbyCommunity) => item.id === selected) + 1;
      this.servers = directory.servers;
      this.loaded = true;
      this.refreshView();
      this.failed = false;
    } catch {
      this.failed = true;
    } finally {
      this.busy = false;
    }
    this.updatePings();
    this.updateHistory();
  }

  private refreshView(): void {
    const generation = ++this.viewGeneration;
    const selected = this.communities[this.communityIndex - 1]?.id ?? '';
    const lastSeen = new Map<string, string>();
    for (const profile of this.friendProfiles) {
      if (profile.lastSeen.length > 0) {
        lastSeen.set(profile.name.toLowerCase(), profile.lastSeen);
      }
    }
    const friendFilter = this.friendPresence === 1 ? 'online' : this.friendPresence === 2 ? 'offline' : 'all';
    replaceFriends(this.friends, this.pinnedFriends);
    const queryJson: string = buildLobbyQueryJson({
      serverSearch: this.query,
      serverCommunity: selected,
      serverCountry: this.serverCountry,
      serverMode: this.serverMode,
      onlyNonEmpty: this.occupied,
      includeClients: false,
      serverSort: this.populationSort ? 'population_latency' : this.sortByPing ? 'ping' : 'players',
      serverReverse: this.reverseSort,
      friendSearch: this.friendQuery,
      friendFilter,
      presenceKnown: this.loaded,
      friendLastSeen: lastSeen
    });
    const status = session.setLobbyQuery(queryJson) as number;
    if (status !== 0 || generation !== this.viewGeneration) {
      return;
    }
    try {
      const raw: string = session.lobbyView() as string;
      const header = /^\{"revision":(\d+),"loading":(true|false)/.exec(raw);
      const rev = session.lobbyRevision() as LobbyRevisionValue;
      const viewKey = header !== null ? `${header[1]}|${rev.pingRevision}|${queryJson}|${this.friends.join('\n')}|${this.pinnedFriends.join('\n')}` : '';
      if (viewKey.length > 0 && viewKey === this.lastViewKey) {
        return;
      }
      const view: LobbyView = parseLobbyView(raw);
      if (viewKey.length > 0) {
        this.lastViewKey = viewKey;
      }
      this.displayedServers = view.servers;
      this.friendGroups = view.friendGroups;
      this.countryOptions = view.countryOptions;
      this.modeOptions = view.modeOptions;
      const addresses = new Map<string, string[]>();
      for (const group of view.friendGroups) {
        for (const friend of group.friends) {
          const list: string[] = [];
          for (const entry of friend.servers) {
            list.push(entry.address);
          }
          addresses.set(friend.name.toLowerCase(), list);
        }
      }
      this.friendServerAddresses = addresses;
    } catch {
      // 视图解析失败时保留上次结果，与服务器刷新失败策略一致。
    }
  }

  private updatePings(): void {
    const friendServers = new Set<string>();
    this.friendServerAddresses.forEach((addresses: string[]) => {
      addresses.forEach((address: string) => friendServers.add(address));
    });
    const targets = this.tab === 0 ? this.displayedServers.slice(0, 80).map((s: LobbyServer) => s.pingAddress) :
      this.servers.filter((server: LobbyServer) => friendServers.has(server.pingAddress)).map((s: LobbyServer) => s.pingAddress);
    if (targets.length > 0) {
      session.setPingTargets(Array.from(new Set<string>(targets)));
    }
    if (!this.pingPolling && this.active) {
      void this.pollLobbyPings();
    }
  }

  private async pollLobbyPings(): Promise<void> {
    this.pingPolling = true;
    try {
      while (this.active && (this.tab === 0 || this.tab === 1)) {
        const rev = session.lobbyRevision() as LobbyRevisionValue;
        if (rev.pingRevision !== this.lastPingRevision) {
          this.lastPingRevision = rev.pingRevision;
          this.refreshView();
        }
        await new Promise<void>((resolve) => setTimeout(resolve, 450));
      }
    } finally {
      this.pingPolling = false;
    }
  }

  private async storeSetting(key: string, value: boolean | number): Promise<void> {
    try {
      this.store?.putSync(key, value);
      await this.store?.flush();
      this.syncSettings();
    } catch {
      this.notify('无法保存设置');
    }
  }

  private async storeStringSetting(key: string, value: string): Promise<void> {
    try {
      this.store?.putSync(key, value);
      await this.store?.flush();
      this.syncSettings();
    } catch {
      this.notify('无法保存设置');
    }
  }

  private storeSettingValue(key: string, value: boolean | number | string): void {
    if (typeof value === 'string') {
      void this.storeStringSetting(key, value);
    } else {
      void this.storeSetting(key, value);
    }
  }

  private applyAppearance(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const modes = [ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET,
      ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT, ConfigurationConstant.ColorMode.COLOR_MODE_DARK];
    const mode = modes[this.appearance] ?? modes[0];
    try {
      // API 18+ 用 UIAbility 级 setColorMode（优先级高于应用级）；低版本回退应用级。
      let applied = false;
      try {
        context.setColorMode(mode);
        applied = true;
      } catch {
        applied = false;
      }
      if (!applied) {
        context.getApplicationContext().setColorMode(mode);
      }
    } catch {
      this.notify('无法切换主题');
    }
  }

  private loadStoredProfiles(raw: string): FriendProfile[] {
    try {
      return parseStoredProfiles(raw);
    } catch {
      this.notify('无法读取好友资料缓存');
      return [];
    }
  }

  private async persistProfiles(): Promise<void> {
    try {
      this.store?.putSync('friendProfiles', JSON.stringify(this.friendProfiles));
      await this.store?.flush();
    } catch {
      this.notify('无法保存好友资料');
    }
  }

  private retryProfiles(): void {
    this.profileWarning = '';
    this.friendProfiles = this.friendProfiles.map((profile: FriendProfile): FriendProfile => ({
      name: profile.name,
      lastSeen: profile.lastSeen,
      skinName: profile.skinName,
      clan: profile.clan,
      country: profile.country,
      colorBody: profile.colorBody,
      colorFeet: profile.colorFeet,
      fetchedAt: 0
    }));
    this.updateHistory();
  }

  private updateHistory(): void {
    this.profilePending = true;
    if (!this.loadingProfiles && this.active && this.tab === 1) {
      void this.refreshProfiles();
    }
  }

  private async refreshProfiles(): Promise<void> {
    if (this.loadingProfiles) {
      this.profilePending = true;
      return;
    }
    this.loadingProfiles = true;
    try {
      while (this.active && this.tab === 1 && this.profilePending) {
        this.profilePending = false;
        const profiles = new Map<string, FriendProfile>();
        this.friendProfiles.forEach((profile: FriendProfile) => {
          profiles.set(profile.name.toLowerCase(), profile);
        });
        const now = Date.now();
        const pending = this.friends.filter((friend: string) => {
          const profile = profiles.get(friend.toLowerCase());
          return profile === undefined || now - profile.fetchedAt > PROFILE_TTL_MS;
        });
        let failures = 0;
        for (let index = 0; index < pending.length && this.active && this.tab === 1 &&
          !this.profilePending; index += 4) {
          const names = pending.slice(index, index + 4);
          const results = await Promise.all(names.map((friend: string) => loadFriendProfile(friend)));
          if (!this.active) {
            this.profilePending = true;
            break;
          }
          results.forEach((result, offset: number) => {
            const friend = names[offset];
            const key = friend.toLowerCase();
            const previous = profiles.get(key);
            if (result.ok && result.profile !== undefined) {
              profiles.set(key, {
                name: result.profile.name,
                lastSeen: result.profile.lastSeen || previous?.lastSeen || '',
                skinName: result.profile.skinName || previous?.skinName || '',
                clan: result.profile.clan || previous?.clan || '',
                country: result.profile.country >= 0 ? result.profile.country : (previous?.country ?? -1),
                colorBody: result.profile.colorBody ?? previous?.colorBody,
                colorFeet: result.profile.colorFeet ?? previous?.colorFeet,
                fetchedAt: result.profile.fetchedAt
              });
              return;
            }
            failures++;
            profiles.set(key, {
              name: previous?.name ?? friend,
              lastSeen: previous?.lastSeen ?? '',
              skinName: previous?.skinName ?? '',
              clan: previous?.clan ?? '',
              country: previous?.country ?? -1,
              colorBody: previous?.colorBody,
              colorFeet: previous?.colorFeet,
              fetchedAt: Date.now() - PROFILE_TTL_MS + PROFILE_RETRY_MS
            });
          });
          this.friendProfiles = Array.from(profiles.values()).filter((profile: FriendProfile) =>
            this.friends.some((friend: string) => friend.toLowerCase() === profile.name.toLowerCase()));
          await this.persistProfiles();
          this.refreshView();
        }
        this.profileWarning = failures > 0 ?
          '部分好友资料获取失败，暂时使用缓存或默认皮肤。' : '';
      }
    } catch {
      this.notify('无法保存好友资料');
    } finally {
      this.loadingProfiles = false;
    }
  }

  private notify(message: string): void {
    this.getUIContext().getPromptAction().showToast({ message });
  }

  private async saveFriends(friends: string[]): Promise<void> {
    this.friends = friends;
    this.updatePings();
    this.updateHistory();
    this.pinnedFriends = this.pinnedFriends.filter((name: string) => friends.includes(name));
    this.refreshView();
    try {
      this.store?.putSync('friends', friends.join('\n'));
      this.store?.putSync('pinnedFriends', this.pinnedFriends.join('\n'));
      await this.store?.flush();
    } catch {
      this.notify('无法保存好友');
    }
  }

  private async toggleFriendPin(friend: string): Promise<void> {
    this.pinnedFriends = this.pinnedFriends.includes(friend)
      ? this.pinnedFriends.filter((name: string) => name !== friend)
      : [...this.pinnedFriends, friend];
    this.refreshView();
    try {
      this.store?.putSync('pinnedFriends', this.pinnedFriends.join('\n'));
      await this.store?.flush();
    } catch {
      this.notify('无法保存置顶状态');
    }
  }

  private async setOccupied(value: boolean): Promise<void> {
    this.occupied = value;
    this.updatePings();
    this.refreshView();
    try {
      this.store?.putSync('occupied', value);
      await this.store?.flush();
    } catch {
      this.notify('无法保存设置');
    }
  }

  private demoDirectory(): string {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    return demoDirectoryFor(context);
  }

  private refreshDemos(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const collections = collectDemos(context);
    this.recordings = collections.recordings;
    this.automaticDemos = collections.automatic;
    this.replayDemos = collections.replays;
  }

  private async exportDemo(paths: string[]): Promise<void> {
    if (this.importing) {
      return;
    }
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await exportDemoFiles(context, paths, (message: string) => this.notify(message),
      (busy: boolean) => {
        this.importing = busy;
      });
  }

  private async importDemo(): Promise<void> {
    if (this.importing) {
      return;
    }
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await importDemoFiles(context, (message: string) => this.notify(message),
      (busy: boolean) => {
        this.importing = busy;
      }, () => this.refreshDemos());
  }

  @Builder
  private destination(name: string, parameter: Object) {
    NavDestination() {
      if (name === 'admin') {
        RconAdmin({ initialAddress: parameter as string })
      } else {
        Column() {
          Text('未找到页面').fontSize(15).fontColor($r('sys.color.ohos_id_color_text_secondary'))
        }
        .width('100%') .height('100%') .justifyContent(FlexAlign.Center)
      }
    }
    .title(name === 'admin' ? 'RCON 管理' : '服务器详情') .backgroundColor(this.rootBackground())
  }

  private persistBookmarks(key: string, bookmarks: ServerBookmark[]): void {
    try {
      this.store?.putSync(key, JSON.stringify(bookmarks));
      void this.store?.flush();
    } catch {
      this.notify('无法保存服务器收藏');
    }
  }

  private toggleFavoriteServer(server: LobbyServer): void {
    const key = bookmarkKey(server.pingAddress);
    const index = this.favoriteServers.findIndex((bookmark: ServerBookmark) => bookmarkKey(bookmark.address) === key);
    if (index >= 0) this.favoriteServers.splice(index, 1);
    else this.favoriteServers.push({ address: normalizeServerAddress(server.pingAddress) ?? server.pingAddress, name: server.name });
    this.favoriteServers = this.favoriteServers.slice();
    this.persistBookmarks('favoriteServers', this.favoriteServers);
  }

  private recordRecentServer(address: string, name: string): void {
    const normalized = normalizeServerAddress(address);
    if (normalized === null) return;
    const key = bookmarkKey(normalized);
    const bookmark: ServerBookmark = { address: normalized, name: name.length > 0 ? name : normalized };
    this.recentServers = [bookmark,
      ...this.recentServers.filter((item: ServerBookmark) => bookmarkKey(item.address) !== key)].slice(0, 30);
    this.persistBookmarks('recentServers', this.recentServers);
  }

  private findLiveServer(address: string): LobbyServer | undefined {
    return this.servers.find((server: LobbyServer) => bookmarkKey(server.pingAddress) === bookmarkKey(address));
  }

  private manualConnect(input: string): void {
    const address = normalizeServerAddress(input);
    if (address === null) {
      this.notify('地址格式不正确，需要 IP:Port 或 tw-0.6+udp://IP:Port');
      return;
    }
    const live = this.findLiveServer(address);
    this.recordRecentServer(address, live?.name ?? '');
    void this.launchGame(address, '', '');
  }

  private joinServer(address: string, followName: string = ''): void {
    const live = this.findLiveServer(address);
    this.recordRecentServer(address, live?.name ?? '');
    void this.launchGame(address, followName, '');
  }

  private gameOptionsWire(): number[] {
    const on = (value: boolean): number => value ? 1 : 0;
    return [1,
      1, on(this.gameShowFps),
      2, on(this.gameNameplates),
      3, on(this.gameNameplatesClan),
      4, on(this.gameHookGuide),
      5, this.gameOtherTeams,
      6, on(this.gameShowChat),
      7, on(this.gameShowKillfeed),
      8, on(this.gameHighDetail),
      11, this.gameMainVolume,
      12, this.gameAmbientVolume,
      13, this.gameEffectsVolume,
      14, this.gameUiVolume,
      15, on(this.gameShowMotd),
      17, this.gameDragSmooth,
      18, this.gameDragSpeed,
      19, this.gamePanelOpacity, 20, on(this.gameShowScoreHud)];
  }

  private async launchGame(server: string, followName: string, demo: string,
    rconLivePort: number = 0, rconLiveToken: string = ''): Promise<void> {
    if (this.launching) {
      return;
    }
    this.launching = true;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      const want: Want = {
        bundleName: context.abilityInfo.bundleName,
        abilityName: 'GameAbility',
        parameters: { server, followName, demo, frameRate: this.frameRate, autoSpectate: this.autoSpectate,
          hideHud: this.hideHud, vsync: this.vsync, playerName: fitGameUtf8(this.playerName, 15), playerClan: fitGameUtf8(this.playerClan, 11),
          accent: accentSelectedIndex(), useMisans: AppStorage.get<boolean>('lobbyUseMisans') ?? true,
          appearance: this.appearance,
          skinSource: this.skinSource, skinUrl: this.skinUrl, languageFile: resolveLanguageFile(this.languageFileSel),
          autoDemo: this.autoDemoRecord, autoDemoMax: this.autoDemoMax,
          rconLivePort: rconLivePort, rconLiveToken: rconLiveToken, backend: this.backend,
          gameOptions: this.gameOptionsWire() }
      };
      await context.startAbility(want);
      if (server.length > 0) {
        const live = this.findLiveServer(server);
        this.recordRecentServer(server, live?.name ?? '');
      }
    } catch {
      this.notify('无法启动观战引擎');
    } finally {
      this.launching = false;
    }
  }

  @Builder
  private serverPage() {
    LobbyServerPage({
      query: $query,
      occupied: $occupied,
      communityIndex: $communityIndex,
      sortByPing: $sortByPing,
      servers: this.displayedServers,
      communities: this.communities,
      busy: this.busy,
      failed: this.failed,
      loaded: this.loaded,
      columnsTemplate: this.serverColumns(),
      pinnedChips: this.pinnedChips(),
      countryOptions: this.countryOptions,
      modeOptions: this.modeOptions,
      selectedCountry: this.serverCountry,
      selectedMode: this.serverMode,
      contentPadding: this.contentPadding(),
      contentMaxWidth: this.isExpanded() ? 10000 : TOKEN_CONTENT_MAX_WIDTH,
      pageTopPadding: this.pageTopPadding(),
      populationSort: this.populationSort,
      reverseSort: this.reverseSort,
      favorites: this.favoriteServers,
      recent: this.recentServers,
      shortcut: this.serverShortcut,
      allServers: this.servers,
      onRefresh: () => {
        void this.refreshServers();
      },
      onQueryChanged: () => {
        this.updatePings();
        this.refreshView();
      },
      onOccupiedChanged: (value: boolean) => {
        void this.setOccupied(value);
      },
      onCommunitySelected: (index: number) => {
        this.communityIndex = index;
        this.updatePings();
        this.refreshView();
      },
      onSortChanged: (value: boolean) => {
        this.sortByPing = value;
        this.populationSort = false;
        this.reverseSort = false;
        void this.storeSetting('sortByPing', value);
        this.refreshView();
      },
      onSortSelected: (mode: string, reverse: boolean) => {
        this.populationSort = mode === 'population_latency';
        this.sortByPing = mode === 'ping';
        this.reverseSort = mode !== 'players' && reverse;
        void this.storeSetting('sortByPing', this.sortByPing);
        this.serverShortcut = '';
        this.refreshView();
      },
      onPinnedChip: (key: string) => {
        this.handlePinnedChip(key);
      },
      onCountryChanged: (csv: string) => {
        this.serverCountry = csv;
        this.refreshView();
      },
      onModeChanged: (csv: string) => {
        this.serverMode = csv;
        this.refreshView();
      },
      onTogglePin: (key: string) => {
        this.togglePinnedFilter(key);
      },
      onOpen: (server: LobbyServer) => {
        this.joinServer(server.address);
      },
      onToggleFavorite: (server: LobbyServer) => {
        this.toggleFavoriteServer(server);
      },
      onShortcutChanged: (shortcut: string) => {
        this.serverShortcut = shortcut;
      },
      onManualConnect: (address: string) => {
        this.manualConnect(address);
      }
    })
  }

  private async importFriends(): Promise<void> {
    if (this.importing) {
      return;
    }
    this.importing = true;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      const selection = await new picker.DocumentViewPicker(context).select(options);
      if (selection.length === 0) {
        return;
      }
      const file = await fileIo.open(selection[0], fileIo.OpenMode.READ_ONLY);
      try {
        const size = (await fileIo.stat(file.fd)).size;
        if (size > 4 * 1024 * 1024) {
          throw new Error('CFG exceeds size limit');
        }
        const data = new Uint8Array(size);
        let offset = 0;
        while (offset < size) {
          const chunk = new ArrayBuffer(Math.min(8192, size - offset));
          const count = await fileIo.read(file.fd, chunk, { offset, length: chunk.byteLength });
          if (count <= 0) {
            throw new Error('Incomplete CFG');
          }
          data.set(new Uint8Array(chunk, 0, count), offset);
          offset += count;
        }
        const text = util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(data);
        const friends = this.friends.slice();
        const seen = new Set<string>(friends.map((name: string) => name.toLowerCase()));
        for (const line of text.replace(/^\uFEFF/, '').split(/\r\n|\n|\r/)) {
          const match = /^[ \t]*add_friend[ \t]+("(?:\\.|[^"\\])*"|[^\s"#;]+)(?=[ \t#]|$)/.exec(line);
          if (!match) {
            continue;
          }
          const token = match[1];
          const name = token.startsWith('"') ? token.slice(1, -1).replace(/\\(["\\])/g, '$1') : token;
          const key = name.toLowerCase();
          if (name.length > 0 && !seen.has(key)) {
            seen.add(key);
            friends.push(name);
          }
        }
        const added = friends.length - this.friends.length;
        await this.saveFriends(friends);
        this.notify(`已导入 ${added} 位好友`);
      } finally {
        await fileIo.close(file);
      }
    } catch {
      this.notify('无法读取好友配置，请选择 4 MiB 以内的 UTF-8 CFG 文件');
    } finally {
      this.importing = false;
    }
  }

  @Builder
  private friendPage() {
    LobbyFriendPage({
      friendQuery: $friendQuery,
      name: $name,
      friendPresence: $friendPresence,
      importing: this.importing,
      loaded: this.loaded,
      refreshing: this.busy,
      friends: this.friends,
      friendGroups: this.friendGroups,
      friendProfiles: this.friendProfiles,
      servers: this.servers,
      profileWarning: this.profileWarning,
      searchSnapshot: this.friendSearchSnapshot,
      contentPadding: this.contentPadding(),
      contentMaxWidth: this.isExpanded() ? 10000 : TOKEN_CONTENT_MAX_WIDTH,
      onQueryChanged: () => {
        this.refreshView();
        this.friendPlayerController.schedule(this.friendQuery);
      },
      onPresenceChanged: () => {
        this.refreshView();
      },
      onAddFriend: () => {
        void this.friendPlayerController.addByName(this.name, true);
      },
      onImportFriends: () => {
        void this.importFriends();
      },
      onClearFriends: () => {
        confirmClearFriends(this.friends.length, () => {
          void this.saveFriends([]);
        });
      },
      onRefresh: () => {
        void this.refreshServers();
      },
      onRetryProfiles: () => {
        this.retryProfiles();
      },
      onJoin: (address: string, followName: string) => {
        this.joinServer(address, followName);
      },
      onTogglePin: (name: string) => {
        void this.toggleFriendPin(name);
      },
      onRemoveFriend: (name: string) => {
        void this.saveFriends(this.friends.filter((item: string) => item !== name));
      },
      onAddPlayer: (name: string) => {
        void this.friendPlayerController.addDirect(name);
      },
      onFollowPlayer: (address: string, followName: string) => {
        this.joinServer(address, followName);
      },
      onRetryPlayerSearch: () => {
        this.friendPlayerController.retry(this.friendQuery);
      },
      onCopyPlayerName: (name: string) => {
        void this.friendPlayerController.copyPlayerName(name);
      }
    })
  }

  @Builder
  private adminPage() {
    RconAdmin({
      initialAddress: '',
      showViewLive: true,
      onViewLive: (address: string, port: number, token: string) => {
        void this.launchGame(address, '', '', port, token);
      }
    })
  }

  @Builder
  private demoPage() {
    LobbyDemoPage({
      recordings: this.recordings,
      automaticDemos: this.automaticDemos,
      replayDemos: this.replayDemos,
      importing: this.importing,
      contentPadding: this.contentPadding(),
      contentMaxWidth: this.isExpanded() ? 10000 : TOKEN_CONTENT_MAX_WIDTH,
      onImport: () => {
        void this.importDemo();
      },
      onExport: (demos: string[]) => {
        void this.exportDemo(demos);
      },
      onDelete: (demos: string[]) => {
        confirmDeleteDemos(demos, () => {
          this.refreshDemos();
        }, (message: string) => {
          this.notify(message);
        });
      },
      onClearAuto: () => {
        confirmClearAutoDemos(this.automaticDemos, () => {
          this.refreshDemos();
        }, (message: string) => {
          this.notify(message);
        });
      },
      onPlay: (demo: string) => {
        void this.launchGame('', '', demo);
      }
    })
  }

  @Builder
  private settingsPage() {
    LobbySettingsPage({
      dest: $dest,
      pendingReleaseJson: $pendingReleaseJson,
      appearance: $appearance,
      languageFileSel: $languageFileSel,
      languages: this.languageOptions,
      languageLabel: languageLabelFor(this.languageOptions, this.languageFileSel),
      skinSource: $skinSource,
      skinUrl: $skinUrl,
      playerName: $playerName,
      playerClan: $playerClan,
      frameRate: $frameRate,
      autoSpectate: $autoSpectate,
      hideHud: $hideHud,
      vsync: $vsync,
      autoDemoRecord: $autoDemoRecord,
      autoDemoMax: $autoDemoMax,
      gameShowFps: $gameShowFps,
      gameNameplates: $gameNameplates,
      gameNameplatesClan: $gameNameplatesClan,
      gameHookGuide: $gameHookGuide,
      gameOtherTeams: $gameOtherTeams,
      gameShowChat: $gameShowChat,
      gameShowKillfeed: $gameShowKillfeed,
      gameHighDetail: $gameHighDetail,
      gameShowMotd: $gameShowMotd, gameShowScoreHud: $gameShowScoreHud,
      gameMainVolume: $gameMainVolume,
      gameAmbientVolume: $gameAmbientVolume,
      gameEffectsVolume: $gameEffectsVolume,
      gameUiVolume: $gameUiVolume,
      gameDragSmooth: $gameDragSmooth,
      gameDragSpeed: $gameDragSpeed,
      gamePanelOpacity: $gamePanelOpacity,
      backend: $backend,
      frameRates: this.frameRates,
      currentRefreshRate: this.currentRefreshRate,
      contentPadding: this.contentPadding(),
      contentMaxWidth: this.isExpanded() ? 10000 : TOKEN_CONTENT_MAX_WIDTH,
      isWide: this.viewportWidth >= 600, paneWidth: Math.min(470, Math.max(320, Math.round(this.viewportWidth * 0.36))),
      onBackPressHandled: () => {
      },
      onSettingChanged: (key: string, value: boolean | number | string) => {
        this.storeSettingValue(key, value);
      },
      onAppearanceChanged: () => {
        this.applyAppearance();
      },
      onFrameRateSelected: (index: number) => {
        this.frameRateManual = true;
        this.preferredFrameRate = this.frameRates[index];
        this.frameRate = this.preferredFrameRate;
        void this.storeSetting('frameRate', this.preferredFrameRate);
      }
    })
  }

  build() {
    Navigation(this.paths) {
      if (this.isExpanded()) {
        Tabs({
          barPosition: BarPosition.Start,
          index: this.tab,
          controller: this.tabsController
        }) {
          this.tabContents()
        }
        .barMode(BarMode.Fixed) .vertical(true) .barWidth(116) .scrollable(false) .animationDuration(180) .width('100%') .height('100%') .backgroundColor(this.rootBackground()) .onAnimationStart((index: number, targetIndex: number) => {
          if (index !== targetIndex) {
            this.selectedTab = targetIndex;
          }
        }) .onChange((index: number) => { this.selectTab(index); })
      } else {
        Stack({ alignContent: Alignment.Bottom }) {
          Tabs({
            barPosition: BarPosition.End,
            index: this.tab,
            controller: this.tabsController
          }) {
            this.tabContents()
          }
          .barMode(BarMode.Fixed) .barHeight(0) .scrollable(false) .animationDuration(180) .width('100%') .height('100%') .padding({ bottom: 80 }) .backgroundColor(this.rootBackground()) .onAnimationStart((index: number, targetIndex: number) => {
            if (index !== targetIndex) {
              this.selectedTab = targetIndex;
            }
          }) .onChange((index: number) => { this.selectTab(index); })
          this.floatingTabBar()
        }
        .width('100%') .height('100%')
      }
    }
    .mode(NavigationMode.Stack) .title(this.currentTitle()) .titleMode(NavigationTitleMode.Mini) .hideBackButton(true) .navDestination(this.destination) .backgroundColor(this.rootBackground())
  }
}
