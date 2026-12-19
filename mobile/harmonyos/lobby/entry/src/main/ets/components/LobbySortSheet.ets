import { ServerSortMode } from '../LobbyData';
import { accentHexFor } from '../LobbyTheme';

// 独立排序弹层（与筛选分离，和 Android 排序菜单同口径）。
@Component
export struct LobbySortSheet {
  @StorageProp('lobbyAccent') accentIndex: number = 0;
  @StorageProp('lobbyUseMisans') useMisans: boolean = true;
  @Prop mode: ServerSortMode = 'players';
  @Prop reverse: boolean = false;
  onSelect: (mode: ServerSortMode, reverse: boolean) => void = () => {
  };

  @Builder
  private optionRow(label: string, checked: boolean, mode: ServerSortMode, reverse: boolean) {
    Row() {
      Text(label)
        .fontFamily((this.useMisans ? 'MiSans' : ''))
        .fontSize(16)
        .fontColor($r('sys.color.ohos_id_color_text_primary'))
        .layoutWeight(1)
      if (checked) {
        SymbolGlyph($r('sys.symbol.checkmark'))
          .fontSize(18)
          .fontColor([accentHexFor(this.accentIndex)])
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
    .borderRadius(14)
    .onClick(() => {
      this.onSelect(mode, reverse);
    })
  }

  build() {
    Column({ space: 10 }) {
      this.optionRow('默认（人数优先）', this.mode === 'players' && !this.reverse, 'players', false)
      this.optionRow('延迟从低到高', this.mode === 'ping' && !this.reverse, 'ping', false)
      this.optionRow('延迟从高到低', this.mode === 'ping' && this.reverse, 'ping', true)
      this.optionRow('综合 · 低延迟且人数多优先', this.mode === 'population_latency' && !this.reverse, 'population_latency', false)
      this.optionRow('综合 · 反向排列', this.mode === 'population_latency' && this.reverse, 'population_latency', true)
    }
    .width('100%')
    .padding(20)
  }
}
