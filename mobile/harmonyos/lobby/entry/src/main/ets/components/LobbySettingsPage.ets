import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import session from 'libmain.so';
import { GameLanguageOption } from '../LobbyData';
import { LobbyStorageAboutPage } from './LobbyStorageAboutPage';
import { copyLogText, loadLogContent } from './LogExport';

interface WsCatalogEntry {
  key: string;
  name: string;
  author: string;
  hash: string;
  category: string;
  folder: string;
  original: string;
  preview: string;
  ext: string;
  downloads: number;
  downloaded: boolean;
  active: boolean;
}

interface WsLocalEntry {
  id: string;
  name: string;
  author: string;
  source: string;
  hash: string;
  size: number;
  updatedAt: number;
  active: boolean;
}

interface WsSlotInfo {
  folder: string;
  label: string;
  index: number;
  isMap: boolean;
  entries: WsLocalEntry[];
}

interface WsCatalogSnapshot {
  revision: number;
  loading: boolean;
  error: string;
  entries: WsCatalogEntry[];
}

interface WsLibrarySnapshot {
  slots: WsSlotInfo[];
}



@Component
export struct WorkshopPreview {
  @Prop url: string = '';
  @Prop hash: string = '';
  @State private image: image.PixelMap | undefined = undefined;
  @State private failed: boolean = false;

  private async loadPreview(): Promise<void> {
    if (this.url.length === 0) {
      this.failed = true;
      return;
    }
    try {
      let path = '';
      for (let attempt = 0; attempt < 14; attempt++) {
        path = session.resourcePreviewPath(this.hash, this.url) as string;
        if (path.length > 0) {
          break;
        }
        await new Promise<void>((resolve) => setTimeout(resolve, 600));
      }
      if (path.length === 0) {
        this.failed = true;
        return;
      }
      const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      try {
        const stat = fileIo.statSync(path);
        const buffer = new ArrayBuffer(stat.size);
        const read = fileIo.readSync(file.fd, buffer);
        const source = image.createImageSource(read === stat.size ? buffer : buffer.slice(0, read));
        this.image = await source.createPixelMap();
      } finally {
        fileIo.closeSync(file);
      }
    } catch {
      this.failed = true;
    }
  }

  aboutToAppear(): void {
    void this.loadPreview();
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.image !== undefined) {
        Image(this.image)
          .width(56)
          .height(56)
          .objectFit(ImageFit.Contain)
      } else if (!this.failed) {
        LoadingProgress().width(18).height(18)
      } else {
        SymbolGlyph($r('sys.symbol.magnifyingglass'))
          .fontSize(22)
          .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
      }
    }
    .width(56)
    .height(56)
    .borderRadius(10)
    .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
  }
}

@Component
export struct LobbySettingsPage {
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
  @Link occupied: boolean;
  @Link sortByPing: boolean;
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
  @Link gameMainVolume: number;
  @Link gameAmbientVolume: number;
  @Link gameEffectsVolume: number;
  @Link gameUiVolume: number;
  @Link gameDragSmooth: number;
  @Link gameDragSpeed: number;
  @Prop frameRates: number[] = [];
  @Prop currentRefreshRate: number = 0;
  @Prop contentPadding: number = 0;
  onSettingChanged: (key: string, value: boolean | number | string) => void = () => {
  };
  onAppearanceChanged: () => void = () => {
  };
  onFrameRateSelected: (index: number) => void = () => {
  };
  onOccupiedChanged: (value: boolean) => void = () => {
  };
  onClearPings: () => void = () => {
  };
  @Link dest: string;
  @State private wsSlot: number = 0;
  @State private wsSort: number = 0;
  @State private wsBusy: boolean = false;
  @State private wsError: string = '';
  @State private wsEntries: WsCatalogEntry[] = [];
  @State private wsLocal: WsLocalEntry[] = [];
  @State private wsSlots: WsSlotInfo[] = [];
  @State private wsSoundActive: boolean = false;

