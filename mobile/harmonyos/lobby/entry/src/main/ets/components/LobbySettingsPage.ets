@Component
export struct LobbySettingsPage {
  @Link appearance: number;
  @Link language: number;
  @Link skinSource: number;
  @Link skinUrl: string;
  @Link playerName: string;
  @Link playerClan: string;
  @Link frameRate: number;
  @Link autoSpectate: boolean;
  @Link hideHud: boolean;
  @Link vsync: boolean;
  @Link occupied: boolean;
  @Link sortByPing: boolean;
  @Prop frameRates: number[] = [];
  @Prop currentRefreshRate: number = 0;
  @Prop contentPadding: number = 0;
  onSettingChanged: (key: string, value: boolean | number | string) => void = () => {
  };
  onAppearanceChanged: () => void = () => {
  };
  onFrameRateSelected: (index: number) => void = () => {
  };
  onOccupiedChanged: (value: boolean) => void = () => {
  };
  onClearPings: () => void = () => {
  };

  private skinSourceDescription(): string {
    if (this.skinSource === 1) {
      return '允许下载社区皮肤；未命中时回退官方皮肤。';
    }
    if (this.skinSource === 2) {
      return '不下载他人皮肤，只显示内置或服务器已提供的皮肤。';
    }
    if (this.skinSource === 3) {
      return '使用自定义皮肤站点，URL 需以 https:// 开头。';
    }
    return '使用官方 skins.ddnet.org 皮肤库。';
  }

  private frameRateStatus(): string {
    if (this.currentRefreshRate <= 0) {
      return '无法读取当前屏幕刷新率';
    }
    if (this.frameRate === this.currentRefreshRate) {
      return `当前屏幕刷新率 ${this.currentRefreshRate} Hz`;
    }
    return `当前屏幕刷新率 ${this.currentRefreshRate} Hz；所选 ${this.frameRate} Hz 仅作请求，系统可能按屏幕刷新率运行`;
  }

