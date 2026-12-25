import { FriendProfile, LobbyServer, LobbyViewFriend, LobbyViewGroup } from '../LobbyData';
import { accentHexFor, TOKEN_SCROLL_GAP, TOKEN_TOUCH_TARGET } from '../LobbyTheme';
import { LobbySectionHeader } from './LobbySettingsRows';
import { LobbyFriendRow } from './LobbyFriendRow';
import { TeeAvatar } from './TeeAvatar';
import { EMPTY_FRIEND_SEARCH_SNAPSHOT, FriendPlayerSearchSnapshot } from '../FriendPlayerSearch';
import { friendClan, friendColorBody, friendColorFeet, friendIsAdded, friendPlayerMatches, friendRowKey, friendServers, friendSkin, LobbyPlayerMatch } from './LobbyFriendData';

@Component
export struct LobbyFriendPage {
  @StorageProp('lobbyUseMisans') useMisans: boolean = true;
  @StorageProp('lobbyAccent') accentIndex: number = 0;
  @Link friendQuery: string;
  @Link name: string;
  @Link friendPresence: number;
  @Prop importing: boolean = false;
  @Prop loaded: boolean = false;
  @Prop @Watch('onRefreshingChanged') refreshing: boolean = false;
  @State private pullRefreshing: boolean = false;
  @Prop friends: string[] = [];
  @Prop friendGroups: LobbyViewGroup[] = [];
  @Prop friendProfiles: FriendProfile[] = [];
  @Prop servers: LobbyServer[] = [];
  @Prop profileWarning: string = '';
  // 搜索玩家名时的上层结果：在线玩家匹配由本组件按快照计算，玩家档案由页面回填。
  @Prop searchSnapshot: FriendPlayerSearchSnapshot = EMPTY_FRIEND_SEARCH_SNAPSHOT;
  @Prop contentPadding: number = 0;
  @Prop contentMaxWidth: number = 0;
  onQueryChanged: () => void = () => {
  };
  onPresenceChanged: () => void = () => {
  };
  onAddFriend: () => void = () => {
  };
  onImportFriends: () => void = () => {
  };
  onClearFriends: () => void = () => {
  };
  onRefresh: () => void = () => {
  };
  onRetryProfiles: () => void = () => {
  };
  onJoin: (address: string, followName: string) => void = () => {
  };
  onTogglePin: (name: string) => void = () => {
  };
  onRemoveFriend: (name: string) => void = () => {
  };
  onAddPlayer: (name: string) => void = () => {
  };
  onFollowPlayer: (address: string, followName: string) => void = () => {
  };
  onRetryPlayerSearch: () => void = () => {
  };
  onCopyPlayerName: (name: string) => void = () => {
  };

  private onRefreshingChanged(): void {
    if (!this.refreshing) {
      this.pullRefreshing = false;
    }
  }

  private startRefresh(): void {
    this.pullRefreshing = true;
    this.onRefresh();
  }