  private frameRateStatus(): string {
    if (this.currentRefreshRate <= 0) {
      return '无法读取当前屏幕刷新率';
    }
    if (this.frameRate === this.currentRefreshRate) {
      return `当前屏幕刷新率 ${this.currentRefreshRate} Hz`;
    }
    return `当前屏幕刷新率 ${this.currentRefreshRate} Hz；所选 ${this.frameRate} Hz 仅作请求，系统可能按屏幕刷新率运行`;
  }

  private playerSummary(): string {
    const name = this.playerName.length > 0 ? this.playerName : '默认玩家名';
    return this.playerClan.length > 0 ? `${name} · [${this.playerClan}]` : name;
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
  private entryRow(title: string, summary: string, target: string) {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text(title)
          .fontSize(16)
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
        Text(summary)
          .fontSize(12)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(18)
        .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
    .borderRadius(14)
    .margin({ bottom: 8 })
    .onClick(() => {
      this.dest = target;
      if (target === 'workshop') {
        this.refreshWorkshopLocal();
        this.startWorkshop();
      }
      if (target === 'spectate') {
        this.wsSoundActive = (session.soundPackActive() as number) !== 0;
      }
    })
  }

  @Builder
  private backHeader(title: string) {
    Row({ space: 8 }) {
      SymbolGlyph($r('sys.symbol.chevron_left'))
        .fontSize(22)
        .fontColor([$r('sys.color.ohos_id_color_text_primary')])
        .onClick(() => {
          this.dest = '';
        })
      Text(title)
        .fontSize(20)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.ohos_id_color_text_primary'))
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 2, bottom: 10 })
  }

  @Builder
  private choiceRow(label: string, group: string, checked: boolean, onSelect: () => void) {
    Row() {
      Text(label)
        .fontSize(16)
        .fontColor($r('sys.color.ohos_id_color_text_primary'))
        .layoutWeight(1)
      Radio({ value: `${group}-${label}`, group })
        .checked(checked)
        .onChange((value: boolean) => {
          if (value) {
            onSelect();
          }
        })
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
    .borderRadius(14)
    .margin({ bottom: 8 })
    .onClick(() => {
      onSelect();
    })
  }

  @Builder
  private switchRow(title: string, isOn: boolean, onChange: (value: boolean) => void) {
    Row() {
      Text(title)
        .fontSize(16)
        .fontColor($r('sys.color.ohos_id_color_text_primary'))
        .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn })
        .onChange((value: boolean) => {
          onChange(value);
        })
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
    .borderRadius(14)
    .margin({ bottom: 8 })
  }

