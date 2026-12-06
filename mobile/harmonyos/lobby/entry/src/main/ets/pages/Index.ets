import { common, Want } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { LobbyServer, loadServers } from '../LobbyData';

@Entry
@Component
struct Index {
  @State private servers: LobbyServer[] = [];
  @State private query: string = '';
  @State private friends: string[] = [];
  @State private pinnedFriends: string[] = [];
  @State private friendPresence: number = 0;
  @State private recordings: string[] = [];
  @State private automaticDemos: string[] = [];
  @State private replayDemos: string[] = [];
  @State private name: string = '';
  @State private friendQuery: string = '';
  @State private busy: boolean = false;
  @State private failed: boolean = false;
  @State private loaded: boolean = false;
  @State private occupied: boolean = true;
  @State private tab: number = 0;
  @State private importing: boolean = false;
  private paths: NavPathStack = new NavPathStack();
  private store?: preferences.Preferences;
  private launching: boolean = false;

  aboutToAppear(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      this.store = preferences.getPreferencesSync(context, { name: 'lobby' });
      this.occupied = this.store.getSync('occupied', true) as boolean;
      const saved = this.store.getSync('friends', '') as string;
      this.friends = saved.length > 0 ? saved.split('\n') : [];
      const pins = this.store.getSync('pinnedFriends', '') as string;
      this.pinnedFriends = pins.length > 0 ? pins.split('\n') : [];
    } catch {
      this.notify('无法读取本地数据');
    }
    this.refreshServers();
  }

  onPageShow(): void {
    try {
      this.refreshDemos();
    } catch {
      this.notify('无法读取回放库');
    }
  }

  private async refreshServers(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      this.servers = await loadServers();
      this.loaded = true;
      this.failed = false;
    } catch {
      this.failed = true;
    } finally {
      this.busy = false;
    }
  }

  private visibleServers(): LobbyServer[] {
    const query = this.query.trim().toLowerCase();
    return this.servers.filter((server: LobbyServer) => (!this.occupied || server.players > 0) &&
      (server.name.toLowerCase().includes(query) || server.map.toLowerCase().includes(query) ||
        server.mode.toLowerCase().includes(query)));
  }

  private notify(message: string): void {
    this.getUIContext().getPromptAction().showToast({ message });
  }

  private async saveFriends(friends: string[]): Promise<void> {
    this.friends = friends;
    this.pinnedFriends = this.pinnedFriends.filter((name: string) => friends.includes(name));
    try {
      this.store?.putSync('friends', friends.join('\n'));
      this.store?.putSync('pinnedFriends', this.pinnedFriends.join('\n'));
      await this.store?.flush();
    } catch {
      this.notify('无法保存好友');
    }
  }

  private async toggleFriendPin(friend: string): Promise<void> {
    this.pinnedFriends = this.pinnedFriends.includes(friend)
      ? this.pinnedFriends.filter((name: string) => name !== friend)
      : [...this.pinnedFriends, friend];
    try {
      this.store?.putSync('pinnedFriends', this.pinnedFriends.join('\n'));
      await this.store?.flush();
    } catch {
      this.notify('无法保存置顶状态');
    }
  }

  private addFriend(): void {
    const name = this.name.trim();
    if (name.length === 0 || /[\r\n]/.test(name) ||
      this.friends.some((friend: string) => friend.toLowerCase() === name.toLowerCase())) {
      return;
    }
    this.saveFriends([...this.friends, name]);
    this.name = '';
  }

  private async setOccupied(value: boolean): Promise<void> {
    this.occupied = value;
    try {
      this.store?.putSync('occupied', value);
      await this.store?.flush();
    } catch {
      this.notify('无法保存设置');
    }
  }

  private demoDirectory(): string {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    return `${context.filesDir}/engine/user/demos`;
  }

  private demosIn(directory: string): string[] {
    return fileIo.accessSync(directory) ? fileIo.listFileSync(directory)
      .filter((name: string) => name.toLowerCase().endsWith('.demo'))
      .map((name: string): string => `${directory}/${name}`) : [];
  }

  private refreshDemos(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const directory = this.demoDirectory();
    this.recordings = this.sortDemos([...this.demosIn(directory), ...this.demosIn(`${context.filesDir}/demos`)]);
    this.automaticDemos = this.sortDemos(this.demosIn(`${directory}/auto`));
    this.replayDemos = this.sortDemos(this.demosIn(`${directory}/replays`));
  }

  private sortDemos(paths: string[]): string[] {
    const dates = new Map<string, number>();
    for (const path of paths) {
      try {
        const stat = fileIo.statSync(path);
        if (stat.isFile()) {
          dates.set(path, stat.mtime);
        }
      } catch {
        // The engine may remove an automatic recording during enumeration.
      }
    }
    return Array.from(dates.keys()).sort((first: string, second: string): number =>
      (dates.get(second) ?? 0) - (dates.get(first) ?? 0) || first.localeCompare(second));
  }

  private async exportDemo(path: string): Promise<void> {
    if (this.importing) {
      return;
    }
    this.importing = true;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const options = new picker.DocumentSaveOptions();
      options.newFileNames = [path.substring(path.lastIndexOf('/') + 1)];
      const selection = await new picker.DocumentViewPicker(context).save(options);
      if (selection.length === 0) {
        return;
      }
      const output = await fileIo.open(selection[0], fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        await fileIo.copyFile(path, output.fd);
      } finally {
        await fileIo.close(output);
      }
      this.notify('已导出回放');
    } catch {
      this.notify('无法导出回放');
    } finally {
      this.importing = false;
    }
  }

  private async importDemo(): Promise<void> {
    if (this.importing) {
      return;
    }
    this.importing = true;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['DDNet Demo|.demo'];
      const selection = await new picker.DocumentViewPicker(context).select(options);
      if (selection.length === 0) {
        return;
      }
      const name = new fileUri.FileUri(selection[0]).name;
      if (!name.toLowerCase().endsWith('.demo') || name.includes('/') || name.includes('\\')) {
        this.notify('请选择 DDNet Demo 文件');
        return;
      }
      const input = await fileIo.open(selection[0], fileIo.OpenMode.READ_ONLY);
      try {
        const magic = new Uint8Array(7);
        const length = await fileIo.read(input.fd, magic.buffer, { offset: 0, length: magic.length });
        const expected = [84, 87, 68, 69, 77, 79, 0];
        if (length !== expected.length || expected.some((value: number, index: number) => value !== magic[index])) {
          this.notify('请选择有效的 DDNet Demo 文件');
          return;
        }
        const directory = this.demoDirectory();
        if (!fileIo.accessSync(directory)) {
          fileIo.mkdirSync(directory, true);
        }
        const stem = name.slice(0, -5);
        let target = `${directory}/${name}`;
        let suffix = 2;
        while (fileIo.accessSync(target)) {
          target = `${directory}/${stem} (${suffix}).demo`;
          suffix++;
        }
        try {
          await fileIo.copyFile(input.fd, target);
        } catch {
          if (fileIo.accessSync(target)) {
            fileIo.unlinkSync(target);
          }
          throw new Error('Could not import demo');
        }
        this.refreshDemos();
      } finally {
        await fileIo.close(input);
      }
    } catch {
      this.notify('无法导入回放');
    } finally {
      this.importing = false;
    }
  }

  @Builder
  private destination(name: string, parameter: Object) {
    if (name === 'server') {
      NavDestination() {
        List({ space: 8 }) {
          ListItem() {
            Column({ space: 8 }) {
              Text((parameter as LobbyServer).name).fontSize(21).fontWeight(FontWeight.Medium)
              Text(`${(parameter as LobbyServer).map} · ${(parameter as LobbyServer).mode}`)
                .fontColor($r('sys.color.ohos_id_color_text_secondary'))
              Text(`${(parameter as LobbyServer).players} 位玩家`).fontSize(14)
              Text((parameter as LobbyServer).address).fontSize(14).copyOption(CopyOptions.LocalDevice)
            }.width('100%').alignItems(HorizontalAlign.Start).padding(16)
          }.backgroundColor($r('sys.color.ohos_id_color_foreground_contrary')).borderRadius(12)
          ListItem() {
            Button('进入服务器')
              .width('100%')
              .onClick(() => { void this.joinServer((parameter as LobbyServer).address); })
          }
        }.padding(16)
      }.title('服务器详情')
    }
  }

  private joinServer(address: string, followName: string = ''): void {
    void this.launchGame({ parameters: { server: address, followName: followName } });
  }

  private async launchGame(want: Want): Promise<void> {
    if (this.launching) {
      return;
    }
    this.launching = true;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      want.bundleName = context.abilityInfo.bundleName;
      want.abilityName = 'GameAbility';
      await context.startAbility(want);
    } catch {
      this.notify('无法启动观战引擎');
    } finally {
      this.launching = false;
    }
  }

  @Builder
  private empty(message: string) {
    Column() {
      Text(message).fontSize(15).fontColor($r('sys.color.ohos_id_color_text_secondary'))
    }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
  }

  @Builder
  private serverPage() {
    Column({ space: 10 }) {
      Search({ value: this.query, placeholder: '服务器、地图或模式' })
        .onChange((value: string) => { this.query = value; })
      Row() {
        Select([{ value: '全部服务器' }, { value: '仅看有人' }])
          .selected(this.occupied ? 1 : 0)
          .value(this.occupied ? '仅看有人' : '全部服务器')
          .onSelect((index: number) => { this.setOccupied(index === 1); })
        Blank()
        Button(this.busy ? '刷新中' : '刷新', { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
          .enabled(!this.busy).onClick(() => { this.refreshServers(); })
      }.width('100%')
      if (this.failed && this.servers.length > 0) {
        Text('刷新失败 · 显示上次结果').fontSize(13).fontColor($r('sys.color.ohos_id_color_text_secondary'))
      }
      if (this.visibleServers().length === 0) {
        if (this.busy || (!this.loaded && !this.failed)) {
          Column() { LoadingProgress().width(32).height(32) }
            .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else {
          this.empty(this.failed ? '服务器列表加载失败' : '没有匹配的服务器')
        }
      } else {
        List({ space: 8 }) {
          ForEach(this.visibleServers(), (server: LobbyServer) => {
            ListItem() {
              Row({ space: 12 }) {
                Column({ space: 4 }) {
                  Text(server.name).fontSize(16).fontWeight(FontWeight.Medium).maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(`${server.map} · ${server.mode}`).fontSize(13).maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .fontColor($r('sys.color.ohos_id_color_text_secondary'))
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                Text(server.capacity > 0 ? `${server.players}/${server.capacity}` : `${server.players}`)
                  .fontSize(14).fontColor($r('sys.color.ohos_id_color_text_secondary'))
              }.width('100%').padding(14)
            }
            .backgroundColor($r('sys.color.ohos_id_color_foreground_contrary')).borderRadius(12)
            .onClick(() => { this.paths.pushPath({ name: 'server', param: server }); })
          }, (server: LobbyServer) => server.address)
        }.width('100%').layoutWeight(1)
      }
    }.height('100%').padding({ left: 16, right: 16, top: 8 })
  }

  private visibleFriends(): string[] {
    const query = this.friendQuery.trim().toLowerCase();
    return this.friends.filter((friend: string) => friend.toLowerCase().includes(query) &&
      (!this.loaded || this.friendPresence === 0 ||
        (this.friendServers(friend).length > 0) === (this.friendPresence === 1)));
  }

  private async importFriends(): Promise<void> {
    if (this.importing) {
      return;
    }
    this.importing = true;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      const selection = await new picker.DocumentViewPicker(context).select(options);
      if (selection.length === 0) {
        return;
      }
      const file = await fileIo.open(selection[0], fileIo.OpenMode.READ_ONLY);
      try {
        const size = (await fileIo.stat(file.fd)).size;
        if (size > 4 * 1024 * 1024) {
          throw new Error('CFG exceeds size limit');
        }
        const data = new Uint8Array(size);
        let offset = 0;
        while (offset < size) {
          const chunk = new ArrayBuffer(Math.min(8192, size - offset));
          const count = await fileIo.read(file.fd, chunk, { offset, length: chunk.byteLength });
          if (count <= 0) {
            throw new Error('Incomplete CFG');
          }
          data.set(new Uint8Array(chunk, 0, count), offset);
          offset += count;
        }
        const text = util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(data);
        const friends = this.friends.slice();
        const seen = new Set<string>(friends.map((name: string) => name.toLowerCase()));
        for (const line of text.replace(/^\uFEFF/, '').split(/\r\n|\n|\r/)) {
          const match = /^[ \t]*add_friend[ \t]+("(?:\\.|[^"\\])*"|[^\s"#;]+)(?=[ \t#]|$)/.exec(line);
          if (!match) {
            continue;
          }
          const token = match[1];
          const name = token.startsWith('"') ? token.slice(1, -1).replace(/\\(["\\])/g, '$1') : token;
          const key = name.toLowerCase();
          if (name.length > 0 && !seen.has(key)) {
            seen.add(key);
            friends.push(name);
          }
        }
        const added = friends.length - this.friends.length;
        await this.saveFriends(friends);
        this.notify(`已导入 ${added} 位好友`);
      } finally {
        await fileIo.close(file);
      }
    } catch {
      this.notify('无法读取好友配置，请选择 4 MiB 以内的 UTF-8 CFG 文件');
    } finally {
      this.importing = false;
    }
  }

  private friendServers(friend: string): LobbyServer[] {
    return this.servers.filter((server: LobbyServer) => server.clientNames.includes(friend));
  }

  private friendsWithPresence(online: boolean): string[] {
    return this.visibleFriends().filter((friend: string) => !this.pinnedFriends.includes(friend) &&
      (this.friendServers(friend).length > 0) === online);
  }

  @Builder
  private friendSection(title: string, names: string[]) {
    if (names.length > 0) {
      ListItem() {
        Text(title).fontSize(14).fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .width('100%').padding({ left: 16, top: 8 })
      }
      ForEach(names, (friend: string) => {
        ListItem() {
          Row({ space: 8 }) {
            Column({ space: 4 }) {
              Text(friend).fontSize(16).maxLines(2)
              ForEach(this.friendServers(friend), (server: LobbyServer) => {
                Button(`跟随 · ${server.name}`, { buttonStyle: ButtonStyleMode.TEXTUAL })
                  .onClick(() => { this.joinServer(server.address, friend); })
              }, (server: LobbyServer) => server.address)
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            Button(this.pinnedFriends.includes(friend) ? '取消置顶' : '置顶',
              { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
              .onClick(() => { void this.toggleFriendPin(friend); })
            Button('移除', { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
              .onClick(() => { this.saveFriends(this.friends.filter((name: string) => name !== friend)); })
          }.width('100%').padding({ left: 16, right: 8, top: 4, bottom: 4 })
        }.backgroundColor($r('sys.color.ohos_id_color_foreground_contrary')).borderRadius(12)
      }, (friend: string) => friend)
    }
  }

  @Builder
  private friendPage() {
    Column({ space: 12 }) {
      Search({ value: this.friendQuery, placeholder: '搜索好友' })
        .onChange((value: string) => { this.friendQuery = value; })
      Button('导入好友').enabled(!this.importing).onClick(() => { this.importFriends(); })
      Row({ space: 8 }) {
        TextInput({ text: this.name, placeholder: '玩家名' }).layoutWeight(1)
          .onChange((value: string) => { this.name = value; }).onSubmit(() => { this.addFriend(); })
        Button('添加').enabled(this.name.trim().length > 0).onClick(() => { this.addFriend(); })
      }
      if (this.loaded && this.friends.length > 0) {
        Row({ space: 8 }) {
          ForEach(['全部', '在线', '离线'], (label: string, index: number) => {
            Button(label, { buttonStyle: this.friendPresence === index
              ? ButtonStyleMode.EMPHASIZED : ButtonStyleMode.NORMAL })
              .layoutWeight(1).onClick(() => { this.friendPresence = index; })
          }, (label: string) => label)
        }.width('100%')
      }
      if (this.friends.length === 0) {
        this.empty('暂无好友')
      } else if (this.visibleFriends().length === 0) {
        this.empty('没有匹配的好友')
      } else {
        List({ space: 8 }) {
          this.friendSection('置顶', this.visibleFriends().filter((friend: string) => this.pinnedFriends.includes(friend)))
          this.friendSection('在线', this.friendsWithPresence(true))
          this.friendSection(this.loaded ? '离线' : '状态未知', this.friendsWithPresence(false))
        }.width('100%').layoutWeight(1)
      }
    }.height('100%').padding(16)
  }

  @Builder
  private demoSection(title: string, demos: string[]) {
    if (demos.length > 0) {
      ListItem() {
        Text(title).fontSize(14).fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .width('100%').padding({ left: 16, top: 8 })
      }
      ForEach(demos, (demo: string) => {
        ListItem() {
          Row({ space: 8 }) {
            Text(demo.substring(demo.lastIndexOf('/') + 1)).fontSize(16).layoutWeight(1)
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            Button('导出', { buttonStyle: ButtonStyleMode.TEXTUAL })
              .enabled(!this.importing).onClick(() => { void this.exportDemo(demo); })
            Button('播放', { buttonStyle: ButtonStyleMode.TEXTUAL })
              .enabled(!this.importing)
              .onClick(() => { void this.launchGame({ parameters: { demo: demo } }); })
          }.width('100%').padding({ left: 16, right: 8 })
        }.backgroundColor($r('sys.color.ohos_id_color_foreground_contrary')).borderRadius(12)
      }, (demo: string) => demo)
    }
  }

  @Builder
  private demoPage() {
    Column({ space: 12 }) {
      Button('导入回放')
        .enabled(!this.importing).onClick(() => { this.importDemo(); })
      if (this.recordings.length + this.automaticDemos.length + this.replayDemos.length === 0) {
        this.empty('暂无回放')
      } else {
        List({ space: 8 }) {
          this.demoSection('手动录制与导入', this.recordings)
          this.demoSection('自动录制', this.automaticDemos)
          this.demoSection('精彩回放', this.replayDemos)
        }.width('100%').layoutWeight(1)
      }
    }.width('100%').height('100%').padding(16)
  }

  @Builder
  private settingsPage() {
    List() {
      ListItem() {
        Row({ space: 12 }) {
          Text('只显示有玩家的服务器').fontSize(16).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.occupied })
            .onChange((value: boolean) => { this.setOccupied(value); })
        }.width('100%').padding(16)
      }.backgroundColor($r('sys.color.ohos_id_color_foreground_contrary')).borderRadius(12)
    }.padding(16)
  }

  build() {
    Navigation(this.paths) {
      Tabs({ barPosition: BarPosition.End, index: this.tab }) {
        TabContent() { this.serverPage() }.tabBar('服务器')
        TabContent() { this.friendPage() }.tabBar('好友')
        TabContent() { this.demoPage() }.tabBar('回放')
        TabContent() { this.settingsPage() }.tabBar('设置')
      }
      .barMode(BarMode.Fixed)
      .scrollable(false)
      .onChange((index: number) => {
        this.tab = index;
        if (index === 2) {
          this.onPageShow();
        }
      })
    }
    .title(['服务器', '好友', '回放', '设置'][this.tab])
    .titleMode(NavigationTitleMode.Mini)
    .hideBackButton(true)
    .navDestination(this.destination)
    .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
  }
}
