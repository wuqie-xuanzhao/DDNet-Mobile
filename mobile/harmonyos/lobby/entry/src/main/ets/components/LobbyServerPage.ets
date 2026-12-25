import { CountryFilterOption, LobbyCommunity, LobbyServer, PinnedChip, ServerSortMode } from '../LobbyData';
import { accentHexFor, TOKEN_CHIP_HEIGHT, TOKEN_SCROLL_GAP } from '../LobbyTheme';
import { LobbySortSheet } from './LobbySortSheet';
import { bookmarkKey, formatPingMs, pingPillColors, ServerBookmark, shortcutServers, summarizeFilters } from '../LobbyLogic';
import { LobbyFilterSheet } from './LobbyFilterSheet';

@Component
export struct LobbyServerPage {
  @StorageProp('lobbyAccent') accentIndex: number = 0;
  @StorageProp('lobbyUseMisans') useMisans: boolean = true;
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
  @Prop contentMaxWidth: number = 0;
  @Prop pageTopPadding: number = 0;
  @Prop favorites: ServerBookmark[] = [];
  @Prop recent: ServerBookmark[] = [];
  @Prop shortcut: string = '';
  @Prop allServers: LobbyServer[] = [];
  @Prop populationSort: boolean = true;
  @Prop reverseSort: boolean = false;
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
  onSortSelected: (mode: ServerSortMode, reverse: boolean) => void = () => {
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
  onToggleFavorite: (server: LobbyServer) => void = () => {
  };
  onShortcutChanged: (shortcut: string) => void = () => {
  };
  onManualConnect: (address: string) => void = () => {
  };
  // bindSheet 必须各自锚定在触发节点上：筛选锚根节点、手动直连锚 + 按钮。
  @State private filterSheetOpen: boolean = false;
  @State private manualOpen: boolean = false;
  @State private manualText: string = '';
  @State private sortOpen: boolean = false;

  private isFavorite(server: LobbyServer): boolean {
    const key = bookmarkKey(server.pingAddress);
    return this.favorites.some((bookmark: ServerBookmark) => bookmarkKey(bookmark.address) === key);
  }

  private shortcutServerMatches(server: LobbyServer): boolean {
    const q = this.query.trim().toLowerCase();
    if (q.length > 0 &&
      !`${server.displayName} ${server.name} ${server.map} ${server.mode} ${server.address} ${server.pingAddress}`.toLowerCase().includes(q)) {
      return false;
    }
    if (this.communityIndex > 0) {
      const community = this.communities[this.communityIndex - 1];
      if (community === undefined || server.community.toLowerCase() !== community.id.toLowerCase()) {
        return false;
      }
    }
    if (this.occupied && server.players <= 0) {
      return false;
    }
    if (this.selectedMode.length > 0) {
      const modes = this.selectedMode.split(',').map((mode: string) => mode.trim().toLowerCase())
        .filter((mode: string) => mode.length > 0);
      if (modes.length > 0 && !modes.includes(server.mode.trim().toLowerCase())) {
        return false;
      }
    }
    return true;
  }

  private displayedServers(): LobbyServer[] {
    if (this.shortcut === '收藏') {
      return shortcutServers(this.favorites, this.allServers).filter((server: LobbyServer) => this.shortcutServerMatches(server));
    }
    if (this.shortcut === '最近观战') {
      return shortcutServers(this.recent, this.allServers).filter((server: LobbyServer) => this.shortcutServerMatches(server));
    }
    return this.servers;
  }

  private sortMode(): ServerSortMode {
    return this.populationSort ? 'population_latency' : this.sortByPing ? 'ping' : 'players';
  }

  private sortLabel(): string {
    if (this.populationSort) {
      return '人数与延迟';
    }
    return this.sortByPing ? '延迟' : '排序';
  }

  private filterSummary(): string {
    const community = this.communities[this.communityIndex - 1]?.name;
    return summarizeFilters(this.occupied, community, this.sortLabel());
  }

  private pingLabel(server: LobbyServer): string {
    return formatPingMs(server.pingMs);
  }

  // 社区标签显示官方全称大小写（DDraceNetwork / Axiom / King of Gores…），不显示原始 id。
  private communityLabel(server: LobbyServer): string {
    const found = this.communities.find((item: LobbyCommunity) => item.id.toLowerCase() === server.community.toLowerCase());
    return found !== undefined ? found.name : server.community;
  }

  private playerLabel(server: LobbyServer): string {
    return server.capacity > 0 ? `${server.players}/${server.capacity}` : `${server.players}`;
  }

  @Builder
  private manualSheet() {
    Column({ space: 16 }) {
      TextInput({ placeholder: 'IP:Port 或 tw-0.6+udp://IP:Port', text: this.manualText })
        .caretColor(accentHexFor(this.accentIndex)) .height(48)
        .onChange((value: string) => {
          this.manualText = value;
        })
      Button('连接')
        .width('100%') .backgroundColor(accentHexFor(this.accentIndex))
        .height(48)
        .onClick(() => {
          this.manualOpen = false;
          this.onManualConnect(this.manualText);
        })
      Text('仅支持 tw-0.6+udp / tw-0.7+udp 地址，必须带端口。')
        .fontFamily((this.useMisans ? 'MiSans' : ''))
        .fontSize(12)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
    }
    .width('100%')
    .padding(20)
  }

  @Builder
  private empty(message: string) {
    Column({ space: 10 }) {
      Image($r('app.media.ph_magnifying_glass'))
        .width(28)
        .height(28)
        .objectFit(ImageFit.Contain)
        .fillColor($r('sys.color.ohos_id_color_text_secondary'))
      Text(message).fontSize(15).fontColor($r('sys.color.ohos_id_color_text_secondary'))
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  private sortSheet() {
    LobbySortSheet({
      mode: this.sortMode(),
      reverse: this.reverseSort,
      onSelect: (mode: ServerSortMode, reverse: boolean) => {
        this.sortOpen = false;
        this.onSortSelected(mode, reverse);
      }
    })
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
    Row() {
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
          Image($r('app.media.ph_list_bullets'))
            .width(20)
            .height(20)
            .objectFit(ImageFit.Contain)
            .fillColor($r('sys.color.ohos_id_color_text_primary'))
        }
        .width(44)
        .height(44)
        .accessibilityText('筛选与排序')
        .onClick(() => { this.filterSheetOpen = true; })
        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
          Image($r('app.media.ph_plus'))
            .width(20)
            .height(20)
            .objectFit(ImageFit.Contain)
            .fillColor($r('sys.color.ohos_id_color_text_primary'))
        }
        .width(44)
        .height(44)
        .accessibilityText('手动直连')
        .onClick(() => {
          this.manualText = '';
          this.manualOpen = true;
        })
        .bindSheet($$this.manualOpen, this.manualSheet(), {
          detents: [SheetSize.MEDIUM],
          preferType: SheetType.BOTTOM,
          dragBar: true,
          title: { title: '手动直连' }
        })
        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
          if (this.busy) {
            LoadingProgress().width(20).height(20).color(accentHexFor(this.accentIndex))
          } else {
            Image($r('app.media.ph_arrows_clockwise'))
              .width(20)
              .height(20)
              .objectFit(ImageFit.Contain)
              .fillColor($r('sys.color.ohos_id_color_text_primary'))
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
          .fontFamily((this.useMisans ? 'MiSans' : ''))
          .fontSize(12)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`${this.displayedServers().length} 个结果`)
          .fontFamily((this.useMisans ? 'MiSans' : ''))
          .fontSize(12)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
        Row({ space: 2 }) {
          Text(this.sortLabel())
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(12)
            .fontColor(accentHexFor(this.accentIndex))
          Image($r(this.sortMode() === 'players' && !this.reverseSort && !this.populationSort ?
            'app.media.ph_caret_down' : (this.reverseSort ? 'app.media.ph_caret_down' : 'app.media.ph_caret_up')))
            .width(12)
            .height(12)
            .objectFit(ImageFit.Contain)
            .fillColor(accentHexFor(this.accentIndex))
        }
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
        .borderRadius(16)
        .accessibilityText('排序')
        .onClick(() => {
          this.sortOpen = true;
        })
        .bindSheet($$this.sortOpen, this.sortSheet(), {
          detents: [SheetSize.MEDIUM],
          preferType: SheetType.BOTTOM,
          dragBar: true,
          title: { title: '排序' }
        })
      }
      .width('100%')
      Row({ space: 8 }) {
        ForEach(['收藏', '最近观战'], (label: string) => {
          Text(label)
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(12)
            .fontColor(this.shortcut === label ? $r('sys.color.ohos_id_color_text_primary_contrary') : $r('sys.color.ohos_id_color_text_primary'))
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .backgroundColor(this.shortcut === label ? accentHexFor(this.accentIndex) : $r('sys.color.ohos_id_color_component_normal'))
            .borderRadius(16)
            .onClick(() => {
              this.onShortcutChanged(this.shortcut === label ? '' : label);
            })
        }, (label: string) => label)
      }
      .width('100%')
      if (this.pinnedChips.length > 0) {
        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.pinnedChips, (chip: PinnedChip) => {
              Row({ space: 4 }) {
                Image($r('app.media.ph_star_fill'))
                  .width(12)
                  .height(12)
                  .objectFit(ImageFit.Contain)
                  .fillColor(accentHexFor(this.accentIndex))
                Text(chip.label)
                  .fontFamily((this.useMisans ? 'MiSans' : ''))
                  .fontSize(12)
                  .fontColor(chip.selected ? $r('sys.color.ohos_id_color_text_primary_contrary') : $r('sys.color.ohos_id_color_text_primary'))
                  .maxLines(1)
              }
              .height(TOKEN_CHIP_HEIGHT)
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .backgroundColor(chip.selected ? accentHexFor(this.accentIndex) : $r('sys.color.ohos_id_color_component_normal'))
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
          Image($r('app.media.ph_warning_circle'))
            .width(16)
            .height(16)
            .objectFit(ImageFit.Contain)
            .fillColor($r('sys.color.ohos_id_color_alert'))
          Text('刷新失败 · 显示上次结果')
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(13)
            .fontColor($r('sys.color.ohos_id_color_alert'))
        }
        .width('100%')
      }
      if (this.displayedServers().length === 0) {
        if (this.busy || (!this.loaded && !this.failed)) {
          Column() {
            LoadingProgress().width(32).height(32).color(accentHexFor(this.accentIndex))
              .color(accentHexFor(this.accentIndex))
          }
          .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else {
          this.empty(this.failed ? '服务器列表加载失败' : '没有匹配的服务器')
        }
      } else {
        Refresh({ refreshing: this.busy }) {
          Grid() {
            ForEach(this.displayedServers(), (server: LobbyServer) => {
              GridItem() {
                Column({ space: 10 }) {
                  Row({ space: 10 }) {
                    Column({ space: 5 }) {
                      Text(server.displayName)
                        .fontFamily((this.useMisans ? 'MiSansSemibold' : ''))
                        .fontSize(16)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('sys.color.ohos_id_color_text_primary'))
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text([server.map, server.mapDifficulty, server.mode]
                        .filter((part: string) => part.length > 0).join(' · '))
                        .fontFamily((this.useMisans ? 'MiSans' : ''))
                        .fontSize(12)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    Row({ space: 4 }) {
                      Image($r('app.media.ph_users'))
                        .width(18)
                        .height(18)
                        .objectFit(ImageFit.Contain)
                        .fillColor($r('sys.color.ohos_id_color_text_secondary'))
                      Text(this.playerLabel(server))
                        .fontFamily((this.useMisans ? 'MiSansSemibold' : ''))
                        .fontSize(13)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('sys.color.ohos_id_color_text_primary'))
                    }
                    .alignItems(VerticalAlign.Top)
                  }
                  .width('100%')
                  Row({ space: 8 }) {
                    if (this.communityLabel(server).length > 0) {
                      Text(this.communityLabel(server))
                        .fontFamily((this.useMisans ? 'MiSans' : ''))
                        .fontSize(11)
                        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
                        .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                        .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
                        .borderRadius(8)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                    Image(this.isFavorite(server) ? $r('app.media.ph_star_fill') : $r('app.media.ph_star'))
                      .width(16)
                      .height(16)
                      .objectFit(ImageFit.Contain)
                      .fillColor(this.isFavorite(server) ? accentHexFor(this.accentIndex) : $r('sys.color.ohos_id_color_text_secondary'))
                      .accessibilityText(this.isFavorite(server) ? '取消收藏' : '收藏')
                      .onClick(() => {
                        this.onToggleFavorite(server);
                      })
                    Blank()
                    Text(this.pingLabel(server).length > 0 ? this.pingLabel(server) : '— ms')
                      .fontFamily((this.useMisans ? 'MiSansSemibold' : ''))
                      .fontSize(11)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(pingPillColors(server.pingMs)[1])
                      .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                      .backgroundColor(pingPillColors(server.pingMs)[0])
                      .borderRadius(999)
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
          .padding({ right: TOKEN_SCROLL_GAP })
          .margin({ right: TOKEN_SCROLL_GAP })
          .scrollBar(BarState.Auto)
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
      .constraintSize({ maxWidth: this.contentMaxWidth })
    .bindSheet($$this.filterSheetOpen, this.filterSheet(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      preferType: SheetType.BOTTOM,
      dragBar: true,
      title: { title: '筛选' }
    })
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
  }
}