  @Builder
  private sectionHeader(title: string) {
    Row() {
      Text(title)
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 8, bottom: 4 })
  }

  build() {
    List({ space: 12 }) {
      ListItemGroup({ header: () => { this.sectionHeader('玩家'); } }) {
        ListItem() {
          Row({ space: 12 }) {
            Text('玩家名')
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
              .width(88)
            TextInput({ text: this.playerName, placeholder: 'nameless tee' })
              .layoutWeight(1)
              .maxLength(16)
              .onChange((value: string) => {
                this.playerName = value;
                this.onSettingChanged('playerName', value);
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
        .margin({ bottom: 8 })
        ListItem() {
          Row({ space: 12 }) {
            Text('战队')
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
              .width(88)
            TextInput({ text: this.playerClan, placeholder: '可选' })
              .layoutWeight(1)
              .maxLength(12)
              .onChange((value: string) => {
                this.playerClan = value;
                this.onSettingChanged('playerClan', value);
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
      }
      ListItemGroup({ header: () => { this.sectionHeader('他人皮肤'); } }) {
        ListItem() {
          Row() {
            Text('皮肤来源')
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
            Blank()
            Select([{ value: '官方' }, { value: '社区' }, { value: '不下载' }, { value: '自定义 URL' }])
              .selected(this.skinSource)
              .value(['官方', '社区', '不下载', '自定义 URL'][this.skinSource])
              .onSelect((index: number) => {
                this.skinSource = index;
                this.onSettingChanged('skinSource', index);
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
        if (this.skinSource === 3) {
          ListItem() {
            TextInput({ text: this.skinUrl, placeholder: 'https://example.com/skin/' })
              .width('100%')
              .maxLength(100)
              .onChange((value: string) => {
                this.skinUrl = value;
                this.onSettingChanged('skinUrl', value);
              })
              .margin({ top: 8 })
          }
        }
        ListItem() {
          Text(`${this.skinSourceDescription()} 只影响其他玩家的皮肤下载；不改变你自己的皮肤。`)
            .fontSize(12)
            .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            .width('100%')
            .padding({ left: 4, top: 4 })
        }
      }
      ListItemGroup({ header: () => { this.sectionHeader('外观'); } }) {
        ListItem() {
          Row() {
            Text('主题')
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
            Blank()
            Select([{ value: '跟随系统' }, { value: '浅色' }, { value: '深色' }])
              .selected(this.appearance)
              .value(['跟随系统', '浅色', '深色'][this.appearance])
              .onSelect((index: number) => {
                this.appearance = index;
                this.onAppearanceChanged();
                this.onSettingChanged('appearance', index);
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
      }
      ListItemGroup({ header: () => { this.sectionHeader('语言'); } }) {
        ListItem() {
          Row() {
            Text('游戏语言')
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
            Blank()
            Select(['跟随系统', '简体中文', '繁體中文', 'English', '日本語', '한국어']
              .map((value: string): SelectOption => ({ value })))
              .selected(this.language)
              .value(['跟随系统', '简体中文', '繁體中文', 'English', '日本語', '한국어'][this.language])
              .onSelect((index: number) => {
                this.language = index;
                this.onSettingChanged('language', index);
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
        ListItem() {
          Text('语言在下次进入观战或回放时生效。')
            .fontSize(12)
            .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            .width('100%')
            .padding({ left: 4, top: 4 })
        }
      }
      ListItemGroup({ header: () => { this.sectionHeader('观战'); } }) {
        ListItem() {
          Column({ space: 4 }) {
            Row() {
              Text('观战与回放帧率')
                .fontSize(16)
                .fontColor($r('sys.color.ohos_id_color_text_primary'))
              Blank()
              Select(this.frameRates.map((rate: number): SelectOption => ({ value: `${rate} Hz` })))
                .selected(this.frameRates.indexOf(this.frameRate))
                .value(`${this.frameRate} Hz`)
                .onSelect((index: number) => {
                  this.frameRate = this.frameRates[index];
                  this.onFrameRateSelected(index);
                })
            }
            .width('100%')
            Text(this.frameRateStatus())
              .fontSize(12)
              .fontColor(this.frameRate === this.currentRefreshRate ?
                $r('sys.color.ohos_id_color_text_secondary') : $r('sys.color.ohos_id_color_warning'))
              .width('100%')
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
        .margin({ bottom: 8 })
        ListItem() {
          Row() {
            Text('进服自动切自由视角')
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.autoSpectate })
              .onChange((value: boolean) => {
                this.autoSpectate = value;
                this.onSettingChanged('autoSpectate', value);
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
        .margin({ bottom: 8 })
        ListItem() {
          Row() {
            Text('隐藏观战触控 HUD')
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.hideHud })
              .onChange((value: boolean) => {
                this.hideHud = value;
                this.onSettingChanged('hideHud', value);
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
        .margin({ bottom: 8 })
        ListItem() {
          Row() {
            Text('垂直同步')
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.vsync })
              .onChange((value: boolean) => {
                this.vsync = value;
                this.onSettingChanged('vsync', value);
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
      }
      ListItemGroup({ header: () => { this.sectionHeader('服务器'); } }) {
        ListItem() {
          Row() {
            Text('只显示有玩家的服务器')
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.occupied })
              .onChange((value: boolean) => {
                this.occupied = value;
                this.onOccupiedChanged(value);
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
        .margin({ bottom: 8 })
        ListItem() {
          Row() {
            Text('按 Ping 排序')
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.sortByPing })
              .onChange((value: boolean) => {
                this.sortByPing = value;
                this.onSettingChanged('sortByPing', value);
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }
        .margin({ bottom: 8 })
        ListItem() {
          Button('清除 Ping 缓存', { buttonStyle: ButtonStyleMode.NORMAL })
            .width('100%')
            .height(42)
            .onClick(() => {
              this.onClearPings();
            })
        }
      }
    }
    .width('100%')
    .height('100%')
    .padding(this.contentPadding)
    .scrollBar(BarState.Off)
  }
}
