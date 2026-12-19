import { common } from '@kit.AbilityKit';
import { accentHexFor, lobbyFont, TOKEN_CARD_RADIUS, TOKEN_SCROLL_GAP, TOKEN_TOUCH_TARGET } from '../LobbyTheme';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import session from 'libmain.so';
import { LobbyBackHeader, LobbySectionHeader } from './LobbySettingsRows';
import { loadPixelMapFromPath, ResourceThumb, WorkshopPreview } from './LobbyWorkshopThumb';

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
  file: string;
  preview: string;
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

// 资源工坊页（槽位/本地库/目录/预览）：自 LobbySettingsPage 拆出，状态由父组件经回调回写。
@Component
export struct LobbyWorkshopPage {
  @StorageProp('lobbyAccent') accentIndex: number = 0;
  @StorageProp('lobbyUseMisans') useMisans: boolean = true;
  @Prop isWide: boolean = false;
  @State private wsSlot: number = 0;
  @State private wsSort: number = 0;
  @State private wsBusy: boolean = false;
  @State private wsError: string = '';
  @State private wsEntries: WsCatalogEntry[] = [];
  @State private wsLocal: WsLocalEntry[] = [];
  @State private wsSlots: WsSlotInfo[] = [];
  @State private wsQuery: string = '';
  @State private wsAppliedKey: string = '';
  @State private lightboxOpen: boolean = false;
  @State private lightboxTitle: string = '';
  @State private lightboxSubtitle: string = '';
  @State private lightboxPath: string = '';
  @State private lightboxBackdrop: number = 0;
  @State private lightboxZoom: boolean = false;
  @State private lightboxAction: string = '';
  @State private lightboxEntryId: string = '';
  @State private lightboxHash: string = '';
  @State private lightboxImage: image.PixelMap | undefined = undefined;
  @Prop contentPadding: number = 16;
  @Prop contentMaxWidth: number = 0;
  onBackToSettings: () => void = () => {
  };

