import { accentHexFor, TOKEN_SCROLL_GAP, TOKEN_TOUCH_TARGET } from '../LobbyTheme';
import { LobbySectionHeader } from './LobbySettingsRows';
@Component
export struct LobbyDemoPage {
  @StorageProp('lobbyAccent') accentIndex: number = 0;
  @StorageProp('lobbyUseMisans') useMisans: boolean = true;
  @Prop recordings: string[] = [];
  @Prop automaticDemos: string[] = [];
  @Prop replayDemos: string[] = [];
  @Prop importing: boolean = false;
  @Prop contentPadding: number = 0;
  @Prop contentMaxWidth: number = 0;
  onImport: () => void = () => {
  };
  onExport: (demos: string[]) => void = () => {
  };
  onDelete: (demos: string[]) => void = () => {
  };
  onClearAuto: () => void = () => {
  };
  onPlay: (demo: string) => void = () => {
  };
  @State private selecting: boolean = false;
  @State private selectionMode: string = 'export';
  @State private selected: string[] = [];

  private totalCount(): number {
    return this.recordings.length + this.automaticDemos.length + this.replayDemos.length;
  }

  private isSelected(demo: string): boolean {
    return this.selected.includes(demo);
  }

  private toggleSelect(demo: string): void {
    if (this.selected.includes(demo)) {
      this.selected = this.selected.filter((item: string): boolean => item !== demo);
    } else {
      this.selected = this.selected.concat([demo]);
    }
  }

  private startSelect(mode: string): void {
    this.selectionMode = mode;
    this.selected = [];
    this.selecting = true;
  }

  private cancelSelect(): void {
    this.selecting = false;
    this.selected = [];
  }

  private confirmSelect(): void {
    if (this.selected.length === 0 || this.importing) {
      return;
    }
    const picked: string[] = this.selected.slice();
    if (this.selectionMode === 'delete') {
      this.onDelete(picked);
    } else {
      this.onExport(picked);
    }
    this.cancelSelect();
  }

