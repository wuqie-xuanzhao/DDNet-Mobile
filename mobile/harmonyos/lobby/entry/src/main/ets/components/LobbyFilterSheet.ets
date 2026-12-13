import { CountryFilterOption, LobbyCommunity } from '../LobbyData';

@Component
export struct LobbyFilterSheet {
  @Link occupied: boolean;
  @Link communityIndex: number;
  @Link sortByPing: boolean;
  @Prop communities: LobbyCommunity[] = [];
  @Prop countries: CountryFilterOption[] = [];
  @Prop modes: string[] = [];
  @Link countryCsv: string;
  @Link modeCsv: string;
  @Prop pinnedKeys: string[] = [];
  onOccupiedChanged: (value: boolean) => void = () => {
  };
  onCommunitySelected: (index: number) => void = () => {
  };
  onSortChanged: (value: boolean) => void = () => {
  };
  onDone: () => void = () => {
  };
  onCountryChanged: (csv: string) => void = () => {
  };
  onModeChanged: (csv: string) => void = () => {
  };
  onTogglePin: (key: string) => void = () => {
  };

  private csvSet(csv: string): Set<string> {
    return new Set<string>(csv.split(',').map((item: string) => item.trim()).filter((item: string) => item.length > 0));
  }

  private toggleCountry(codesCsv: string): void {
    const codes = codesCsv.split(',').map((item: string) => item.trim()).filter((item: string) => item.length > 0);
    const current = this.csvSet(this.countryCsv);
    if (codes.every((code: string) => current.has(code))) {
      codes.forEach((code: string) => current.delete(code));
    } else {
      codes.forEach((code: string) => current.add(code));
    }
    this.countryCsv = Array.from(current).sort().join(',');
    this.onCountryChanged(this.countryCsv);
  }

  private toggleMode(mode: string): void {
    const current = this.csvSet(this.modeCsv);
    if (current.has(mode)) {
      current.delete(mode);
    } else {
      current.add(mode);
    }
    this.modeCsv = Array.from(current).join(',');
    this.onModeChanged(this.modeCsv);
  }

  @Builder
  private filterChip(label: string, selected: boolean, pinned: boolean, onToggle: () => void, onPin: () => void) {
    Row({ space: 4 }) {
      Text(label)
        .fontSize(13)
        .fontColor(selected ? $r('sys.color.ohos_id_color_text_primary_contrary') : $r('sys.color.ohos_id_color_text_primary'))
        .maxLines(1)
        .onClick(() => {
          onToggle();
        })
      SymbolGlyph($r('sys.symbol.star_fill'))
        .fontSize(14)
        .fontColor([pinned ? $r('sys.color.ohos_id_color_emphasize') : $r('sys.color.ohos_id_color_text_secondary')])
        .onClick(() => {
          onPin();
        })
    }
    .padding({ left: 12, right: 8, top: 7, bottom: 7 })
    .backgroundColor(selected ? $r('sys.color.ohos_id_color_emphasize') : $r('sys.color.ohos_id_color_component_normal'))
    .borderRadius(16)
    .margin({ right: 8, bottom: 8 })
  }

  build() {
    Column() {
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
            .onClick(() => {
              this.communityIndex = index + 1;
              this.onCommunitySelected(index + 1);
            })
            SymbolGlyph($r('sys.symbol.star_fill'))
              .fontSize(18)
              .fontColor([this.pinnedKeys.includes(`community:${community.id}`) ? $r('sys.color.ohos_id_color_emphasize') : $r('sys.color.ohos_id_color_text_secondary')])
              .onClick(() => {
                this.onTogglePin(`community:${community.id}`);
              })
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
        Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ top: 4, bottom: 4 })
        Text('国家/地区')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .width('100%')
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.countries, (option: CountryFilterOption) => {
            this.filterChip(option.label,
              option.codes.split(',').every((code: string) => this.csvSet(this.countryCsv).has(code.trim())),
              this.pinnedKeys.includes(`country:${option.codes}`),
              () => { this.toggleCountry(option.codes); },
              () => { this.onTogglePin(`country:${option.codes}`); })
          }, (option: CountryFilterOption) => option.codes)
        }
        .width('100%')
        Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ top: 4, bottom: 4 })
        Text('游戏模式')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .width('100%')
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.modes, (mode: string) => {
            this.filterChip(mode,
              this.csvSet(this.modeCsv).has(mode),
              this.pinnedKeys.includes(`mode:${mode}`),
              () => { this.toggleMode(mode); },
              () => { this.onTogglePin(`mode:${mode}`); })
          }, (mode: string) => mode)
        }
        .width('100%')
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
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }
}
