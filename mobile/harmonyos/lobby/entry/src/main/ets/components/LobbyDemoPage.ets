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
  onExport: (demo: string) => void = () => {
  };
  onDelete: (demo: string) => void = () => {
  };
  onClearAuto: () => void = () => {
  };
  onPlay: (demo: string) => void = () => {
  };

  @Builder
  private empty(message: string) {
    Column({ space: 10 }) {
      SymbolGlyph($r('sys.symbol.play_circle'))
        .fontSize(30)
        .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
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
        Column() {
          SymbolGlyph($r('sys.symbol.play_circle'))
            .fontSize(24)
            .fontColor([accentHexFor(this.accentIndex)])
        }
        .width(42)
        .height(42)
        .justifyContent(FlexAlign.Center)
        .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
        .borderRadius(12)
        Text(demo.substring(demo.lastIndexOf('/') + 1))
          .fontFamily((this.useMisans ? 'MiSans' : ''))
          .fontSize(15)
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
          .layoutWeight(1)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Button('导出', { buttonStyle: ButtonStyleMode.NORMAL })
          .height(TOKEN_TOUCH_TARGET) .fontColor($r('sys.color.ohos_id_color_text_primary'))
          .enabled(!this.importing)
          .onClick(() => {
            this.onExport(demo);
          })
        Button('删除', { buttonStyle: ButtonStyleMode.TEXTUAL })
          .height(TOKEN_TOUCH_TARGET) .fontColor($r('sys.color.ohos_id_color_alert'))
          .enabled(!this.importing)
          .onClick(() => {
            this.onDelete(demo);
          })
        Button('播放')
          .height(TOKEN_TOUCH_TARGET) .backgroundColor(accentHexFor(this.accentIndex))
          .enabled(!this.importing)
          .onClick(() => {
            this.onPlay(demo);
          })
      }
      .width('100%')
      .padding(12)
      .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
      .borderRadius(16)
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
    }
    .margin({ bottom: 8 })
  }

  build() {
    Row() {
    Column({ space: 12 }) {
      Row() {
        Text(`${this.recordings.length + this.automaticDemos.length + this.replayDemos.length} 个回放`)
          .fontFamily((this.useMisans ? 'MiSans' : ''))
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
      .width('100%')
      if (this.recordings.length + this.automaticDemos.length + this.replayDemos.length === 0) {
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