  @Builder
  private empty(message: string) {
    Column({ space: 10 }) {
      Image($r('app.media.ph_play_circle'))
        .width(30)
        .height(30)
        .objectFit(ImageFit.Contain)
        .fillColor($r('sys.color.ohos_id_color_text_secondary'))
      Text(message).fontSize(15).fontColor($r('sys.color.ohos_id_color_text_secondary'))
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  private sectionHeader(title: string) {
    LobbySectionHeader({ title: title })
  }

  @Builder
  private demoRow(demo: string) {
    ListItem() {
      Row({ space: 12 }) {
        if (this.selecting) {
          Column() {
            if (this.isSelected(demo)) {
              Image($r('app.media.ph_check'))
                .width(16)
                .height(16)
                .objectFit(ImageFit.Contain)
                .fillColor(Color.White)
            }
          }
          .width(42)
          .height(42)
          .justifyContent(FlexAlign.Center)
          .backgroundColor(this.isSelected(demo) ? accentHexFor(this.accentIndex) : $r('sys.color.ohos_id_color_component_normal'))
          .borderRadius(12)
        } else {
          Column() {
            Image($r('app.media.ph_play_circle'))
              .width(24)
              .height(24)
              .objectFit(ImageFit.Contain)
              .fillColor(accentHexFor(this.accentIndex))
          }
          .width(42)
          .height(42)
          .justifyContent(FlexAlign.Center)
          .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
          .borderRadius(12)
        }
        Text(demo.substring(demo.lastIndexOf('/') + 1))
          .fontFamily((this.useMisans ? 'MiSans' : ''))
          .fontSize(15)
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
          .layoutWeight(1)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (!this.selecting) {
          Button('播放')
            .height(TOKEN_TOUCH_TARGET) .backgroundColor(accentHexFor(this.accentIndex))
            .enabled(!this.importing)
            .onClick(() => {
              this.onPlay(demo);
            })
        }
      }
      .width('100%')
      .padding(12)
      .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
      .borderRadius(16)
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
      .onClick(() => {
        if (this.selecting) {
          this.toggleSelect(demo);
        }
      })
    }
    .margin({ bottom: 8 })
  }

  build() {
    Row() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(this.selecting
            ? (this.selectionMode === 'delete' ? '选择要删除的回放' : '选择要导出的回放')
            : `${this.totalCount()} 个回放`)
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(13)
            .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          if (this.selecting) {
            Text(`已选 ${this.selected.length} 项`)
              .fontFamily((this.useMisans ? 'MiSans' : ''))
              .fontSize(13)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
          }
        }
        .alignItems(HorizontalAlign.Start)
        Blank()
        if (this.selecting) {
          Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
            Image($r('app.media.ph_check'))
              .width(20)
              .height(20)
              .objectFit(ImageFit.Contain)
              .fillColor($r('sys.color.ohos_id_color_text_primary'))
          }
          .width(44)
          .height(44)
          .enabled(this.selected.length > 0 && !this.importing)
          .accessibilityText(this.selectionMode === 'delete' ? '确认删除' : '确认导出')
          .onClick(() => {
            this.confirmSelect();
          })
          Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
            Image($r('app.media.ph_x'))
              .width(20)
              .height(20)
              .objectFit(ImageFit.Contain)
              .fillColor($r('sys.color.ohos_id_color_text_primary'))
          }
          .width(44)
          .height(44)
          .enabled(!this.importing)
          .accessibilityText('取消选择')
          .onClick(() => {
            this.cancelSelect();
          })
        } else {
          Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
            Image($r('app.media.ph_export'))
              .width(20)
              .height(20)
              .objectFit(ImageFit.Contain)
              .fillColor($r('sys.color.ohos_id_color_text_primary'))
          }
          .width(44)
          .height(44)
          .enabled(!this.importing && this.totalCount() > 0)
          .accessibilityText('导出回放')
          .onClick(() => {
            this.startSelect('export');
          })
          Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
            Image($r('app.media.ph_trash'))
              .width(20)
              .height(20)
              .objectFit(ImageFit.Contain)
              .fillColor($r('sys.color.ohos_id_color_text_primary'))
          }
          .width(44)
          .height(44)
          .enabled(!this.importing && this.totalCount() > 0)
          .accessibilityText('删除回放')
          .onClick(() => {
            this.startSelect('delete');
          })
          Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
            Image($r('app.media.ph_plus'))
              .width(20)
              .height(20)
              .objectFit(ImageFit.Contain)
              .fillColor($r('sys.color.ohos_id_color_text_primary'))
          }
          .width(44)
          .height(44)
          .enabled(!this.importing)
          .accessibilityText('导入回放')
          .onClick(() => {
            this.onImport();
          })
          if (this.automaticDemos.length > 0) {
            Button('清理自动', { buttonStyle: ButtonStyleMode.TEXTUAL })
              .height(44)
              .fontColor($r('sys.color.ohos_id_color_alert'))
              .enabled(!this.importing)
              .onClick(() => {
                this.onClearAuto();
              })
          }
        }
      }
      .width('100%')
      if (this.totalCount() === 0) {
        this.empty('暂无回放')
      } else {
        List({ space: 8 }) {
          if (this.recordings.length > 0) {
            ListItemGroup({ header: () => { this.sectionHeader('手动录制与导入'); } }) {
              ForEach(this.recordings, (demo: string) => {
                this.demoRow(demo);
              }, (demo: string) => demo)
            }
          }
          if (this.automaticDemos.length > 0) {
            ListItemGroup({ header: () => { this.sectionHeader('自动录制'); } }) {
              ForEach(this.automaticDemos, (demo: string) => {
                this.demoRow(demo);
              }, (demo: string) => demo)
            }
          }
          if (this.replayDemos.length > 0) {
            ListItemGroup({ header: () => { this.sectionHeader('精彩回放'); } }) {
              ForEach(this.replayDemos, (demo: string) => {
                this.demoRow(demo);
              }, (demo: string) => demo)
            }
          }
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ right: TOKEN_SCROLL_GAP })
        .margin({ right: TOKEN_SCROLL_GAP })
        .scrollBar(BarState.Auto)
      }
    }
    .width('100%')
    .height('100%')
    .padding(this.contentPadding)
      .constraintSize({ maxWidth: this.contentMaxWidth })
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
  }
}
