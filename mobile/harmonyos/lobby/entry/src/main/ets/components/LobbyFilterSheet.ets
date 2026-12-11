import { LobbyCommunity } from '../LobbyData';

@Component
export struct LobbyFilterSheet {
  @Link occupied: boolean;
  @Link communityIndex: number;
  @Link sortByPing: boolean;
  @Prop communities: LobbyCommunity[] = [];
  onOccupiedChanged: (value: boolean) => void = () => {
  };
  onCommunitySelected: (index: number) => void = () => {
  };
  onSortChanged: (value: boolean) => void = () => {
  };
  onDone: () => void = () => {
  };

  build() {
    Scroll() {
      Column({ space: 12 }) {
        Text('显示范围')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .width('100%')
        Row() {
          Text('全部服务器').fontSize(16).fontColor($r('sys.color.ohos_id_color_text_primary'))
          Blank()
          Radio({ value: 'all', group: 'lobby-occupied' })
            .checked(!this.occupied)
            .onChange((checked: boolean) => {
              if (checked) {
                this.occupied = false;
                this.onOccupiedChanged(false);
              }
            })
        }
        .width('100%')
        .padding({ left: 16, right: 12, top: 10, bottom: 10 })
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(12)
        .onClick(() => {
          this.occupied = false;
          this.onOccupiedChanged(false);
        })
        Row() {
          Text('仅显示有人服务器').fontSize(16).fontColor($r('sys.color.ohos_id_color_text_primary'))
          Blank()
          Radio({ value: 'occupied', group: 'lobby-occupied' })
            .checked(this.occupied)
            .onChange((checked: boolean) => {
              if (checked) {
                this.occupied = true;
                this.onOccupiedChanged(true);
              }
            })
        }
        .width('100%')
        .padding({ left: 16, right: 12, top: 10, bottom: 10 })
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(12)
        .onClick(() => {
          this.occupied = true;
          this.onOccupiedChanged(true);
        })
        Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ top: 4, bottom: 4 })
        Text('社区')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .width('100%')
        Row() {
          Text('全部社区').fontSize(16).fontColor($r('sys.color.ohos_id_color_text_primary'))
          Blank()
          Radio({ value: 'community-all', group: 'lobby-community' })
            .checked(this.communityIndex === 0)
            .onChange((checked: boolean) => {
              if (checked) {
                this.communityIndex = 0;
                this.onCommunitySelected(0);
              }
            })
        }
        .width('100%')
        .padding({ left: 16, right: 12, top: 10, bottom: 10 })
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(12)
        .onClick(() => {
          this.communityIndex = 0;
          this.onCommunitySelected(0);
        })
        ForEach(this.communities, (community: LobbyCommunity, index: number) => {
          Row() {
            Column({ space: 2 }) {
              Text(community.name).fontSize(16).fontColor($r('sys.color.ohos_id_color_text_primary'))
              Text(`${community.servers} 服 · ${community.players} 人`)
                .fontSize(12)
                .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Radio({ value: community.id, group: 'lobby-community' })
              .checked(this.communityIndex === index + 1)
              .onChange((checked: boolean) => {
                if (checked) {
                  this.communityIndex = index + 1;
                  this.onCommunitySelected(index + 1);
                }
              })
          }
          .width('100%')
          .padding({ left: 16, right: 12, top: 10, bottom: 10 })
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(12)
          .onClick(() => {
            this.communityIndex = index + 1;
            this.onCommunitySelected(index + 1);
          })
        }, (community: LobbyCommunity) => community.id)
        Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ top: 4, bottom: 4 })
        Text('排序')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .width('100%')
        Row() {
          Text('人数优先').fontSize(16).fontColor($r('sys.color.ohos_id_color_text_primary'))
          Blank()
          Radio({ value: 'players', group: 'lobby-sort' })
            .checked(!this.sortByPing)
            .onChange((checked: boolean) => {
              if (checked) {
                this.sortByPing = false;
                this.onSortChanged(false);
              }
            })
        }
        .width('100%')
        .padding({ left: 16, right: 12, top: 10, bottom: 10 })
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(12)
        .onClick(() => {
          this.sortByPing = false;
          this.onSortChanged(false);
        })
        Row() {
          Text('Ping 优先').fontSize(16).fontColor($r('sys.color.ohos_id_color_text_primary'))
          Blank()
          Radio({ value: 'ping', group: 'lobby-sort' })
            .checked(this.sortByPing)
            .onChange((checked: boolean) => {
              if (checked) {
                this.sortByPing = true;
                this.onSortChanged(true);
              }
            })
        }
        .width('100%')
        .padding({ left: 16, right: 12, top: 10, bottom: 10 })
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(12)
        .onClick(() => {
          this.sortByPing = true;
          this.onSortChanged(true);
        })
        Button('完成')
          .width('100%')
          .height(46)
          .margin({ top: 8 })
          .onClick(() => {
            this.onDone();
          })
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 8, bottom: 24 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
  }
}
