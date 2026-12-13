import { FriendProfile, LobbyServer, LobbyViewFriend, LobbyViewGroup } from '../LobbyData';
import { LobbyFriendRow } from './LobbyFriendRow';
import { friendClan, friendColorBody, friendColorFeet, friendRowKey, friendServers, friendSkin } from './LobbyFriendData';

@Component
export struct LobbyFriendPage {
  @Link friendQuery: string;
  @Link name: string;
  @Link friendPresence: number;
  @Prop importing: boolean = false;
  @Prop loaded: boolean = false;
  @Prop friends: string[] = [];
  @Prop friendGroups: LobbyViewGroup[] = [];
  @Prop friendProfiles: FriendProfile[] = [];
  @Prop servers: LobbyServer[] = [];
  @Prop profileWarning: string = '';
  @Prop contentPadding: number = 0;
  onQueryChanged: () => void = () => {
  };
  onAddFriend: () => void = () => {
  };
  onImportFriends: () => void = () => {
  };
  onRetryProfiles: () => void = () => {
  };
  onJoin: (address: string, followName: string) => void = () => {
  };
  onTogglePin: (name: string) => void = () => {
  };
  onRemoveFriend: (name: string) => void = () => {
  };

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
  private friendSectionHeader(title: string) {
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
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Search({ value: this.friendQuery, placeholder: '搜索好友' })
          .layoutWeight(1)
          .height(44)
          .backgroundColor($r('sys.color.ohos_id_color_card_bg'))
          .onChange((value: string) => { this.friendQuery = value; this.onQueryChanged(); })
        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
          SymbolGlyph($r('sys.symbol.square_and_arrow_down'))
            .fontSize(20)
            .fontColor([$r('sys.color.ohos_id_color_text_primary')])
        }
        .width(44)
        .height(44)
        .enabled(!this.importing)
        .accessibilityText('导入好友')
        .onClick(() => { this.onImportFriends(); })
      }
      .width('100%')
      Row({ space: 8 }) {
        TextInput({ text: this.name, placeholder: '输入玩家名' })
          .layoutWeight(1)
          .height(44)
          .backgroundColor($r('sys.color.ohos_id_color_card_bg'))
          .onChange((value: string) => { this.name = value; })
          .onSubmit(() => { this.onAddFriend(); })
        Button('添加')
          .height(44)
          .enabled(this.name.trim().length > 0)
          .onClick(() => { this.onAddFriend(); })
      }
      if (this.loaded && this.friends.length > 0) {
        Row({ space: 8 }) {
          ForEach(['全部', '在线', '离线'], (label: string, index: number) => {
            Button(label, { buttonStyle: this.friendPresence === index
              ? ButtonStyleMode.EMPHASIZED : ButtonStyleMode.NORMAL })
              .height(36)
              .layoutWeight(1)
              .onClick(() => { this.friendPresence = index; this.onQueryChanged(); })
          }, (label: string) => label)
        }.width('100%')
      }
      if (this.profileWarning.length > 0) {
        Row({ space: 8 }) {
          Text(this.profileWarning)
            .fontSize(12)
            .fontColor($r('sys.color.ohos_id_color_alert'))
            .layoutWeight(1)
          Button('重试', { buttonStyle: ButtonStyleMode.TEXTUAL })
            .height(32)
            .onClick(() => { this.onRetryProfiles(); })
        }
        .width('100%')
        .padding({ left: 4, right: 4 })
      }
      if (this.friends.length === 0) {
        this.empty('暂无好友')
      } else if (this.friendGroups.every((group: LobbyViewGroup) => group.friends.length === 0)) {
        this.empty('没有匹配的好友')
      } else {
        List({ space: 8 }) {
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
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
    }
    .height('100%')
    .padding(this.contentPadding)
  }
}
