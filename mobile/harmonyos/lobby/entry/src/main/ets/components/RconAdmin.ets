import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import session from 'libmain.so';
import { accentHexFor } from '../LobbyTheme';
import { RconSavedServer, RconSavedStore } from '../RconSavedStore';

interface RconPlayerRow {
  id: number;
  flags: number;
  name: string;
  address: string;
  client: string;
}

interface RconSnapshotValue {
  status: number;
  state: number;
  connected: boolean;
  revision: number;
  address: string;
  lastError: string;
  playersComplete: boolean;
  players: RconPlayerRow[];
}

interface RconCommandHint {
  command: string;
  insert: string;
  hint: Resource;
}

const STATE_IDLE = 0;
const STATE_CONNECTING = 1;
const STATE_JOINING = 2;
const STATE_READY = 3;
const STATE_AUTHENTICATING = 4;
const STATE_AUTHENTICATED = 5;
const STATE_DISCONNECTED = 6;
const STATE_AUTH_FAILED = 7;
const STATE_FAILED = 8;
const STATE_TIMEOUT = 9;
const RCON_OK = 0;
const RCON_ACTION_KICK = 1;
const RCON_ACTION_BAN = 2;
const RCON_ACTION_MUTE = 3;
const RCON_ACTION_UNMUTE = 4;
const RCON_ACTION_MOVE_SPECTATORS = 5;
const SNAPSHOT_FAILURE_LIMIT = 10;

@Component
export struct RconAdmin {
  @StorageProp('lobbyAccent') accentIndex: number = 0;
  @StorageProp('lobbyUseMisans') useMisans: boolean = true;
  initialAddress: string = '';
  initialUsername: string = '';
  initialPassword: string = '';
  autoConnect: boolean = false;
  remoteLive: boolean = false;
  showViewLive: boolean = false;
  onViewLive: (address: string, port: number, token: string) => void = () => {
  };

  @State private address: string = '';
  @State private username: string = '';
  @State private password: string = '';
  @State private alias: string = '';
  @State private savePassword: boolean = true;
  @State private savedServers: RconSavedServer[] = [];
  @State private savedNotice: string = '';
  @State private stateCode: number = STATE_IDLE;
  @State private connected: boolean = false;
  @State private authenticated: boolean = false;
  @State private busy: boolean = false;
  @State private lastError: string = '';
  @State private players: RconPlayerRow[] = [];
  @State private playersComplete: boolean = false;
  @State private logs: string[] = [];
  @State private command: string = '';
  @State private actionMessage: string = '';
  @State private actionError: string = '';
  @State private actionBusy: boolean = false;
  @State private playerReason: string = '违反服务器规则';
  @State private banMinutes: string = '60';
  @State private muteSeconds: string = '300';
  @State private selected: RconPlayerRow | null = null;
  @State private sheetOpen: boolean = false;
  @State private visibleHints: RconCommandHint[] = [];
  private readonly commandHints: RconCommandHint[] = [
    { command: 'status', insert: 'status', hint: $r('app.string.rcon_hint_status') },
    { command: 'say', insert: 'say ', hint: $r('app.string.rcon_hint_say') },
    { command: 'kick', insert: 'kick ', hint: $r('app.string.rcon_hint_kick') },
    { command: 'ban', insert: 'ban ', hint: $r('app.string.rcon_hint_ban') },
    { command: 'muteid', insert: 'muteid ', hint: $r('app.string.rcon_hint_muteid') },
    { command: 'unmuteid', insert: 'unmuteid ', hint: $r('app.string.rcon_hint_unmuteid') },
    { command: 'set_team', insert: 'set_team ', hint: $r('app.string.rcon_hint_set_team') },
    { command: 'reload', insert: 'reload', hint: $r('app.string.rcon_hint_reload') },
    { command: 'map', insert: 'map ', hint: $r('app.string.rcon_hint_map') },
    { command: 'restart', insert: 'restart ', hint: $r('app.string.rcon_hint_restart') },
  ];
  private pollFailures: number = 0;
  private timer: number = -1;
  private logScroller: Scroller = new Scroller();
  private savedStore: RconSavedStore | null = null;
  private liveShareStarted: boolean = false;

