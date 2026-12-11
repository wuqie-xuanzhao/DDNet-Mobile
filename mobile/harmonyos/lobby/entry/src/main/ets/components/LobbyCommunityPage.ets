import { LobbyCommunity } from '../LobbyData';

@Component
export struct LobbyCommunityPage {
  @Prop communities: LobbyCommunity[] = [];
  @Prop busy: boolean = false;
  @Prop contentPadding: number = 0;
  onSelectCommunity: (index: number) => void = () => {
  };

  @Builder
  private empty(message: string) {
    Column({ space: 10 }) {
      SymbolGlyph($r('sys.symbol.magnifyingglass'))
        .fontSize(30)
        .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
      Text(message).fontSize(15).fontColor($r('sys.color.ohos_id_color_text_secondary'))
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
  }

  build() {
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
              this.onSelectCommunity(this.communities.findIndex((item: LobbyCommunity) =>
                item.id === community.id) + 1);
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
    .padding(this.contentPadding)
  }
}