  @Builder
  private empty(message: string, symbol: Resource = $r('app.media.ph_magnifying_glass')) {
    Column({ space: 10 }) {
      Image(symbol)
        .width(28)
        .height(28)
        .objectFit(ImageFit.Contain)
        .fillColor($r('sys.color.ohos_id_color_text_secondary'))
      Text(message).fontSize(15).fontColor($r('sys.color.ohos_id_color_text_secondary'))
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  private friendSectionHeader(title: string) {
    LobbySectionHeader({ title: title })
  }

  private playerMatches(): LobbyPlayerMatch[] {
    return friendPlayerMatches(this.friendQuery);
  }

  private hasFriendRows(): boolean {
    return this.friendGroups.some((group: LobbyViewGroup) => group.friends.length > 0);
  }

  // 档案命中若已在在线玩家匹配中出现则不重复展示（与 Android offlineMatch 同口径）。
  private profileVisible(): boolean {
    if (this.searchSnapshot.profileName.length === 0) {
      return false;
    }
    const key = this.searchSnapshot.profileName.toLowerCase();
    return !this.playerMatches().some((match: LobbyPlayerMatch) => match.client.name.toLowerCase() === key);
  }

  private searchingEmpty(): boolean {
    return this.friendQuery.trim().length > 0 && this.searchSnapshot.searching && !this.hasFriendRows() &&
      this.playerMatches().length === 0 && !this.profileVisible();
  }

  private nothingMatched(): boolean {
    return !this.hasFriendRows() && this.playerMatches().length === 0 && !this.profileVisible();
  }

  // 在线玩家搜索行：头像 + 复制玩家名 + 所在服务器 + 添加/已添加 + 跟随。
  @Builder
  private playerMatchRow(match: LobbyPlayerMatch) {
    ListItem() {
      Row({ space: 12 }) {
        Column() {
          TeeAvatar({
            skinName: match.client.skinName.length > 0 ? match.client.skinName : 'default',
            colorBody: match.client.colorBody ?? -1,
            colorFeet: match.client.colorFeet ?? -1,
            sizeVp: 44
          })
        }
        .width(44)
        .height(44)
        .justifyContent(FlexAlign.Center)
        .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
        .borderRadius(12)
        Column({ space: 2 }) {
          Row({ space: 6 }) {
            Text(match.client.name)
              .fontFamily((this.useMisans ? 'MiSansSemibold' : ''))
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
              .onClick(() => { this.onCopyPlayerName(match.client.name); })
            if (match.client.clan.trim().length > 0) {
              Text(`[${match.client.clan.trim()}]`)
                .fontFamily((this.useMisans ? 'MiSans' : ''))
                .fontSize(12)
                .fontColor(accentHexFor(this.accentIndex))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .width('100%')
          Text(match.server.displayName)
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(12)
            .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Button(friendIsAdded(this.friends, match.client.name) ? '已添加' : '添加')
          .height(TOKEN_TOUCH_TARGET)
          .backgroundColor(friendIsAdded(this.friends, match.client.name) ? $r('sys.color.ohos_id_color_component_normal') : accentHexFor(this.accentIndex))
          .fontColor(friendIsAdded(this.friends, match.client.name) ? $r('sys.color.ohos_id_color_text_secondary') : '#FFFFFF')
          .enabled(!friendIsAdded(this.friends, match.client.name))
          .onClick(() => { this.onAddPlayer(match.client.name); })
        Button('跟随')
          .height(TOKEN_TOUCH_TARGET)
          .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
          .onClick(() => { this.onFollowPlayer(match.server.address, match.client.name); })
      }
      .width('100%')
      .padding(12)
      .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
      .borderRadius(16)
    }
    .margin({ bottom: 8 })
  }

  // 玩家档案搜索行：官方/DDStats 精确查询命中的离线玩家，提供添加/已添加。
  @Builder
  private profileMatchRow() {
    ListItem() {
      Row({ space: 12 }) {
        Column() {
          TeeAvatar({
            skinName: this.searchSnapshot.skinName.length > 0 ? this.searchSnapshot.skinName : 'default',
            colorBody: this.searchSnapshot.colorBody,
            colorFeet: this.searchSnapshot.colorFeet,
            sizeVp: 44,
            offlineProfile: true
          })
        }
        .width(44)
        .height(44)
        .justifyContent(FlexAlign.Center)
        .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
        .borderRadius(12)
        Column({ space: 2 }) {
          Row({ space: 6 }) {
            Text(this.searchSnapshot.profileName)
              .fontFamily((this.useMisans ? 'MiSansSemibold' : ''))
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
              .onClick(() => { this.onCopyPlayerName(this.searchSnapshot.profileName); })
            if (this.searchSnapshot.clan.trim().length > 0) {
              Text(`[${this.searchSnapshot.clan.trim()}]`)
                .fontFamily((this.useMisans ? 'MiSans' : ''))
                .fontSize(12)
                .fontColor(accentHexFor(this.accentIndex))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .width('100%')
          Text(this.searchSnapshot.lastSeen.length > 0 ? `最近在线 ${this.searchSnapshot.lastSeen}` : '已找到官方档案')
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(12)
            .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Button(friendIsAdded(this.friends, this.searchSnapshot.profileName) ? '已添加' : '添加')
          .height(TOKEN_TOUCH_TARGET)
          .backgroundColor(friendIsAdded(this.friends, this.searchSnapshot.profileName) ? $r('sys.color.ohos_id_color_component_normal') : accentHexFor(this.accentIndex))
          .fontColor(friendIsAdded(this.friends, this.searchSnapshot.profileName) ? $r('sys.color.ohos_id_color_text_secondary') : '#FFFFFF')
          .enabled(!friendIsAdded(this.friends, this.searchSnapshot.profileName))
          .onClick(() => { this.onAddPlayer(this.searchSnapshot.profileName); })
      }
      .width('100%')
      .padding(12)
      .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
      .borderRadius(16)
    }
    .margin({ bottom: 8 })
  }

  build() {
    Row() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Search({ value: this.friendQuery, placeholder: '搜索玩家名 / ID' })
          .layoutWeight(1)
          .height(44)
          .backgroundColor($r('sys.color.ohos_id_color_card_bg'))
          .onChange((value: string) => { this.friendQuery = value; this.onQueryChanged(); })
        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
          Image($r('app.media.ph_arrows_clockwise'))
            .width(20)
            .height(20)
            .objectFit(ImageFit.Contain)
            .fillColor($r('sys.color.ohos_id_color_text_primary'))
        }
        .width(44)
        .height(44)
        .enabled(!this.refreshing)
        .accessibilityText('刷新好友状态')
        .onClick(() => { this.startRefresh(); })
        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
          Image($r('app.media.ph_download_simple'))
            .width(20)
            .height(20)
            .objectFit(ImageFit.Contain)
            .fillColor($r('sys.color.ohos_id_color_text_primary'))
        }
        .width(44)
        .height(44)
        .enabled(!this.importing)
        .accessibilityText('导入好友')
        .onClick(() => { this.onImportFriends(); })
        Button('清空', { buttonStyle: ButtonStyleMode.TEXTUAL })
          .height(44)
          .fontColor($r('sys.color.ohos_id_color_alert'))
          .enabled(this.friends.length > 0 && !this.importing)
          .onClick(() => { this.onClearFriends(); })
      }
      .width('100%')
      Row({ space: 8 }) {
        TextInput({ text: this.name, placeholder: '输入玩家名' })
          .caretColor(accentHexFor(this.accentIndex))
          .layoutWeight(1)
          .height(44)
          .backgroundColor($r('sys.color.ohos_id_color_card_bg'))
          .onChange((value: string) => { this.name = value; })
          .onSubmit(() => { this.onAddFriend(); })
        Button('添加')
          .height(44) .backgroundColor(accentHexFor(this.accentIndex))
          .enabled(this.name.trim().length > 0)
          .onClick(() => { this.onAddFriend(); })
      }
      if (this.loaded && this.friends.length > 0) {
        Row({ space: 8 }) {
          ForEach(['全部', '在线', '离线'], (label: string, index: number) => {
            Button(label, { buttonStyle: this.friendPresence === index
              ? ButtonStyleMode.EMPHASIZED : ButtonStyleMode.NORMAL })
              .height(TOKEN_TOUCH_TARGET) .backgroundColor(this.friendPresence === index ? accentHexFor(this.accentIndex) : $r('sys.color.ohos_id_color_component_normal'))
              .fontColor(this.friendPresence === index ? '#FFFFFF' : $r('sys.color.ohos_id_color_text_primary'))
              .layoutWeight(1)
              .onClick(() => { this.friendPresence = index; this.onPresenceChanged(); })
          }, (label: string) => label)
        }.width('100%')
      }
      if (this.profileWarning.length > 0) {
        Row({ space: 8 }) {
          Text(this.profileWarning)
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(12)
            .fontColor($r('sys.color.ohos_id_color_alert'))
            .layoutWeight(1)
          Button('重试', { buttonStyle: ButtonStyleMode.TEXTUAL })
            .height(TOKEN_TOUCH_TARGET) .fontColor(accentHexFor(this.accentIndex))
            .onClick(() => { this.onRetryProfiles(); })
        }
        .width('100%')
        .padding({ left: 4, right: 4 })
      }
      if (this.friendQuery.trim().length > 0 && this.searchSnapshot.searching &&
        (this.hasFriendRows() || this.playerMatches().length > 0 || this.profileVisible())) {
        Row({ space: 8 }) {
          LoadingProgress()
            .width(18)
            .height(18)
            .color(accentHexFor(this.accentIndex))
          Text('正在查询玩家…')
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(12)
            .fontColor($r('sys.color.ohos_id_color_text_secondary'))
        }
        .width('100%')
        .padding({ left: 4, right: 4 })
      }
      Refresh({ refreshing: this.pullRefreshing }) {
        if (this.friends.length === 0 && this.friendQuery.trim().length === 0) {
          Scroll() {
            this.empty('暂无好友', $r('app.media.ph_user_circle'))
          }
          .width('100%')
          .height('100%')
          .scrollBar(BarState.Off)
        } else if (this.searchingEmpty()) {
          Scroll() {
            Column({ space: 10 }) {
              LoadingProgress()
                .width(32)
                .height(32)
                .color(accentHexFor(this.accentIndex))
              Text('正在查询玩家…')
                .fontSize(15)
                .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
          }
          .width('100%')
          .height('100%')
          .scrollBar(BarState.Off)
        } else if (this.nothingMatched()) {
          Scroll() {
            if (this.friendQuery.trim().length > 0 && this.searchSnapshot.lookupFailed) {
              Column({ space: 10 }) {
                Image($r('app.media.ph_warning'))
                  .width(28)
                  .height(28)
                  .objectFit(ImageFit.Contain)
                  .fillColor($r('sys.color.ohos_id_color_text_secondary'))
                Text('部分玩家档案来源暂时不可用')
                  .fontSize(15)
                  .fontColor($r('sys.color.ohos_id_color_text_secondary'))
                Button('重试', { buttonStyle: ButtonStyleMode.TEXTUAL })
                  .height(TOKEN_TOUCH_TARGET)
                  .fontColor(accentHexFor(this.accentIndex))
                  .onClick(() => { this.onRetryPlayerSearch(); })
              }
              .width('100%')
              .height('100%')
              .justifyContent(FlexAlign.Center)
            } else {
              this.empty('没有匹配的好友')
            }
          }
          .width('100%')
          .height('100%')
          .scrollBar(BarState.Off)
        } else {
          List({ space: 8 }) {
          if (this.playerMatches().length > 0) {
            ListItemGroup({ header: () => { this.friendSectionHeader('在线玩家'); } }) {
              ForEach(this.playerMatches(), (match: LobbyPlayerMatch) => {
                this.playerMatchRow(match)
              }, (match: LobbyPlayerMatch) =>
                `match:${match.server.address}:${match.client.name}:${match.server.displayName}:` +
                `${match.client.skinName}:${match.client.colorBody ?? -1}:${match.client.colorFeet ?? -1}:${match.client.clan}`)
            }
          }
          if (this.profileVisible()) {
            ListItemGroup({ header: () => { this.friendSectionHeader('玩家档案'); } }) {
              this.profileMatchRow()
            }
          }
          ForEach(this.friendGroups, (group: LobbyViewGroup) => {
            if (group.friends.length > 0) {
              ListItemGroup({ header: () => { this.friendSectionHeader(group.key === 'pinned' ? '置顶' : group.key === 'online' ? '在线' : group.key === 'offline' ? '离线' : '状态未知'); } }) {
                ForEach(group.friends, (friend: LobbyViewFriend) => {
                  LobbyFriendRow({
                    friend: friend.name,
                    skinName: friendSkin(this.friendProfiles, friendServers(friend, this.servers), friend.name, friend),
                    colorBody: friendColorBody(this.friendProfiles, friendServers(friend, this.servers), friend.name, friend),
                    colorFeet: friendColorFeet(this.friendProfiles, friendServers(friend, this.servers), friend.name, friend),
                    clan: friendClan(this.friendProfiles, friendServers(friend, this.servers), friend.name, friend),
                    lastSeen: friend.lastSeen,
                    servers: friendServers(friend, this.servers),
                    pinned: friend.pinned,
                    onJoin: (address: string) => { this.onJoin(address, friend.name); },
                    onTogglePin: () => { this.onTogglePin(friend.name); },
                    onRemove: () => { this.onRemoveFriend(friend.name); }
                  })
                },
                (friend: LobbyViewFriend) => friendRowKey(this.friendProfiles, friend, this.servers))
              }
            }
          }, (group: LobbyViewGroup) => group.key)
        }
        .width('100%')
        .height('100%')
        .padding({ right: TOKEN_SCROLL_GAP })
        .margin({ right: TOKEN_SCROLL_GAP })
        .scrollBar(BarState.Auto)
        }
      }
      .width('100%')
      .layoutWeight(1)
      .onRefreshing(() => {
        this.startRefresh();
      })
    }
    .height('100%')
    .padding(this.contentPadding)
      .constraintSize({ maxWidth: this.contentMaxWidth })
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
  }
}