  aboutToAppear(): void {
    this.refreshWorkshopLocal();
    try {
      this.applyCatalogSnapshot(JSON.parse(session.resourceCatalog() as string) as WsCatalogSnapshot);
    } catch {
    }
    this.startWorkshop();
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

  // 目录页打开先读当前快照秒显（上次会话已缓存的条目）再触发后台刷新；
  // 轮询按 revision 去重：版本号未变不重复全量解析与排序，顺序限流防长列表卡帧。
  private applyCatalogSnapshot(snapshot: WsCatalogSnapshot): void {
    this.wsBusy = snapshot.loading;
    this.wsError = snapshot.error ?? '';
    const cacheKey = `${snapshot.revision ?? 0}:${this.wsSort}:${this.wsQuery.trim().toLowerCase()}:${this.wsFolder()}`;
    if (cacheKey === this.wsAppliedKey && this.wsEntries.length > 0) {
      return;
    }
    this.wsAppliedKey = cacheKey;
    const folder = this.wsFolder();
    const needle = this.wsQuery.trim().toLowerCase();
    const visible = (snapshot.entries ?? []).filter((entry: WsCatalogEntry) => (folder.length === 0 || entry.folder === folder) &&
      (needle.length === 0 || entry.name.toLowerCase().includes(needle) || entry.author.toLowerCase().includes(needle)));
    if (this.wsSort === 1) {
      visible.sort((a: WsCatalogEntry, b: WsCatalogEntry) => a.author.localeCompare(b.author) || a.name.localeCompare(b.name));
    } else if (this.wsSort === 2) {
      visible.sort((a: WsCatalogEntry, b: WsCatalogEntry) => b.downloads - a.downloads || a.name.localeCompare(b.name));
    } else {
      visible.sort((a: WsCatalogEntry, b: WsCatalogEntry) => a.name.localeCompare(b.name));
    }
    this.wsEntries = visible.slice(0, 80);
    this.refreshWorkshopLocal();
  }

  private async pollWorkshop(): Promise<void> {
    for (let attempt = 0; attempt < 120; attempt++) {
      let loading = false;
      try {
        const snapshot = JSON.parse(session.resourceCatalog() as string) as WsCatalogSnapshot;
        loading = snapshot.loading;
        this.applyCatalogSnapshot(snapshot);
      } catch {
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

  private async openLightbox(path: string, title: string, subtitle: string, action: string, entryId: string, hash: string): Promise<void> {
    this.lightboxPath = path;
    this.lightboxTitle = title;
    this.lightboxSubtitle = subtitle;
    this.lightboxAction = action;
    this.lightboxEntryId = entryId;
    this.lightboxHash = hash;
    this.lightboxBackdrop = 0;
    this.lightboxZoom = false;
    this.lightboxImage = path.length > 0 ? await loadPixelMapFromPath(path) : undefined;
    this.lightboxOpen = true;
  }

  private openCatalogLightbox(entry: WsCatalogEntry): void {
    void (async (): Promise<void> => {
      let path = '';
      for (let attempt = 0; attempt < 14; attempt++) {
        path = session.resourcePreviewPath(entry.hash, entry.preview) as string;
        if (path.length > 0) {
          break;
        }
        await new Promise<void>((resolve) => setTimeout(resolve, 600));
      }
      const local = this.wsLocal.find((item: WsLocalEntry) => item.hash.length > 0 && item.hash === entry.hash);
      await this.openLightbox(path,
        entry.name,
        `${entry.author.length > 0 ? entry.author + ' · ' : ''}下载 ${entry.downloads}`,
        local === undefined ? 'download' : local.active ? 'rollback' : 'apply',
        local?.id ?? '',
        entry.hash);
    })();
  }

  private openLocalLightbox(entry: WsLocalEntry): void {
    const path = session.resourceLocalPath(this.wsSlot, entry.id, 1) as string;
    const filePath = path.length > 0 ? path : session.resourceLocalPath(this.wsSlot, entry.id, 0) as string;
    void this.openLightbox(filePath, entry.name,
      `${entry.author.length > 0 ? entry.author + ' · ' : ''}${entry.source === 'workshop' ? '工坊下载' : '本地导入'} · ${Math.max(1, Math.round(entry.size / 1024))} KB`,
      entry.active ? 'rollback' : 'apply', entry.id, entry.hash);
  }

  private runLightboxAction(): void {
    this.lightboxOpen = false;
    if (this.lightboxAction === 'download') {
      this.workshopAction(session.resourceDownload(this.lightboxHash) as number, '下载失败');
    } else if (this.lightboxAction === 'apply') {
      this.workshopAction(session.resourceApply(this.wsSlot, this.lightboxEntryId) as number, '应用失败');
    } else if (this.lightboxAction === 'rollback') {
      this.workshopAction(session.resourceClearPointer(this.wsSlot) as number, '回滚失败');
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
  private checkerboard() {
    Column() {
      Row() {
        Column().layoutWeight(1).height('100%').backgroundColor('#3A3F46')
        Column().layoutWeight(1).height('100%').backgroundColor('#23262B')
        Column().layoutWeight(1).height('100%').backgroundColor('#3A3F46')
        Column().layoutWeight(1).height('100%').backgroundColor('#23262B')
      }
      .width('100%').layoutWeight(1)
      Row() {
        Column().layoutWeight(1).height('100%').backgroundColor('#23262B')
        Column().layoutWeight(1).height('100%').backgroundColor('#3A3F46')
        Column().layoutWeight(1).height('100%').backgroundColor('#23262B')
        Column().layoutWeight(1).height('100%').backgroundColor('#3A3F46')
      }
      .width('100%').layoutWeight(1)
      Row() {
        Column().layoutWeight(1).height('100%').backgroundColor('#3A3F46')
        Column().layoutWeight(1).height('100%').backgroundColor('#23262B')
        Column().layoutWeight(1).height('100%').backgroundColor('#3A3F46')
        Column().layoutWeight(1).height('100%').backgroundColor('#23262B')
      }
      .width('100%').layoutWeight(1)
      Row() {
        Column().layoutWeight(1).height('100%').backgroundColor('#23262B')
        Column().layoutWeight(1).height('100%').backgroundColor('#3A3F46')
        Column().layoutWeight(1).height('100%').backgroundColor('#23262B')
        Column().layoutWeight(1).height('100%').backgroundColor('#3A3F46')
      }
      .width('100%').layoutWeight(1)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private lightboxSheet() {
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.TEXTUAL }) {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(20)
            .fontColor([$r('sys.color.ohos_id_color_text_primary')])
        }
        .width(40)
        .height(40)
        .accessibilityText('关闭预览')
        .onClick(() => {
          this.lightboxOpen = false;
        })
        Column({ space: 2 }) {
          Text(this.lightboxTitle)
            .fontFamily((this.useMisans ? 'MiSansSemibold' : ''))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('sys.color.ohos_id_color_text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(`${this.lightboxSubtitle} · 双击放大`)
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(12)
            .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        if (this.lightboxZoom) {
          Button('1:1', { buttonStyle: ButtonStyleMode.TEXTUAL })
            .height(TOKEN_TOUCH_TARGET) .fontColor(accentHexFor(this.accentIndex))
            .onClick(() => {
              this.lightboxZoom = false;
            })
        }
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      Stack({ alignContent: Alignment.Center }) {
        if (this.lightboxBackdrop === 0) {
          this.checkerboard()
        } else if (this.lightboxBackdrop === 1) {
          Column().width('100%').height('100%').backgroundColor('#101216')
        } else {
          Column().width('100%').height('100%').backgroundColor('#E7E9EE')
        }
        if (this.lightboxImage !== undefined) {
          Image(this.lightboxImage)
            .width('100%')
            .height('100%')
            .objectFit(this.lightboxZoom ? ImageFit.None : ImageFit.Contain)
            .gesture(TapGesture({ count: 2 }).onAction(() => {
              this.lightboxZoom = !this.lightboxZoom;
            }))
        } else {
          Text('正在加载高清预览…')
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(14)
            .fontColor($r('sys.color.ohos_id_color_text_secondary'))
        }
      }
      .width('100%')
      .layoutWeight(1)
      Row({ space: 8 }) {
        ForEach(['棋盘格', '深色', '浅色'], (label: string, index: number) => {
          Text(label)
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(13)
            .fontColor(this.lightboxBackdrop === index ? $r('sys.color.ohos_id_color_text_primary_contrary') : $r('sys.color.ohos_id_color_text_primary'))
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .backgroundColor(this.lightboxBackdrop === index ? accentHexFor(this.accentIndex) : $r('sys.color.ohos_id_color_component_normal'))
            .borderRadius(16)
            .onClick(() => {
              this.lightboxBackdrop = index;
            })
        }, (label: string) => label)
        Blank()
        if (this.lightboxAction === 'download') {
          Button('下载到本地库', { buttonStyle: ButtonStyleMode.EMPHASIZED })
            .height(40) .backgroundColor(accentHexFor(this.accentIndex))
            .onClick(() => {
              this.runLightboxAction();
            })
        } else if (this.lightboxAction === 'apply') {
          Button('应用', { buttonStyle: ButtonStyleMode.EMPHASIZED })
            .height(40) .backgroundColor(accentHexFor(this.accentIndex))
            .onClick(() => {
              this.runLightboxAction();
            })
        } else if (this.lightboxAction === 'rollback') {
          Button('回滚', { buttonStyle: ButtonStyleMode.NORMAL })
            .height(40) .fontColor($r('sys.color.ohos_id_color_text_primary'))
            .onClick(() => {
              this.runLightboxAction();
            })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10, bottom: 16 })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private workshopPage() {
    Scroll() {
      Row() {
        Column({ space: 8 }) {
        LobbyBackHeader({ title: '资源与工坊', showBack: !this.isWide, onBack: () => { this.onBackToSettings(); } })
        LobbySectionHeader({ title: '槽位' })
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
              .height(36) .backgroundColor(this.wsSlot === slot.index ? accentHexFor(this.accentIndex) : $r('sys.color.ohos_id_color_component_normal')) .fontColor(this.wsSlot === slot.index ? '#FFFFFF' : $r('sys.color.ohos_id_color_text_primary'))
              .margin({ right: 8, bottom: 8 })
              .onClick(() => {
                this.wsSlot = slot.index;
                this.wsAppliedKey = '';
                this.refreshWorkshopLocal();
                void this.pollWorkshop();
              })
          }, (slot: WsSlotInfo) => slot.folder)
        }
        .width('100%')
        LobbySectionHeader({ title: '本地资源库' })
        if (this.wsLocal.length === 0) {
          Row() {
            Text('暂无本地资源，可从工坊下载或导入')
              .fontFamily((this.useMisans ? 'MiSans' : ''))
              .fontSize(14)
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 10, bottom: 10 })
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(TOKEN_CARD_RADIUS)
        }
        ForEach(this.wsLocal, (entry: WsLocalEntry) => {
          Row({ space: 10 }) {
            ResourceThumb({ slot: this.wsSlot, entryId: entry.id })
              .accessibilityText('点击放大预览')
              .onClick(() => {
                this.openLocalLightbox(entry);
              })
            Column({ space: 2 }) {
              Text(entry.name)
                .fontFamily((this.useMisans ? 'MiSans' : ''))
                .fontSize(16)
                .fontColor($r('sys.color.ohos_id_color_text_primary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(`${entry.author.length > 0 ? entry.author + ' · ' : ''}${entry.source === 'workshop' ? '工坊下载' : '本地导入'} · ${Math.max(1, Math.round(entry.size / 1024))} KB${entry.active ? ' · 使用中' : ''}`)
                .fontFamily((this.useMisans ? 'MiSans' : ''))
                .fontSize(12)
                .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            if (!entry.active) {
              Button('应用', { buttonStyle: ButtonStyleMode.NORMAL })
                .height(TOKEN_TOUCH_TARGET) .fontColor($r('sys.color.ohos_id_color_text_primary'))
                .onClick(() => {
                  this.workshopAction(session.resourceApply(this.wsSlot, entry.id) as number, '应用失败');
                })
            } else {
              Button('回滚', { buttonStyle: ButtonStyleMode.TEXTUAL })
                .height(TOKEN_TOUCH_TARGET) .fontColor(accentHexFor(this.accentIndex))
                .onClick(() => {
                  this.workshopAction(session.resourceClearPointer(this.wsSlot) as number, '回滚失败');
                })
            }
            Button('删除', { buttonStyle: ButtonStyleMode.TEXTUAL })
              .height(TOKEN_TOUCH_TARGET) .fontColor(accentHexFor(this.accentIndex))
              .onClick(() => {
                this.workshopAction(session.resourceDelete(this.wsSlot, entry.id) as number, '删除失败');
              })
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 10, bottom: 10 })
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(TOKEN_CARD_RADIUS)
          .onClick(() => {
            this.openLocalLightbox(entry);
          })
        }, (entry: WsLocalEntry) => entry.id)
        Row({ space: 8 }) {
          Button('导入文件', { buttonStyle: ButtonStyleMode.NORMAL })
            .layoutWeight(1) .fontColor($r('sys.color.ohos_id_color_text_primary'))
            .height(44)
            .onClick(() => {
              void this.importWorkshopFile();
            })
          Button('恢复默认', { buttonStyle: ButtonStyleMode.TEXTUAL })
            .layoutWeight(1) .fontColor(accentHexFor(this.accentIndex))
            .height(44)
            .onClick(() => {
              this.workshopAction(session.resourceClearActive(this.wsSlot) as number, '恢复默认失败');
            })
        }
        .width('100%')
        LobbySectionHeader({ title: '工坊目录' })
        Search({ value: this.wsQuery, placeholder: '搜索名称或作者' })
          .width('100%')
          .height(40)
          .backgroundColor($r('sys.color.ohos_id_color_card_bg'))
          .onChange((value: string) => {
            this.wsQuery = value;
            this.wsAppliedKey = '';
            void this.pollWorkshop();
          })
        Row({ space: 8 }) {
          ForEach(['按名称', '按作者', '按下载量'], (label: string, sortIndex: number) => {
            Text(label)
              .fontFamily(lobbyFont(this.useMisans))
              .fontSize(12)
              .fontColor(this.wsSort === sortIndex ? $r('sys.color.ohos_id_color_text_primary_contrary') : $r('sys.color.ohos_id_color_text_primary'))
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .backgroundColor(this.wsSort === sortIndex ? accentHexFor(this.accentIndex) : $r('sys.color.ohos_id_color_component_normal'))
              .borderRadius(16)
              .onClick(() => {
                this.wsSort = sortIndex;
                this.wsAppliedKey = '';
                void this.pollWorkshop();
              })
          }, (label: string) => label)
          Blank()
          Button('刷新', { buttonStyle: ButtonStyleMode.TEXTUAL })
            .height(44) .fontColor(accentHexFor(this.accentIndex))
            .onClick(() => {
              this.startWorkshop();
            })
        }
        .width('100%')
        if (this.wsBusy) {
          Row({ space: 8 }) {
            LoadingProgress().width(18).height(18).color(accentHexFor(this.accentIndex))
            Text(this.wsEntries.length > 0 ? '后台刷新中，显示已缓存目录…' : '加载中…')
              .fontFamily((this.useMisans ? 'MiSans' : ''))
              .fontSize(14)
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          }
          .width('100%')
          .padding({ left: 4 })
        }
        if (this.wsError.length > 0) {
          Text(this.wsError)
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(13)
            .fontColor($r('sys.color.ohos_id_color_alert'))
            .width('100%')
        }
        if (!this.wsBusy && this.wsEntries.length === 0) {
          Row() {
            Text('暂无目录条目')
              .fontFamily((this.useMisans ? 'MiSans' : ''))
              .fontSize(14)
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 10, bottom: 10 })
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(TOKEN_CARD_RADIUS)
        }
        ForEach(this.wsEntries, (entry: WsCatalogEntry) => {
          Row({ space: 8 }) {
            WorkshopPreview({ url: entry.preview, hash: entry.hash })
            Column({ space: 2 }) {
              Text(entry.name)
                .fontFamily((this.useMisans ? 'MiSans' : ''))
                .fontSize(16)
                .fontColor($r('sys.color.ohos_id_color_text_primary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(`${entry.author.length > 0 ? entry.author + ' · ' : ''}下载 ${entry.downloads}`)
                .fontFamily((this.useMisans ? 'MiSans' : ''))
                .fontSize(12)
                .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            if (entry.downloaded) {
              Text(entry.active ? '使用中' : '已下载')
                .fontFamily((this.useMisans ? 'MiSans' : ''))
                .fontSize(13)
                .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            } else {
              Button('下载', { buttonStyle: ButtonStyleMode.NORMAL })
                .height(TOKEN_TOUCH_TARGET) .fontColor($r('sys.color.ohos_id_color_text_primary'))
                .onClick(() => {
                  this.workshopAction(session.resourceDownload(entry.hash) as number, '下载失败');
                })
            }
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 10, bottom: 10 })
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(TOKEN_CARD_RADIUS)
          .onClick(() => {
            this.openCatalogLightbox(entry);
          })
        }, (entry: WsCatalogEntry) => entry.key)
      }
      .width('100%')
      .padding({ left: this.contentPadding, right: this.contentPadding + (this.isWide ? TOKEN_SCROLL_GAP : 0), top: this.contentPadding, bottom: this.contentPadding })
      .constraintSize({ maxWidth: this.isWide ? 10000 : this.contentMaxWidth })
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height('100%')
    .margin({ right: this.isWide ? TOKEN_SCROLL_GAP : 0 })
    .scrollBar(BarState.Auto)
    .bindSheet($$this.lightboxOpen, this.lightboxSheet(), {
      detents: [SheetSize.LARGE],
      preferType: SheetType.BOTTOM,
      dragBar: true,
      title: { title: '预览' }
    })
  }

  build() {
    this.workshopPage()
  }
}
