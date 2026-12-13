import { CountryFilterOption, LobbyCommunity, LobbyServer, PinnedChip } from '../LobbyData';
import { formatPingMs, summarizeFilters } from '../LobbyLogic';
import { LobbyFilterSheet } from './LobbyFilterSheet';

@Component
export struct LobbyServerPage {
  @Link query: string;
  @Link occupied: boolean;
  @Link communityIndex: number;
  @Link sortByPing: boolean;
  @Prop servers: LobbyServer[] = [];
  @Prop communities: LobbyCommunity[] = [];

  @Prop busy: boolean = false;
  @Prop failed: boolean = false;
  @Prop loaded: boolean = false;
  @Prop columnsTemplate: string = '1fr';
  @Prop pinnedChips: PinnedChip[] = [];
  @Prop countryOptions: CountryFilterOption[] = [];
  @Prop modeOptions: string[] = [];
  @Prop selectedCountry: string = '';
  @Prop selectedMode: string = '';
  @Prop contentPadding: number = 0;
  @Prop pageTopPadding: number = 0;
  onRefresh: () => void = () => {
  };
  onQueryChanged: () => void = () => {
  };
  onOccupiedChanged: (value: boolean) => void = () => {
  };
  onCommunitySelected: (index: number) => void = () => {
  };
  onSortChanged: (value: boolean) => void = () => {
  };
  onAdmin: (address: string) => void = () => {
  };
  onPinnedChip: (key: string) => void = () => {
  };
  onCountryChanged: (csv: string) => void = () => {
  };
  onModeChanged: (csv: string) => void = () => {
  };
  onTogglePin: (key: string) => void = () => {
  };
  onOpen: (server: LobbyServer) => void = () => {
  };
  @State private filterSheetOpen: boolean = false;

  private filterSummary(): string {
    const community = this.communities[this.communityIndex - 1]?.name;
    return summarizeFilters(this.occupied, community, this.sortByPing);
  }

  private pingLabel(server: LobbyServer): string {
    return formatPingMs(server.pingMs);
  }

