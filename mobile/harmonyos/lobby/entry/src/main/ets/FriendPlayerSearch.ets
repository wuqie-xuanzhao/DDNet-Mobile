import { pasteboard } from '@kit.BasicServicesKit';
import { FriendProfile, FriendProfileResult, loadFriendProfile, lookupPlayer } from './LobbyData';
import { friendIsAdded } from './components/LobbyFriendData';

export interface FriendPlayerSearchSnapshot {
  searching: boolean;
  lookupFailed: boolean;
  profileName: string;
  skinName: string;
  clan: string;
  lastSeen: string;
  colorBody: number;
  colorFeet: number;
}

export const EMPTY_FRIEND_SEARCH_SNAPSHOT: FriendPlayerSearchSnapshot = {
  searching: false,
  lookupFailed: false,
  profileName: '',
  skinName: 'default',
  clan: '',
  lastSeen: '',
  colorBody: -1,
  colorFeet: -1
};

// 页面状态回填与好友保存的窄接口，避免控制器反向依赖大厅页面。
export interface FriendPlayerHandlers {
  onSnapshot: (snapshot: FriendPlayerSearchSnapshot) => void;
  getFriends: () => string[];
  saveFriends: (friends: string[]) => Promise<void>;
  notify: (message: string) => void;
  clearManualName: () => void;
}

// 与 Android FriendsScreen 同口径：400ms 防抖后并行查询官方精确档案
//（lookupPlayer，返回规范名）与 DDStats 玩家档案（loadFriendProfile）；
// 在线玩家匹配由 LobbyFriendData 按已加载快照计算，档案与在线同名去重由
// 展示层渲染时判定。代次守卫保证过期结果不回填，cancel 后不再回调。
export class FriendPlayerController {
  onState: (snapshot: FriendPlayerSearchSnapshot) => void = () => {
  };
  private generation: number = 0;
  private timer: number = -1;
  private addingFriend: boolean = false;
  private handlers: FriendPlayerHandlers | undefined = undefined;

  bindHandlers(handlers: FriendPlayerHandlers): void {
    this.handlers = handlers;
    this.onState = handlers.onSnapshot;
  }

  retry(queryRaw: string): void {
    this.schedule(queryRaw);
  }

  async addByName(rawName: string, clearManualInput: boolean): Promise<void> {
    const handlers = this.handlers;
    const name = rawName.trim();
    if (handlers === undefined || name.length === 0 || /[\r\n]/.test(name) || this.addingFriend ||
      friendIsAdded(handlers.getFriends(), name)) {
      return;
    }
    this.addingFriend = true;
    try {
      // 与 Android 同口径：官方档案能解析时保存规范名，查询失败或离线时
      // 仍按用户输入名添加，不把网络校验变成添加好友的硬条件。
      let canonical: string = '';
      try {
        canonical = await lookupPlayer(name);
      } catch {
        canonical = '';
      }
      const target: string = canonical.length > 0 ? canonical : name;
      if (friendIsAdded(handlers.getFriends(), target)) {
        handlers.notify('该好友已在列表中');
        return;
      }
      await handlers.saveFriends([...handlers.getFriends(), target]);
      if (clearManualInput) {
        handlers.clearManualName();
      }
    } finally {
      this.addingFriend = false;
    }
  }

  // 在线玩家匹配结果直接添加，不依赖官方档案查询（与 Android 同口径）。
  async addDirect(rawName: string): Promise<void> {
    const handlers = this.handlers;
    const name = rawName.trim();
    if (handlers === undefined || name.length === 0 || /[\r\n]/.test(name) || this.addingFriend ||
      friendIsAdded(handlers.getFriends(), name)) {
      return;
    }
    this.addingFriend = true;
    try {
      await handlers.saveFriends([...handlers.getFriends(), name]);
    } finally {
      this.addingFriend = false;
    }
  }

  async copyPlayerName(name: string): Promise<void> {
    try {
      await pasteboard.getSystemPasteboard()
        .setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, name));
      this.handlers?.notify(`已复制玩家 ID：${name}`);
    } catch {
      this.handlers?.notify('复制失败');
    }
  }

  schedule(queryRaw: string): void {
    const generation = ++this.generation;
    if (this.timer >= 0) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
    const query = queryRaw.trim();
    if (query.length === 0) {
      this.onState(EMPTY_FRIEND_SEARCH_SNAPSHOT);
      return;
    }
    this.onState({
      searching: true,
      lookupFailed: false,
      profileName: '',
      skinName: 'default',
      clan: '',
      lastSeen: '',
      colorBody: -1,
      colorFeet: -1
    });
    this.timer = setTimeout(() => {
      this.timer = -1;
      void this.run(query, generation);
    }, 400);
  }

  cancel(): void {
    this.generation++;
    if (this.timer >= 0) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }

  private async run(query: string, generation: number): Promise<void> {
    let officialName = '';
    let officialFailed = false;
    let statsProfile: FriendProfile | undefined = undefined;
    let statsFailed = false;
    const officialPromise = lookupPlayer(query)
      .then((canonical: string) => { officialName = canonical; })
      .catch(() => { officialFailed = true; });
    const statsPromise = loadFriendProfile(query)
      .then((result: FriendProfileResult) => {
        if (result.ok && result.notFound !== true && result.profile !== undefined) {
          statsProfile = result.profile;
        } else if (result.ok && result.notFound === true) {
          statsProfile = undefined;
        } else {
          statsFailed = true;
        }
      })
      .catch(() => { statsFailed = true; });
    await Promise.all([officialPromise, statsPromise]);
    if (generation !== this.generation) {
      return;
    }
    const lookupFailed = officialFailed && statsFailed;
    if (statsProfile !== undefined) {
      const profile: FriendProfile = statsProfile;
      this.onState({
        searching: false,
        lookupFailed: lookupFailed,
        profileName: profile.name.length > 0 ? profile.name : query,
        skinName: profile.skinName.trim().length > 0 ? profile.skinName.trim() : 'default',
        clan: profile.clan,
        lastSeen: profile.lastSeen,
        colorBody: profile.colorBody ?? -1,
        colorFeet: profile.colorFeet ?? -1
      });
      return;
    }
    if (officialName.length > 0) {
      this.onState({
        searching: false,
        lookupFailed: lookupFailed,
        profileName: officialName,
        skinName: 'default',
        clan: '',
        lastSeen: '',
        colorBody: -1,
        colorFeet: -1
      });
      return;
    }
    this.onState({
      searching: false,
      lookupFailed: lookupFailed,
      profileName: '',
      skinName: 'default',
      clan: '',
      lastSeen: '',
      colorBody: -1,
      colorFeet: -1
    });
  }
}
