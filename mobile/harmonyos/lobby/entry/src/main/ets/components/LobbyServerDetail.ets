import { LobbyServer } from '../LobbyData';
import { formatPingMs } from '../LobbyLogic';

@Component
export struct LobbyServerDetail {
  @Prop server: LobbyServer;
  @Prop contentPadding: number = 0;
  onAdmin: (address: string) => void = () => {
  };
  onJoin: (address: string) => void = () => {
  };

  private pingLabel(server: LobbyServer): string {
    return formatPingMs(server.pingMs);
  }

  build() {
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
              Text(this.server.name)
                .fontSize(22)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('sys.color.ohos_id_color_text_primary'))
                .maxLines(2)
              Text(this.server.mapDifficulty.length > 0 ?
                `${this.server.map} · ${this.server.mapDifficulty} · ${this.server.mode}` :
                `${this.server.map} · ${this.server.mode}`)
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
            Text(this.server.capacity > 0 ?
              `${this.server.players} / ${this.server.capacity}` :
              `${this.server.players}`)
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
          }
          .width('100%')
          Row() {
            Text('延迟').fontSize(14).fontColor($r('sys.color.ohos_id_color_text_secondary'))
            Blank()
            Text(this.pingLabel(this.server).length > 0 ?
              this.pingLabel(this.server) : '测量中')
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
          }
          .width('100%')
          Text(this.server.pingAddress.replace(/^tw-0\.[67]\+udp:\/\//, ''))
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
              this.onAdmin(this.server.pingAddress);
            })
          Button('进入服务器')
            .layoutWeight(1)
            .height(48)
            .onClick(() => { this.onJoin(this.server.address); })
        }
        .width('100%')
      }
      .width('100%')
      .padding(this.contentPadding)
    }
    .width('100%')
    .height('100%')
  }
}
