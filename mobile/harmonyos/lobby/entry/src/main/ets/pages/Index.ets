import { common, ConfigurationConstant, Want } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { display, SymbolGlyphModifier, window } from '@kit.ArkUI';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { i18n } from '@kit.LocalizationKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import session from 'libmain.so';
import { FriendProfile, LobbyClient, LobbyCommunity, LobbyServer, loadFriendPresence, loadFriendProfile,
  loadServers } from '../LobbyData';
import { TeeAvatar } from '../components/TeeAvatar';
import { RconAdmin } from '../components/RconAdmin';

const PROFILE_TTL_MS = 24 * 60 * 60 * 1000;
const PROFILE_RETRY_MS = 30 * 60 * 1000;

interface LegacyFriendHistory {
  name?: string;
  date?: string;
}

@Entry
@Component
struct Index {
  @State private servers: LobbyServer[] = [];
  @State private communities: LobbyCommunity[] = [];
  @State private communityIndex: number = 0;
  @State private sortByPing: boolean = false;
  @State private pings: Map<string, number> = new Map<string, number>();
  @State private friendProfiles: FriendProfile[] = [];
  @State private appearance: number = 0;
  @State private language: number = 0;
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
  @State private friendPresence: number = 0;
  @State private recordings: string[] = [];
  @State private automaticDemos: string[] = [];
  @State private replayDemos: string[] = [];
  @State private name: string = '';
  @State private friendQuery: string = '';
  @State private busy: boolean = false;
  @State private failed: boolean = false;
  @State private loaded: boolean = false;
  @State private occupied: boolean = true;
  @State private tab: number = 0;
  @State private selectedTab: number = 0;
  @State private importing: boolean = false;
  @State private profileWarning: string = '';
  @State private viewportWidth: number = 360;
  @State private viewportHeight: number = 800;
  @State private filterSheetOpen: boolean = false;
  private paths: NavPathStack = new NavPathStack();
  private tabsController: TabsController = new TabsController();
  private lobbyWindow?: window.Window;
  private windowSizeListener?: (size: window.Size) => void;
  private windowEventListener?: (event: window.WindowEventType) => void;
  private windowVisibilityListener?: (visible: boolean) => void;
  private displayChangeListener?: (displayId: number) => void;
  private store?: preferences.Preferences;
  private frameRateManual: boolean = false;
  private preferredFrameRate: number = 0;
  private launching: boolean = false;
  private pingGeneration: number = 0;
  private measuringPing: boolean = false;
  private loadingProfiles: boolean = false;
  private profilePending: boolean = false;
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      this.store = preferences.getPreferencesSync(context, { name: 'lobby' });
      this.occupied = this.store.getSync('occupied', true) as boolean;
      const saved = this.store.getSync('friends', '') as string;
      this.friends = saved.length > 0 ? saved.split('\n') : [];
      const pins = this.store.getSync('pinnedFriends', '') as string;
      this.pinnedFriends = pins.length > 0 ? pins.split('\n') : [];
      this.sortByPing = this.store.getSync('sortByPing', false) as boolean;
      this.autoSpectate = this.store.getSync('autoSpectate', true) as boolean;
      this.hideHud = this.store.getSync('hideHud', false) as boolean;
      this.vsync = this.store.getSync('vsync', false) as boolean;
      this.playerName = this.store.getSync('playerName', '') as string;
      this.playerClan = this.store.getSync('playerClan', '') as string;
      this.skinSource = this.store.getSync('skinSource', 0) as number;
      this.skinUrl = this.store.getSync('skinUrl', 'https://skins.ddnet.org/skin/') as string;
      const savedAppearance = this.store.getSync('appearance', 0) as number;
      this.appearance = savedAppearance === 1 || savedAppearance === 2 ? savedAppearance : 0;
      const savedLanguage = this.store.getSync('language', 0) as number;
      this.language = savedLanguage >= 0 && savedLanguage <= 5 ? savedLanguage : 0;
      this.friendProfiles = this.parseStoredProfiles(this.store.getSync('friendProfiles', '[]') as string);
      if (this.friendProfiles.length === 0) {
        this.friendProfiles = this.migrateLegacyHistory(this.store.getSync('friendLastSeen', '[]') as string);
        if (this.friendProfiles.length > 0) {
          void this.persistProfiles();
        }
      }
    } catch {
      this.notify('无法读取本地数据');
    }
    this.applyAppearance();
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
  }

  aboutToDisappear(): void {
    this.active = false;
    this.pingGeneration++;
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
  }

  onPageHide(): void {
    this.active = false;
    this.pingGeneration++;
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

  private roundRefreshRate(rate: number): number {
    return Number.isFinite(rate) ? Math.round(rate) : 0;
  }

  private refreshFrameRateOptions(): void {
    let current = 0;
    let rates: number[] = [];
    try {
      const screen = display.getDefaultDisplaySync();
      current = this.roundRefreshRate(screen.refreshRate);
      const supported = (screen.supportedRefreshRates ?? [])
        .map((rate: number): number => this.roundRefreshRate(rate))
        .filter((rate: number): boolean => rate >= 30 && rate <= 240);
      rates = supported.length > 0 ? supported : [30, 60, 90, 120, 144, 165, 240];
      rates.push(30);
      rates = Array.from(new Set<number>(rates)).sort((a: number, b: number) => a - b);
    } catch (error) {
      rates = [30, 60, 90, 120, 144, 165, 240];
      hilog.warn(0, 'DDNet', 'Could not read display refresh rate: %{public}s', String(error));
    }
    this.currentRefreshRate = current >= 30 && current <= 240 ? current : 0;
    this.frameRates = rates;
    this.frameRate = this.resolveFrameRate(this.currentRefreshRate, rates);
    hilog.info(0, 'DDNet', 'Frame rate options: screen=%{public}d selected=%{public}d manual=%{public}d rates=%{public}s',
      this.currentRefreshRate, this.frameRate, this.frameRateManual ? 1 : 0, JSON.stringify(rates));
  }

  private resolveFrameRate(current: number, rates: number[]): number {
    if (this.frameRateManual && rates.includes(this.preferredFrameRate)) {
      return this.preferredFrameRate;
    }
    if (current > 0) {
      if (rates.includes(current)) {
        return current;
      }
      let nearest = rates[0];
      for (const rate of rates) {
        if (Math.abs(rate - current) < Math.abs(nearest - current)) {
          nearest = rate;
        }
      }
      return nearest;
    }
    return rates.includes(60) ? 60 : rates[0];
  }

  private frameRateStatus(): string {
    if (this.currentRefreshRate <= 0) {
      return '无法读取当前屏幕刷新率';
    }
    if (this.frameRate === this.currentRefreshRate) {
      return `当前屏幕刷新率 ${this.currentRefreshRate} Hz`;
    }
    return `当前屏幕刷新率 ${this.currentRefreshRate} Hz；所选 ${this.frameRate} Hz 仅作请求，系统可能按屏幕刷新率运行`;
  }

  private registerDisplayRefresh(): void {
    this.unregisterDisplayRefresh();
    try {
      this.displayChangeListener = (displayId: number): void => {
        if (this.active) {
          this.refreshFrameRateOptions();
        }
      };
      display.on('change', this.displayChangeListener);
    } catch (error) {
      this.displayChangeListener = undefined;
      hilog.warn(0, 'DDNet', 'Could not observe display refresh rate: %{public}s', String(error));
    }
  }

  private unregisterDisplayRefresh(): void {
    try {
      if (this.displayChangeListener !== undefined) {
        display.off('change', this.displayChangeListener);
      }
    } catch (error) {
      hilog.warn(0, 'DDNet', 'Could not stop observing display refresh rate: %{public}s', String(error));
    }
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

  private isExpanded(): boolean {
    return this.viewportWidth >= 600 && this.viewportWidth > this.viewportHeight * 1.15;
  }

  private languageFile(): string {
    if (this.language === 1) {
      return 'languages/simplified_chinese.txt';
    }
    if (this.language === 2) {
      return 'languages/traditional_chinese.txt';
    }
    if (this.language === 3) {
      return '';
    }
    if (this.language === 4) {
      return 'languages/japanese.txt';
    }
    if (this.language === 5) {
      return 'languages/korean.txt';
    }
    try {
      const language = i18n.System.getSystemLanguage().toLowerCase();
      const region = i18n.System.getSystemRegion().toUpperCase();
      if (language.startsWith('zh')) {
        return region === 'TW' || region === 'HK' || region === 'MO' || language.includes('hant') ?
          'languages/traditional_chinese.txt' : 'languages/simplified_chinese.txt';
      }
      if (language.startsWith('ja')) {
        return 'languages/japanese.txt';
      }
      if (language.startsWith('ko')) {
        return 'languages/korean.txt';
      }
    } catch {
    }
    return '';
  }

  private isCompact(): boolean {
    return this.viewportWidth < 600;
  }

  private contentPadding(): number {
    if (this.isExpanded()) {
      return 32;
    }
    return this.isCompact() ? 16 : 24;
  }

  private pageTopPadding(): number {
    return this.viewportHeight < 600 ? 4 : 8;
  }

  private serverColumns(): string {
    return this.isExpanded() ? 'repeat(2, 1fr)' : '1fr';
  }

  private currentTitle(): string {
    return ['服务器', '好友', '社区', '回放', '设置'][this.selectedTab] ?? '大厅';
  }

  @Builder
  private tabBarItem(index: number, title: string, symbol: Resource) {
    Column({ space: 4 }) {
      SymbolGlyph(symbol)
        .fontSize(24)
        .fontColor([this.selectedTab === index ? $r('sys.color.ohos_id_color_emphasize') :
          $r('sys.color.ohos_id_color_text_secondary')])
      Text(title)
        .fontSize(12)
        .fontColor(this.selectedTab === index ? $r('sys.color.ohos_id_color_emphasize') :
          $r('sys.color.ohos_id_color_text_secondary'))
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  private floatingTabItem(index: number, title: string, symbol: Resource) {
    Column({ space: 3 }) {
      SymbolGlyph(symbol)
        .fontSize(22)
        .fontColor([this.selectedTab === index ? $r('sys.color.ohos_id_color_emphasize') :
          $r('sys.color.ohos_id_color_text_secondary')])
      Text(title)
        .fontSize(10)
        .fontColor(this.selectedTab === index ? $r('sys.color.ohos_id_color_emphasize') :
          $r('sys.color.ohos_id_color_text_secondary'))
    }
    .layoutWeight(1)
    .height(50)
    .borderRadius(18)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(this.selectedTab === index ? $r('sys.color.ohos_id_color_component_normal') : Color.Transparent)
    .onClick(() => {
      this.tabsController.changeIndex(index);
    })
  }

  @Builder
  private floatingTabBar() {
    Row({ space: 2 }) {
      this.floatingTabItem(0, '服务器', $r('sys.symbol.ohos_wifi'))
      this.floatingTabItem(1, '好友', $r('sys.symbol.person_crop_circle_fill_1'))
      this.floatingTabItem(2, '社区', $r('sys.symbol.list_bullet'))
      this.floatingTabItem(3, '回放', $r('sys.symbol.play_circle'))
      this.floatingTabItem(4, '设置', $r('sys.symbol.gearshape'))
    }
    .width('92%')
    .padding(6)
    .margin({ bottom: 10 })
    .backgroundColor($r('sys.color.ohos_id_color_card_bg'))
    .borderRadius(26)
    .shadow({ radius: 20, color: '#40000000', offsetY: 6 })
  }

  @Builder
  private tabContents() {
    TabContent() { this.serverPage() }
      .tabBar(this.tabBarItem(0, '服务器', $r('sys.symbol.ohos_wifi')))
    TabContent() { this.friendPage() }
      .tabBar(this.tabBarItem(1, '好友', $r('sys.symbol.person_crop_circle_fill_1')))
    TabContent() { this.communityPage() }
      .tabBar(this.tabBarItem(2, '社区', $r('sys.symbol.list_bullet')))
    TabContent() { this.demoPage() }
      .tabBar(this.tabBarItem(3, '回放', $r('sys.symbol.play_circle')))
    TabContent() { this.settingsPage() }
      .tabBar(this.tabBarItem(4, '设置', $r('sys.symbol.gearshape')))
  }

  private selectTab(index: number): void {
    this.tab = index;
    this.selectedTab = index;
    this.updatePings();
    this.updateHistory();
    if (index === 3) {
      try {
        this.refreshDemos();
      } catch {
        this.notify('无法读取回放库');
      }
    }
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
      this.friendServerAddresses = await loadFriendPresence(this.friends, this.pinnedFriends);
      this.loaded = true;
      this.failed = false;
    } catch {
      this.failed = true;
    } finally {
      this.busy = false;
    }
    this.updatePings();
    this.updateHistory();
  }

  private filteredServers(): LobbyServer[] {
    const query = this.query.trim().toLowerCase();
    const selected = this.communities[this.communityIndex - 1]?.id;
    return this.servers.filter((server: LobbyServer) => (!this.occupied || server.players > 0) &&
      (selected === undefined || server.community === selected) &&
      (server.name.toLowerCase().includes(query) || server.map.toLowerCase().includes(query) ||
        server.mode.toLowerCase().includes(query)));
  }

  private visibleServers(): LobbyServer[] {
    const servers = this.filteredServers();
    return this.sortByPing ? servers.sort((a: LobbyServer, b: LobbyServer) =>
      this.pingOrder(a.pingAddress) - this.pingOrder(b.pingAddress) || b.players - a.players) : servers;
  }

  private pingOrder(address: string): number {
    const ping = this.pings.get(address) ?? -1;
    return ping < 0 ? Number.MAX_SAFE_INTEGER : ping;
  }

  private pingLabel(address: string): string {
    const ping = this.pings.get(address);
    return ping === undefined ? '' : ping < 0 ? '—' : `${ping} ms`;
  }

  private updatePings(): void {
    this.pingGeneration++;
    if (!this.measuringPing && this.active) {
      void this.measurePings();
    }
  }

  private async measurePings(): Promise<void> {
    this.measuringPing = true;
    try {
      while (this.active && (this.tab === 0 || this.tab === 1)) {
        const generation = this.pingGeneration;
        const friendServers = new Set<string>();
        this.friendServerAddresses.forEach((addresses: string[]) => {
          addresses.forEach((address: string) => friendServers.add(address));
        });
        const targets = this.tab === 0 ? this.filteredServers().slice(0, 80) :
          this.servers.filter((server: LobbyServer) => friendServers.has(server.pingAddress));
        const pending = Array.from(new Set<string>(targets.map((server: LobbyServer) => server.pingAddress)))
          .filter((address: string) => !this.pings.has(address));
        const batch = pending.slice(0, 12);
        if (batch.length === 0) {
          break;
        }
        const results = await Promise.all(batch.map((address: string): Promise<number> =>
          session.pingServer(address).catch((): number => -1)));
        if (this.active && generation === this.pingGeneration) {
          const updated = new Map<string, number>(this.pings);
          batch.forEach((address: string, index: number) => { updated.set(address, results[index]); });
          this.pings = updated;
        }
      }
    } finally {
      this.measuringPing = false;
    }
  }

  private async storeSetting(key: string, value: boolean | number): Promise<void> {
    try {
      this.store?.putSync(key, value);
      await this.store?.flush();
    } catch {
      this.notify('无法保存设置');
    }
  }

  private async storeStringSetting(key: string, value: string): Promise<void> {
    try {
      this.store?.putSync(key, value);
      await this.store?.flush();
    } catch {
      this.notify('无法保存设置');
    }
  }

  private applyAppearance(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const modes = [ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET,
      ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT, ConfigurationConstant.ColorMode.COLOR_MODE_DARK];
    try {
      context.getApplicationContext().setColorMode(modes[this.appearance] ?? modes[0]);
    } catch {
      this.notify('无法切换主题');
    }
  }

  private skinSourceDescription(): string {
    if (this.skinSource === 1) {
      return '允许下载社区皮肤；未命中时回退官方皮肤。';
    }
    if (this.skinSource === 2) {
      return '不下载他人皮肤，只显示内置或服务器已提供的皮肤。';
    }
    if (this.skinSource === 3) {
      return '使用自定义皮肤站点，URL 需以 https:// 开头。';
    }
    return '使用官方 skins.ddnet.org 皮肤库。';
  }

  private profileFor(friend: string): FriendProfile | undefined {
    const key = friend.toLowerCase();
    return this.friendProfiles.find((profile: FriendProfile) => profile.name.toLowerCase() === key);
  }

  private historyDate(friend: string): string {
    return this.profileFor(friend)?.lastSeen ?? '';
  }

  private parseStoredProfiles(raw: string): FriendProfile[] {
    try {
      const parsed = JSON.parse(raw) as FriendProfile[];
      if (!Array.isArray(parsed)) {
        return [];
      }
      return parsed.filter((profile: FriendProfile) =>
        typeof profile?.name === 'string' && profile.name.trim().length > 0)
        .map((profile: FriendProfile): FriendProfile => ({
          name: profile.name.trim(),
          lastSeen: typeof profile.lastSeen === 'string' ? profile.lastSeen : '',
          skinName: typeof profile.skinName === 'string' ? profile.skinName : '',
          clan: typeof profile.clan === 'string' ? profile.clan : '',
          country: typeof profile.country === 'number' ? profile.country : -1,
          colorBody: typeof profile.colorBody === 'number' ? profile.colorBody : undefined,
          colorFeet: typeof profile.colorFeet === 'number' ? profile.colorFeet : undefined,
          fetchedAt: typeof profile.fetchedAt === 'number' ? profile.fetchedAt : 0
        }));
    } catch {
      this.notify('无法读取好友资料缓存');
      return [];
    }
  }

  private migrateLegacyHistory(raw: string): FriendProfile[] {
    try {
      const legacy = JSON.parse(raw) as LegacyFriendHistory[];
      if (!Array.isArray(legacy)) {
        return [];
      }
      return legacy.filter((item: LegacyFriendHistory) =>
        typeof item?.name === 'string' && item.name.trim().length > 0)
        .map((item: LegacyFriendHistory): FriendProfile => ({
          name: item.name?.trim() ?? '',
          lastSeen: typeof item.date === 'string' ? item.date : '',
          skinName: '',
          clan: '',
          country: -1,
          fetchedAt: 0
        }));
    } catch {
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
        }
        this.profileWarning = failures > 0 ?
          '部分好友的 DDStats 资料获取失败，暂时使用缓存或默认皮肤。' : '';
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
    this.friendServerAddresses = await loadFriendPresence(friends, this.pinnedFriends);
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
    this.friendServerAddresses = await loadFriendPresence(this.friends, this.pinnedFriends);
    try {
      this.store?.putSync('pinnedFriends', this.pinnedFriends.join('\n'));
      await this.store?.flush();
    } catch {
      this.notify('无法保存置顶状态');
    }
  }

  private addFriend(): void {
    const name = this.name.trim();
    if (name.length === 0 || /[\r\n]/.test(name) ||
      this.friends.some((friend: string) => friend.toLowerCase() === name.toLowerCase())) {
      return;
    }
    this.saveFriends([...this.friends, name]);
    this.name = '';
  }

  private async setOccupied(value: boolean): Promise<void> {
    this.occupied = value;
    this.updatePings();
    try {
      this.store?.putSync('occupied', value);
      await this.store?.flush();
    } catch {
      this.notify('无法保存设置');
    }
  }

  private demoDirectory(): string {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    return `${context.filesDir}/engine/user/demos`;
  }

  private demosIn(directory: string): string[] {
    return fileIo.accessSync(directory) ? fileIo.listFileSync(directory)
      .filter((name: string) => name.toLowerCase().endsWith('.demo'))
      .map((name: string): string => `${directory}/${name}`) : [];
  }

  private refreshDemos(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const directory = this.demoDirectory();
    this.recordings = this.sortDemos([...this.demosIn(directory), ...this.demosIn(`${context.filesDir}/demos`)]);
    this.automaticDemos = this.sortDemos(this.demosIn(`${directory}/auto`));
    this.replayDemos = this.sortDemos(this.demosIn(`${directory}/replays`));
  }

  private sortDemos(paths: string[]): string[] {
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

  private async exportDemo(path: string): Promise<void> {
    if (this.importing) {
      return;
    }
    this.importing = true;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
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
      this.notify('已导出回放');
    } catch {
      this.notify('无法导出回放');
    } finally {
      this.importing = false;
    }
  }

  private async importDemo(): Promise<void> {
    if (this.importing) {
      return;
    }
    this.importing = true;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['DDNet Demo|.demo'];
      const selection = await new picker.DocumentViewPicker(context).select(options);
      if (selection.length === 0) {
        return;
      }
      const name = new fileUri.FileUri(selection[0]).name;
      if (!name.toLowerCase().endsWith('.demo') || name.includes('/') || name.includes('\\')) {
        this.notify('请选择 DDNet Demo 文件');
        return;
      }
      const input = await fileIo.open(selection[0], fileIo.OpenMode.READ_ONLY);
      try {
        const magic = new Uint8Array(7);
        const length = await fileIo.read(input.fd, magic.buffer, { offset: 0, length: magic.length });
        const expected = [84, 87, 68, 69, 77, 79, 0];
        if (length !== expected.length || expected.some((value: number, index: number) => value !== magic[index])) {
          this.notify('请选择有效的 DDNet Demo 文件');
          return;
        }
        const directory = this.demoDirectory();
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
        } catch {
          if (fileIo.accessSync(target)) {
            fileIo.unlinkSync(target);
          }
          throw new Error('Could not import demo');
        }
        this.refreshDemos();
      } finally {
        await fileIo.close(input);
      }
    } catch {
      this.notify('无法导入回放');
    } finally {
      this.importing = false;
    }
  }

  @Builder
  private destination(name: string, parameter: Object) {
    NavDestination() {
      if (name === 'server') {
        Scroll() {
          Column({ space: 16 }) {
            Column({ space: 12 }) {
              Row({ space: 12 }) {
                Column() {
                  SymbolGlyph($r('sys.symbol.ohos_wifi'))
                    .fontSize(26)
                    .fontColor([$r('sys.color.ohos_id_color_emphasize')])
                }
                .width(52)
                .height(52)
                .justifyContent(FlexAlign.Center)
                .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
                .borderRadius(14)
                Column({ space: 4 }) {
                  Text((parameter as LobbyServer).name)
                    .fontSize(22)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('sys.color.ohos_id_color_text_primary'))
                    .maxLines(2)
                  Text(`${(parameter as LobbyServer).map} · ${(parameter as LobbyServer).mode}`)
                    .fontSize(14)
                    .fontColor($r('sys.color.ohos_id_color_text_secondary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
              }
              .width('100%')
              Divider().color($r('sys.color.ohos_id_color_list_separator'))
              Row() {
                Text('在线玩家').fontSize(14).fontColor($r('sys.color.ohos_id_color_text_secondary'))
                Blank()
                Text((parameter as LobbyServer).capacity > 0 ?
                  `${(parameter as LobbyServer).players} / ${(parameter as LobbyServer).capacity}` :
                  `${(parameter as LobbyServer).players}`)
                  .fontSize(16)
                  .fontColor($r('sys.color.ohos_id_color_text_primary'))
              }
              .width('100%')
              Row() {
                Text('延迟').fontSize(14).fontColor($r('sys.color.ohos_id_color_text_secondary'))
                Blank()
                Text(this.pingLabel((parameter as LobbyServer).pingAddress).length > 0 ?
                  this.pingLabel((parameter as LobbyServer).pingAddress) : '测量中')
                  .fontSize(16)
                  .fontColor($r('sys.color.ohos_id_color_text_primary'))
              }
              .width('100%')
              Text((parameter as LobbyServer).pingAddress.replace(/^tw-0\.[67]\+udp:\/\//, ''))
                .fontSize(13)
                .fontColor($r('sys.color.ohos_id_color_text_secondary'))
                .copyOption(CopyOptions.LocalDevice)
            }
            .width('100%')
            .padding(20)
            .backgroundColor($r('sys.color.ohos_id_color_card_bg'))
            .borderRadius(20)
            Row({ space: 10 }) {
              Button('RCON 管理')
                .layoutWeight(1)
                .height(48)
                .buttonStyle(ButtonStyleMode.NORMAL)
                .onClick(() => {
                  this.paths.pushPath({ name: 'admin', param: (parameter as LobbyServer).pingAddress });
                })
              Button('进入服务器')
                .layoutWeight(1)
                .height(48)
                .onClick(() => { void this.joinServer((parameter as LobbyServer).address); })
            }
            .width('100%')
          }
          .width('100%')
          .padding(this.contentPadding())
        }
        .width('100%')
        .height('100%')
      } else if (name === 'admin') {
        RconAdmin({ initialAddress: parameter as string })
      } else {
        Column() {
          Text('未找到页面').fontSize(15).fontColor($r('sys.color.ohos_id_color_text_secondary'))
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
      }
    }
    .title(name === 'admin' ? 'RCON 管理' : '服务器详情')
    .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
  }

  private joinServer(address: string, followName: string = ''): void {
    void this.launchGame(address, followName, '');
  }

  private async launchGame(server: string, followName: string, demo: string): Promise<void> {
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
          hideHud: this.hideHud, vsync: this.vsync, playerName: this.playerName, playerClan: this.playerClan,
          skinSource: this.skinSource, skinUrl: this.skinUrl, languageFile: this.languageFile() }
      };
      await context.startAbility(want);
    } catch {
      this.notify('无法启动观战引擎');
    } finally {
      this.launching = false;
    }
  }

  @Builder
  private empty(message: string) {
    Column({ space: 10 }) {
      SymbolGlyph($r('sys.symbol.magnifyingglass'))
        .fontSize(28)
        .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
      Text(message).fontSize(15).fontColor($r('sys.color.ohos_id_color_text_secondary'))
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
  }

  private filterSummary(): string {
    const community = this.communities[this.communityIndex - 1]?.name;
    return [this.occupied ? '仅看有人' : '全部服务器', community ?? '全部社区',
      this.sortByPing ? '按 Ping 排序' : '按人数排序'].join(' · ');
  }

  @Builder
  private filterSheet() {
    Scroll() {
      Column({ space: 12 }) {
        Text('显示范围')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .width('100%')
        Row() {
          Text('全部服务器').fontSize(16).fontColor($r('sys.color.ohos_id_color_text_primary'))
          Blank()
          Radio({ value: 'all', group: 'lobby-occupied' })
            .checked(!this.occupied)
            .onChange((checked: boolean) => {
              if (checked) {
                void this.setOccupied(false);
              }
            })
        }
        .width('100%')
        .padding({ left: 16, right: 12, top: 10, bottom: 10 })
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(12)
        .onClick(() => { void this.setOccupied(false); })
        Row() {
          Text('仅显示有人服务器').fontSize(16).fontColor($r('sys.color.ohos_id_color_text_primary'))
          Blank()
          Radio({ value: 'occupied', group: 'lobby-occupied' })
            .checked(this.occupied)
            .onChange((checked: boolean) => {
              if (checked) {
                void this.setOccupied(true);
              }
            })
        }
        .width('100%')
        .padding({ left: 16, right: 12, top: 10, bottom: 10 })
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(12)
        .onClick(() => { void this.setOccupied(true); })
        Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ top: 4, bottom: 4 })
        Text('社区')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .width('100%')
        Row() {
          Text('全部社区').fontSize(16).fontColor($r('sys.color.ohos_id_color_text_primary'))
          Blank()
          Radio({ value: 'community-all', group: 'lobby-community' })
            .checked(this.communityIndex === 0)
            .onChange((checked: boolean) => {
              if (checked) {
                this.communityIndex = 0;
                this.updatePings();
              }
            })
        }
        .width('100%')
        .padding({ left: 16, right: 12, top: 10, bottom: 10 })
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(12)
        .onClick(() => {
          this.communityIndex = 0;
          this.updatePings();
        })
        ForEach(this.communities, (community: LobbyCommunity, index: number) => {
          Row() {
            Column({ space: 2 }) {
              Text(community.name).fontSize(16).fontColor($r('sys.color.ohos_id_color_text_primary'))
              Text(`${community.servers} 服 · ${community.players} 人`)
                .fontSize(12)
                .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Radio({ value: community.id, group: 'lobby-community' })
              .checked(this.communityIndex === index + 1)
              .onChange((checked: boolean) => {
                if (checked) {
                  this.communityIndex = index + 1;
                  this.updatePings();
                }
              })
          }
          .width('100%')
          .padding({ left: 16, right: 12, top: 10, bottom: 10 })
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(12)
          .onClick(() => {
            this.communityIndex = index + 1;
            this.updatePings();
          })
        }, (community: LobbyCommunity) => community.id)
        Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ top: 4, bottom: 4 })
        Text('排序')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .width('100%')
        Row() {
          Text('人数优先').fontSize(16).fontColor($r('sys.color.ohos_id_color_text_primary'))
          Blank()
          Radio({ value: 'players', group: 'lobby-sort' })
            .checked(!this.sortByPing)
            .onChange((checked: boolean) => {
              if (checked) {
                this.sortByPing = false;
                void this.storeSetting('sortByPing', false);
              }
            })
        }
        .width('100%')
        .padding({ left: 16, right: 12, top: 10, bottom: 10 })
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(12)
        .onClick(() => {
          this.sortByPing = false;
          void this.storeSetting('sortByPing', false);
        })
        Row() {
          Text('Ping 优先').fontSize(16).fontColor($r('sys.color.ohos_id_color_text_primary'))
          Blank()
          Radio({ value: 'ping', group: 'lobby-sort' })
            .checked(this.sortByPing)
            .onChange((checked: boolean) => {
              if (checked) {
                this.sortByPing = true;
                void this.storeSetting('sortByPing', true);
              }
            })
        }
        .width('100%')
        .padding({ left: 16, right: 12, top: 10, bottom: 10 })
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(12)
        .onClick(() => {
          this.sortByPing = true;
          void this.storeSetting('sortByPing', true);
        })
        Button('完成')
          .width('100%')
          .height(46)
          .margin({ top: 8 })
          .onClick(() => { this.filterSheetOpen = false; })
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 8, bottom: 24 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
  }

  @Builder
  private serverPage() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Search({ value: this.query, placeholder: '服务器、地图或模式' })
          .layoutWeight(1)
          .height(44)
          .backgroundColor($r('sys.color.ohos_id_color_card_bg'))
        .onChange((value: string) => { this.query = value; this.updatePings(); })
        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
          SymbolGlyph($r('sys.symbol.list_bullet'))
            .fontSize(20)
            .fontColor([$r('sys.color.ohos_id_color_text_primary')])
        }
        .width(44)
        .height(44)
        .accessibilityText('筛选与排序')
        .onClick(() => { this.filterSheetOpen = true; })
        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
          if (this.busy) {
            LoadingProgress().width(20).height(20)
          } else {
            SymbolGlyph($r('sys.symbol.arrow_clockwise'))
              .fontSize(20)
              .fontColor([$r('sys.color.ohos_id_color_text_primary')])
          }
        }
        .width(44)
        .height(44)
        .enabled(!this.busy)
        .accessibilityText('刷新服务器')
        .onClick(() => { void this.refreshServers(); })
      }
      .width('100%')
      Row({ space: 8 }) {
        Text(this.filterSummary())
          .fontSize(12)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`${this.visibleServers().length} 个结果`)
          .fontSize(12)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
      }
      .width('100%')
      if (this.failed && this.servers.length > 0) {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.exclamationmark_circle'))
            .fontSize(16)
            .fontColor([$r('sys.color.ohos_id_color_alert')])
          Text('刷新失败 · 显示上次结果')
            .fontSize(13)
            .fontColor($r('sys.color.ohos_id_color_alert'))
        }
        .width('100%')
      }
      if (this.visibleServers().length === 0) {
        if (this.busy || (!this.loaded && !this.failed)) {
          Column() {
            LoadingProgress().width(32).height(32)
              .color($r('sys.color.ohos_id_color_emphasize'))
          }
          .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else {
          this.empty(this.failed ? '服务器列表加载失败' : '没有匹配的服务器')
        }
      } else {
        Refresh({ refreshing: this.busy }) {
          Grid() {
            ForEach(this.visibleServers(), (server: LobbyServer) => {
              GridItem() {
                Column({ space: 10 }) {
                  Row({ space: 10 }) {
                    Column({ space: 5 }) {
                      Text(server.name)
                        .fontSize(16)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('sys.color.ohos_id_color_text_primary'))
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(`${server.map} · ${server.mode}`)
                        .fontSize(12)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    Badge({
                      count: server.players,
                      maxCount: 999,
                      position: BadgePosition.RightTop,
                      style: {
                        color: $r('sys.color.ohos_id_color_text_primary_contrary'),
                        badgeColor: $r('sys.color.ohos_id_color_emphasize'),
                        fontSize: 10,
                        badgeSize: 18
                      }
                    }) {
                      SymbolGlyph($r('sys.symbol.person_2_fill'))
                        .fontSize(22)
                        .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
                    }
                  }
                  .width('100%')
                  Row({ space: 8 }) {
                    Text(server.community)
                      .fontSize(11)
                      .fontColor($r('sys.color.ohos_id_color_text_secondary'))
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
                      .borderRadius(8)
                      .maxLines(1)
                    Button('管理')
                      .height(26)
                      .fontSize(12)
                      .buttonStyle(ButtonStyleMode.TEXTUAL)
                      .onClick(() => {
                        this.paths.pushPath({ name: 'admin', param: server.pingAddress });
                      })
                    Blank()
                    if (this.pingLabel(server.pingAddress).length > 0) {
                      Text(this.pingLabel(server.pingAddress))
                        .fontSize(12)
                        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
                    }
                    SymbolGlyph($r('sys.symbol.chevron_right'))
                      .fontSize(16)
                      .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
                  }
                  .width('100%')
                }
                .width('100%')
                .padding(16)
                .backgroundColor($r('sys.color.ohos_id_color_card_bg'))
                .borderRadius(18)
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
                .onClick(() => { this.paths.pushPath({ name: 'server', param: server }); })
              }
            }, (server: LobbyServer) => server.address)
          }
          .width('100%')
          .height('100%')
          .columnsTemplate(this.serverColumns())
          .columnsGap(12)
          .rowsGap(12)
          .cachedCount(4)
          .scrollBar(BarState.Off)
        }
        .width('100%')
        .layoutWeight(1)
        .onRefreshing(() => { void this.refreshServers(); })
      }
    }
    .height('100%')
    .padding({ left: this.contentPadding(), right: this.contentPadding(), top: this.pageTopPadding() })
    .bindSheet($$this.filterSheetOpen, this.filterSheet(), {
      height: SheetSize.MEDIUM,
      dragBar: true,
      title: { title: '筛选与排序' }
    })
  }

  private visibleFriends(): string[] {
    const query = this.friendQuery.trim().toLowerCase();
    return this.friends.filter((friend: string) => friend.toLowerCase().includes(query) &&
      (!this.loaded || this.friendPresence === 0 ||
        (this.friendServers(friend).length > 0) === (this.friendPresence === 1)));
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

  private friendServers(friend: string): LobbyServer[] {
    const addresses = this.friendServerAddresses.get(friend.toLowerCase());
    if (addresses === undefined || addresses.length === 0) {
      return [];
    }
    const wanted = new Set<string>(addresses);
    return this.servers.filter((server: LobbyServer) => wanted.has(server.pingAddress));
  }

  private friendSkin(friend: string): string {
    const profile = this.profileFor(friend);
    const key = friend.toLowerCase();
    for (const server of this.servers) {
      const client = server.clients.find((entry: LobbyClient) => entry.name.toLowerCase() === key);
      if (client && client.skinName.trim().length > 0) {
        return client.skinName;
      }
    }
    const skin = profile?.skinName.trim() ?? '';
    return skin.length > 0 ? skin : 'default';
  }

  private friendColorBody(friend: string): number {
    const profile = this.profileFor(friend);
    const key = friend.toLowerCase();
    for (const server of this.servers) {
      const client = server.clients.find((entry: LobbyClient) => entry.name.toLowerCase() === key);
      if (client) {
        return client.colorBody ?? profile?.colorBody ?? -1;
      }
    }
    return profile?.colorBody ?? -1;
  }

  private friendColorFeet(friend: string): number {
    const profile = this.profileFor(friend);
    const key = friend.toLowerCase();
    for (const server of this.servers) {
      const client = server.clients.find((entry: LobbyClient) => entry.name.toLowerCase() === key);
      if (client) {
        return client.colorFeet ?? profile?.colorFeet ?? -1;
      }
    }
    return profile?.colorFeet ?? -1;
  }

  private friendClan(friend: string): string {
    const key = friend.toLowerCase();
    for (const server of this.servers) {
      const client = server.clients.find((entry: LobbyClient) => entry.name.toLowerCase() === key);
      if (client && client.clan.trim().length > 0) {
        return client.clan.trim();
      }
    }
    return this.profileFor(friend)?.clan ?? '';
  }

  private friendRowKey(friend: string): string {
    const profile = this.profileFor(friend);
    const servers = this.friendServers(friend);
    const pingKey = servers.map((server: LobbyServer) =>
      `${server.address}:${this.pings.get(server.pingAddress) ?? '?'}`).join(',');
    return [friend, `${profile?.fetchedAt ?? 0}`, profile?.skinName ?? '', profile?.clan ?? '',
      `${profile?.colorBody ?? ''}`, `${profile?.colorFeet ?? ''}`,
      this.pinnedFriends.includes(friend) ? '1' : '0', `${servers.length}`, pingKey].join('|');
  }

  private friendsWithPresence(online: boolean): string[] {
    const friends = this.visibleFriends().filter((friend: string) => !this.pinnedFriends.includes(friend) &&
      (this.friendServers(friend).length > 0) === online);
    return friends.sort((a: string, b: string) =>
      (online ? 0 : this.historyDate(b).localeCompare(this.historyDate(a))) || a.localeCompare(b));
  }

  @Builder
  private sectionHeader(title: string) {
    Row() {
      Text(title)
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 8, bottom: 4 })
  }

  @Builder
  private friendRow(friend: string) {
    ListItem() {
      Row({ space: 12 }) {
        Column() {
          TeeAvatar({
            skinName: this.friendSkin(friend),
            colorBody: this.friendColorBody(friend),
            colorFeet: this.friendColorFeet(friend),
            sizeVp: 44
          })
        }
        .width(44)
        .height(44)
        .justifyContent(FlexAlign.Center)
        .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
        .borderRadius(12)
        Column({ space: 6 }) {
          Row({ space: 6 }) {
            Text(friend)
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            if (this.friendClan(friend).length > 0) {
              Text(`[${this.friendClan(friend)}]`)
                .fontSize(12)
                .fontColor($r('sys.color.ohos_id_color_emphasize'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .width('100%')
          if (this.friendServers(friend).length === 0 && this.historyDate(friend).length > 0) {
            Text(`上次在线 ${this.historyDate(friend)}`)
              .fontSize(12)
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          }
          ForEach(this.friendServers(friend), (server: LobbyServer) => {
            Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
              Row({ space: 4 }) {
                SymbolGlyph($r('sys.symbol.play_circle'))
                  .fontSize(14)
                  .fontColor([$r('sys.color.ohos_id_color_emphasize')])
                Text(`跟随 · ${server.name} ${this.pingLabel(server.pingAddress)}`)
                  .fontSize(12)
                  .fontColor($r('sys.color.ohos_id_color_text_primary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
            }
            .height(32)
            .onClick(() => { this.joinServer(server.address, friend); })
          }, (server: LobbyServer) => server.address)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Row({ space: 2 }) {
          Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.TEXTUAL }) {
            SymbolGlyph(this.pinnedFriends.includes(friend) ?
              $r('sys.symbol.pin_fill') : $r('sys.symbol.pin'))
              .fontSize(18)
              .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
          }
          .width(36)
          .height(36)
          .accessibilityText(this.pinnedFriends.includes(friend) ? '取消置顶' : '置顶')
          .onClick(() => { void this.toggleFriendPin(friend); })
          Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.TEXTUAL }) {
            SymbolGlyph($r('sys.symbol.trash'))
              .fontSize(18)
              .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
          }
          .width(36)
          .height(36)
          .accessibilityText('移除好友')
          .onClick(() => {
            void this.saveFriends(this.friends.filter((name: string) => name !== friend));
          })
        }
      }
      .width('100%')
      .padding(12)
      .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
      .borderRadius(16)
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
    }
    .margin({ bottom: 8 })
  }

  @Builder
  private friendPage() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Search({ value: this.friendQuery, placeholder: '搜索好友' })
          .layoutWeight(1)
          .height(44)
          .backgroundColor($r('sys.color.ohos_id_color_card_bg'))
          .onChange((value: string) => { this.friendQuery = value; })
        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
          SymbolGlyph($r('sys.symbol.square_and_arrow_down'))
            .fontSize(20)
            .fontColor([$r('sys.color.ohos_id_color_text_primary')])
        }
        .width(44)
        .height(44)
        .enabled(!this.importing)
        .accessibilityText('导入好友')
        .onClick(() => { void this.importFriends(); })
      }
      .width('100%')
      Row({ space: 8 }) {
        TextInput({ text: this.name, placeholder: '输入玩家名' })
          .layoutWeight(1)
          .height(44)
          .backgroundColor($r('sys.color.ohos_id_color_card_bg'))
          .onChange((value: string) => { this.name = value; })
          .onSubmit(() => { this.addFriend(); })
        Button('添加')
          .height(44)
          .enabled(this.name.trim().length > 0)
          .onClick(() => { this.addFriend(); })
      }
      if (this.loaded && this.friends.length > 0) {
        Row({ space: 8 }) {
          ForEach(['全部', '在线', '离线'], (label: string, index: number) => {
            Button(label, { buttonStyle: this.friendPresence === index
              ? ButtonStyleMode.EMPHASIZED : ButtonStyleMode.NORMAL })
              .height(36)
              .layoutWeight(1)
              .onClick(() => { this.friendPresence = index; })
          }, (label: string) => label)
        }.width('100%')
      }
      if (this.profileWarning.length > 0) {
        Row({ space: 8 }) {
          Text(this.profileWarning)
            .fontSize(12)
            .fontColor($r('sys.color.ohos_id_color_alert'))
            .layoutWeight(1)
          Button('重试', { buttonStyle: ButtonStyleMode.TEXTUAL })
            .height(32)
            .onClick(() => { this.retryProfiles(); })
        }
        .width('100%')
        .padding({ left: 4, right: 4 })
      }
      if (this.friends.length === 0) {
        this.empty('暂无好友')
      } else if (this.visibleFriends().length === 0) {
        this.empty('没有匹配的好友')
      } else {
        List({ space: 8 }) {
          if (this.visibleFriends().filter((friend: string) => this.pinnedFriends.includes(friend)).length > 0) {
            ListItemGroup({ header: () => { this.sectionHeader('置顶'); } }) {
              ForEach(this.visibleFriends().filter((friend: string) => this.pinnedFriends.includes(friend)),
                (friend: string) => { this.friendRow(friend); },
                (friend: string) => this.friendRowKey(friend))
            }
          }
          if (this.friendsWithPresence(true).length > 0) {
            ListItemGroup({ header: () => { this.sectionHeader('在线'); } }) {
              ForEach(this.friendsWithPresence(true),
                (friend: string) => { this.friendRow(friend); },
                (friend: string) => this.friendRowKey(friend))
            }
          }
          if (this.friendsWithPresence(false).length > 0) {
            ListItemGroup({ header: () => { this.sectionHeader(this.loaded ? '离线' : '状态未知'); } }) {
              ForEach(this.friendsWithPresence(false),
                (friend: string) => { this.friendRow(friend); },
                (friend: string) => this.friendRowKey(friend))
            }
          }
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
    }
    .height('100%')
    .padding(this.contentPadding())
  }

  @Builder
  private communityPage() {
    Column({ space: 12 }) {
      Row() {
        Text(`${this.communities.length} 个社区`)
          .fontSize(13)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
        Blank()
        if (this.busy) {
          LoadingProgress().width(20).height(20)
        }
      }
      .width('100%')
      if (this.communities.length === 0) {
        this.empty(this.busy ? '正在加载社区' : '暂无社区')
      } else {
        List({ space: 8 }) {
          ForEach(this.communities, (community: LobbyCommunity) => {
            ListItem() {
              Row({ space: 14 }) {
                Column() {
                  SymbolGlyph($r('sys.symbol.list_bullet'))
                    .fontSize(24)
                    .fontColor([$r('sys.color.ohos_id_color_emphasize')])
                }
                .width(46)
                .height(46)
                .justifyContent(FlexAlign.Center)
                .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
                .borderRadius(14)
                Column({ space: 4 }) {
                  Text(community.name)
                    .fontSize(16)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('sys.color.ohos_id_color_text_primary'))
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(`${community.servers} 个服务器 · ${community.players} 位玩家`)
                    .fontSize(12)
                    .fontColor($r('sys.color.ohos_id_color_text_secondary'))
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Column() {
                  Badge({
                    count: community.players,
                    maxCount: 999,
                    style: {
                      color: $r('sys.color.ohos_id_color_text_primary_contrary'),
                      badgeColor: $r('sys.color.ohos_id_color_emphasize'),
                      fontSize: 10,
                      badgeSize: 18
                    }
                  }) {
                    SymbolGlyph($r('sys.symbol.person_2_fill'))
                      .fontSize(21)
                      .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
                  }
                }
                .width(30)
                SymbolGlyph($r('sys.symbol.chevron_right'))
                  .fontSize(18)
                  .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
              }
              .width('100%')
              .padding(16)
              .backgroundColor($r('sys.color.ohos_id_color_card_bg'))
              .borderRadius(18)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
            }
            .onClick(() => {
              this.query = '';
              this.communityIndex =
                this.communities.findIndex((item: LobbyCommunity) => item.id === community.id) + 1;
              this.tabsController.changeIndex(0);
            })
          }, (community: LobbyCommunity) => community.id)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .height('100%')
    .padding(this.contentPadding())
  }

  @Builder
  private demoRow(demo: string) {
    ListItem() {
      Row({ space: 12 }) {
        Column() {
          SymbolGlyph($r('sys.symbol.play_circle'))
            .fontSize(24)
            .fontColor([$r('sys.color.ohos_id_color_emphasize')])
        }
        .width(42)
        .height(42)
        .justifyContent(FlexAlign.Center)
        .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
        .borderRadius(12)
        Text(demo.substring(demo.lastIndexOf('/') + 1))
          .fontSize(15)
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
          .layoutWeight(1)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Button('导出', { buttonStyle: ButtonStyleMode.NORMAL })
          .height(34)
          .enabled(!this.importing)
          .onClick(() => { void this.exportDemo(demo); })
        Button('播放')
          .height(34)
          .enabled(!this.importing)
          .onClick(() => { void this.launchGame('', '', demo); })
      }
      .width('100%')
      .padding(12)
      .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
      .borderRadius(16)
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
    }
    .margin({ bottom: 8 })
  }

  @Builder
  private demoPage() {
    Column({ space: 12 }) {
      Row() {
        Text(`${this.recordings.length + this.automaticDemos.length + this.replayDemos.length} 个回放`)
          .fontSize(13)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
        Blank()
        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
          SymbolGlyph($r('sys.symbol.plus'))
            .fontSize(20)
            .fontColor([$r('sys.color.ohos_id_color_text_primary')])
        }
        .width(44)
        .height(44)
        .enabled(!this.importing)
        .accessibilityText('导入回放')
        .onClick(() => { void this.importDemo(); })
      }
      .width('100%')
      if (this.recordings.length + this.automaticDemos.length + this.replayDemos.length === 0) {
        this.empty('暂无回放')
      } else {
        List({ space: 8 }) {
          if (this.recordings.length > 0) {
            ListItemGroup({ header: () => { this.sectionHeader('手动录制与导入'); } }) {
              ForEach(this.recordings, (demo: string) => { this.demoRow(demo); }, (demo: string) => demo)
            }
          }
          if (this.automaticDemos.length > 0) {
            ListItemGroup({ header: () => { this.sectionHeader('自动录制'); } }) {
              ForEach(this.automaticDemos, (demo: string) => { this.demoRow(demo); }, (demo: string) => demo)
            }
          }
          if (this.replayDemos.length > 0) {
            ListItemGroup({ header: () => { this.sectionHeader('精彩回放'); } }) {
              ForEach(this.replayDemos, (demo: string) => { this.demoRow(demo); }, (demo: string) => demo)
            }
          }
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .height('100%')
    .padding(this.contentPadding())
  }

  @Builder
  private settingsPage() {
    List({ space: 12 }) {
      ListItemGroup({ header: () => { this.sectionHeader('玩家'); } }) {
        ListItem() {
          Row({ space: 12 }) {
            Text('玩家名')
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
              .width(88)
            TextInput({ text: this.playerName, placeholder: 'nameless tee' })
              .layoutWeight(1)
              .maxLength(16)
              .onChange((value: string) => {
                this.playerName = value;
                void this.storeStringSetting('playerName', value);
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
        .margin({ bottom: 8 })
        ListItem() {
          Row({ space: 12 }) {
            Text('战队')
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
              .width(88)
            TextInput({ text: this.playerClan, placeholder: '可选' })
              .layoutWeight(1)
              .maxLength(12)
              .onChange((value: string) => {
                this.playerClan = value;
                void this.storeStringSetting('playerClan', value);
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
      }
      ListItemGroup({ header: () => { this.sectionHeader('他人皮肤'); } }) {
        ListItem() {
          Row() {
            Text('皮肤来源')
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
            Blank()
            Select([{ value: '官方' }, { value: '社区' }, { value: '不下载' }, { value: '自定义 URL' }])
              .selected(this.skinSource)
              .value(['官方', '社区', '不下载', '自定义 URL'][this.skinSource])
              .onSelect((index: number) => {
                this.skinSource = index;
                void this.storeSetting('skinSource', index);
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
        if(this.skinSource === 3) {
          ListItem() {
            TextInput({ text: this.skinUrl, placeholder: 'https://example.com/skin/' })
              .width('100%')
              .maxLength(100)
              .onChange((value: string) => {
                this.skinUrl = value;
                void this.storeStringSetting('skinUrl', value);
              })
              .margin({ top: 8 })
          }
        }
        ListItem() {
          Text(`${this.skinSourceDescription()} 只影响其他玩家的皮肤下载；不改变你自己的皮肤。`)
            .fontSize(12)
            .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            .width('100%')
            .padding({ left: 4, top: 4 })
        }
      }
      ListItemGroup({ header: () => { this.sectionHeader('外观'); } }) {
        ListItem() {
          Row() {
            Text('主题')
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
            Blank()
            Select([{ value: '跟随系统' }, { value: '浅色' }, { value: '深色' }])
              .selected(this.appearance)
              .value(['跟随系统', '浅色', '深色'][this.appearance])
              .onSelect((index: number) => {
                this.appearance = index;
                this.applyAppearance();
                void this.storeSetting('appearance', index);
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
      }
      ListItemGroup({ header: () => { this.sectionHeader('语言'); } }) {
        ListItem() {
          Row() {
            Text('游戏语言')
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
            Blank()
            Select(['跟随系统', '简体中文', '繁體中文', 'English', '日本語', '한국어']
              .map((value: string): SelectOption => ({ value })))
              .selected(this.language)
              .value(['跟随系统', '简体中文', '繁體中文', 'English', '日本語', '한국어'][this.language])
              .onSelect((index: number) => {
                this.language = index;
                void this.storeSetting('language', index);
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
        ListItem() {
          Text('语言在下次进入观战或回放时生效。')
            .fontSize(12)
            .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            .width('100%')
            .padding({ left: 4, top: 4 })
        }
      }
      ListItemGroup({ header: () => { this.sectionHeader('观战'); } }) {
        ListItem() {
          Column({ space: 4 }) {
            Row() {
              Text('观战与回放帧率')
                .fontSize(16)
                .fontColor($r('sys.color.ohos_id_color_text_primary'))
              Blank()
              Select(this.frameRates.map((rate: number): SelectOption => ({ value: `${rate} Hz` })))
                .selected(this.frameRates.indexOf(this.frameRate))
                .value(`${this.frameRate} Hz`)
                .onSelect((index: number) => {
                  this.frameRateManual = true;
                  this.preferredFrameRate = this.frameRates[index];
                  this.frameRate = this.preferredFrameRate;
                  void this.storeSetting('frameRate', this.preferredFrameRate);
                })
            }
            .width('100%')
            Text(this.frameRateStatus())
              .fontSize(12)
              .fontColor(this.frameRate === this.currentRefreshRate ?
                $r('sys.color.ohos_id_color_text_secondary') : $r('sys.color.ohos_id_color_warning'))
              .width('100%')
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
        .margin({ bottom: 8 })
        ListItem() {
          Row() {
            Text('进服自动切自由视角')
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.autoSpectate })
              .onChange((value: boolean) => {
                this.autoSpectate = value;
                void this.storeSetting('autoSpectate', value);
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
        .margin({ bottom: 8 })
        ListItem() {
          Row() {
            Text('隐藏观战触控 HUD')
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.hideHud })
              .onChange((value: boolean) => {
                this.hideHud = value;
                void this.storeSetting('hideHud', value);
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
        .margin({ bottom: 8 })
        ListItem() {
          Row() {
            Text('垂直同步')
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.vsync })
              .onChange((value: boolean) => {
                this.vsync = value;
                void this.storeSetting('vsync', value);
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
      }
      ListItemGroup({ header: () => { this.sectionHeader('服务器'); } }) {
        ListItem() {
          Row() {
            Text('只显示有玩家的服务器')
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.occupied })
              .onChange((value: boolean) => { void this.setOccupied(value); })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
        .margin({ bottom: 8 })
        ListItem() {
          Row() {
            Text('按 Ping 排序')
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.sortByPing })
              .onChange((value: boolean) => {
                this.sortByPing = value;
                void this.storeSetting('sortByPing', value);
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
        .margin({ bottom: 8 })
        ListItem() {
          Button('清除 Ping 缓存', { buttonStyle: ButtonStyleMode.NORMAL })
            .width('100%')
            .height(42)
            .onClick(() => {
              this.pings = new Map<string, number>();
              this.updatePings();
            })
        }
      }
    }
    .width('100%')
    .height('100%')
    .padding(this.contentPadding())
    .scrollBar(BarState.Off)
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
        .barMode(BarMode.Fixed)
        .vertical(true)
        .barWidth(116)
        .scrollable(false)
        .animationDuration(180)
        .width('100%')
        .height('100%')
        .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
        .onAnimationStart((index: number, targetIndex: number) => {
          if (index !== targetIndex) {
            this.selectedTab = targetIndex;
          }
        })
        .onChange((index: number) => { this.selectTab(index); })
      } else {
        Stack({ alignContent: Alignment.Bottom }) {
          Tabs({
            barPosition: BarPosition.End,
            index: this.tab,
            controller: this.tabsController
          }) {
            this.tabContents()
          }
          .barMode(BarMode.Fixed)
          .barHeight(0)
          .scrollable(false)
          .animationDuration(180)
          .width('100%')
          .height('100%')
          .padding({ bottom: 80 })
          .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
          .onAnimationStart((index: number, targetIndex: number) => {
            if (index !== targetIndex) {
              this.selectedTab = targetIndex;
            }
          })
          .onChange((index: number) => { this.selectTab(index); })
          this.floatingTabBar()
        }
        .width('100%')
        .height('100%')
      }
    }
    .mode(NavigationMode.Stack)
    .title(this.currentTitle())
    .titleMode(NavigationTitleMode.Mini)
    .hideBackButton(true)
    .navDestination(this.destination)
    .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
  }
}
