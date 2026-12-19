import { accentHexFor, lobbyFont, lobbyFontSemibold, TOKEN_BADGE_SIZE, TOKEN_CHEVRON_SIZE, TOKEN_CHIP_PAD_X, TOKEN_PAGE_PAD, TOKEN_PAGE_TITLE_SIZE, TOKEN_ROW_PAD_X, TOKEN_ROW_PAD_Y, TOKEN_ROW_PAD_Y_DOUBLE, TOKEN_ROW_PAD_Y_SINGLE, TOKEN_ROW_SUBTITLE_SIZE, TOKEN_ROW_TITLE_SIZE, TOKEN_SECTION_SIZE, TOKEN_TOUCH_TARGET } from '../LobbyTheme';

// 选择行（单选列表项）：选中态由 @Prop checked 驱动刷新，整行点击走 onSelect。
// 不用原生 Radio（模式切换重建后其内部态与受控值脱节且吞点击）。
@Component
export struct LobbyChoiceRow {
  @StorageProp('lobbyAccent') accentIndex: number = 0;
  @StorageProp('lobbyUseMisans') useMisans: boolean = true;
  @Prop label: string = '';
  @Prop checked: boolean = false;
  @Prop flat: boolean = false;
  onSelect: () => void = () => {
  };

  build() {
    Row() {
      Text(this.label)
        .fontFamily((this.useMisans ? 'MiSans' : ''))
        .fontSize(16)
        .fontColor($r('sys.color.ohos_id_color_text_primary'))
        .layoutWeight(1)
      if (this.checked) {
        SymbolGlyph($r('sys.symbol.checkmark'))
          .fontSize(18)
          .fontColor([accentHexFor(this.accentIndex)])
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: TOKEN_ROW_PAD_Y_SINGLE, bottom: TOKEN_ROW_PAD_Y_SINGLE })
    .backgroundColor(this.flat ? Color.Transparent : $r('sys.color.ohos_id_color_list_card_bg'))
    .borderRadius(this.flat ? 0 : 14)
    .margin({ bottom: this.flat ? 0 : 8 })
    .onClick(() => {
      this.onSelect();
    })
  }
}

// 强调色色卡行：色样块 + 名称/描述 + 选中对勾，选中整行填该色。
@Component
export struct LobbyAccentRow {
  @StorageProp('lobbyUseMisans') useMisans: boolean = true;
  @Prop label: string = '';
  @Prop desc: string = '';
  @Prop hex: string = '';
  @Prop selected: boolean = false;
  onSelect: () => void = () => {
  };

