import { accentHexFor, TOKEN_ANIM_TAB_DURATION_MS } from '../LobbyTheme';
@Component
export struct LobbyTabBarItem {
  @StorageProp('lobbyAccent') accentIndex: number = 0;
  @StorageProp('lobbyUseMisans') useMisans: boolean = true;
  @Prop index: number = 0;
  @Prop title: string = '';
  @Prop symbol: Resource = $r('app.media.ph_list_bullets');
  @Prop @Watch('onSelectedChanged') selected: boolean = false;
  @State private animatedSelected: boolean = false;

  aboutToAppear(): void {
    this.animatedSelected = this.selected;
  }

  private onSelectedChanged(): void {
    animateTo({ duration: TOKEN_ANIM_TAB_DURATION_MS, curve: Curve.EaseOut }, () => {
      this.animatedSelected = this.selected;
    });
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column({ space: 4 }) {
        Image(this.symbol)
          .width(24)
          .height(24)
          .objectFit(ImageFit.Contain)
          .fillColor(this.selected ? accentHexFor(this.accentIndex) :
            $r('sys.color.ohos_id_color_text_secondary'))
        Text(this.title)
          .fontFamily((this.useMisans ? 'MiSans' : ''))
          .fontSize(12)
          .fontColor(this.selected ? accentHexFor(this.accentIndex) :
            $r('sys.color.ohos_id_color_text_secondary'))
      }
      .width(80)
      .padding({ top: 8, bottom: 8 })
      .justifyContent(FlexAlign.Center)
      .backgroundColor(this.animatedSelected ? $r('sys.color.ohos_id_color_component_normal') : Color.Transparent)
      .borderRadius(20)
    }
    .width('100%')
    .height('100%')
  }
}

@Component
export struct LobbyTabBar {
  @StorageProp('lobbyAccent') accentIndex: number = 0;
  @StorageProp('lobbyUseMisans') useMisans: boolean = true;
  @Prop selectedTab: number = 0;
  onSelect: (index: number) => void = () => {
  };

  @Builder
  private floatingTabItem(index: number, title: string, symbol: Resource) {
    Column({ space: 3 }) {
      Image(symbol)
                .width(22)
                .height(22)
                .objectFit(ImageFit.Contain)
        .fillColor(this.selectedTab === index ? accentHexFor(this.accentIndex) :
          $r('sys.color.ohos_id_color_text_secondary'))
      Text(title)
        .fontFamily((this.useMisans ? 'MiSans' : ''))
        .fontSize(12)
        .fontColor(this.selectedTab === index ? accentHexFor(this.accentIndex) :
          $r('sys.color.ohos_id_color_text_secondary'))
    }
    .layoutWeight(1)
    .height(54)
    .borderRadius(18)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(this.selectedTab === index ? $r('sys.color.ohos_id_color_component_normal') : Color.Transparent)
    .onClick(() => {
      this.onSelect(index);
    })
  }

  build() {
    Row({ space: 2 }) {
      this.floatingTabItem(0, '服务器', $r('app.media.ph_list_bullets'))
      this.floatingTabItem(1, '好友', $r('app.media.ph_users'))
      this.floatingTabItem(2, '回放', $r('app.media.ph_play_circle'))
      this.floatingTabItem(3, '管理', $r('app.media.ph_wrench'))
      this.floatingTabItem(4, '设置', $r('app.media.ph_gear_six'))
    }
    .width('92%')
    .padding(6)
    .margin({ bottom: 10 })
    .backgroundColor($r('sys.color.ohos_id_color_card_bg'))
    .borderRadius(26)
    .shadow({ radius: 20, color: '#40000000', offsetY: 6 })
  }
}
