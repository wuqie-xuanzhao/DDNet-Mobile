import { common, ConfigurationConstant, Want } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { display, SymbolGlyphModifier, window } from '@kit.ArkUI';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { i18n } from '@kit.LocalizationKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import session from 'libmain.so';
import { buildLobbyQueryJson, FriendProfile, LobbyClient, LobbyCommunity, LobbyServer, LobbyView,
  LobbyViewFriend,
  LobbyViewGroup, loadFriendProfile, loadServers, lookupPlayer, parseLobbyView, replaceFriends } from '../LobbyData';
import { migrateLegacyHistory,
  parseStoredProfiles, resolveFrameRate, roundRefreshRate } from '../LobbyLogic';
import { LobbyFriendRow, LobbyFriendSectionHeader } from '../components/LobbyFriendRow';
import { friendClan, friendColorBody, friendColorFeet, friendRowKey, friendServers, friendSkin } from '../components/LobbyFriendData';
import { RconAdmin } from '../components/RconAdmin';
import { LobbySettingsPage } from '../components/LobbySettingsPage';
import { LobbyCommunityPage } from '../components/LobbyCommunityPage';
import { LobbyDemoPage } from '../components/LobbyDemoPage';
import { LobbyServerPage } from '../components/LobbyServerPage';
import { LobbyServerDetail } from '../components/LobbyServerDetail';