  @Builder
  private sliderRow(title: string, value: number, min: number, max: number, onChange: (value: number) => void) {
    Row({ space: 12 }) {
      Text(title)
        .fontSize(16)
        .fontColor($r('sys.color.ohos_id_color_text_primary'))
        .width(110)
      Slider({ value, min, max, step: 1 })
        .layoutWeight(1)
        .onChange((next: number) => {
          onChange(Math.round(next));
        })
      Text(`${Math.round(value)}`)
        .fontSize(14)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
        .width(36)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
    .borderRadius(14)
  }

  @Builder
  private rootPage() {
    List({ space: 12 }) {
      ListItemGroup({ header: () => { this.sectionHeader('账号与外观'); } }) {
        ListItem() {
          this.entryRow('玩家', this.playerSummary(), 'player')
        }
        ListItem() {
          this.entryRow('他人皮肤', ['官方', '社区', '不下载', '自定义 URL', 'DDStats'][this.skinSource] ?? '官方', 'skin')
        }
        ListItem() {
          this.entryRow('外观', ['跟随系统', '浅色', '深色'][this.appearance] ?? '跟随系统', 'appearance')
        }
        ListItem() {
          this.entryRow('语言', this.languageLabel, 'language')
        }
      }
      ListItemGroup({ header: () => { this.sectionHeader('观战与性能'); } }) {
        ListItem() {
          this.entryRow('观战', `${this.frameRate} Hz${this.vsync ? ' · VSync' : ''}`, 'spectate')
        }
        ListItem() {
          this.entryRow('资源与工坊', '贴图工坊、本地导入与当前应用', 'workshop')
        }
        ListItem() {
          this.entryRow('服务器', this.occupied ? '仅看有人 · 按 Ping 排序' : '全部服务器', 'server')
        }
        ListItem() {
          this.entryRow('存储与缓存', '查看占用、清理缓存与诊断日志', 'storage')
        }
        ListItem() {
          this.entryRow('关于', '版本与开源信息', 'about')
        }
      }
    }
    .width('100%')
    .height('100%')
    .padding(this.contentPadding)
    .scrollBar(BarState.Off)
  }

  @Builder
  private playerPage() {
    Scroll() {
      Column({ space: 12 }) {
        this.backHeader('玩家')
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
              this.onSettingChanged('playerName', value);
            })
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(14)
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
              this.onSettingChanged('playerClan', value);
            })
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(14)
      }
      .width('100%')
      .padding(this.contentPadding)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
  }

  @Builder
  private skinPage() {
    Scroll() {
      Column({ space: 12 }) {
        this.backHeader('他人皮肤')
        this.sectionHeader('下载来源')
        ForEach(['官方', '社区', '不下载', '自定义 URL', 'DDStats'], (label: string, index: number) => {
          this.choiceRow(label, 'skin-source', this.skinSource === index, () => {
            this.skinSource = index;
            this.onSettingChanged('skinSource', index);
          })
        }, (label: string) => label)
        if (this.skinSource === 3) {
          TextInput({ text: this.skinUrl, placeholder: 'https://example.com/skin/' })
            .width('100%')
            .maxLength(100)
            .onChange((value: string) => {
              this.skinUrl = value;
              this.onSettingChanged('skinUrl', value);
            })
        }
      }
      .width('100%')
      .padding(this.contentPadding)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
  }

  @Builder
  private appearancePage() {
    Scroll() {
      Column({ space: 12 }) {
        this.backHeader('外观')
        this.sectionHeader('主题模式')
        ForEach(['跟随系统', '浅色', '深色'], (label: string, index: number) => {
          this.choiceRow(label, 'appearance', this.appearance === index, () => {
            this.appearance = index;
            this.onAppearanceChanged();
            this.onSettingChanged('appearance', index);
          })
        }, (label: string) => label)
      }
      .width('100%')
      .padding(this.contentPadding)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
  }

  @Builder
  private languagePage() {
    Scroll() {
      Column({ space: 12 }) {
        this.backHeader('语言')
        this.sectionHeader('游戏语言')
        ForEach(this.languages, (option: GameLanguageOption) => {
          this.choiceRow(option.label, 'language', this.languageFileSel === option.file, () => {
            this.languageFileSel = option.file;
            this.onSettingChanged('languageFileSel', option.file === '' ? 'english' : option.file);
          })
        }, (option: GameLanguageOption) => `${option.label}-${option.file}`)
      }
      .width('100%')
      .padding(this.contentPadding)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
  }

  @Builder
  private spectatePage() {
    Scroll() {
      Column({ space: 12 }) {
        this.backHeader('观战')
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
                this.frameRate = this.frameRates[index];
                this.onFrameRateSelected(index);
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
        this.switchRow('进服自动切自由视角', this.autoSpectate, (value: boolean) => {
          this.autoSpectate = value;
          this.onSettingChanged('autoSpectate', value);
        })
        this.switchRow('隐藏观战触控 HUD', this.hideHud, (value: boolean) => {
          this.hideHud = value;
          this.onSettingChanged('hideHud', value);
        })
        this.switchRow('垂直同步', this.vsync, (value: boolean) => {
          this.vsync = value;
          this.onSettingChanged('vsync', value);
        })
        this.switchRow('自动录制回放', this.autoDemoRecord, (value: boolean) => {
          this.autoDemoRecord = value;
          this.onSettingChanged('autoDemo', value);
        })
        Row() {
          Text('保留回放数')
            .fontSize(16)
            .fontColor($r('sys.color.ohos_id_color_text_primary'))
          Blank()
          Select([{ value: '无限' }, { value: '5 个' }, { value: '10 个' }, { value: '20 个' }, { value: '50 个' }, { value: '100 个' }])
            .selected([0, 5, 10, 20, 50, 100].indexOf(this.autoDemoMax))
            .value(['无限', '5 个', '10 个', '20 个', '50 个', '100 个'][[0, 5, 10, 20, 50, 100].indexOf(this.autoDemoMax)] ?? '20 个')
            .onSelect((index: number) => {
              this.autoDemoMax = [0, 5, 10, 20, 50, 100][index];
              this.onSettingChanged('autoDemoMax', this.autoDemoMax);
            })
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(14)
        this.sectionHeader('画面')
        this.switchRow('显示 FPS', this.gameShowFps, (value: boolean) => {
          this.gameShowFps = value;
          this.onSettingChanged('gameFps', value);
        })
        this.switchRow('显示昵称', this.gameNameplates, (value: boolean) => {
          this.gameNameplates = value;
          this.onSettingChanged('gameNameplates', value);
        })
        this.switchRow('显示战队', this.gameNameplatesClan, (value: boolean) => {
          this.gameNameplatesClan = value;
          this.onSettingChanged('gameClan', value);
        })
        this.switchRow('他人钩索辅助线', this.gameHookGuide, (value: boolean) => {
          this.gameHookGuide = value;
          this.onSettingChanged('gameHookGuide', value);
        })
        Row() {
          Text('非同队玩家')
            .fontSize(16)
            .fontColor($r('sys.color.ohos_id_color_text_primary'))
          Blank()
          Select([{ value: '关闭' }, { value: '开启' }, { value: '仅同队' }])
            .selected(this.gameOtherTeams)
            .value(['关闭', '开启', '仅同队'][this.gameOtherTeams] ?? '开启')
            .onSelect((index: number) => {
              this.gameOtherTeams = index;
              this.onSettingChanged('gameOtherTeams', index);
            })
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(14)
        this.switchRow('聊天框', this.gameShowChat, (value: boolean) => {
          this.gameShowChat = value;
          this.onSettingChanged('gameChat', value);
        })
        this.switchRow('击杀提示', this.gameShowKillfeed, (value: boolean) => {
          this.gameShowKillfeed = value;
          this.onSettingChanged('gameKillFeed', value);
        })
        this.switchRow('地图高细节', this.gameHighDetail, (value: boolean) => {
          this.gameHighDetail = value;
          this.onSettingChanged('gameHighDetail', value);
        })
        this.switchRow('显示服务器 MOTD', this.gameShowMotd, (value: boolean) => {
          this.gameShowMotd = value;
          this.onSettingChanged('gameMotd', value);
        })
        this.sectionHeader('音量')
        this.sliderRow('主音量', this.gameMainVolume, 0, 100, (value: number) => {
          this.gameMainVolume = value;
          this.onSettingChanged('gameMainVol', value);
        })
        this.sliderRow('环境音量', this.gameAmbientVolume, 0, 100, (value: number) => {
          this.gameAmbientVolume = value;
          this.onSettingChanged('gameAmbientVol', value);
        })
        this.sliderRow('音效音量', this.gameEffectsVolume, 0, 100, (value: number) => {
          this.gameEffectsVolume = value;
          this.onSettingChanged('gameEffectsVol', value);
        })
        this.sliderRow('界面音量', this.gameUiVolume, 0, 100, (value: number) => {
          this.gameUiVolume = value;
          this.onSettingChanged('gameUiVol', value);
        })
        this.sectionHeader('自由视角')
        this.sliderRow('拖拽平滑', this.gameDragSmooth, 0, 100, (value: number) => {
          this.gameDragSmooth = value;
          this.onSettingChanged('gameDragSmooth', value);
        })
        this.sliderRow('拖动速度', this.gameDragSpeed, 50, 300, (value: number) => {
          this.gameDragSpeed = value;
          this.onSettingChanged('gameDragSpeed', value);
        })
        this.sectionHeader('音效包')
        Row({ space: 8 }) {
          Text(this.wsSoundActive ? '自定义音效包' : '默认')
            .fontSize(16)
            .fontColor($r('sys.color.ohos_id_color_text_primary'))
            .layoutWeight(1)
          Button('导入音效 ZIP', { buttonStyle: ButtonStyleMode.NORMAL })
            .height(40)
            .onClick(() => {
              void this.importSoundFile();
            })
          if (this.wsSoundActive) {
            Button('恢复默认', { buttonStyle: ButtonStyleMode.TEXTUAL })
              .height(40)
              .onClick(() => {
                const status = session.soundPackClear() as number;
                this.wsSoundActive = status !== 0;
                this.wsError = status === 0 ? '' : `恢复默认失败（${status}）`;
              })
          }
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(14)
        if (this.wsError.length > 0) {
          Text(this.wsError)
            .fontSize(13)
            .fontColor($r('sys.color.ohos_id_color_alert'))
            .width('100%')
        }
      }
      .width('100%')
      .padding(this.contentPadding)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
  }

  @Builder
  private serverSettingsPage() {
    Scroll() {
      Column({ space: 12 }) {
        this.backHeader('服务器')
        this.switchRow('只显示有玩家的服务器', this.occupied, (value: boolean) => {
          this.occupied = value;
          this.onOccupiedChanged(value);
        })
        this.switchRow('按 Ping 排序', this.sortByPing, (value: boolean) => {
          this.sortByPing = value;
          this.onSettingChanged('sortByPing', value);
        })
        Button('查看诊断日志', { buttonStyle: ButtonStyleMode.NORMAL })
          .width('100%')
          .height(44)
          .onClick(() => {
            const content = loadLogContent(this.getUIContext().getHostContext() as common.UIAbilityContext);
            AlertDialog.show({
              title: '诊断日志',
              message: content,
              primaryButton: { value: '关闭', action: () => {} },
              secondaryButton: {
                value: '复制日志',
                action: () => {
                  void copyLogText(content);
                }
              },
            });
          })
      }
      .width('100%')
      .padding(this.contentPadding)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
  }

  private wsFolder(): string {
    return this.wsSlots[this.wsSlot]?.folder ?? '';
  }

  private refreshWorkshopLocal(): void {
    try {
      const snapshot = JSON.parse(session.resourceLibrary() as string) as WsLibrarySnapshot;
      this.wsSlots = snapshot.slots ?? [];
      this.wsLocal = this.wsSlots[this.wsSlot]?.entries ?? [];
    } catch {
      this.wsLocal = [];
    }
  }

  private async pollWorkshop(): Promise<void> {
    for (let attempt = 0; attempt < 80; attempt++) {
      let loading = false;
      try {
        const snapshot = JSON.parse(session.resourceCatalog() as string) as WsCatalogSnapshot;
        loading = snapshot.loading;
        this.wsBusy = snapshot.loading;
        this.wsError = snapshot.error ?? '';
        const folder = this.wsFolder();
        const visible = (snapshot.entries ?? []).filter((entry: WsCatalogEntry) => folder.length === 0 || entry.folder === folder);
        if (this.wsSort === 1) {
          visible.sort((a: WsCatalogEntry, b: WsCatalogEntry) => a.author.localeCompare(b.author) || a.name.localeCompare(b.name));
        } else if (this.wsSort === 2) {
          visible.sort((a: WsCatalogEntry, b: WsCatalogEntry) => b.downloads - a.downloads || a.name.localeCompare(b.name));
        } else {
          visible.sort((a: WsCatalogEntry, b: WsCatalogEntry) => a.name.localeCompare(b.name));
        }
        this.wsEntries = visible;
        this.refreshWorkshopLocal();
      } catch {
        // Transient snapshot races (length changing mid-read) retry below.
        await new Promise<void>((resolve) => setTimeout(resolve, 500));
        continue;
      }
      if (!loading) {
        return;
      }
      await new Promise<void>((resolve) => setTimeout(resolve, 500));
    }
    this.wsBusy = false;
  }

  private startWorkshop(): void {
    session.resourceRefresh();
    void this.pollWorkshop();
  }

  private workshopAction(status: number, failure: string): void {
    this.wsError = status === 0 ? '' : `${failure}（${status}）`;
    this.refreshWorkshopLocal();
    if (status === 0) {
      void this.pollWorkshop();
    }
  }

  private async importWorkshopFile(): Promise<void> {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const slot = this.wsSlots[this.wsSlot];
      const isMap = slot?.isMap ?? false;
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = [isMap ? '地图文件|.map' : 'PNG 图片|.png'];
      const selection = await new picker.DocumentViewPicker(context).select(options);
      if (selection.length === 0) {
        return;
      }
      const uriName = new fileUri.FileUri(selection[0]).name;
      const displayName = uriName.replace(/\.(png|map)$/i, '');
      const stagedPath = `${context.cacheDir}/workshop-import${isMap ? '.map' : '.png'}`;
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
      const status = session.resourceImport(this.wsSlot, stagedPath, displayName) as number;
      this.workshopAction(status, '导入失败');
    } catch {
      this.wsError = '无法导入资源';
    }
  }

  @Builder
  private workshopPage() {
    Scroll() {
      Column({ space: 12 }) {
        this.backHeader('资源与工坊')
        this.sectionHeader('槽位')
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.wsSlots.length > 0 ? this.wsSlots : [
            { folder: 'game', label: '游戏', index: 0, isMap: false, entries: [] },
            { folder: 'entities', label: 'DDNet 实体层', index: 1, isMap: false, entries: [] },
            { folder: 'entity_bg', label: '实体层背景图', index: 2, isMap: true, entries: [] },
            { folder: 'hud', label: 'HUD', index: 3, isMap: false, entries: [] },
            { folder: 'particles', label: '粒子', index: 4, isMap: false, entries: [] },
            { folder: 'emoticons', label: '表情', index: 5, isMap: false, entries: [] },
            { folder: 'extras', label: '其他', index: 6, isMap: false, entries: [] },
          ], (slot: WsSlotInfo) => {
            Button(slot.label, { buttonStyle: this.wsSlot === slot.index ? ButtonStyleMode.EMPHASIZED : ButtonStyleMode.NORMAL })
              .height(36)
              .margin({ right: 8, bottom: 8 })
              .onClick(() => {
                this.wsSlot = slot.index;
                this.refreshWorkshopLocal();
                void this.pollWorkshop();
              })
          }, (slot: WsSlotInfo) => slot.folder)
        }
        .width('100%')
        this.sectionHeader('本地资源库')
        if (this.wsLocal.length === 0) {
          Row() {
            Text('暂无本地资源，可从工坊下载或导入')
              .fontSize(14)
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
        ForEach(this.wsLocal, (entry: WsLocalEntry) => {
          Row({ space: 8 }) {
            Column({ space: 2 }) {
              Text(entry.name)
                .fontSize(16)
                .fontColor($r('sys.color.ohos_id_color_text_primary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(`${entry.author.length > 0 ? entry.author + ' · ' : ''}${entry.source === 'workshop' ? '工坊下载' : '本地导入'} · ${Math.max(1, Math.round(entry.size / 1024))} KB${entry.active ? ' · 使用中' : ''}`)
                .fontSize(12)
                .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            if (!entry.active) {
              Button('应用', { buttonStyle: ButtonStyleMode.NORMAL })
                .height(36)
                .onClick(() => {
                  this.workshopAction(session.resourceApply(this.wsSlot, entry.id) as number, '应用失败');
                })
            }
            Button('删除', { buttonStyle: ButtonStyleMode.TEXTUAL })
              .height(36)
              .onClick(() => {
                this.workshopAction(session.resourceDelete(this.wsSlot, entry.id) as number, '删除失败');
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }, (entry: WsLocalEntry) => entry.id)
        Row({ space: 8 }) {
          Button('导入文件', { buttonStyle: ButtonStyleMode.NORMAL })
            .layoutWeight(1)
            .height(44)
            .onClick(() => {
              void this.importWorkshopFile();
            })
          Button('恢复默认', { buttonStyle: ButtonStyleMode.TEXTUAL })
            .layoutWeight(1)
            .height(44)
            .onClick(() => {
              this.workshopAction(session.resourceClearActive(this.wsSlot) as number, '恢复默认失败');
            })
        }
        .width('100%')
        this.sectionHeader('工坊目录')
        Row({ space: 8 }) {
          Select([{ value: '按名称' }, { value: '按作者' }, { value: '按下载量' }])
            .selected(this.wsSort)
            .value(['按名称', '按作者', '按下载量'][this.wsSort] ?? '按名称')
            .onSelect((index: number) => {
              this.wsSort = index;
              void this.pollWorkshop();
            })
          Blank()
          Button('刷新', { buttonStyle: ButtonStyleMode.TEXTUAL })
            .height(36)
            .onClick(() => {
              this.startWorkshop();
            })
        }
        .width('100%')
        if (this.wsBusy) {
          Row({ space: 8 }) {
            LoadingProgress().width(18).height(18)
            Text('加载中…')
              .fontSize(14)
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          }
          .width('100%')
          .padding({ left: 4 })
        }
        if (this.wsError.length > 0) {
          Text(this.wsError)
            .fontSize(13)
            .fontColor($r('sys.color.ohos_id_color_alert'))
            .width('100%')
        }
        if (!this.wsBusy && this.wsEntries.length === 0) {
          Row() {
            Text('暂无目录条目')
              .fontSize(14)
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
        ForEach(this.wsEntries, (entry: WsCatalogEntry) => {
          Row({ space: 8 }) {
            WorkshopPreview({ url: entry.preview, hash: entry.hash })
            Column({ space: 2 }) {
              Text(entry.name)
                .fontSize(16)
                .fontColor($r('sys.color.ohos_id_color_text_primary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(`${entry.author.length > 0 ? entry.author + ' · ' : ''}下载 ${entry.downloads}`)
                .fontSize(12)
                .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            if (entry.downloaded) {
              Text(entry.active ? '使用中' : '已下载')
                .fontSize(13)
                .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            } else {
              Button('下载', { buttonStyle: ButtonStyleMode.NORMAL })
                .height(36)
                .onClick(() => {
                  this.workshopAction(session.resourceDownload(entry.hash) as number, '下载失败');
                })
            }
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }, (entry: WsCatalogEntry) => entry.key)
      }
      .width('100%')
      .padding(this.contentPadding)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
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
      this.wsError = status === 0 ? '' : `导入失败（${status}）`;
    } catch {
      this.wsError = '无法导入音效包';
    }
  }

  build() {
    if (this.dest === 'player') {
      this.playerPage()
    } else if (this.dest === 'skin') {
      this.skinPage()
    } else if (this.dest === 'appearance') {
      this.appearancePage()
    } else if (this.dest === 'language') {
      this.languagePage()
    } else if (this.dest === 'workshop') {
      this.workshopPage()
    } else if (this.dest === 'storage') {
      LobbyStorageAboutPage({
        mode: 'storage',
        contentPadding: this.contentPadding,
        onBack: () => {
          this.dest = '';
        }
      })
    } else if (this.dest === 'about') {
      LobbyStorageAboutPage({
        mode: 'about',
        contentPadding: this.contentPadding,
        onBack: () => {
          this.dest = '';
        },
        onBackChangelog: () => {
          this.dest = 'changelog';
        }
      })
    } else if (this.dest === 'changelog') {
      LobbyStorageAboutPage({
        mode: 'changelog',
        contentPadding: this.contentPadding,
        onBack: () => {
          this.dest = 'about';
        }
      })
    } else if (this.dest === 'spectate') {
      this.spectatePage()
    } else if (this.dest === 'server') {
      this.serverSettingsPage()
    } else {
      this.rootPage()
    }
  }
}
