import { common } from '@kit.AbilityKit';
import { accentHexFor, ACCENT_PRESETS, AccentPreset, accentSelectedIndex, lobbyFont, lobbyFontSemibold, lobbyPageSpring, oledDarkEnabled, setAccentIndex, setOledDark, setUseMisans, TOKEN_CARD_RADIUS, TOKEN_CHEVRON_SIZE, TOKEN_PAGE_SLIDE_X, TOKEN_ROW_PAD_Y_DOUBLE, TOKEN_SCROLL_GAP, TOKEN_ROW_PAD_Y_SINGLE, TOKEN_ROW_PAD_Y_SWITCH, TOKEN_TITLE_SIZE } from '../LobbyTheme';
import { fileIo, picker } from '@kit.CoreFileKit';
import session from 'libmain.so';
import { GameLanguageOption } from '../LobbyData';
import { fitGameUtf8 } from '../LobbyLogic';
import { LobbyStorageAboutPage } from './LobbyStorageAboutPage';
import { LobbyWorkshopPage } from './LobbyWorkshopPage';
import { LobbyAccentRow, LobbyBackHeader, LobbyBadgeRow, LobbyChoiceRow, LobbySectionHeader } from './LobbySettingsRows';
import { TeeAvatar } from './TeeAvatar';



@Component
export struct LobbySettingsPage {
  @StorageProp('lobbyAccent') accentIndex: number = 0;
  @StorageProp('lobbyUseMisans') useMisans: boolean = true;
  @Link appearance: number;
  @Link languageFileSel: string;
  @Prop languages: GameLanguageOption[] = [];
  @Prop languageLabel: string = '';
  @Link skinSource: number;
  @Link skinUrl: string;
  @Link playerName: string;
  @Link playerClan: string;
  @Link frameRate: number;
  @Link autoSpectate: boolean;
  @Link hideHud: boolean;
  @Link vsync: boolean;
  @Link autoDemoRecord: boolean;
  @Link autoDemoMax: number;
  @Link gameShowFps: boolean;
  @Link gameNameplates: boolean;
  @Link gameNameplatesClan: boolean;
  @Link gameHookGuide: boolean;
  @Link gameOtherTeams: number;
  @Link gameShowChat: boolean;
  @Link gameShowKillfeed: boolean;
  @Link gameHighDetail: boolean;
  @Link gameShowMotd: boolean;
  @Link gameShowScoreHud: boolean;
  @Link gameMainVolume: number;
  @Link gameAmbientVolume: number;
  @Link gameEffectsVolume: number;
  @Link gameUiVolume: number;
  @Link gameDragSmooth: number;
  @Link gameDragSpeed: number;
  @Link gamePanelOpacity: number;
  @Link backend: string;
  @Prop frameRates: number[] = [];
  @Prop currentRefreshRate: number = 0;
  @Prop contentPadding: number = 0;
  @Prop contentMaxWidth: number = 0;
  @Prop @Watch('onWideChanged') isWide: boolean = false;
  @Prop paneWidth: number = 320;
  onSettingChanged: (key: string, value: boolean | number | string) => void = () => {
  };
  onAppearanceChanged: () => void = () => {
  };
  onFrameRateSelected: (index: number) => void = () => {
  };
  onBackPressHandled: () => void = () => {
  };
  @Link @Watch('onDestChanged') dest: string;
  @State private pageSlideX: number = 0;
  @State private pageOpacity: number = 1;
  @State private lastDest: string = '';
  @State private oledDark: boolean = false;
  @State private settingsQuery: string = '';
  @State private wsSoundActive: boolean = false;
  @State private soundError: string = '';
  @State private paneDetail: string = 'player';
  @State private newReleaseJson: string = '';

  private frameRateStatus(): string {
    if (this.currentRefreshRate <= 0) {
      return '无法读取当前屏幕刷新率';
    }
    if (this.frameRate === this.currentRefreshRate) {
      return `当前屏幕刷新率 ${this.currentRefreshRate} Hz`;
    }
    return `请求 ${this.frameRate} Hz；当前屏幕刷新率 ${this.currentRefreshRate} Hz，系统省电策略下可能自动降帧`;
  }

  private playerSummary(): string {
    const name = this.playerName.length > 0 ? this.playerName : '默认玩家名';
    return this.playerClan.length > 0 ? `${name} · [${this.playerClan}]` : name;
  }

  @Builder
  private sectionHeader(title: string) {
    LobbySectionHeader({ title: title })
  }

  private onWideChanged(): void {
    if (this.isWide) {
      if (this.paneDetail.length === 0) {
        this.paneDetail = 'player';
      }
      this.dest = this.paneDetail;
      this.lastDest = this.dest;
    } else if (this.dest.length > 0) {
      this.paneDetail = this.dest;
      this.lastDest = this.dest;
    } else {
      this.dest = '';
      this.lastDest = '';
    }
  }

