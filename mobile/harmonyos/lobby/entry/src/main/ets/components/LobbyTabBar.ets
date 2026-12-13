@Component
export struct LobbyTabBarItem {
  @Prop index: number = 0;
  @Prop title: string = '';
  @Prop symbol: Resource = $r('sys.symbol.ohos_wifi');
  @Prop selected: boolean = false;

  build() {
    Column({ space: 4 }) {
      SymbolGlyph(this.symbol)
        .fontSize(24)
        .fontColor([this.selected ? $r('sys.color.ohos_id_color_emphasize') :
          $r('sys.color.ohos_id_color_text_secondary')])
      Text(this.title)
        .fontSize(12)
        .fontColor(this.selected ? $r('sys.color.ohos_id_color_emphasize') :
          $r('sys.color.ohos_id_color_text_secondary'))
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }
}

@Component
export struct LobbyTabBar {
  @Prop selectedTab: number = 0;
  onSelect: (index: number) => void = () => {
  };

  @Builder
  private floatingTabItem(index: number, title: string, symbol: Resource) {
    Column({ space: 3 }) {
      SymbolGlyph(symbol)
        .fontSize(22)
        .fontColor([this.selectedTab === index ? $r('sys.color.ohos_id_color_emphasize') :
          $r('sys.color.ohos_id_color_text_secondary')])
      Text(title)
        .fontSize(10)
        .fontColor(this.selectedTab === index ? $r('sys.color.ohos_id_color_emphasize') :
          $r('sys.color.ohos_id_color_text_secondary'))
    }
    .layoutWeight(1)
    .height(50)
    .borderRadius(18)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(this.selectedTab === index ? $r('sys.color.ohos_id_color_component_normal') : Color.Transparent)
    .onClick(() => {
      this.onSelect(index);
    })
  }

  build() {
    Row({ space: 2 }) {
      this.floatingTabItem(0, '服务器', $r('sys.symbol.ohos_wifi'))
      this.floatingTabItem(1, '好友', $r('sys.symbol.person_crop_circle_fill_1'))
      this.floatingTabItem(2, '社区', $r('sys.symbol.list_bullet'))
      this.floatingTabItem(3, '回放', $r('sys.symbol.play_circle'))
      this.floatingTabItem(4, '设置', $r('sys.symbol.gearshape'))
    }
    .width('92%')
    .padding(6)
    .margin({ bottom: 10 })
    .backgroundColor($r('sys.color.ohos_id_color_card_bg'))
    .borderRadius(26)
    .shadow({ radius: 20, color: '#40000000', offsetY: 6 })
  }
}
