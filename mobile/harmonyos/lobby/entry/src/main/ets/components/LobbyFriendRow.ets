import { LobbyServer } from '../LobbyData';
import { formatPingMs } from '../LobbyLogic';
import { TeeAvatar } from './TeeAvatar';

@Component
export struct LobbyFriendRow {
  @Prop friend: string = '';
  @Prop skinName: string = 'default';
  @Prop colorBody: number;
  @Prop colorFeet: number;
  @Prop clan: string = '';
  @Prop lastSeen: string = '';
  @Prop servers: LobbyServer[] = [];
  @Prop pinned: boolean = false;
  onJoin: (address: string) => void = () => {
  };
  onTogglePin: () => void = () => {
  };
  onRemove: () => void = () => {
  };

  private pingLabel(server: LobbyServer): string {
    return formatPingMs(server.pingMs);
  }

  build() {
    ListItem() {
      Row({ space: 12 }) {
        Column() {
          TeeAvatar({
            skinName: this.skinName,
            colorBody: this.colorBody,
            colorFeet: this.colorFeet,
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
            Text(this.friend)
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            if (this.clan.length > 0) {
              Text(`[${this.clan}]`)
                .fontSize(12)
                .fontColor($r('sys.color.ohos_id_color_emphasize'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .width('100%')
          if (this.servers.length === 0 && this.lastSeen.length > 0) {
            Text(`上次在线 ${this.lastSeen}`)
              .fontSize(12)
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          }
          ForEach(this.servers, (server: LobbyServer) => {
            Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
              Row({ space: 4 }) {
                SymbolGlyph($r('sys.symbol.play_circle'))
                  .fontSize(14)
                  .fontColor([$r('sys.color.ohos_id_color_emphasize')])
                Text(`跟随 · ${server.name} ${this.pingLabel(server)}`)
                  .fontSize(12)
                  .fontColor($r('sys.color.ohos_id_color_text_primary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
            }
            .height(32)
            .onClick(() => { this.onJoin(server.address); })
          }, (server: LobbyServer) => server.address)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Row({ space: 2 }) {
          Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.TEXTUAL }) {
            SymbolGlyph(this.pinned ?
              $r('sys.symbol.pin_fill') : $r('sys.symbol.pin'))
              .fontSize(18)
              .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
          }
          .width(36)
          .height(36)
          .accessibilityText(this.pinned ? '取消置顶' : '置顶')
          .onClick(() => { this.onTogglePin(); })
          Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.TEXTUAL }) {
            SymbolGlyph($r('sys.symbol.trash'))
              .fontSize(18)
              .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
          }
          .width(36)
          .height(36)
          .accessibilityText('移除好友')
          .onClick(() => {
            this.onRemove();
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
}
@Component
export struct LobbyFriendSectionHeader {
  @Prop title: string = '';

  build() {
    Row() {
      Text(this.title)
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 8, bottom: 4 })
  }
}