  build() {
    Row({ space: 12 }) {
      Column()
        .width(28)
        .height(28)
        .borderRadius(9)
        .backgroundColor(this.hex)
      Column({ space: 2 }) {
        Text(this.label)
          .fontFamily((this.useMisans ? 'MiSansSemibold' : ''))
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.selected ? Color.White : $r('sys.color.ohos_id_color_text_primary'))
        Text(this.desc)
          .fontFamily((this.useMisans ? 'MiSans' : ''))
          .fontSize(12)
          .fontColor(this.selected ? Color.White : $r('sys.color.ohos_id_color_text_secondary'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      if (this.selected) {
        SymbolGlyph($r('sys.symbol.checkmark'))
          .fontSize(18)
          .fontColor([Color.White])
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
    .backgroundColor(this.selected ? this.hex : $r('sys.color.ohos_id_color_list_card_bg'))
    .borderRadius(14)
    .onClick(() => {
      this.onSelect();
    })
  }
}

// 系统设置风条目行：彩色圆形图标徽章 + 标题 + 右侧值/箭头。
// 双栏时选中行显示对勾与强调底色，窄屏显示箭头表示可进入二级页。
@Component
export struct LobbyBadgeRow {
  @StorageProp('lobbyAccent') accentIndex: number = 0;
  @StorageProp('lobbyUseMisans') useMisans: boolean = true;
  @Prop title: string = '';
  @Prop value: string = '';
  @Prop symbol: Resource = $r('sys.symbol.gearshape');
  @Prop badgeColor: string = '#0A59F7';
  @Prop selected: boolean = false;
  @Prop showArrow: boolean = true;
  onSelect: () => void = () => {
  };

  build() {
    Row({ space: 12 }) {
      Column() {
        SymbolGlyph(this.symbol)
          .fontSize(18)
          .fontColor([Color.White])
      }
      .width(TOKEN_BADGE_SIZE)
      .height(TOKEN_BADGE_SIZE)
      .justifyContent(FlexAlign.Center)
      .borderRadius(TOKEN_BADGE_SIZE / 2)
      .backgroundColor(this.badgeColor)
      Column({ space: 2 }) {
        Text(this.title)
          .fontFamily(lobbyFontSemibold(this.useMisans))
          .fontSize(TOKEN_ROW_TITLE_SIZE)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.value.length > 0) {
          Text(this.value)
            .fontFamily(lobbyFont(this.useMisans))
            .fontSize(TOKEN_ROW_SUBTITLE_SIZE)
            .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      if (this.selected) {
        SymbolGlyph($r('sys.symbol.checkmark'))
          .fontSize(18)
          .fontColor([accentHexFor(this.accentIndex)])
      } else if (this.showArrow) {
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(TOKEN_CHEVRON_SIZE)
          .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
      }
    }
    .width('100%')
    .padding({
      left: TOKEN_ROW_PAD_X, right: TOKEN_ROW_PAD_X,
      top: this.value.length > 0 ? TOKEN_ROW_PAD_Y_DOUBLE : TOKEN_ROW_PAD_Y_SINGLE,
      bottom: this.value.length > 0 ? TOKEN_ROW_PAD_Y_DOUBLE : TOKEN_ROW_PAD_Y_SINGLE
    })
    .backgroundColor(this.selected ? $r('sys.color.ohos_id_color_component_normal') : Color.Transparent)
    .borderRadius(12)
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
    .onClick(() => {
      this.onSelect();
    })
  }
}

// 二级页返回头：44vp 触控区返回箭头 + 大标题，各页共用避免复制。
@Component
export struct LobbyBackHeader {
  @StorageProp('lobbyUseMisans') useMisans: boolean = true;
  @Prop title: string = '';
  @Prop showBack: boolean = true;
  onBack: () => void = () => {
  };

  build() {
    Row({ space: 4 }) {
      if (this.showBack) {
        Column() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(22)
            .fontColor([$r('sys.color.ohos_id_color_text_primary')])
        }
        .width(TOKEN_TOUCH_TARGET)
        .height(TOKEN_TOUCH_TARGET)
        .justifyContent(FlexAlign.Center)
        .accessibilityText('返回')
        .onClick(() => {
          this.onBack();
        })
      }
      Text(this.title)
        .fontFamily(lobbyFontSemibold(this.useMisans))
        .fontSize(TOKEN_PAGE_TITLE_SIZE)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.ohos_id_color_text_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .padding({ left: this.showBack ? 0 : TOKEN_PAGE_PAD, right: TOKEN_PAGE_PAD, top: 2, bottom: 10 })
  }
}

// 胶囊动作按钮：图标 + 单行文字，左右内边距走 TOKEN_CHIP_PAD_X 避开半圆弧端部；
// 高度走触控目标标尺，点击反馈与行组件同规格。禁止用原生 Capsule Button 拼图标文字（无内边距控制）。
@Component
export struct LobbyCapsuleActionButton {
  @StorageProp('lobbyAccent') accentIndex: number = 0;
  @StorageProp('lobbyUseMisans') useMisans: boolean = true;
  @Prop label: string = '';
  @Prop symbol: Resource = $r('sys.symbol.play_circle');
  onTap: () => void = () => {
  };

  build() {
    Row({ space: 6 }) {
      SymbolGlyph(this.symbol)
        .fontSize(14)
        .fontColor([accentHexFor(this.accentIndex)])
      Text(this.label)
        .fontFamily(lobbyFont(this.useMisans))
        .fontSize(12)
        .fontColor($r('sys.color.ohos_id_color_text_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .height(TOKEN_TOUCH_TARGET)
    .padding({ left: TOKEN_CHIP_PAD_X, right: TOKEN_CHIP_PAD_X })
    .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
    .borderRadius(999)
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
    .accessibilityText(this.label)
    .onClick(() => {
      this.onTap();
    })
  }
}

// 分组标题：卡片上方灰色小标题，各列表页共用。
@Component
export struct LobbySectionHeader {
  @StorageProp('lobbyUseMisans') useMisans: boolean = true;
  @Prop title: string = '';

  build() {
    Row() {
      Text(this.title)
        .fontFamily(lobbyFontSemibold(this.useMisans))
        .fontSize(TOKEN_SECTION_SIZE)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 26, bottom: 2 })
  }
}