  @Builder
  private empty(message: string) {
    Column({ space: 10 }) {
      SymbolGlyph($r('sys.symbol.magnifyingglass'))
        .fontSize(28)
        .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
      Text(message).fontSize(15).fontColor($r('sys.color.ohos_id_color_text_secondary'))
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  private filterSheet() {
    LobbyFilterSheet({
      occupied: $occupied,
      communityIndex: $communityIndex,
      sortByPing: $sortByPing,
      communities: this.communities,
      countries: this.countryOptions,
      modes: this.modeOptions,
      countryCsv: this.selectedCountry,
      modeCsv: this.selectedMode,
      pinnedKeys: this.pinnedChips.map((chip: PinnedChip) => chip.key),
      onOccupiedChanged: (value: boolean) => {
        this.onOccupiedChanged(value);
      },
      onCommunitySelected: (index: number) => {
        this.onCommunitySelected(index);
      },
      onSortChanged: (value: boolean) => {
        this.onSortChanged(value);
      },
      onCountryChanged: (csv: string) => {
        this.onCountryChanged(csv);
      },
      onModeChanged: (csv: string) => {
        this.onModeChanged(csv);
      },
      onTogglePin: (key: string) => {
        this.onTogglePin(key);
      },
      onDone: () => {
        this.filterSheetOpen = false;
      }
    })
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Search({ value: this.query, placeholder: '服务器、地图或模式' })
          .layoutWeight(1)
          .height(44)
          .backgroundColor($r('sys.color.ohos_id_color_card_bg'))
          .onChange((value: string) => {
            this.query = value;
            this.onQueryChanged();
          })
        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
          SymbolGlyph($r('sys.symbol.list_bullet'))
            .fontSize(20)
            .fontColor([$r('sys.color.ohos_id_color_text_primary')])
        }
        .width(44)
        .height(44)
        .accessibilityText('筛选与排序')
        .onClick(() => { this.filterSheetOpen = true; })
        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
          if (this.busy) {
            LoadingProgress().width(20).height(20)
          } else {
            SymbolGlyph($r('sys.symbol.arrow_clockwise'))
              .fontSize(20)
              .fontColor([$r('sys.color.ohos_id_color_text_primary')])
          }
        }
        .width(44)
        .height(44)
        .enabled(!this.busy)
        .accessibilityText('刷新服务器')
        .onClick(() => {
          this.onRefresh();
        })
      }
      .width('100%')
      Row({ space: 8 }) {
        Text(this.filterSummary())
          .fontSize(12)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`${this.servers.length} 个结果`)
          .fontSize(12)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
      }
      .width('100%')
      if (this.pinnedChips.length > 0) {
        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.pinnedChips, (chip: PinnedChip) => {
              Row({ space: 4 }) {
                SymbolGlyph($r('sys.symbol.star_fill'))
                  .fontSize(12)
                  .fontColor([$r('sys.color.ohos_id_color_emphasize')])
                Text(chip.label)
                  .fontSize(12)
                  .fontColor(chip.selected ? $r('sys.color.ohos_id_color_text_primary_contrary') : $r('sys.color.ohos_id_color_text_primary'))
                  .maxLines(1)
              }
              .padding({ left: 10, right: 10, top: 6, bottom: 6 })
              .backgroundColor(chip.selected ? $r('sys.color.ohos_id_color_emphasize') : $r('sys.color.ohos_id_color_component_normal'))
              .borderRadius(16)
              .onClick(() => {
                this.onPinnedChip(chip.key);
              })
            }, (chip: PinnedChip) => chip.key)
          }
          .padding({ left: 2, right: 2 })
        }
        .width('100%')
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
      }
      if (this.failed && this.servers.length > 0) {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.exclamationmark_circle'))
            .fontSize(16)
            .fontColor([$r('sys.color.ohos_id_color_alert')])
          Text('刷新失败 · 显示上次结果')
            .fontSize(13)
            .fontColor($r('sys.color.ohos_id_color_alert'))
        }
        .width('100%')
      }
      if (this.servers.length === 0) {
        if (this.busy || (!this.loaded && !this.failed)) {
          Column() {
            LoadingProgress().width(32).height(32)
              .color($r('sys.color.ohos_id_color_emphasize'))
          }
          .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else {
          this.empty(this.failed ? '服务器列表加载失败' : '没有匹配的服务器')
        }
      } else {
        Refresh({ refreshing: this.busy }) {
          Grid() {
            ForEach(this.servers, (server: LobbyServer) => {
              GridItem() {
                Column({ space: 10 }) {
                  Row({ space: 10 }) {
                    Column({ space: 5 }) {
                      Text(server.name)
                        .fontSize(16)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('sys.color.ohos_id_color_text_primary'))
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(server.mapDifficulty.length > 0 ?
                        `${server.map} · ${server.mapDifficulty} · ${server.mode}` :
                        `${server.map} · ${server.mode}`)
                        .fontSize(12)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    Badge({
                      count: server.players,
                      maxCount: 999,
                      position: BadgePosition.RightTop,
                      style: {
                        color: $r('sys.color.ohos_id_color_text_primary_contrary'),
                        badgeColor: $r('sys.color.ohos_id_color_emphasize'),
                        fontSize: 10,
                        badgeSize: 18
                      }
                    }) {
                      SymbolGlyph($r('sys.symbol.person_2_fill'))
                        .fontSize(22)
                        .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
                    }
                  }
                  .width('100%')
                  Row({ space: 8 }) {
                    Text(server.community)
                      .fontSize(11)
                      .fontColor($r('sys.color.ohos_id_color_text_secondary'))
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
                      .borderRadius(8)
                      .maxLines(1)
                    Button('管理')
                      .height(26)
                      .fontSize(12)
                      .buttonStyle(ButtonStyleMode.TEXTUAL)
                      .onClick(() => {
                        this.onAdmin(server.pingAddress);
                      })
                    Blank()
                    if (this.pingLabel(server).length > 0) {
                      Text(this.pingLabel(server))
                        .fontSize(12)
                        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
                    }
                    SymbolGlyph($r('sys.symbol.chevron_right'))
                      .fontSize(16)
                      .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
                  }
                  .width('100%')
                }
                .width('100%')
                .padding(16)
                .backgroundColor($r('sys.color.ohos_id_color_card_bg'))
                .borderRadius(18)
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
                .onClick(() => {
                  this.onOpen(server);
                })
              }
            }, (server: LobbyServer) => server.address)
          }
          .width('100%')
          .height('100%')
          .columnsTemplate(this.columnsTemplate)
          .columnsGap(12)
          .rowsGap(12)
          .cachedCount(4)
          .scrollBar(BarState.Off)
        }
        .width('100%')
        .layoutWeight(1)
        .onRefreshing(() => {
          this.onRefresh();
        })
      }
    }
    .height('100%')
    .padding({ left: this.contentPadding, right: this.contentPadding, top: this.pageTopPadding })
    .bindSheet($$this.filterSheetOpen, this.filterSheet(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      preferType: SheetType.BOTTOM,
      dragBar: true,
      title: { title: '筛选与排序' }
    })
  }
}
