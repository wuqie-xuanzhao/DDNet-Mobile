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
  @State private wsSoundActive: boolean = false;
  @State private wsSoundError: string = '';
  private queryTimer: number = -1;
  @Prop contentPadding: number = 16;
  @Prop contentMaxWidth: number = 0;
  liveSession: boolean = false;
  onBackToSettings: () => void = () => {
  };

  aboutToDisappear(): void {
    if (this.queryTimer >= 0) {
      clearTimeout(this.queryTimer);
      this.queryTimer = -1;
    }
  }

  aboutToAppear(): void {
    this.refreshWorkshopLocal();
    try {
      this.wsSoundActive = (session.soundPackActive() as number) !== 0;
    } catch {
      this.wsSoundActive = false;
    }
    try {
      this.applyCatalogSnapshot(JSON.parse(session.resourceCatalogQuery(this.wsFolder(), this.wsQuery, this.catalogSortWire()) as string) as WsCatalogSnapshot);
    } catch {
    }
    this.startWorkshop();
  }

  private catalogSortWire(): number {
    return this.wsSort;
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
    this.wsEntries = (snapshot.entries ?? []).slice(0, 80);
    this.refreshWorkshopLocal();
  }

  private async pollWorkshop(): Promise<void> {
    for (let attempt = 0; attempt < 120; attempt++) {
      let loading = false;
      try {
        const snapshot = JSON.parse(session.resourceCatalogQuery(this.wsFolder(), this.wsQuery, this.catalogSortWire()) as string) as WsCatalogSnapshot;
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

  private reloadActionForFolder(folder: string): number {
    if (folder === 'game') return 9;
    if (folder === 'entities') return 10;
    if (folder === 'entity_bg') return 16;
    if (folder === 'hud') return 11;
    if (folder === 'particles') return 12;
    if (folder === 'emoticons') return 13;
    if (folder === 'extras') return 14;
    return 0;
  }

  private async waitLiveReloadAction(action: number): Promise<void> {
    if (action === 0 || !this.liveSession) {
      return;
    }
    let request = 0;
    try {
      request = session.requestResourceReload(action) as number;
    } catch {
      request = 0;
    }
    if (request === 0) {
      this.wsError = '引擎未能排队应用资源';
      return;
    }
    try {
      for (let attempt = 0; attempt < 200; attempt++) {
        await new Promise<void>((resolve) => setTimeout(resolve, 100));
        const status = session.resourceReloadResult(request) as number;
        if (status === 0) {
          continue;
        }
        if (status !== 1) {
          this.wsError = `引擎未能应用资源（${status}）`;
        }
        return;
      }
      session.cancelResourceReload(request);
      this.wsError = '引擎未能应用资源（超时）';
    } catch {
      this.wsError = '引擎未能应用资源';
    }
  }

  private applySoundStatus(status: number, failure: string): void {
    try {
      this.wsSoundActive = (session.soundPackActive() as number) !== 0;
    } catch {
      this.wsSoundActive = false;
    }
    this.wsSoundError = status === 0 ? '' : `${failure}（${status}）`;
    if (status === 0 && this.liveSession) {
      void this.waitLiveReloadAction(15);
    }
  }

  private async importSoundPack(): Promise<void> {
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
      this.applySoundStatus(session.soundPackImport(stagedPath) as number, '导入失败');
    } catch {
      this.wsSoundError = '无法导入音效包';
    }
  }

  private workshopAction(status: number, failure: string, reload: boolean = false): void {
    this.wsError = status === 0 ? '' : `${failure}（${status}）`;
    this.refreshWorkshopLocal();
    if (status === 0) {
      void this.pollWorkshop();
      if (reload && this.liveSession) {
        void this.waitLiveReloadAction(this.reloadActionForFolder(this.wsFolder()));
      }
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
      this.workshopAction(session.resourceApply(this.wsSlot, this.lightboxEntryId) as number, '应用失败', true);
    } else if (this.lightboxAction === 'rollback') {
      this.workshopAction(session.resourceClearActive(this.wsSlot) as number, '恢复默认失败', true);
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
          Image($r('app.media.ph_x'))
          .width(20)
          .height(20)
          .objectFit(ImageFit.Contain)
          .fillColor($r('sys.color.ohos_id_color_text_primary'))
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
          Button('恢复默认', { buttonStyle: ButtonStyleMode.NORMAL })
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
        if (this.liveSession) {
          LobbySectionHeader({ title: '音效包' })
          Column({ space: 8 }) {
            Row({ space: 8 }) {
              Text(this.wsSoundActive ? '自定义音效包' : '默认')
                .fontFamily(lobbyFont(this.useMisans))
                .fontSize(16)
                .fontColor($r('sys.color.ohos_id_color_text_primary'))
                .layoutWeight(1)
              Button('导入音效 ZIP', { buttonStyle: ButtonStyleMode.NORMAL })
                .height(TOKEN_TOUCH_TARGET)
                .fontColor($r('sys.color.ohos_id_color_text_primary'))
                .onClick(() => {
                  void this.importSoundPack();
                })
              if (this.wsSoundActive) {
                Button('恢复默认', { buttonStyle: ButtonStyleMode.TEXTUAL })
                  .height(TOKEN_TOUCH_TARGET)
                  .fontColor(accentHexFor(this.accentIndex))
                  .onClick(() => {
                    this.applySoundStatus(session.soundPackClear() as number, '恢复默认失败');
                  })
              }
            }
            .width('100%')
            if (this.wsSoundError.length > 0) {
              Text(this.wsSoundError)
                .fontFamily(lobbyFont(this.useMisans))
                .fontSize(13)
                .fontColor($r('sys.color.ohos_id_color_alert'))
                .width('100%')
            }
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 10, bottom: 10 })
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(TOKEN_CARD_RADIUS)
        }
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
                  this.workshopAction(session.resourceApply(this.wsSlot, entry.id) as number, '应用失败', true);
                })
            } else {
              Button('恢复默认', { buttonStyle: ButtonStyleMode.TEXTUAL })
                .height(TOKEN_TOUCH_TARGET) .fontColor(accentHexFor(this.accentIndex))
                .onClick(() => {
                  this.workshopAction(session.resourceClearActive(this.wsSlot) as number, '恢复默认失败', true);
                })
            }
            Button('删除', { buttonStyle: ButtonStyleMode.TEXTUAL })
              .height(TOKEN_TOUCH_TARGET) .fontColor(accentHexFor(this.accentIndex))
              .onClick(() => {
                AlertDialog.show({
                  title: '删除资源？',
                  message: entry.active
                    ? `「${entry.name}」正在使用中，删除后该槽位会恢复默认资源。`
                    : `将删除「${entry.name}」，此操作无法撤销。`,
                  primaryButton: {
                    value: '删除',
                    fontColor: '#FF3B30',
                    action: () => {
                      this.workshopAction(session.resourceDelete(this.wsSlot, entry.id) as number, '删除失败', true);
                    }
                  },
                  secondaryButton: {
                    value: '取消',
                    action: () => {
                    }
                  }
                });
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
              this.workshopAction(session.resourceClearActive(this.wsSlot) as number, '恢复默认失败', true);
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
            if (this.queryTimer >= 0) {
              clearTimeout(this.queryTimer);
            }
            this.queryTimer = setTimeout(() => {
              this.queryTimer = -1;
              void this.pollWorkshop();
            }, 300);
          })
        Row({ space: 8 }) {
          ForEach(['默认', '名称 A-Z', '名称 Z-A', '作者', '下载量'], (label: string, sortIndex: number) => {
            Text(label)
              .fontFamily(lobbyFont(this.useMisans))
              .fontSize(11)
              .fontColor(this.wsSort === sortIndex ? $r('sys.color.ohos_id_color_text_primary_contrary') : $r('sys.color.ohos_id_color_text_primary'))
              .padding({ left: 8, right: 8, top: 6, bottom: 6 })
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