const PROFILE_TTL_MS = 24 * 60 * 60 * 1000;
const PROFILE_RETRY_MS = 30 * 60 * 1000;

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
  @State private displayedServers: LobbyServer[] = [];
  @State private friendGroups: LobbyViewGroup[] = [];
  private viewGeneration: number = 0;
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
  private lastViewKey: string = '';
  private addingFriend: boolean = false;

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
    if ((session.getAbiVersion() as number) !== 2) {
      this.notify('大厅与引擎版本不匹配，请更新应用');
      this.failed = true;
      hilog.error(0, 'DDNet', 'Spectator ABI version mismatch: %{public}d', session.getAbiVersion() as number);
      return;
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

  private refreshFrameRateOptions(): void {
    let current = 0;
    let rates: number[] = [];
    try {
      const screen = display.getDefaultDisplaySync();
      current = roundRefreshRate(screen.refreshRate);
      const supported = (screen.supportedRefreshRates ?? [])
        .map((rate: number): number => roundRefreshRate(rate))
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
    this.frameRate = resolveFrameRate(this.currentRefreshRate, rates, this.frameRateManual, this.preferredFrameRate);
    hilog.info(0, 'DDNet', 'Frame rate options: screen=%{public}d selected=%{public}d manual=%{public}d rates=%{public}s',
      this.currentRefreshRate, this.frameRate, this.frameRateManual ? 1 : 0, JSON.stringify(rates));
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
      onlyNonEmpty: this.occupied,
      serverSort: this.sortByPing ? 'ping' : 'players',
      pings: this.pings,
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
      // revision 短路：大厅视图 revision 只覆盖服务器状态，查询条件变化
      // 不会令其递增，故短路键须含本次 queryJson；键相等才跳过整表解析与
      // 列表重组。只取头部 revision 避免为判断而全表 JSON.parse。
      const header = /^\{"revision":(\d+),"loading":(true|false)/.exec(raw);
      const viewKey = header !== null ? `${header[1]}|${queryJson}|${this.friends.join('\n')}|${this.pinnedFriends.join('\n')}` : '';
      if (viewKey.length > 0 && viewKey === this.lastViewKey) {
        return;
      }
      const view: LobbyView = parseLobbyView(raw);
      if (viewKey.length > 0) {
        this.lastViewKey = viewKey;
      }
      this.displayedServers = view.servers;
      this.friendGroups = view.friendGroups;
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
        const targets = this.tab === 0 ? this.displayedServers.slice(0, 80) :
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
          this.refreshView();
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
    try {
      context.getApplicationContext().setColorMode(modes[this.appearance] ?? modes[0]);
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

  private async addFriend(): Promise<void> {
    const name = this.name.trim();
    if (name.length === 0 || /[\r\n]/.test(name) || this.addingFriend ||
      this.friends.some((friend: string) => friend.toLowerCase() === name.toLowerCase())) {
      return;
    }
    this.addingFriend = true;
    try {
      const canonical: string = await lookupPlayer(name);
      if (canonical.length === 0) {
        this.notify('未找到该玩家');
        return;
      }
      if (this.friends.some((friend: string) => friend.toLowerCase() === canonical.toLowerCase())) {
        this.notify('已经是好友');
        return;
      }
      await this.saveFriends([...this.friends, canonical]);
      this.name = '';
    } catch {
      this.notify('无法查询该玩家，请稍后重试');
    } finally {
      this.addingFriend = false;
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
        LobbyServerDetail({
          server: parameter as LobbyServer,
          contentPadding: this.contentPadding(),
          onAdmin: (address: string) => {
            this.paths.pushPath({ name: 'admin', param: address });
          },
          onJoin: (address: string) => { void this.joinServer(address); }
        })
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
      contentPadding: this.contentPadding(),
      pageTopPadding: this.pageTopPadding(),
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
        void this.storeSetting('sortByPing', value);
        this.refreshView();
      },
      onAdmin: (address: string) => {
        this.paths.pushPath({ name: 'admin', param: address });
      },
      onOpen: (server: LobbyServer) => {
        this.paths.pushPath({ name: 'server', param: server });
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
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Search({ value: this.friendQuery, placeholder: '搜索好友' })
          .layoutWeight(1)
          .height(44)
          .backgroundColor($r('sys.color.ohos_id_color_card_bg'))
          .onChange((value: string) => { this.friendQuery = value; this.refreshView(); })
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
          .onSubmit(() => { void this.addFriend(); })
        Button('添加')
          .height(44)
          .enabled(this.name.trim().length > 0)
          .onClick(() => { void this.addFriend(); })
      }
      if (this.loaded && this.friends.length > 0) {
        Row({ space: 8 }) {
          ForEach(['全部', '在线', '离线'], (label: string, index: number) => {
            Button(label, { buttonStyle: this.friendPresence === index
              ? ButtonStyleMode.EMPHASIZED : ButtonStyleMode.NORMAL })
              .height(36)
              .layoutWeight(1)
              .onClick(() => { this.friendPresence = index; this.refreshView(); })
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
      } else if (this.friendGroups.every((group: LobbyViewGroup) => group.friends.length === 0)) {
        this.empty('没有匹配的好友')
      } else {
        List({ space: 8 }) {
          ForEach(this.friendGroups, (group: LobbyViewGroup) => {
            if (group.friends.length > 0) {
              ListItemGroup({ header: () => { LobbyFriendSectionHeader({ title: group.key === 'pinned' ? '置顶' : group.key === 'online' ? '在线' : group.key === 'offline' ? '离线' : '状态未知' }); } }) {
                ForEach(group.friends, (friend: LobbyViewFriend) => {
                  LobbyFriendRow({
                    friend: friend.name,
                    skinName: friendSkin(this.friendProfiles, friendServers(friend, this.servers), friend.name),
                    colorBody: friendColorBody(this.friendProfiles, friendServers(friend, this.servers), friend.name),
                    colorFeet: friendColorFeet(this.friendProfiles, friendServers(friend, this.servers), friend.name),
                    clan: friendClan(this.friendProfiles, friendServers(friend, this.servers), friend.name),
                    lastSeen: friend.lastSeen,
                    servers: friendServers(friend, this.servers),
                    pinned: friend.pinned,
                    onJoin: (address: string) => { this.joinServer(address, friend.name); },
                    onTogglePin: () => { void this.toggleFriendPin(friend.name); },
                    onRemove: () => { void this.saveFriends(this.friends.filter((name: string) => name !== friend.name)); }
                  })
                },
                (friend: LobbyViewFriend) => friendRowKey(this.friendProfiles, friend, this.servers))
              }
            }
          }, (group: LobbyViewGroup) => group.key)
        }        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
    }
    .height('100%')
    .padding(this.contentPadding())
  }

  @Builder
  private communityPage() {
    LobbyCommunityPage({
      communities: this.communities,
      busy: this.busy,
      contentPadding: this.contentPadding(),
      onSelectCommunity: (index: number) => {
        this.query = '';
        this.communityIndex = index;
        this.tabsController.changeIndex(0);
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
      onImport: () => {
        void this.importDemo();
      },
      onExport: (demo: string) => {
        void this.exportDemo(demo);
      },
      onPlay: (demo: string) => {
        void this.launchGame('', '', demo);
      }
    })
  }

  @Builder
  private settingsPage() {
    LobbySettingsPage({
      appearance: $appearance,
      language: $language,
      skinSource: $skinSource,
      skinUrl: $skinUrl,
      playerName: $playerName,
      playerClan: $playerClan,
      frameRate: $frameRate,
      autoSpectate: $autoSpectate,
      hideHud: $hideHud,
      vsync: $vsync,
      occupied: $occupied,
      sortByPing: $sortByPing,
      frameRates: this.frameRates,
      currentRefreshRate: this.currentRefreshRate,
      contentPadding: this.contentPadding(),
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
      },
      onOccupiedChanged: (value: boolean) => {
        void this.setOccupied(value);
      },
      onClearPings: () => {
        this.pings = new Map<string, number>();
        this.updatePings();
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