  onBackPress(): boolean {
    if (this.dest.length === 0) { return false; }
    if (this.dest === 'changelog' || this.dest === 'newRelease') {
      this.dest = 'about';
      this.paneDetail = 'about';
      this.onDestChanged();
      this.onBackPressHandled();
      return true;
    }
    if (this.isWide) { return false; }
    this.dest = '';
    this.onDestChanged();
    this.onBackPressHandled();
    return true;
  }

  private selectDest(target: string): void {
    if (target === 'spectate') {
      this.wsSoundActive = (session.soundPackActive() as number) !== 0;
    }
    if (this.isWide) {
      // 与窄屏共用 onDestChanged 的弹簧转场，勿直接同步 lastDest 跳过动画。
      this.dest = target;
      this.paneDetail = target;
      this.onDestChanged();
      return;
    }
    this.dest = target;
    this.onDestChanged();
  }

  private settingsMatches(keyword: string): boolean {
    const q = this.settingsQuery.trim().toLowerCase();
    return q.length === 0 || keyword.toLowerCase().includes(q);
  }

  private matchSkin(): boolean {
    return this.settingsMatches('他人皮肤 皮肤来源 下载 官方 社区 自定义 ddstats');
  }

  private matchAppearance(): boolean {
    return this.settingsMatches('外观 主题 浅色 深色 跟随系统 强调色 oled misans 字体');
  }

  private matchLanguage(): boolean {
    return this.settingsMatches('语言 language');
  }

  private matchSpectate(): boolean {
    return this.settingsMatches('观战 帧率 刷新率 vsync 画面 音量 fps 自动录制 回放');
  }

  private matchWorkshop(): boolean {
    return this.settingsMatches('资源与工坊 工坊 贴图 导入');
  }

  private matchStorage(): boolean {
    return this.settingsMatches('存储与缓存 存储 缓存 清理 诊断日志');
  }

  private matchAbout(): boolean {
    return this.settingsMatches('关于 版本 更新 开源 许可证');
  }

  private panePad(): number {
    return this.isWide ? 16 : this.contentPadding;
  }

  private detailMaxWidth(): number {
    return this.isWide ? 10000 : this.contentMaxWidth;
  }

  private badgeSummary(target: string): string {
    if (target === 'skin') {
      return ['官方', '社区', '不下载', '自定义 URL', 'DDStats'][this.skinSource] ?? '官方';
    }
    if (target === 'appearance') {
      return ['跟随系统', '浅色', '深色'][this.appearance] ?? '跟随系统';
    }
    if (target === 'language') {
      return this.languageLabel;
    }
    if (target === 'spectate') {
      return `${this.frameRate} Hz${this.vsync ? ' · VSync' : ''}`;
    }
    if (target === 'workshop') {
      return '贴图工坊、本地导入与当前应用';
    }
    if (target === 'storage') {
      return '查看占用、清理缓存与诊断日志';
    }
    return '版本与开源信息';
  }

  @Builder
  private badgeRow(title: string, target: string, symbol: Resource, badgeColor: string) {
    LobbyBadgeRow({
      title: title,
      value: this.badgeSummary(target),
      symbol: symbol,
      badgeColor: badgeColor,
      selected: this.isWide && this.paneDetail === target,
      showArrow: !this.isWide,
      onSelect: () => {
        this.selectDest(target);
      }
    })
  }

  @Builder
  private playerHero() {
    Row({ space: 12 }) {
      Column() {
        TeeAvatar({ skinName: 'default', sizeVp: 48 })
      }
      .width(56)
      .height(56)
      .justifyContent(FlexAlign.Center)
      .borderRadius(28)
      .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
      Column({ space: 2 }) {
        Text(this.playerName.length > 0 ? this.playerName : '默认玩家名')
          .fontFamily(lobbyFontSemibold(this.useMisans))
          .fontSize(16)
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.playerClan.length > 0 ? `战队 [${this.playerClan}]` : '设置玩家名与战队')
          .fontFamily(lobbyFont(this.useMisans))
          .fontSize(12)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(TOKEN_CHEVRON_SIZE)
        .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .backgroundColor(this.isWide && this.paneDetail === 'player' ? $r('sys.color.ohos_id_color_component_normal') : $r('sys.color.ohos_id_color_list_card_bg'))
    .borderRadius(TOKEN_CARD_RADIUS)
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
    .onClick(() => {
      this.selectDest('player');
    })
  }

  @Builder
  private backHeader(title: string) {
    LobbyBackHeader({
      title: title,
      showBack: !this.isWide,
      onBack: () => {
        if (this.isWide) {
          return;
        }
        this.dest = '';
        this.onDestChanged();
      }
    })
  }

  private autoDemoMaxLabel(): string {
    const values: number[] = [0, 5, 10, 20, 50, 100];
    const labels: string[] = ['无限', '5 个', '10 个', '20 个', '50 个', '100 个'];
    const index: number = values.indexOf(this.autoDemoMax);
    return index >= 0 ? labels[index] : '20 个';
  }

  @Builder
  private selectMenuContent(kind: string) {
    Menu() {
      ForEach(kind === 'frameRate' ? this.frameRates.map((rate: number): string => `${rate} Hz`) :
        (kind === 'autoDemoMax' ? ['无限', '5 个', '10 个', '20 个', '50 个', '100 个'] :
          (kind === 'backend' ? ['GLES', 'Vulkan'] : ['隐藏', '显示', '半透明'])),
        (label: string, optionIndex: number) => {
          MenuItem() {
            Row({ space: 8 }) {
              Text(label)
                .fontFamily(lobbyFont(this.useMisans))
                .fontSize(16)
                .fontColor($r('sys.color.ohos_id_color_text_primary'))
                .layoutWeight(1)
              if (this.selectMenuIndex(kind) === optionIndex) {
                SymbolGlyph($r('sys.symbol.checkmark'))
                  .fontSize(18)
                  .fontColor([$r('sys.color.ohos_id_color_text_primary')])
              }
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 12, bottom: 12 })
          }
          .selected(this.selectMenuIndex(kind) === optionIndex)
          .selectIcon(false)
          .onChange((selected: boolean) => {
            if (selected) {
              this.applySelectMenu(kind, optionIndex);
            }
          })
        }, (label: string, optionIndex: number) => `${label}-${optionIndex}`)
    }
    .width(224)
  }