  aboutToAppear(): void {
    this.visibleHints = this.commandHints;
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const store = preferences.getPreferencesSync(context, { name: 'lobby' });
      this.savedStore = new RconSavedStore(store);
      this.savedServers = this.savedStore.load();
    } catch {
      this.savedStore = null;
    }
    if (this.initialAddress.length > 0) {
      this.address = this.normalizeAddress(this.initialAddress);
    }
    if (this.initialUsername.length > 0) {
      this.username = this.initialUsername;
    }
    if (this.initialPassword.length > 0) {
      this.password = this.initialPassword;
    }
    this.timer = setInterval(() => {
      this.poll();
    }, 400);
    if (this.autoConnect && this.address.length > 0 && this.password.length > 0) {
      setTimeout(() => {
        this.connect();
      }, 120);
    }
  }

  aboutToDisappear(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
    if (this.remoteLive || this.liveShareStarted) {
      return;
    }
    try {
      session.rconDisconnect();
    } catch {
    }
  }

  private stateLabel(): string {
    const labels: string[] = ['空闲', '连接中', '加入中', '已就绪', '鉴权中', '已连接',
      '已断开', '鉴权失败', '连接失败', '连接超时'];
    return labels[this.stateCode] ?? '未知';
  }

  private stateDescription(): string {
    if (this.stateCode === STATE_CONNECTING) {
      return '正在建立 UDP 连接…';
    }
    if (this.stateCode === STATE_JOINING) {
      return '已建立连接，正在加入服务器…';
    }
    if (this.stateCode === STATE_READY) {
      return '已加入服务器，正在等待管理员鉴权…';
    }
    if (this.stateCode === STATE_AUTHENTICATING) {
      return '正在等待服务器确认管理员身份…';
    }
    if (this.stateCode === STATE_AUTHENTICATED) {
      return '已获得 RCON 管理权限。';
    }
    if (this.stateCode === STATE_AUTH_FAILED) {
      return '服务器拒绝了管理员密码。';
    }
    if (this.stateCode === STATE_FAILED) {
      return '无法建立 RCON 会话。';
    }
    if (this.stateCode === STATE_TIMEOUT) {
      return '服务器没有在预期时间内响应。';
    }
    if (this.stateCode === STATE_DISCONNECTED) {
      return 'RCON 会话已结束。';
    }
    return '尚未连接服务器。';
  }

  private rconResultLabel(status: number): string {
    const labels: string[] = ['成功', '参数无效', '当前版本不支持', '未找到目标',
      '命令队列繁忙，请稍后重试', '超时', '已取消', '网络错误', '内部错误'];
    if (status === -1) {
      return '本地调用异常';
    }
    return labels[status] ?? `未知错误（${status}）`;
  }

  private failureFallback(): string {
    if (this.stateCode === STATE_AUTH_FAILED) {
      return '服务器拒绝了管理员密码。';
    }
    if (this.stateCode === STATE_FAILED) {
      return '无法建立 RCON 会话。';
    }
    if (this.stateCode === STATE_TIMEOUT) {
      return '服务器没有在预期时间内响应。';
    }
    if (this.stateCode === STATE_DISCONNECTED) {
      return 'RCON 会话已结束。';
    }
    return '';
  }

  private isErrorLogLine(line: string): boolean {
    const lower = line.toLowerCase();
    return lower.startsWith('wrong password') || lower.startsWith('error') ||
      lower.startsWith('failed') || lower.startsWith('ban error') ||
      lower.startsWith('unknown command') || lower.startsWith('permission denied') ||
      lower.includes('authentication failed') || lower.includes('not authorized') ||
      lower.includes('invalid client id') || lower.includes('client id not found');
  }

  private normalizeAddress(value: string): string {
    const raw = value.trim();
    if (raw.length === 0) {
      return '';
    }
    try {
      return session.rconNormalizeAddress(raw) as string;
    } catch {
      return '';
    }
  }

  private stateColor(): Resource | string {
    if (this.stateCode === STATE_AUTHENTICATED) {
      return accentHexFor(this.accentIndex);
    }
    if (this.stateCode === STATE_AUTH_FAILED || this.stateCode === STATE_FAILED ||
      this.stateCode === STATE_TIMEOUT || this.stateCode === STATE_DISCONNECTED) {
      return $r('sys.color.ohos_id_color_alert');
    }
    return $r('sys.color.ohos_id_color_text_secondary');
  }

  private async saveCurrentServer(): Promise<void> {
    if (this.savedStore === null) {
      this.lastError = '无法访问本地存储';
      return;
    }
    const target = this.normalizeAddress(this.address);
    if (target.length === 0 || target.length >= 256 || /\s/.test(target) || target.indexOf(':') < 0) {
      this.lastError = '请填写有效的服务器地址，例如 192.168.1.10:8303';
      return;
    }
    const aliasText = this.alias.trim();
    const label = (aliasText.length > 0 ? aliasText : target).slice(0, 48);
    const updated: RconSavedServer[] = [{ alias: label, address: target, username: this.username.trim() },
      ...this.savedServers.filter((item: RconSavedServer) => item.address !== target)];
    if (!this.savedStore.save(updated)) {
      this.lastError = '保存失败';
      return;
    }
    let secretSaved = true;
    if (this.savePassword) {
      if (this.password.length > 0) {
        secretSaved = await this.savedStore.savePassword(target, this.password);
      }
    } else {
      await this.savedStore.deletePassword(target);
    }
    this.savedServers = updated;
    this.savedNotice = secretSaved ?
      (this.savePassword && this.password.length > 0 ? '已保存服务器，密码已加密保存' : '已保存服务器') :
      '服务器已保存，但密码无法写入安全存储';
    this.lastError = '';
  }

  private connectSaved(server: RconSavedServer): void {
    if (this.savedStore === null || this.busy) {
      return;
    }
    this.address = server.address;
    this.username = server.username;
    this.alias = server.alias;
    this.password = '';
    this.lastError = '';
    this.savedNotice = '';
    const store = this.savedStore;
    void store.password(server.address).then((secret: string) => {
      this.password = secret;
      if (secret.length > 0) {
        this.connect();
      } else {
        this.lastError = '该服务器未保存密码，请输入密码后连接。';
      }
    });
  }

  private deleteSaved(server: RconSavedServer): void {
    if (this.savedStore === null) {
      return;
    }
    const updated = this.savedServers.filter((item: RconSavedServer) => item.address !== server.address);
    if (this.savedStore.save(updated)) {
      this.savedServers = updated;
      this.savedNotice = '';
    }
    void this.savedStore.deletePassword(server.address);
  }

  private connect(): void {
    const target = this.normalizeAddress(this.address);
    if (target.length === 0 || target.length >= 256 || /\s/.test(target)) {
      this.lastError = '服务器地址无效，请检查 IP 与端口。';
      return;
    }
    if (this.password.length === 0) {
      this.lastError = '请输入管理员密码';
      return;
    }
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.authenticated = false;
    this.players = [];
    this.playersComplete = false;
    this.logs = [];
    this.lastError = '';
    this.actionMessage = '';
    this.actionError = '';
    this.actionBusy = false;
    this.selected = null;
    this.sheetOpen = false;
    this.pollFailures = 0;
    this.stateCode = STATE_CONNECTING;
    try {
      const status: number = session.rconConnect(target, 5000, this.username.trim(), this.password) as number;
      if (status !== 0) {
        this.busy = false;
        this.stateCode = STATE_FAILED;
        this.lastError = `无法发起连接：${this.rconResultLabel(status)}`;
      }
    } catch {
      this.busy = false;
      this.stateCode = STATE_FAILED;
      this.lastError = '无法发起连接：本地调用异常';
    }
  }

  private poll(): void {
    try {
      const snapshot = session.rconSnapshot() as RconSnapshotValue;
      if (snapshot.status !== 0) {
        this.failSession(STATE_FAILED, '无法读取 RCON 会话状态。');
        return;
      }
      const previousAuthenticated = this.authenticated;
      this.pollFailures = 0;
      this.stateCode = snapshot.state;
      this.connected = snapshot.connected;
      if (this.address.length === 0 && snapshot.address.length > 0) {
        this.address = snapshot.address;
      }
      if (snapshot.lastError.length > 0) {
        this.lastError = snapshot.lastError;
      }
      // 连接/鉴权/超时都由会话线程判定（连接时已带密码，自动鉴权），
      // 这里只渲染快照状态并读玩家与日志。
      if (snapshot.state === STATE_AUTHENTICATED) {
        if (!this.authenticated) {
          this.authenticated = true;
          this.busy = false;
          this.password = '';
          this.lastError = '';
        }
        const latest = snapshot.players ?? [];
        if (!this.samePlayers(this.players, latest)) {
          this.players = latest;
        }
        if (snapshot.playersComplete !== this.playersComplete) {
          this.playersComplete = snapshot.playersComplete;
        }
      } else {
        this.authenticated = false;
        if (snapshot.state === STATE_AUTH_FAILED || snapshot.state === STATE_FAILED ||
          snapshot.state === STATE_TIMEOUT) {
          this.busy = false;
          if (this.lastError.length === 0) {
            this.lastError = this.failureFallback();
          }
        } else if (snapshot.state === STATE_DISCONNECTED || snapshot.state === STATE_IDLE) {
          if (previousAuthenticated || this.busy) {
            this.busy = false;
            this.stateCode = STATE_DISCONNECTED;
            if (this.lastError.length === 0) {
              this.lastError = previousAuthenticated ?
                '与服务器的连接已断开。' : '连接已被服务器关闭。';
            }
          }
        }
      }
      const chunk: string = session.rconPollLog(8192) as string;
      if (chunk.length > 0) {
        this.appendLog(chunk);
      }
    } catch {
      this.pollFailures++;
      if (this.pollFailures >= SNAPSHOT_FAILURE_LIMIT) {
        this.busy = false;
        this.authenticated = false;
        this.stateCode = STATE_FAILED;
        this.lastError = '无法读取 RCON 会话状态。';
        try {
          session.rconDisconnect();
        } catch {
        }
      }
    }
  }

  private failSession(nextState: number, fallback: string): void {
    this.stateCode = nextState;
    this.busy = false;
    this.authenticated = false;
    if (this.lastError.length === 0) {
      this.lastError = fallback;
    }
    try {
      session.rconDisconnect();
    } catch {
    }
  }

  private samePlayers(first: RconPlayerRow[], second: RconPlayerRow[]): boolean {
    if (first.length !== second.length) {
      return false;
    }
    for (let index = 0; index < first.length; index++) {
      if (first[index].id !== second[index].id || first[index].name !== second[index].name ||
        first[index].address !== second[index].address || first[index].client !== second[index].client) {
        return false;
      }
    }
    return true;
  }

  private appendLog(chunk: string): void {
    const lines = chunk.split('\n').filter((line: string) => line.trim().length > 0);
    if (lines.length === 0) {
      return;
    }
    const merged = [...this.logs, ...lines];
    this.logs = merged.length > 300 ? merged.slice(merged.length - 300) : merged;
    setTimeout(() => {
      this.logScroller.scrollEdge(Edge.Bottom);
    }, 60);
  }

  private disconnect(): void {
    try {
      session.rconDisconnect();
    } catch {
    }
    this.authenticated = false;
    this.busy = false;
    this.liveShareStarted = false;
    this.players = [];
    this.playersComplete = false;
    this.stateCode = STATE_IDLE;
    this.lastError = '';
    this.actionError = '';
    this.actionBusy = false;
    this.pollFailures = 0;
    this.selected = null;
    this.sheetOpen = false;
  }

  private commandPrefix(value: string): string {
    const trimmed = value.trimStart();
    const space = trimmed.indexOf(' ');
    return (space >= 0 ? trimmed.substring(0, space) : trimmed).toLowerCase();
  }

  private updateCommandHints(value: string): void {
    const prefix = this.commandPrefix(value);
    if (prefix.length === 0) {
      this.visibleHints = this.commandHints;
      return;
    }
    const filtered = this.commandHints.filter((hint: RconCommandHint) =>
      hint.command.startsWith(prefix));
    this.visibleHints = filtered.length > 0 ? filtered : this.commandHints;
  }

  private activeCommandHint(): ResourceStr {
    const prefix = this.commandPrefix(this.command);
    if (prefix.length === 0) {
      return $r('app.string.rcon_command_hint_default');
    }
    const exact = this.commandHints.find((hint: RconCommandHint) => hint.command === prefix);
    if (exact !== undefined) {
      return exact.hint;
    }
    const partial = this.commandHints.find((hint: RconCommandHint) =>
      hint.command.startsWith(prefix));
    return partial !== undefined ? partial.hint : $r('app.string.rcon_command_hint_default');
  }

  private sendCommand(): void {
    const text = this.command.trim();
    if (text.length === 0) {
      return;
    }
    if (!this.authenticated) {
      this.actionMessage = 'RCON 未连接，命令未发送。';
      return;
    }
    try {
      const status: number = session.rconExecute(text) as number;
      this.actionMessage = status === RCON_OK ? `已发送：${text}` :
        `发送失败：${this.rconResultLabel(status)}`;
      if (status === RCON_OK) {
        this.command = '';
        this.visibleHints = this.commandHints;
      }
    } catch {
      this.actionMessage = '发送失败';
    }
  }

  private openPlayer(player: RconPlayerRow): void {
    this.selected = player;
    this.playerReason = '违反服务器规则';
    this.banMinutes = '60';
    this.muteSeconds = '300';
    this.actionError = '';
    this.sheetOpen = true;
  }

  private runPlayerAction(action: number, duration: number, reason: string, label: string): void {
    if (this.actionBusy) {
      return;
    }
    const target = this.selected;
    if (target === null) {
      return;
    }
    if (!this.authenticated) {
      this.actionError = 'RCON 未连接，命令未发送。';
      return;
    }
    this.actionBusy = true;
    this.actionError = '';
    try {
      const status: number = session.rconPlayerAction(target.id, target.name, action, duration, reason) as number;
      if (status === RCON_OK) {
        this.actionMessage = label;
        this.sheetOpen = false;
        this.selected = null;
      } else if (status === 3) {
        this.actionError = '玩家列表已变更，请返回列表重新选择。';
      } else {
        this.actionError = `发送失败：${this.rconResultLabel(status)}`;
      }
    } catch {
      this.actionError = '发送失败：本地调用异常';
    } finally {
      this.actionBusy = false;
    }
  }

  private kickSelected(): void {
    if (this.selected === null) {
      return;
    }
    this.runPlayerAction(RCON_ACTION_KICK, 0, this.playerReason,
      `已发送踢出命令：${this.selected.name}`);
  }

  private banSelected(): void {
    if (this.selected === null) {
      return;
    }
    const raw = this.banMinutes.trim();
    const minutes = Number(raw);
    if (!/^\d+$/.test(raw) || !Number.isInteger(minutes)) {
      this.actionError = '封禁时长需为 0–525600 分钟（0 表示永久）。';
      return;
    }
    this.runPlayerAction(RCON_ACTION_BAN, minutes, this.playerReason,
      `已发送封禁命令：${this.selected.name}`);
  }

  private muteSelected(): void {
    if (this.selected === null) {
      return;
    }
    const raw = this.muteSeconds.trim();
    const seconds = Number(raw);
    if (!/^\d+$/.test(raw) || !Number.isInteger(seconds)) {
      this.actionError = '禁言时长需为 1–86400 秒。';
      return;
    }
    this.runPlayerAction(RCON_ACTION_MUTE, seconds, this.playerReason,
      `已发送禁言命令：${this.selected.name}`);
  }

  private moveSelectedToSpectate(): void {
    if (this.selected === null) {
      return;
    }
    this.runPlayerAction(RCON_ACTION_MOVE_SPECTATORS, 0, '',
      `已发送移入观战命令：${this.selected.name}`);
  }

  private unmuteSelected(): void {
    if (this.selected === null) {
      return;
    }
    this.runPlayerAction(RCON_ACTION_UNMUTE, 0, '',
      `已发送解除禁言命令：${this.selected.name}`);
  }

  @Builder
  private statusCard() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Text(this.stateLabel())
          .fontFamily((this.useMisans ? 'MiSansSemibold' : ''))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.stateColor())
        Blank()
        if (this.authenticated || this.connected || this.busy) {
          Button('断开')
            .height(34)
            .buttonStyle(ButtonStyleMode.NORMAL)
            .fontColor($r('sys.color.ohos_id_color_text_primary'))
            .onClick(() => { this.disconnect(); })
        }
      }
      .width('100%')
      Text(this.stateDescription())
        .fontFamily((this.useMisans ? 'MiSans' : ''))
        .fontSize(12)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
        .width('100%')
      if (this.address.length > 0) {
        Text(this.authenticated ? `${this.address} · ${this.players.length} 名玩家` : this.address)
          .fontFamily((this.useMisans ? 'MiSans' : ''))
          .fontSize(12)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      if (this.lastError.length > 0 && this.lastError !== this.stateDescription()) {
        Text(this.lastError)
          .fontFamily((this.useMisans ? 'MiSans' : ''))
          .fontSize(12)
          .fontColor($r('sys.color.ohos_id_color_alert'))
          .width('100%')
      }
      if (this.actionError.length > 0) {
        Text(this.actionError)
          .fontFamily((this.useMisans ? 'MiSans' : ''))
          .fontSize(12)
          .fontColor($r('sys.color.ohos_id_color_alert'))
          .width('100%')
      }
      if (this.actionMessage.length > 0) {
        Text(this.actionMessage)
          .fontFamily((this.useMisans ? 'MiSans' : ''))
          .fontSize(12)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .width('100%')
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      if (this.actionBusy) {
        LoadingProgress()
          .width(22)
          .height(22) .color(accentHexFor(this.accentIndex))
      }
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('sys.color.ohos_id_color_card_bg'))
    .borderRadius(18)
  }

  @Builder
  private connectForm() {
    Column({ space: 12 }) {
      if (this.savedServers.length > 0) {
        Column({ space: 6 }) {
          Text('已保存的服务器')
            .fontFamily((this.useMisans ? 'MiSansSemibold' : ''))
            .fontSize(13)
            .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            .width('100%')
          ForEach(this.savedServers, (server: RconSavedServer) => {
            Row({ space: 8 }) {
              Column({ space: 2 }) {
                Text(server.alias)
                  .fontFamily((this.useMisans ? 'MiSans' : ''))
                  .fontSize(15)
                  .fontColor($r('sys.color.ohos_id_color_text_primary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(server.address + (server.username.length > 0 ? ` · 用户名 ${server.username}` : ''))
                  .fontFamily((this.useMisans ? 'MiSans' : ''))
                  .fontSize(12)
                  .fontColor($r('sys.color.ohos_id_color_text_secondary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
              .onClick(() => { this.connectSaved(server); })
              Button('删除', { buttonStyle: ButtonStyleMode.NORMAL })
                .height(32)
                .fontColor($r('sys.color.ohos_id_color_text_primary'))
                .onClick(() => { this.deleteSaved(server); })
            }
            .width('100%')
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
            .borderRadius(10)
          }, (server: RconSavedServer) => server.address)
        }
        .width('100%')
      }
      Text('服务器地址')
        .fontFamily((this.useMisans ? 'MiSans' : ''))
        .fontSize(13)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
        .width('100%')
      TextInput({ text: this.address, placeholder: 'IP:端口，例如 192.168.1.10:8303' })
        .caretColor(accentHexFor(this.accentIndex)) .height(44)
        .selectAll(true)
        .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
        .onChange((value: string) => { this.address = value; })
        .onSubmit(() => { this.connect(); })
      Text('用户名（官方服务器必填，社区通常留空）')
        .fontFamily((this.useMisans ? 'MiSans' : ''))
        .fontSize(13)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
        .width('100%')
      TextInput({ text: this.username, placeholder: '官方服务器填 admin / mod / helper；社区留空' })
        .caretColor(accentHexFor(this.accentIndex)) .height(44)
        .maxLength(64)
        .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
        .onChange((value: string) => { this.username = value; })
        .onSubmit(() => { this.connect(); })
      Text('管理员密码')
        .fontFamily((this.useMisans ? 'MiSans' : ''))
        .fontSize(13)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
        .width('100%')
      TextInput({ text: this.password, placeholder: '只保存在本次页面内存中，可选择保存到安全存储' })
        .caretColor(accentHexFor(this.accentIndex)) .type(InputType.Password)
        .height(44)
        .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
        .onChange((value: string) => { this.password = value; })
        .onSubmit(() => { this.connect(); })
      TextInput({ text: this.alias, placeholder: '别名（可选）' })
        .caretColor(accentHexFor(this.accentIndex)) .height(44)
        .maxLength(48)
        .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
        .onChange((value: string) => { this.alias = value; })
      Row({ space: 8 }) {
        Text('保存时加密保存密码')
          .fontFamily((this.useMisans ? 'MiSans' : ''))
          .fontSize(13)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.savePassword })
          .onChange((isOn: boolean) => { this.savePassword = isOn; })
      }
      .width('100%')
      Text('官方 DDNet 服务器需要用户名（admin / mod / helper）；社区服务器通常只填密码、用户名留空。连接后会占用一个观战位。')
        .fontFamily((this.useMisans ? 'MiSans' : ''))
        .fontSize(12)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
        .width('100%')
      Row({ space: 8 }) {
        Button(this.busy ? '连接中…' : '连接并登录')
          .layoutWeight(1) .backgroundColor(accentHexFor(this.accentIndex))
          .height(44)
          .enabled(!this.busy && this.password.length > 0)
          .onClick(() => { this.connect(); })
        Button('保存服务器', { buttonStyle: ButtonStyleMode.NORMAL })
          .layoutWeight(1)
          .height(44)
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
          .enabled(!this.busy)
          .onClick(() => { void this.saveCurrentServer(); })
      }
      .width('100%')
      if (this.savedNotice.length > 0) {
        Text(this.savedNotice)
          .fontFamily((this.useMisans ? 'MiSans' : ''))
          .fontSize(12)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .width('100%')
      }
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('sys.color.ohos_id_color_card_bg'))
    .borderRadius(18)
  }

  @Builder
  private playerRow(player: RconPlayerRow) {
    ListItem() {
      Row({ space: 12 }) {
        Column({ space: 2 }) {
          Text(player.name)
            .fontFamily((this.useMisans ? 'MiSansSemibold' : ''))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('sys.color.ohos_id_color_text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(`${player.address} · ${player.client}`)
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(12)
            .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Text(`#${player.id}`)
          .fontFamily((this.useMisans ? 'MiSans' : ''))
          .fontSize(13)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
      .borderRadius(14)
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
      .onClick(() => {
        this.openPlayer(player);
      })
    }
    .margin({ bottom: 6 })
  }

  @Builder
  private playerSheet() {
    Scroll() {
      Column({ space: 12 }) {
        if (this.selected !== null) {
        Text('处置玩家')
          .fontFamily((this.useMisans ? 'MiSansSemibold' : ''))
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
          .width('100%')
        Text(`#${this.selected.id} · ${this.selected.name} · ${this.selected.address}`)
          .fontFamily((this.useMisans ? 'MiSans' : ''))
          .fontSize(12)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text('原因（踢出 / 封禁 / 禁言）')
          .fontFamily((this.useMisans ? 'MiSans' : ''))
          .fontSize(12)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .width('100%')
        TextInput({ text: this.playerReason, placeholder: '违反服务器规则' })
          .caretColor(accentHexFor(this.accentIndex)) .height(42)
          .maxLength(120)
          .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
          .enabled(!this.actionBusy)
          .onChange((value: string) => { this.playerReason = value; })
        Row({ space: 8 }) {
          Column({ space: 4 }) {
            Text('封禁分钟')
              .fontFamily((this.useMisans ? 'MiSans' : ''))
              .fontSize(12)
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
              .width('100%')
            TextInput({ text: this.banMinutes, placeholder: '60' })
              .caretColor(accentHexFor(this.accentIndex)) .type(InputType.Number)
              .height(42)
              .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
              .enabled(!this.actionBusy)
              .onChange((value: string) => {
                if (/^\d*$/.test(value)) {
                  this.banMinutes = value;
                }
              })
            Text('0 = 永久')
              .fontFamily((this.useMisans ? 'MiSans' : ''))
              .fontSize(11)
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
              .width('100%')
          }
          .layoutWeight(1)
          Column({ space: 4 }) {
            Text('禁言秒数')
              .fontFamily((this.useMisans ? 'MiSans' : ''))
              .fontSize(12)
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
              .width('100%')
            TextInput({ text: this.muteSeconds, placeholder: '300' })
              .caretColor(accentHexFor(this.accentIndex)) .type(InputType.Number)
              .height(42)
              .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
              .enabled(!this.actionBusy)
              .onChange((value: string) => {
                if (/^\d*$/.test(value)) {
                  this.muteSeconds = value;
                }
              })
            Text('1–86400 秒')
              .fontFamily((this.useMisans ? 'MiSans' : ''))
              .fontSize(11)
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
              .width('100%')
          }
          .layoutWeight(1)
        }
        .width('100%')
        if (this.actionError.length > 0) {
          Text(this.actionError)
            .fontFamily((this.useMisans ? 'MiSans' : ''))
            .fontSize(12)
            .fontColor($r('sys.color.ohos_id_color_alert'))
            .width('100%')
        }
        Button('踢出玩家')
          .width('100%') .backgroundColor(accentHexFor(this.accentIndex))
          .height(42)
          .enabled(!this.actionBusy)
          .onClick(() => { this.kickSelected(); })
        Row({ space: 8 }) {
          Button('封禁')
            .layoutWeight(1) .backgroundColor(accentHexFor(this.accentIndex))
            .height(42)
            .enabled(!this.actionBusy)
            .onClick(() => { this.banSelected(); })
          Button('禁言')
            .layoutWeight(1) .backgroundColor(accentHexFor(this.accentIndex))
            .height(42)
            .enabled(!this.actionBusy)
            .onClick(() => { this.muteSelected(); })
        }
        .width('100%')
        Row({ space: 8 }) {
          Button('移入观战', { buttonStyle: ButtonStyleMode.NORMAL })
            .layoutWeight(1) .fontColor($r('sys.color.ohos_id_color_text_primary'))
            .height(42)
            .enabled(!this.actionBusy)
            .onClick(() => { this.moveSelectedToSpectate(); })
          Button('解除禁言', { buttonStyle: ButtonStyleMode.NORMAL })
            .layoutWeight(1) .fontColor($r('sys.color.ohos_id_color_text_primary'))
            .height(42)
            .enabled(!this.actionBusy)
            .onClick(() => { this.unmuteSelected(); })
        }
        .width('100%')
        if (this.actionBusy) {
          LoadingProgress()
            .width(24)
            .height(24) .color(accentHexFor(this.accentIndex))
        }
        Text('命令会以当前管理员身份发送；服务器返回结果会追加到日志区。')
          .fontFamily((this.useMisans ? 'MiSans' : ''))
          .fontSize(12)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .width('100%')
        }
      }
      .width('100%')
      .padding(20)
    }
    .width('100%')
    .scrollBar(BarState.Off)
  }

  build() {
    Column({ space: 12 }) {
      this.statusCard()
      if (this.authenticated && this.showViewLive) {
        Button('查看实时画面')
          .width('100%')
          .height(44)
          .backgroundColor(accentHexFor(this.accentIndex))
          .onClick(() => {
            const address = this.normalizeAddress(this.address);
            if (address.length === 0) {
              this.lastError = '服务器地址无效。';
              return;
            }
            try {
              const share: string = session.rconStartLiveShare() as string;
              const separator = share.indexOf(':');
              if (separator > 0) {
                const port = Number(share.substring(0, separator));
                const token = share.substring(separator + 1);
                if (port > 0 && port <= 65535 && token.length > 0) {
                  this.liveShareStarted = true;
                  this.onViewLive(address, port, token);
                  return;
                }
              }
            } catch {
            }
            this.lastError = '无法启动实时画面连接。';
          })
      }
      if (!this.authenticated) {
        this.connectForm()
      } else {
        Text(this.activeCommandHint())
          .fontFamily((this.useMisans ? 'MiSans' : ''))
          .fontSize(11)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .width('100%')
          .height(18)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.visibleHints, (hint: RconCommandHint) => {
              Button(hint.command, { type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL })
                .height(30)
                .fontSize(12)
                .fontColor($r('sys.color.ohos_id_color_text_primary'))
                .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
                .onClick(() => {
                  this.command = hint.insert;
                  this.updateCommandHints(hint.insert);
                })
            }, (hint: RconCommandHint) => hint.command)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        Row({ space: 8 }) {
          TextInput({ text: this.command, placeholder: $r('app.string.rcon_command_placeholder') })
            .caretColor(accentHexFor(this.accentIndex)) .layoutWeight(1)
            .height(42)
            .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
            .onChange((value: string) => {
              this.command = value;
              this.updateCommandHints(value);
            })
            .onSubmit(() => { this.sendCommand(); })
          Button('发送')
            .height(42) .backgroundColor(accentHexFor(this.accentIndex))
            .enabled(this.command.trim().length > 0)
            .onClick(() => { this.sendCommand(); })
        }
        .width('100%')
        List({ space: 6 }) {
          if (this.players.length === 0) {
            ListItem() {
              Text(this.playersComplete ? '服务器当前没有在线玩家。' : '正在读取在线玩家…')
                .fontFamily((this.useMisans ? 'MiSans' : ''))
                .fontSize(12)
                .fontColor($r('sys.color.ohos_id_color_text_secondary'))
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding(16)
            }
          }
          ForEach(this.players, (player: RconPlayerRow) => {
            this.playerRow(player)
          }, (player: RconPlayerRow) => `${player.id}:${player.name}`)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        Column({ space: 6 }) {
          Row({ space: 8 }) {
            Text('服务器输出')
              .fontFamily((this.useMisans ? 'MiSans' : ''))
              .fontSize(12)
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
              .layoutWeight(1)
            Button('清空', { buttonStyle: ButtonStyleMode.TEXTUAL })
              .height(30)
              .fontSize(12)
              .fontColor(accentHexFor(this.accentIndex))
              .enabled(this.logs.length > 0)
              .onClick(() => {
                this.logs = [];
              })
          }
          .width('100%')
          Scroll(this.logScroller) {
            Column({ space: 2 }) {
              if (this.logs.length === 0) {
                Text('暂无输出')
                  .fontFamily((this.useMisans ? 'MiSans' : ''))
                  .fontSize(12)
                  .fontColor($r('sys.color.ohos_id_color_text_secondary'))
              }
              ForEach(this.logs, (line: string, index: number) => {
                Text(line)
                  .fontFamily((this.useMisans ? 'MiSans' : ''))
                  .fontSize(11)
                  .fontColor(this.isErrorLogLine(line) ?
                    $r('sys.color.ohos_id_color_alert') : $r('sys.color.ohos_id_color_text_primary'))
                  .width('100%')
                  .textAlign(TextAlign.Start)
              }, (line: string, index: number) => `${index}:${line}`)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .height(180)
          .scrollBar(BarState.Auto)
          .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
          .borderRadius(12)
          .padding(8)
        }
        .width('100%')
      }
    }
    .width('100%')
    .height('100%')
    .padding(16)
    .bindSheet($$this.sheetOpen, this.playerSheet(), {
      height: SheetSize.MEDIUM,
      dragBar: true,
      title: { title: '玩家操作' }
    })
  }
}