  private selectMenuIndex(kind: string): number {
    if (kind === 'frameRate') {
      return this.frameRates.indexOf(this.frameRate);
    }
    if (kind === 'autoDemoMax') {
      const index: number = [0, 5, 10, 20, 50, 100].indexOf(this.autoDemoMax);
      return index >= 0 ? index : 3;
    }
    if (kind === 'backend') {
      return this.backend === 'Vulkan' ? 1 : 0;
    }
    return this.gameOtherTeams;
  }

  private applySelectMenu(kind: string, index: number): void {
    if (kind === 'frameRate') {
      this.frameRate = this.frameRates[index];
      this.onFrameRateSelected(index);
    } else if (kind === 'autoDemoMax') {
      this.autoDemoMax = [0, 5, 10, 20, 50, 100][index];
      this.onSettingChanged('autoDemoMax', this.autoDemoMax);
    } else if (kind === 'backend') {
      this.backend = index === 1 ? 'Vulkan' : 'GLES';
      this.onSettingChanged('backend', this.backend);
    } else {
      this.gameOtherTeams = index;
      this.onSettingChanged('gameOtherTeams', index);
    }
  }

  private valueLabel(kind: string): string {
    if (kind === 'frameRate') {
      return `${this.frameRate} Hz`;
    }
    if (kind === 'autoDemoMax') {
      return this.autoDemoMaxLabel();
    }
    if (kind === 'backend') {
      return this.backend;
    }
    if (kind === 'otherTeams') {
      return ['隐藏', '显示', '半透明'][this.gameOtherTeams] ?? '显示';
    }
    return '';
  }

  @Builder
  private valueRow(title: string, kind: string) {
    this.valueRowCore(title, kind, TOKEN_ROW_PAD_Y_SINGLE)
  }

  @Builder
  private valueRowCore(title: string, kind: string, padY: number) {
    Row({ space: 8 }) {
      Text(title)
        .fontFamily(lobbyFont(this.useMisans))
        .fontSize(16)
        .fontColor($r('sys.color.ohos_id_color_text_primary'))
        .layoutWeight(1)
      Text(this.valueLabel(kind))
        .fontFamily(lobbyFont(this.useMisans))
        .fontSize(14)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
      SymbolGlyph($r('sys.symbol.chevron_down'))
        .fontSize(TOKEN_CHEVRON_SIZE)
        .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: padY, bottom: padY })
    .bindMenu(this.selectMenuContent(kind), {
      placement: Placement.BottomRight,
      offset: { x: 0, y: 8 },
      enableArrow: false
    })
  }

  @Builder
  private switchRow(title: string, isOn: boolean, onChange: (value: boolean) => void, flat: boolean = false) {
    Row() {
      Text(title)
        .fontFamily((this.useMisans ? 'MiSans' : ''))
        .fontSize(16)
        .fontColor($r('sys.color.ohos_id_color_text_primary'))
        .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn })
        .selectedColor(accentHexFor(this.accentIndex))
        .onChange((value: boolean) => {
          onChange(value);
        })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: TOKEN_ROW_PAD_Y_SWITCH, bottom: TOKEN_ROW_PAD_Y_SWITCH })
    .backgroundColor(flat ? Color.Transparent : $r('sys.color.ohos_id_color_list_card_bg'))
    .borderRadius(flat ? 0 : 14)
    .margin({ bottom: flat ? 0 : 8 })
  }

  @Builder
  private sliderRow(title: string, value: number, min: number, max: number, onChange: (value: number) => void, flat: boolean = false) {
    Row({ space: 12 }) {
      Text(title)
        .fontFamily((this.useMisans ? 'MiSans' : ''))
        .fontSize(16)
        .fontColor($r('sys.color.ohos_id_color_text_primary'))
        .width(110)
      Slider({ value, min, max, step: 1 })
        .selectedColor(accentHexFor(this.accentIndex))
        .layoutWeight(1)
        .onChange((next: number) => {
          onChange(Math.round(next));
        })
      Text(`${Math.round(value)}`)
        .fontFamily((this.useMisans ? 'MiSans' : ''))
        .fontSize(14)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
        .width(36)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: TOKEN_ROW_PAD_Y_SINGLE, bottom: TOKEN_ROW_PAD_Y_SINGLE })
    .backgroundColor(flat ? Color.Transparent : $r('sys.color.ohos_id_color_list_card_bg'))
    .borderRadius(flat ? 0 : 14)
  }

  @Builder
  private rootPage() {
    Row() {
    Column({ space: 8 }) {
      Text('设置')
        .fontFamily(lobbyFontSemibold(this.useMisans))
        .fontSize(TOKEN_TITLE_SIZE)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.ohos_id_color_text_primary'))
        .width('100%')
      Search({ value: this.settingsQuery, placeholder: '搜索设置项' })
        .width('100%')
        .height(44)
        .backgroundColor($r('sys.color.ohos_id_color_card_bg'))
        .onChange((value: string) => {
          this.settingsQuery = value;
        })
      List({ space: 4 }) {
        if (this.settingsMatches(`玩家 昵称 战队 ${this.playerSummary()}`)) {
          ListItem() {
            this.playerHero()
          }
        }
        if (this.matchSkin() || this.matchAppearance() || this.matchLanguage()) {
          ListItemGroup({ header: () => { this.sectionHeader('账号与外观'); } }) {
            ListItem() {
              Column({ space: 0 }) {
                if (this.matchSkin()) {
                  this.badgeRow('他人皮肤', 'skin', $r('sys.symbol.picture'), '#FF9F0A')
                  if (this.matchAppearance()) {
                    Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 60, right: 16 })
                  }
                }
                if (this.matchAppearance()) {
                  this.badgeRow('外观', 'appearance', $r('sys.symbol.paintpalette'), '#BF5AF2')
                  if (this.matchLanguage()) {
                    Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 60, right: 16 })
                  }
                }
                if (this.matchLanguage()) {
                  this.badgeRow('语言', 'language', $r('sys.symbol.textformat'), '#32ADE6')
                }
              }
              .width('100%')
              .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
              .borderRadius(TOKEN_CARD_RADIUS)
            }
          }
        }
        if (this.matchSpectate() || this.matchWorkshop()) {
          ListItemGroup({ header: () => { this.sectionHeader('观战与资源'); } }) {
            ListItem() {
              Column({ space: 0 }) {
                if (this.matchSpectate()) {
                  this.badgeRow('观战', 'spectate', $r('sys.symbol.play_circle'), '#30D158')
                  if (this.matchWorkshop()) {
                    Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 60, right: 16 })
                  }
                }
                if (this.matchWorkshop()) {
                  this.badgeRow('资源与工坊', 'workshop', $r('sys.symbol.square_and_arrow_down'), '#FF375F')
                }
              }
              .width('100%')
              .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
              .borderRadius(TOKEN_CARD_RADIUS)
            }
          }
        }
        if (this.matchStorage() || this.matchAbout()) {
          ListItemGroup({ header: () => { this.sectionHeader('数据与关于'); } }) {
            ListItem() {
              Column({ space: 0 }) {
                if (this.matchStorage()) {
                  this.badgeRow('存储与缓存', 'storage', $r('sys.symbol.externaldrive'), '#98989F')
                  if (this.matchAbout()) {
                    Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 60, right: 16 })
                  }
                }
                if (this.matchAbout()) {
                  this.badgeRow('关于', 'about', $r('sys.symbol.info_circle'), '#0A84FF')
                }
              }
              .width('100%')
              .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
              .borderRadius(TOKEN_CARD_RADIUS)
            }
          }
        }
      }
      .width('100%')
      .layoutWeight(1)
      .padding({ right: this.isWide ? 16 : 0 })
      .margin({ right: this.isWide ? TOKEN_SCROLL_GAP : 0 })
      .scrollBar(BarState.Auto)
    }
    .width('100%')
    .height('100%')
    .padding(this.panePad())
    .constraintSize({ maxWidth: this.detailMaxWidth() })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  private playerPage() {
    Scroll() {
      Row() {
        Column({ space: 8 }) {
        this.backHeader('玩家')
        Column({ space: 0 }) {
        Row({ space: 12 }) {
          Text('玩家名')
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(16)
            .fontColor($r('sys.color.ohos_id_color_text_primary'))
            .width(88)
          TextInput({ text: this.playerName, placeholder: 'nameless tee' }).caretColor(accentHexFor(this.accentIndex))
            .layoutWeight(1)
            .maxLength(16)
            .onChange((value: string) => {
              const fitted = fitGameUtf8(value, 15);
              this.playerName = fitted;
              this.onSettingChanged('playerName', fitted);
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 10, bottom: 10 })
        Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
        Row({ space: 12 }) {
          Text('战队')
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(16)
            .fontColor($r('sys.color.ohos_id_color_text_primary'))
            .width(88)
          TextInput({ text: this.playerClan, placeholder: '可选' }).caretColor(accentHexFor(this.accentIndex))
            .layoutWeight(1)
            .maxLength(12)
            .onChange((value: string) => {
              const fitted = fitGameUtf8(value, 11);
              this.playerClan = fitted;
              this.onSettingChanged('playerClan', fitted);
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 10, bottom: 10 })
        }
        .width('100%')
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(16)
      }
      .width('100%')
      .padding({ left: this.contentPadding, right: this.contentPadding + (this.isWide ? TOKEN_SCROLL_GAP : 0), top: this.contentPadding, bottom: this.contentPadding })
      .constraintSize({ maxWidth: this.detailMaxWidth() })
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height('100%')
    .margin({ right: this.isWide ? TOKEN_SCROLL_GAP : 0 })
    .scrollBar(BarState.Auto)
  }

  @Builder
  private skinPage() {
    Scroll() {
      Row() {
        Column({ space: 8 }) {
        this.backHeader('他人皮肤')
        this.sectionHeader('下载来源')
        Column({ space: 0 }) {
        ForEach(['官方', '社区', '不下载', '自定义 URL', 'DDStats'], (label: string, index: number) => {
          Column({ space: 0 }) {
            LobbyChoiceRow({ label: label, checked: this.skinSource === index, flat: true, onSelect: () => {
              this.skinSource = index;
              this.onSettingChanged('skinSource', index); }} )
            if (index < 4) {
              Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
            }
          }
        }, (label: string) => label)
        }
        .width('100%')
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(16)
        if (this.skinSource === 3) {
          TextInput({ text: this.skinUrl, placeholder: 'https://example.com/skin/' }).caretColor(accentHexFor(this.accentIndex))
            .width('100%')
            .maxLength(100)
            .onChange((value: string) => {
              this.skinUrl = value;
              this.onSettingChanged('skinUrl', value);
            })
        }
      }
      .width('100%')
      .padding({ left: this.contentPadding, right: this.contentPadding + (this.isWide ? TOKEN_SCROLL_GAP : 0), top: this.contentPadding, bottom: this.contentPadding })
      .constraintSize({ maxWidth: this.detailMaxWidth() })
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height('100%')
    .margin({ right: this.isWide ? TOKEN_SCROLL_GAP : 0 })
    .scrollBar(BarState.Auto)
  }

  aboutToAppear(): void {
    this.accentIndex = accentSelectedIndex();
    this.useMisans = AppStorage.get<boolean>('lobbyUseMisans') ?? true;
    this.oledDark = oledDarkEnabled();
    this.lastDest = this.dest;
    if (this.dest.length > 0) {
      this.paneDetail = this.dest;
    } else if (this.isWide) {
      this.paneDetail = 'player';
      this.dest = 'player';
    }
  }

  @Builder
  private appearancePage() {
    Scroll() {
      Row() {
        Column({ space: 8 }) {
        this.backHeader('外观')
        this.sectionHeader('主题与配色')
        Column({ space: 0 }) {
        ForEach(['跟随系统', '浅色', '深色'], (label: string, index: number) => {
          Column({ space: 0 }) {
            LobbyChoiceRow({ label: label, checked: this.appearance === index, flat: true, onSelect: () => {
              this.appearance = index;
              this.onAppearanceChanged();
              this.onSettingChanged('appearance', index);
            }
            })
            if (index < 2) {
              Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
            }
          }
        }, (label: string) => label)
        }
        .width('100%')
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(16)
        Column({ space: 0 }) {
          this.switchRow('OLED 纯黑', this.oledDark, (value: boolean) => {
            this.oledDark = value;
            setOledDark(value);
            this.onSettingChanged('oledDark', value);
          }, true)
          Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
          this.switchRow('MiSans 字体', this.useMisans, (value: boolean) => {
            this.useMisans = value;
            setUseMisans(value);
            this.onSettingChanged('useMisans', value);
          }, true)
        }
        .width('100%')
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(16)
        this.sectionHeader('主题强调色')
        Column({ space: 6 }) {
          LobbyAccentRow({ label: '莫奈取色', desc: '跟随系统强调色（默认蓝）', hex: '#0A59F7', selected: this.accentIndex === 0, onSelect: () => {
            this.accentIndex = 0;
            setAccentIndex(0);
            this.onSettingChanged('accent', 0);
          }
          })
          ForEach(ACCENT_PRESETS, (preset: AccentPreset, index: number) => {
            LobbyAccentRow({ label: preset.label, desc: preset.desc, hex: preset.hex, selected: this.accentIndex === index + 1, onSelect: () => {
              this.accentIndex = index + 1;
              setAccentIndex(index + 1);
              this.onSettingChanged('accent', index + 1);
            }
            })
          }, (preset: AccentPreset) => preset.label)
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: this.contentPadding, right: this.contentPadding + (this.isWide ? TOKEN_SCROLL_GAP : 0), top: this.contentPadding, bottom: this.contentPadding })
      .constraintSize({ maxWidth: this.detailMaxWidth() })
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height('100%')
    .margin({ right: this.isWide ? TOKEN_SCROLL_GAP : 0 })
    .scrollBar(BarState.Auto)
  }

  @Builder
  private languagePage() {
    Scroll() {
      Row() {
        Column({ space: 8 }) {
        this.backHeader('语言')
        this.sectionHeader('游戏语言')
        Column({ space: 0 }) {
        ForEach(this.languages, (option: GameLanguageOption, index: number) => {
          Column({ space: 0 }) {
            LobbyChoiceRow({ label: option.label, checked: this.languageFileSel === option.file, flat: true, onSelect: () => {
              this.languageFileSel = option.file;
              this.onSettingChanged('languageFileSel', option.file === '' ? 'english' : option.file);
            }
            })
            if (index < this.languages.length - 1) {
              Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
            }
          }
        }, (option: GameLanguageOption) => `${option.label}-${option.file}`)
        }
        .width('100%')
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(16)
      }
      .width('100%')
      .padding({ left: this.contentPadding, right: this.contentPadding + (this.isWide ? TOKEN_SCROLL_GAP : 0), top: this.contentPadding, bottom: this.contentPadding })
      .constraintSize({ maxWidth: this.detailMaxWidth() })
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height('100%')
    .margin({ right: this.isWide ? TOKEN_SCROLL_GAP : 0 })
    .scrollBar(BarState.Auto)
  }

  @Builder
  private spectatePage() {
    Scroll() {
      Row() {
        Column({ space: 12 }) {
        this.backHeader('观战')
        Column({ space: 0 }) {
        Column({ space: 2 }) {
          this.valueRowCore('观战与回放帧率', 'frameRate', 0)
          Text(this.frameRateStatus())
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(12)
            .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            .width('100%')
            .padding({ left: 16, right: 16 })
        }
        .width('100%')
        .padding({ top: TOKEN_ROW_PAD_Y_DOUBLE, bottom: TOKEN_ROW_PAD_Y_DOUBLE })
        Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
        this.switchRow('进服自动切自由视角', this.autoSpectate, (value: boolean) => {
          this.autoSpectate = value;
          this.onSettingChanged('autoSpectate', value);
        }, true)
        this.switchRow('隐藏观战触控 HUD', this.hideHud, (value: boolean) => {
          this.hideHud = value;
          this.onSettingChanged('hideHud', value);
        }, true)
        this.switchRow('垂直同步', this.vsync, (value: boolean) => {
          this.vsync = value;
          this.onSettingChanged('vsync', value);
        }, true)
        this.switchRow('自动录制回放', this.autoDemoRecord, (value: boolean) => {
          this.autoDemoRecord = value;
          this.onSettingChanged('autoDemo', value);
        }, true)
        Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
        this.valueRow('保留回放数', 'autoDemoMax')
        this.sliderRow('精细调整', this.autoDemoMax, 0, 1000, (value: number) => {
          this.autoDemoMax = value;
          this.onSettingChanged('autoDemoMax', value);
        }, true)
        }
        .width('100%')
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(16)
        this.sectionHeader('画面')
        Column({ space: 0 }) {
        this.switchRow('显示 FPS', this.gameShowFps, (value: boolean) => {
          this.gameShowFps = value;
          this.onSettingChanged('gameFps', value);
        }, true)
        this.sliderRow('面板不透明度', this.gamePanelOpacity, 30, 100, (value: number) => {
          this.gamePanelOpacity = value;
          this.onSettingChanged('gamePanelOpacity', value);
        }, true)
        this.valueRow('图形后端', 'backend')
        Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
        this.switchRow('显示昵称', this.gameNameplates, (value: boolean) => {
          this.gameNameplates = value;
          this.onSettingChanged('gameNameplates', value);
        }, true)
        Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
        this.switchRow('显示战队', this.gameNameplatesClan, (value: boolean) => {
          this.gameNameplatesClan = value;
          this.onSettingChanged('gameClan', value);
        }, true)
        Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
        this.switchRow('他人钩索辅助线', this.gameHookGuide, (value: boolean) => {
          this.gameHookGuide = value;
          this.onSettingChanged('gameHookGuide', value);
        }, true)
        this.valueRow('非同队玩家', 'otherTeams')
        Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
        this.switchRow('聊天框', this.gameShowChat, (value: boolean) => {
          this.gameShowChat = value;
          this.onSettingChanged('gameChat', value);
        }, true)
        Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
        this.switchRow('击杀提示', this.gameShowKillfeed, (value: boolean) => {
          this.gameShowKillfeed = value;
          this.onSettingChanged('gameKillFeed', value);
        }, true)
        Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
        this.switchRow('显示分数 HUD', this.gameShowScoreHud, (value: boolean) => {
          this.gameShowScoreHud = value;
          this.onSettingChanged('gameScoreHud', value);
        }, true)
        Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
        this.switchRow('地图高细节', this.gameHighDetail, (value: boolean) => {
          this.gameHighDetail = value;
          this.onSettingChanged('gameHighDetail', value);
        }, true)
        Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
        this.switchRow('显示服务器 MOTD', this.gameShowMotd, (value: boolean) => {
          this.gameShowMotd = value;
          this.onSettingChanged('gameMotd', value);
        }, true)
        }
        .width('100%')
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(16)
        this.sectionHeader('音量')
        Column({ space: 0 }) {
        this.sliderRow('主音量', this.gameMainVolume, 0, 100, (value: number) => {
          this.gameMainVolume = value;
          this.onSettingChanged('gameMainVol', value);
        }, true)
        this.sliderRow('环境音量', this.gameAmbientVolume, 0, 100, (value: number) => {
          this.gameAmbientVolume = value;
          this.onSettingChanged('gameAmbientVol', value);
        }, true)
        this.sliderRow('音效音量', this.gameEffectsVolume, 0, 100, (value: number) => {
          this.gameEffectsVolume = value;
          this.onSettingChanged('gameEffectsVol', value);
        }, true)
        this.sliderRow('界面音量', this.gameUiVolume, 0, 100, (value: number) => {
          this.gameUiVolume = value;
          this.onSettingChanged('gameUiVol', value);
        }, true)
        }
        .width('100%')
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(16)
        this.sectionHeader('自由视角')
        Column({ space: 0 }) {
        this.sliderRow('拖拽平滑', this.gameDragSmooth, 0, 100, (value: number) => {
          this.gameDragSmooth = value;
          this.onSettingChanged('gameDragSmooth', value);
        }, true)
        this.sliderRow('拖动速度', this.gameDragSpeed, 50, 300, (value: number) => {
          this.gameDragSpeed = value;
          this.onSettingChanged('gameDragSpeed', value);
        }, true)
        }
        .width('100%')
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(16)
        this.sectionHeader('音效包')
        Column({ space: 0 }) {
        Row({ space: 8 }) {
          Text(this.wsSoundActive ? '自定义音效包' : '默认')
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(16)
            .fontColor($r('sys.color.ohos_id_color_text_primary'))
            .layoutWeight(1)
          Button('导入音效 ZIP', { buttonStyle: ButtonStyleMode.NORMAL })
            .height(40) .fontColor($r('sys.color.ohos_id_color_text_primary'))
            .onClick(() => {
              void this.importSoundFile();
            })
          if (this.wsSoundActive) {
            Button('恢复默认', { buttonStyle: ButtonStyleMode.TEXTUAL })
              .height(40) .fontColor(accentHexFor(this.accentIndex))
              .onClick(() => {
                const status = session.soundPackClear() as number;
                if (status === 0) {
                  this.wsSoundActive = false;
                }
                this.soundError = status === 0 ? '' : `恢复默认失败（${status}）`;
              })
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 12, bottom: 12 })
        }
        .width('100%')
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(16)
        if (this.soundError.length > 0) {
          Text(this.soundError)
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(13)
            .fontColor($r('sys.color.ohos_id_color_alert'))
            .width('100%')
        }
      }
      .width('100%')
      .padding({ left: this.contentPadding, right: this.contentPadding + (this.isWide ? TOKEN_SCROLL_GAP : 0), top: this.contentPadding, bottom: this.contentPadding })
      .constraintSize({ maxWidth: this.detailMaxWidth() })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height('100%')
    .margin({ right: this.isWide ? TOKEN_SCROLL_GAP : 0 })
    .scrollBar(BarState.Auto)
  }

  private async importSoundFile(): Promise<void> {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['压缩包|.zip'];
      const selection = await new picker.DocumentViewPicker(context).select(options);
      if (selection.length === 0) {
        return;
      }
      const stagedPath = `${context.cacheDir}/sound-pack-import.zip`;
      const input = await fileIo.open(selection[0], fileIo.OpenMode.READ_ONLY);
      try {
        const output = await fileIo.open(stagedPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
        try {
          await fileIo.copyFile(input.fd, output.fd);
        } finally {
          await fileIo.close(output);
        }
      } finally {
        await fileIo.close(input);
      }
      const status = session.soundPackImport(stagedPath) as number;
      this.wsSoundActive = status === 0;
      this.soundError = status === 0 ? '' : `导入失败（${status}）`;
    } catch {
      this.soundError = '无法导入音效包';
    }
  }

  // 详情深度：根列表 0、一级详情 1、关于下的更新日志/新版本 2；深度增加为前进（自右滑入），减小为后退（自左滑入）。
  private destDepth(dest: string): number {
    if (dest === 'changelog' || dest === 'newRelease' || dest === 'proxy') { return 2; }
    return dest.length === 0 ? 0 : 1;
  }

  // dest 由 Index @Link 双向绑定：所有改 dest 的路径（列表点击、页内返回、系统返回）
  // 都经此 @Watch 统一触发转场，避免某条路径直写 dest 绕过动画或与 lastDest 脱节。
  private onDestChanged(): void {
    if (this.dest === this.lastDest) { return; }
    const forward: boolean = this.destDepth(this.dest) > this.destDepth(this.lastDest);
    this.lastDest = this.dest;
    this.paneDetail = this.dest;
    // 先落位移与透明度起点，下一帧再以系统 Navigation 默认转场同款弹簧曲线收尾；
    // 同一帧内直接 animateTo 起始值不会被渲染，动画会跳过；宽窄双栏共用同一详情容器。
    this.pageSlideX = forward ? TOKEN_PAGE_SLIDE_X : -TOKEN_PAGE_SLIDE_X;
    this.pageOpacity = 0;
    this.getUIContext().postFrameCallback({
      onFrame: (_frameTimeInNano: number): void => {
        animateTo({ curve: lobbyPageSpring() }, () => {
          this.pageSlideX = 0;
          this.pageOpacity = 1;
        });
      },
      onIdle: (_timeLeftInNano: number): void => {
      }
    });
  }

  @Builder
  private detailPage() {
    if (this.dest === 'player') {
      this.playerPage()
    } else if (this.dest === 'skin') {
      this.skinPage()
    } else if (this.dest === 'appearance') {
      this.appearancePage()
    } else if (this.dest === 'language') {
      this.languagePage()
    } else if (this.dest === 'workshop') {
      LobbyWorkshopPage({ contentPadding: this.contentPadding,
        contentMaxWidth: this.contentMaxWidth, isWide: this.isWide, onBackToSettings: () => { this.dest = ''; this.onDestChanged(); } })
    } else if (this.dest === 'storage') {
      LobbyStorageAboutPage({
        mode: 'storage',
        isWide: this.isWide,
        contentPadding: this.contentPadding,
        contentMaxWidth: this.contentMaxWidth,
        onBack: () => {
          this.dest = '';
          this.onDestChanged();
        }
      })
    } else if (this.dest === 'about') {
      LobbyStorageAboutPage({
        mode: 'about',
        isWide: this.isWide,
        contentPadding: this.contentPadding,
        contentMaxWidth: this.contentMaxWidth,
        onBack: () => {
          this.dest = '';
          this.onDestChanged();
        },
        onBackChangelog: () => {
          this.dest = 'changelog';
          this.paneDetail = 'changelog';
          this.onDestChanged();
        },
        onOpenProxy: () => {
          this.dest = 'proxy';
          this.paneDetail = 'proxy';
          this.onDestChanged();
        },
        onOpenNewRelease: () => {
          this.dest = 'newRelease';
          this.paneDetail = 'newRelease';
          this.onDestChanged();
        },
        onNewReleaseData: (json: string) => {
          this.newReleaseJson = json;
          this.dest = 'newRelease';
          this.paneDetail = 'newRelease';
          this.onDestChanged();
        }
      })
    } else if (this.dest === 'changelog') {
      LobbyStorageAboutPage({
        mode: 'changelog',
        isWide: this.isWide,
        contentPadding: this.contentPadding,
        contentMaxWidth: this.contentMaxWidth,
        onBack: () => {
          this.dest = 'about';
          this.onDestChanged();
        }
      })
    } else if (this.dest === 'proxy') {
      LobbyStorageAboutPage({
        mode: 'proxy',
        isWide: this.isWide,
        contentPadding: this.contentPadding,
        contentMaxWidth: this.contentMaxWidth,
        onBack: () => {
          this.dest = 'about';
          this.onDestChanged();
        }
      })
    } else if (this.dest === 'newRelease') {
      LobbyStorageAboutPage({
        mode: 'newRelease',
        newReleaseJson: this.newReleaseJson,
        isWide: this.isWide,
        contentPadding: this.contentPadding,
        contentMaxWidth: this.contentMaxWidth,
        onBack: () => {
          this.dest = 'about';
          this.paneDetail = 'about';
          this.onDestChanged();
        }
      })
    } else if (this.dest === 'spectate') {
      this.spectatePage()
    } else {
      this.playerPage()
    }
  }

  build() {
    if (this.isWide) {
      Row({ space: 0 }) {
        Column() {
          this.rootPage()
        }
        .width(this.paneWidth)
        .height('100%')
        Column()
          .width(1)
          .height('100%')
          .backgroundColor($r('sys.color.ohos_id_color_list_separator'))
        Column() {
          this.detailPage()
        }
        .layoutWeight(1)
        .height('100%')
        .translate({ x: this.pageSlideX })
        .opacity(this.pageOpacity)
      }
      .width('100%')
      .height('100%')
    } else {
      Column() {
        if (this.dest.length === 0) {
          this.rootPage()
        } else {
          this.detailPage()
        }
      }
      .width('100%')
      .height('100%')
      .translate({ x: this.pageSlideX })
      .opacity(this.pageOpacity)
    }
  }
}
