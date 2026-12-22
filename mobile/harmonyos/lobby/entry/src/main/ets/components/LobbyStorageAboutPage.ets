import { bundleManager, common } from '@kit.AbilityKit';
import { accentHexFor, lobbyFont, lobbyFontSemibold, lobbySpring, TOKEN_CARD_RADIUS, TOKEN_CHEVRON_SIZE, TOKEN_ROW_PAD_Y_DOUBLE, TOKEN_ROW_PAD_Y_SINGLE, TOKEN_ROW_TITLE_SIZE, TOKEN_SCROLL_GAP, TOKEN_TOUCH_TARGET } from '../LobbyTheme';
import { LobbyBackHeader } from './LobbySettingsRows';
import { connection, http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { collectLogFiles, copyLogText, loadLogContent } from './LogExport';
import { loadLobbyProxyConfig, parseLobbyManualProxy, saveLobbyProxyConfig } from '../LobbyProxy';

interface StorageRow {
  label: string;
  bytes: number;
}

interface MdSeg {
  text: string;
  bold: boolean;
  italic: boolean;
  code: boolean;
  link: string;
}

interface MdBlock {
  kind: string;
  lines: string[];
  header: string[];
  rows: string[][];
}

interface MdRelease {
  tag: string;
  date: string;
  blocks: MdBlock[];
}

@Component
export struct LobbyStorageAboutPage {
  @StorageProp('lobbyAccent') accentIndex: number = 0;
  @StorageProp('lobbyUseMisans') useMisans: boolean = true;
  @Prop isWide: boolean = false;
  @Prop @Watch('onModeChange') mode: string = 'storage';
  @Prop contentPadding: number = 0;
  @Prop contentMaxWidth: number = 0;
  @Prop @Watch('onNewReleaseJsonChanged') newReleaseJson: string = '';
  onBack: () => void = () => {
  };
  onOpenProxy: () => void = () => {
  };
  @State private storageRows: StorageRow[] = [];
  @State private storageTotal: string = '';
  @State private storageTotalBytes: number = 0;
  @State private aboutVersion: string = '';
  @State private updateStatus: string = '';
  @State private autoProxy: boolean = true;
  @State private manualProxy: string = '';
  @State private manualProxyDraft: string = '';
  @State private proxySummary: string = '正在检测系统代理…';
  @State private changelogText: string = '';
  @State private changelogReleases: MdRelease[] = [];
  @State private newRelease: MdRelease | null = null;
  @State private newReleaseUrl: string = '';
  @State private changelogLoading: boolean = false;
  @State private changelogOpacity: number = 1;
  @State private changelogSlideY: number = 0;
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.loadProxyState();
    this.onNewReleaseJsonChanged();
    this.onModeChange();
  }

  aboutToDisappear(): void {
    this.active = false;
  }

  private onNewReleaseJsonChanged(): void {
    if (this.newReleaseJson.length === 0) {
      this.newRelease = null;
      this.newReleaseUrl = '';
      return;
    }
    try {
      const payload = JSON.parse(this.newReleaseJson) as Record<string, string>;
      const body: string = payload['body'] ?? '';
      this.newRelease = {
        tag: payload['tag'] ?? '',
        date: payload['date'] ?? '',
        blocks: this.parseMarkdownBlocks(body.length > 0 ? body : '发现新版本')
      };
      this.newReleaseUrl = payload['url'] ?? '';
    } catch {
      this.newRelease = null;
      this.newReleaseUrl = '';
    }
  }

  private onModeChange(): void {
    if (this.mode === 'storage') {
      this.collectStorage();
    } else if (this.mode === 'about') {
      this.loadAboutVersion();
      this.loadProxyState();
    } else if (this.mode === 'changelog') {
      void this.loadChangelog();
    } else if (this.mode === 'proxy') {
      this.loadProxyState();
    }
  }

  private hostContext(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private loadProxyState(): void {
    const config = loadLobbyProxyConfig(this.hostContext());
    this.autoProxy = config.autoProxy;
    this.manualProxy = config.manualProxy;
    this.manualProxyDraft = config.manualProxy;
    void this.updateProxySummary();
  }

  private saveProxyState(): void {
    saveLobbyProxyConfig(this.hostContext(), { autoProxy: this.autoProxy, manualProxy: this.manualProxy });
    void this.updateProxySummary();
  }

  private proxyModeLabel(): string {
    const hasManual = parseLobbyManualProxy(this.manualProxy) !== null;
    if (hasManual && this.autoProxy) {
      return '自动/手动';
    }
    if (hasManual) {
      return '手动';
    }
    return this.autoProxy ? '自动识别' : '已关闭';
  }

  private async detectSystemProxy(): Promise<connection.HttpProxy | null> {
    try {
      const proxy = await connection.getDefaultHttpProxy();
      if (proxy && proxy.host.length > 0 && proxy.port > 0 && proxy.port <= 65535) {
        return proxy;
      }
    } catch {
    }
    return null;
  }

  private async updateProxySummary(): Promise<void> {
    const manual = parseLobbyManualProxy(this.manualProxy);
    if (this.autoProxy) {
      const system = await this.detectSystemProxy();
      if (system !== null) {
        this.proxySummary = `已识别系统代理 ${system.host}:${system.port}`;
      } else if (manual !== null) {
        this.proxySummary = `未检测到系统代理，手动代理 ${manual.host}:${manual.port}`;
      } else {
        this.proxySummary = '未检测到系统代理（直连）';
      }
      return;
    }
    if (manual !== null) {
      this.proxySummary = `已关闭自动识别，手动代理 ${manual.host}:${manual.port}`;
    } else {
      this.proxySummary = '已关闭（强制直连）';
    }
  }

  private async proxyAttempts(): Promise<(boolean | connection.HttpProxy)[]> {
    const manual = parseLobbyManualProxy(this.manualProxy);
    const manualProxy: connection.HttpProxy | null = manual === null ? null :
      { host: manual.host, port: manual.port, exclusionList: [] };
    if (this.autoProxy) {
      const system = await this.detectSystemProxy();
      if (system !== null) {
        const attempts: (boolean | connection.HttpProxy)[] = [true];
        if (manualProxy !== null) {
          attempts.push(manualProxy);
        }
        return attempts;
      }
      return manualProxy === null ? [false] : [manualProxy];
    }
    return manualProxy === null ? [false] : [manualProxy];
  }

  private formatBytes(bytes: number): string {
    if (bytes < 1024) {
      return `${bytes} B`;
    }
    const units: string[] = ['KB', 'MB', 'GB'];
    let value = bytes / 1024;
    let unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return `${value.toFixed(1)} ${units[unit]}`;
  }

  private sumSize(path: string): number {
    let total = 0;
    try {
      const stat = fileIo.statSync(path);
      if (!stat.isDirectory()) {
        return stat.size;
      }
      for (const name of fileIo.listFileSync(path)) {
        total += this.sumSize(`${path}/${name}`);
      }
    } catch {
    }
    return total;
  }

  private topStorageShare(): number {
    if (this.storageTotalBytes <= 0 || this.storageRows.length === 0) {
      return 0;
    }
    let maxBytes: number = 0;
    for (const row of this.storageRows) {
      if (row.bytes > maxBytes) {
        maxBytes = row.bytes;
      }
    }
    return Math.round(maxBytes * 100 / this.storageTotalBytes);
  }

  private storageGroupPaths(label: string): string[] {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const files = context.filesDir;
      if (label === '地图') {
        return [`${files}/engine/user/downloadedmaps`];
      }
      if (label === '皮肤') {
        return [`${files}/engine/user/downloadedskins`, `${context.cacheDir}/skins`];
      }
      if (label === '工坊预览和目录') {
        return [`${files}/lobby-cache/workshop`];
      }
      if (label === '自动录制') {
        return [`${files}/engine/user/demos/auto`];
      }
    } catch {
    }
    return [];
  }

  private collectStorage(): void {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const labels: string[] = ['地图', '皮肤', '工坊预览和目录', '自动录制'];
      const rows: StorageRow[] = [];
      let total = 0;
      for (const label of labels) {
        let bytes = 0;
        for (const path of this.storageGroupPaths(label)) {
          bytes += this.sumSize(path);
        }
        total += bytes;
        rows.push({ label, bytes });
      }
      const found: string[] = [];
      collectLogFiles(`${context.filesDir}/engine/user`, 0, found);
      collectLogFiles(`${context.filesDir}/user`, 0, found);
      let logBytes = 0;
      for (const path of found) {
        try {
          logBytes += fileIo.statSync(path).size;
        } catch {
        }
      }
      total += logBytes;
      rows.push({ label: '日志', bytes: logBytes });
      this.storageRows = rows;
      this.storageTotal = `共 ${this.formatBytes(total)}`;
      this.storageTotalBytes = total;
    } catch {
      this.storageRows = [];
    }
  }

  private removeTree(path: string): void {
    try {
      if (fileIo.statSync(path).isDirectory()) {
        for (const name of fileIo.listFileSync(path)) {
          this.removeTree(`${path}/${name}`);
        }
        fileIo.rmdirSync(path);
      } else {
        fileIo.unlinkSync(path);
      }
    } catch {
    }
  }

  private clearStorageGroup(label: string): void {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (label === '日志') {
        const found: string[] = [];
        collectLogFiles(`${context.filesDir}/engine/user`, 0, found);
        collectLogFiles(`${context.filesDir}/user`, 0, found);
        for (const path of found) {
          try {
            fileIo.unlinkSync(path);
          } catch {
          }
        }
      } else {
        for (const dir of this.storageGroupPaths(label)) {
          try {
            for (const name of fileIo.listFileSync(dir)) {
              this.removeTree(`${dir}/${name}`);
            }
          } catch {
          }
        }
      }
    } catch {
    }
    this.collectStorage();
  }

  private loadAboutVersion(): void {
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      this.aboutVersion = info.versionName.length > 0 ? info.versionName : `${info.versionCode}`;
    } catch {
      this.aboutVersion = '';
    }
  }

  private openExternalUrl(url: string): void {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      void context.openLink(url).catch(() => {
      });
    } catch {
    }
  }

  private async fetchJsonTextMirrors(url: string, limit: number): Promise<string> {
    const prefixes: string[] = ['', 'https://gh-proxy.org/', 'https://ghfast.top/'];
    const attempts = await this.proxyAttempts();
    let lastError = '';
    for (const usingProxy of attempts) {
      for (const prefix of prefixes) {
        try {
          return await this.fetchJsonText(prefix + url, limit, usingProxy);
        } catch (error) {
          lastError = `${error}`;
        }
      }
    }
    throw new Error(lastError.length > 0 ? lastError : 'fetch failed');
  }

  private async fetchJsonText(
    url: string,
    limit: number,
    usingProxy: boolean | connection.HttpProxy,
  ): Promise<string> {
    const client = http.createHttp();
    try {
      const response = await client.request(url, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 8000,
        readTimeout: 15000,
        usingProxy: usingProxy,
      });
      if (response.responseCode !== 200) {
        throw new Error(`HTTP ${response.responseCode}`);
      }
      const text = response.result as string;
      if (text.length > limit) {
        return text.substring(0, limit);
      }
      return text;
    } finally {
      client.destroy();
    }
  }

  private showAboutDialog(title: string, message: string): void {
    AlertDialog.show({
      title,
      message,
      primaryButton: {
        value: '关闭',
        fontColor: accentHexFor(this.accentIndex),
        backgroundColor: Color.Transparent,
        action: () => {}
      },
    });
  }

  private compareReleaseVersions(a: string, b: string): number {
    interface ParsedVersion {
      core: string[];
      suffix: string[];
    }
    const parseVersion = (value: string): ParsedVersion | null => {
      const raw = value.startsWith('v') ? value.substring(1) : value;
      const dash = raw.indexOf('-');
      const coreText = dash >= 0 ? raw.substring(0, dash) : raw;
      if (!/^[0-9]+(\.[0-9]+)*$/.test(coreText)) {
        return null;
      }
      const core = coreText.split('.');
      if (dash < 0) {
        return { core, suffix: [] };
      }
      const suffixText = raw.substring(dash + 1);
      if (!/^[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*$/.test(suffixText)) {
        return null;
      }
      return { core, suffix: suffixText.split('.') };
    };
    const compareNumbers = (x: string, y: string): number => {
      const left = x.replace(/^0+/, '');
      const right = y.replace(/^0+/, '');
      if (left.length !== right.length) {
        return left.length > right.length ? 1 : -1;
      }
      if (left === right) {
        return 0;
      }
      return left > right ? 1 : -1;
    };
    const left = parseVersion(a);
    const right = parseVersion(b);
    if (left === null || right === null) {
      return (left !== null ? 1 : 0) - (right !== null ? 1 : 0);
    }
    const coreSize = Math.max(left.core.length, right.core.length);
    for (let i = 0; i < coreSize; i++) {
      const difference = compareNumbers(left.core[i] ?? '0', right.core[i] ?? '0');
      if (difference !== 0) {
        return difference;
      }
    }
    if (left.suffix.length === 0 || right.suffix.length === 0) {
      if (left.suffix.length === 0 && right.suffix.length === 0) {
        return 0;
      }
      return left.suffix.length === 0 ? 1 : -1;
    }
    const suffixSize = Math.min(left.suffix.length, right.suffix.length);
    for (let i = 0; i < suffixSize; i++) {
      const x = left.suffix[i];
      const y = right.suffix[i];
      const xNumeric = /^[0-9]+$/.test(x);
      const yNumeric = /^[0-9]+$/.test(y);
      let difference = 0;
      if (xNumeric && yNumeric) {
        difference = compareNumbers(x, y);
      } else if (xNumeric) {
        difference = -1;
      } else if (yNumeric) {
        difference = 1;
      } else {
        difference = x === y ? 0 : (x > y ? 1 : -1);
      }
      if (difference !== 0) {
        return difference;
      }
    }
    if (left.suffix.length === right.suffix.length) {
      return 0;
    }
    return left.suffix.length > right.suffix.length ? 1 : -1;
  }

  private async checkUpdates(): Promise<void> {
    this.updateStatus = '检查中…';
    try {
      const raw = await this.fetchJsonTextMirrors(
        'https://api.github.com/repos/wuqie-xuanzhao/DDNet-Mobile/releases?per_page=30', 1024 * 1024);
      if (!this.active) {
        return;
      }
      const releases = JSON.parse(raw) as Record<string, Object>[];
      let item: Record<string, Object> | null = null;
      let tag = '';
      for (const release of releases) {
        if (release['draft'] === true) {
          continue;
        }
        const candidate = `${release['tag_name'] ?? ''}`;
        if (candidate.length === 0) {
          continue;
        }
        if (item === null || this.compareReleaseVersions(candidate, tag) > 0) {
          item = release;
          tag = candidate;
        }
      }
      if (item === null) {
        this.updateStatus = '尚未发布可更新版本';
        this.showAboutDialog('检查更新', this.updateStatus);
        return;
      }
      const body = `${item['body'] ?? ''}`;
      if (this.aboutVersion.length > 0 && this.compareReleaseVersions(tag, this.aboutVersion) <= 0) {
        this.updateStatus = '当前已是最新';
        return;
      }
      this.updateStatus = `发现新版本 ${tag}`;
      if (!this.active) {
        return;
      }
      const pageUrl = `${item['html_url'] ?? 'https://github.com/wuqie-xuanzhao/DDNet-Mobile/releases'}`;
      this.onNewReleaseData(JSON.stringify({
        tag: tag,
        date: `${item['published_at'] ?? ''}`.substring(0, 10),
        body: body,
        url: pageUrl
      }));
    } catch {
      this.updateStatus = '无法获取版本信息';
      if (this.active) {
        this.showAboutDialog('检查更新', '无法获取版本信息，请稍后重试');
      }
    }
  }

  private parseInline(line: string): MdSeg[] {
    const segments: MdSeg[] = [];
    const pushPlain = (value: string): void => {
      if (value.length > 0) {
        segments.push({ text: value, bold: false, italic: false, code: false, link: '' });
      }
    };
    let i = 0;
    while (i < line.length) {
      const rest = line.substring(i);
      let matched = false;
      const patterns: string[] = ['**', '*', '`', '~~', '['];
      for (const marker of patterns) {
        if (!rest.startsWith(marker)) {
          continue;
        }
        if (marker === '**' || marker === '*') {
          const close = rest.indexOf(marker, marker.length);
          if (close > marker.length) {
            segments.push({
              text: rest.substring(marker.length, close),
              bold: marker === '**', italic: marker === '*', code: false, link: ''
            });
            i += close + marker.length;
            matched = true;
          }
        } else if (marker === '`') {
          const close = rest.indexOf('`', 1);
          if (close > 1) {
            segments.push({ text: rest.substring(1, close), bold: false, italic: false, code: true, link: '' });
            i += close + 1;
            matched = true;
          }
        } else if (marker === '~~') {
          const close = rest.indexOf('~~', 2);
          if (close > 2) {
            segments.push({ text: rest.substring(2, close), bold: false, italic: true, code: false, link: '' });
            i += close + 2;
            matched = true;
          }
        } else if (marker === '[') {
          const closeBracket = rest.indexOf(']');
          if (closeBracket > 1 && rest[closeBracket + 1] === '(') {
            const closeParen = rest.indexOf(')', closeBracket + 2);
            if (closeParen > closeBracket + 2) {
              segments.push({
                text: rest.substring(1, closeBracket), bold: false, italic: false, code: false,
                link: rest.substring(closeBracket + 2, closeParen)
              });
              i += closeParen + 1;
              matched = true;
            }
          }
        }
        if (matched) {
          break;
        }
      }
      if (!matched) {
        // Consume one plain character (merge runs by extending the last plain segment).
        const ch = line[i];
        const last = segments.length > 0 ? segments[segments.length - 1] : undefined;
        if (last !== undefined && !last.bold && !last.italic && !last.code && last.link.length === 0) {
          last.text += ch;
        } else {
          pushPlain(ch);
        }
        i++;
      }
    }
    return segments;
  }

  private splitTableRow(line: string): string[] {
    const trimmed = line.trim().replace(/^\|/, '').replace(/\|$/, '');
    const cells: string[] = [];
    let current = '';
    for (let i = 0; i < trimmed.length; i++) {
      const ch = trimmed[i];
      if (ch === '\\' && i + 1 < trimmed.length && trimmed[i + 1] === '|') {
        current += '|';
        i++;
      } else if (ch === '|') {
        cells.push(current.trim());
        current = '';
      } else {
        current += ch;
      }
    }
    cells.push(current.trim());
    return cells;
  }

  private isTableSeparator(line: string): boolean {
    return /^\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?$/.test(line.trim());
  }

  private parseMarkdownBlocks(body: string): MdBlock[] {
    const lines = body.replace(/\r\n/g, '\n').split('\n');
    const blocks: MdBlock[] = [];
    let buffer: string[] = [];
    const flush = (): void => {
      while (buffer.length > 0 && buffer[0].trim().length === 0) {
        buffer.shift();
      }
      while (buffer.length > 0 && buffer[buffer.length - 1].trim().length === 0) {
        buffer.pop();
      }
      if (buffer.length > 0) {
        blocks.push({ kind: 'text', lines: buffer.slice(), header: [], rows: [] });
      }
      buffer = [];
    };
    let i = 0;
    while (i < lines.length) {
      const trimmed = lines[i].trim();
      if (trimmed.startsWith('```')) {
        flush();
        const codeLines: string[] = [];
        i++;
        while (i < lines.length && !lines[i].trim().startsWith('```')) {
          codeLines.push(lines[i]);
          i++;
        }
        blocks.push({ kind: 'code', lines: codeLines, header: [], rows: [] });
        if (i < lines.length) {
          i++;
        }
        continue;
      }
      if (i + 1 < lines.length && trimmed.includes('|') && this.isTableSeparator(lines[i + 1])) {
        const header = this.splitTableRow(lines[i]);
        flush();
        const rows: string[][] = [];
        i += 2;
        while (i < lines.length && lines[i].includes('|') && lines[i].trim().length > 0) {
          const cells = this.splitTableRow(lines[i]);
          while (cells.length < header.length) {
            cells.push('');
          }
          rows.push(cells.slice(0, header.length));
          i++;
        }
        blocks.push({ kind: 'table', lines: [], header, rows });
        continue;
      }
      buffer.push(lines[i]);
      i++;
    }
    flush();
    return blocks;
  }

  private async loadChangelog(): Promise<void> {
    if (this.changelogLoading) {
      return;
    }
    this.changelogLoading = true;
    try {
      const raw = await this.fetchJsonTextMirrors(
        'https://api.github.com/repos/wuqie-xuanzhao/DDNet-Mobile/releases?per_page=30', 1024 * 1024);
      const items = JSON.parse(raw) as Object[];
      const releases: MdRelease[] = [];
      for (const entry of items) {
        const item = entry as Record<string, Object>;
        if (`${item['draft']}` === 'true') {
          continue;
        }
        const tag = `${item['tag_name'] ?? ''}`;
        if (tag.length === 0) {
          continue;
        }
        const date = `${item['published_at'] ?? ''}`.substring(0, 10);
        const body = `${item['body'] ?? ''}`;
        releases.push({
          tag,
          date,
          blocks: this.parseMarkdownBlocks(body.length > 0 ? body : '暂无更新说明')
        });
      }
      this.changelogReleases = releases;
      this.changelogText = releases.length > 0 ? '' : '暂无更新日志';
      if (releases.length > 0) {
        // 加载完成的内容入场：淡入 + 自上而下轻滑，与页面切换动画同曲线族。
        this.changelogOpacity = 0;
        this.changelogSlideY = 24;
        this.getUIContext().postFrameCallback({
          onFrame: (_frameTimeInNano: number): void => {
            animateTo({ curve: lobbySpring() }, () => {
              this.changelogOpacity = 1;
              this.changelogSlideY = 0;
            });
          },
          onIdle: (_timeLeftInNano: number): void => {
          }
        });
      }
    } catch {
      this.changelogReleases = [];
      this.changelogText = '无法获取更新日志';
    } finally {
      this.changelogLoading = false;
    }
  }

  private licenseText(): string {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const content = context.resourceManager.getRawFileContentSync('ddnet_license.txt');
      const decoder = new util.TextDecoder('utf-8');
      return decoder.decode(new Uint8Array(content.buffer as ArrayBuffer));
    } catch {
      return 'DDNet 采用 zlib 许可证，见源代码仓库。';
    }
  }

  @Builder
  private backHeader(title: string) {
    LobbyBackHeader({
      title: title,
      showBack: true,
      onBack: () => {
        this.onBack();
      }
    })
  }

  @Builder
  private kvRow(title: string, value: string) {
    Row({ space: 8 }) {
      Text(title)
        .fontFamily(lobbyFont(this.useMisans))
        .fontSize(TOKEN_ROW_TITLE_SIZE)
        .fontColor($r('sys.color.ohos_id_color_text_primary'))
        .layoutWeight(1)
      Text(value)
        .fontFamily(lobbyFont(this.useMisans))
        .fontSize(14)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
        .textAlign(TextAlign.End)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: TOKEN_ROW_PAD_Y_SINGLE, bottom: TOKEN_ROW_PAD_Y_SINGLE })
  }

  @Builder
  private actionRow(title: string, summary: string, onTap: () => void, flat: boolean = false) {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text(title)
          .fontFamily(lobbyFont(this.useMisans))
          .fontSize(16)
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
        if (summary.length > 0) {
          Text(summary)
            .fontFamily(lobbyFont(this.useMisans))
            .fontSize(12)
            .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(TOKEN_CHEVRON_SIZE)
        .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: summary.length > 0 ? TOKEN_ROW_PAD_Y_DOUBLE : TOKEN_ROW_PAD_Y_SINGLE, bottom: summary.length > 0 ? TOKEN_ROW_PAD_Y_DOUBLE : TOKEN_ROW_PAD_Y_SINGLE })
    .backgroundColor(flat ? Color.Transparent : $r('sys.color.ohos_id_color_list_card_bg'))
    .borderRadius(flat ? 0 : TOKEN_CARD_RADIUS)
    .margin({ bottom: flat ? 0 : 8 })
    .onClick(() => {
      onTap();
    })
  }

  @Builder
  private storagePage() {
    Scroll() {
      Row() {
        Column({ space: 12 }) {
        this.backHeader('存储与缓存')
        if (this.storageRows.length === 0) {
          Row() {
            LoadingProgress().width(18).height(18).color(accentHexFor(this.accentIndex))
            Text(' 统计中…')
              .fontFamily(lobbyFont(this.useMisans))
              .fontSize(14)
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          }
          .width('100%')
          .padding({ left: 4 })
        } else {
          Row({ space: 16 }) {
            Column({ space: 4 }) {
              Text('存储空间')
                .fontFamily(lobbyFont(this.useMisans))
                .fontSize(14)
                .fontColor($r('sys.color.ohos_id_color_text_secondary'))
              Text(this.storageTotal.length > 0 ? this.storageTotal : '共 0 B')
                .fontFamily(lobbyFontSemibold(this.useMisans))
                .fontSize(22)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('sys.color.ohos_id_color_text_primary'))
              Text(`占比最高类别 ${this.topStorageShare()}%`)
                .fontFamily(lobbyFont(this.useMisans))
                .fontSize(12)
                .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Stack({ alignContent: Alignment.Center }) {
              Progress({ value: this.topStorageShare(), total: 100, type: ProgressType.Ring })
                .width(76)
                .height(76)
                .color(accentHexFor(this.accentIndex))
                .style({ strokeWidth: 8 })
              Text(`${this.topStorageShare()}%`)
                .fontFamily(lobbyFontSemibold(this.useMisans))
                .fontSize(16)
                .fontColor($r('sys.color.ohos_id_color_text_primary'))
            }
            .width(84)
            .height(84)
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(TOKEN_CARD_RADIUS)
          Column({ space: 0 }) {
            ForEach(this.storageRows, (row: StorageRow, rowIndex: number) => {
              Column({ space: 0 }) {
                Row({ space: 8 }) {
                  Text(row.label)
                    .fontFamily(lobbyFont(this.useMisans))
                    .fontSize(TOKEN_ROW_TITLE_SIZE)
                    .fontColor($r('sys.color.ohos_id_color_text_primary'))
                    .layoutWeight(1)
                  Text(this.formatBytes(row.bytes))
                    .fontFamily(lobbyFont(this.useMisans))
                    .fontSize(14)
                    .fontColor($r('sys.color.ohos_id_color_text_secondary'))
                  if (row.bytes > 0) {
                    Button('清理', { buttonStyle: ButtonStyleMode.TEXTUAL })
                      .height(44) .fontColor(accentHexFor(this.accentIndex))
                      .onClick(() => {
                        this.clearStorageGroup(row.label);
                      })
                  }
                }
                .width('100%')
                .padding({ left: 16, right: 16, top: 12, bottom: 12 })
                if (rowIndex < this.storageRows.length - 1) {
                  Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
                }
              }
              .width('100%')
            }, (row: StorageRow) => row.label)
          }
          .width('100%')
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(TOKEN_CARD_RADIUS)
        }
        Button('查看诊断日志', { buttonStyle: ButtonStyleMode.NORMAL })
          .width('100%') .fontColor($r('sys.color.ohos_id_color_text_primary'))
          .height(48)
          .onClick(() => {
            const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
            const content = loadLogContent(context);
            AlertDialog.show({
              title: '诊断日志',
              message: content,
              primaryButton: { value: '关闭', fontColor: accentHexFor(this.accentIndex), backgroundColor: Color.Transparent, action: () => {} },
              secondaryButton: {
                value: '复制日志',
                fontColor: accentHexFor(this.accentIndex),
                backgroundColor: Color.Transparent,
                action: () => {
                  void copyLogText(content);
                }
              },
            });
          })
        Button('清理全部', { buttonStyle: ButtonStyleMode.TEXTUAL })
          .width('100%') .fontColor(accentHexFor(this.accentIndex))
          .height(48)
          .onClick(() => {
            for (const row of this.storageRows) {
              this.clearStorageGroup(row.label);
            }
          })
      }
      .width('100%')
      .padding({ left: this.contentPadding, right: this.contentPadding + (this.isWide ? TOKEN_SCROLL_GAP : 0), top: this.contentPadding, bottom: this.contentPadding })
      .constraintSize({ maxWidth: this.isWide ? 10000 : this.contentMaxWidth })
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height('100%')
    .margin({ right: this.isWide ? TOKEN_SCROLL_GAP : 0 })
    .scrollBar(BarState.Auto)
  }

  private proxyDraftValid(): boolean {
    const trimmed = this.manualProxyDraft.trim();
    return trimmed.length === 0 || parseLobbyManualProxy(trimmed) !== null;
  }

  @Builder
  private proxyPage() {
    Scroll() {
      Row() {
        Column({ space: 12 }) {
          this.backHeader('系统代理')
          Column({ space: 12 }) {
            Row({ space: 12 }) {
              Column({ space: 4 }) {
                Text('自动识别系统代理')
                  .fontFamily(lobbyFont(this.useMisans))
                  .fontSize(16)
                  .fontColor($r('sys.color.ohos_id_color_text_primary'))
                Text(this.proxySummary)
                  .fontFamily(lobbyFont(this.useMisans))
                  .fontSize(12)
                  .fontColor($r('sys.color.ohos_id_color_text_secondary'))
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.autoProxy })
                .selectedColor(accentHexFor(this.accentIndex))
                .onChange((value: boolean) => {
                  this.autoProxy = value;
                  this.saveProxyState();
                })
            }
            .width('100%')
            .padding(16)
            .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
            .borderRadius(TOKEN_CARD_RADIUS)
            Column({ space: 8 }) {
              Text('手动代理')
                .fontFamily(lobbyFont(this.useMisans))
                .fontSize(14)
                .fontColor($r('sys.color.ohos_id_color_text_secondary'))
              TextInput({ text: this.manualProxyDraft, placeholder: 'host:port，例如 127.0.0.1:7890' })
                .fontFamily(lobbyFont(this.useMisans))
                .fontSize(15)
                .height(48)
                .onChange((value: string) => {
                  this.manualProxyDraft = value.length > 160 ? value.substring(0, 160) : value;
                })
              Text(this.proxyDraftValid() ? '自动识别失败或关闭自动识别时使用' : '格式应为 host:port，端口 1–65535')
                .fontFamily(lobbyFont(this.useMisans))
                .fontSize(12)
                .fontColor(this.proxyDraftValid() ? $r('sys.color.ohos_id_color_text_secondary') : $r('sys.color.ohos_id_color_alert'))
              Row({ space: 8 }) {
                if (this.manualProxyDraft.length > 0) {
                  Button('清除')
                    .buttonStyle(ButtonStyleMode.TEXTUAL)
                    .fontColor(accentHexFor(this.accentIndex))
                    .onClick(() => {
                      this.manualProxyDraft = '';
                      if (this.manualProxy.length > 0) {
                        this.manualProxy = '';
                        this.saveProxyState();
                      }
                    })
                }
                Blank()
                Button('保存')
                  .enabled(this.proxyDraftValid() && this.manualProxyDraft.trim() !== this.manualProxy)
                  .backgroundColor(accentHexFor(this.accentIndex))
                  .fontColor(Color.White)
                  .onClick(() => {
                    const trimmed = this.manualProxyDraft.trim();
                    this.manualProxy = trimmed;
                    this.manualProxyDraft = trimmed;
                    this.saveProxyState();
                  })
              }
              .width('100%')
            }
            .width('100%')
            .padding(16)
            .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
            .borderRadius(TOKEN_CARD_RADIUS)
            Text('系统代理仅用于检查更新、加载更新日志与更新源请求；自动识别失败时可填写 HTTP/HTTPS 代理 host:port。关闭自动识别后若填写手动代理则使用手动代理，否则强制直连。')
              .fontFamily(lobbyFont(this.useMisans))
              .fontSize(12)
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
              .padding({ left: 4, right: 4 })
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: this.contentPadding, right: this.contentPadding + (this.isWide ? TOKEN_SCROLL_GAP : 0), top: this.contentPadding, bottom: this.contentPadding })
        .constraintSize({ maxWidth: this.isWide ? 10000 : this.contentMaxWidth })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height('100%')
    .margin({ right: this.isWide ? TOKEN_SCROLL_GAP : 0 })
    .scrollBar(BarState.Auto)
  }

  @Builder
  private aboutPage() {
    Scroll() {
      Row() {
        Column({ space: 12 }) {
        this.backHeader('关于')
        Column({ space: 12 }) {
          Row({ space: 12 }) {
            Image($r('app.media.app_icon'))
              .width(56)
              .height(56)
              .borderRadius(12)
            Column({ space: 2 }) {
              Text('DDNet Mobile')
                .fontFamily(lobbyFontSemibold(this.useMisans))
                .fontSize(22)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('sys.color.ohos_id_color_text_primary'))
              Text(this.aboutVersion.length > 0 ? `版本 ${this.aboutVersion}` : '版本未知')
                .fontFamily(lobbyFont(this.useMisans))
                .fontSize(14)
                .fontColor($r('sys.color.ohos_id_color_text_secondary'))
              Text('作者 DYL · DDraceNetwork 观战、回放与服务器管理')
                .fontFamily(lobbyFont(this.useMisans))
                .fontSize(13)
                .fontColor($r('sys.color.ohos_id_color_text_secondary'))
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(TOKEN_CARD_RADIUS)
        Column({ space: 0 }) {
          this.kvRow('版本', this.aboutVersion.length > 0 ? this.aboutVersion : '未知')
          Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
          this.kvRow('作者', 'DYL')
          Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
          this.kvRow('说明', '观战、回放与服务器管理')
          Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
          this.actionRow('系统代理', this.proxyModeLabel(), () => {
            this.onOpenProxy();
          }, true)
          Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
          this.actionRow('检查更新', this.updateStatus, () => {
            void this.checkUpdates();
          }, true)
          Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
          this.actionRow('更新日志', this.changelogLoading ? '加载中…' : '', () => {
            this.onBackChangelog();
          }, true)
          Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
          this.actionRow('源代码', 'GitHub', () => {
            this.openExternalUrl('https://github.com/wuqie-xuanzhao/DDNet-Mobile');
          }, true)
          Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
          this.actionRow('开源许可证', '', () => {
            this.showAboutDialog('开源许可证', this.licenseText());
          }, true)
          Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 16, right: 16 })
          this.actionRow('第三方许可证', '', () => {
            this.showAboutDialog('第三方许可证',
              'DDNet 引擎（Teeworlds / DDRace / DDNet）\n开源许可证见「开源许可证」\n\n' +
              'SDL3\nzlib 许可证 · https://www.libsdl.org/\n\n' +
              'HarmonyOS ArkUI 与系统组件\n随系统许可证\n\n' +
              'ddnet-libs 预编译依赖\n随上游各自许可证，见源代码仓库');
          }, true)
        }
        .width('100%')
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(TOKEN_CARD_RADIUS)
      }
      .width('100%')
      .padding({ left: this.contentPadding, right: this.contentPadding + (this.isWide ? TOKEN_SCROLL_GAP : 0), top: this.contentPadding, bottom: this.contentPadding })
      .constraintSize({ maxWidth: this.isWide ? 10000 : this.contentMaxWidth })
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height('100%')
    .margin({ right: this.isWide ? TOKEN_SCROLL_GAP : 0 })
    .scrollBar(BarState.Auto)
  }

  onBackChangelog: () => void = () => {
  };

  onOpenNewRelease: () => void = () => {
  };

  onNewReleaseData: (json: string) => void = () => {
  };

  private tableColumnWeights(block: MdBlock): number[] {
    const visibleLen = (text: string): number => {
      // 按渲染后可见文本量列宽：[文本](URL) 只计文本，`**`/` 等标记不计。
      let result: string = text;
      let guard: number = 0;
      while (guard++ < 8) {
        const open: number = result.indexOf('](');
        if (open < 0) {
          break;
        }
        const close: number = result.indexOf(')', open + 2);
        const labelStart: number = result.lastIndexOf('[', open);
        if (close < 0 || labelStart < 0) {
          break;
        }
        result = result.substring(0, labelStart) + result.substring(labelStart + 1, open) + result.substring(close + 1);
      }
      return result.replace(/[*`~]/g, '').length;
    };
    const weights: number[] = [];
    for (let col: number = 0; col < block.header.length; col++) {
      let maxLen: number = visibleLen(block.header[col]);
      for (const row of block.rows) {
        if (row[col] !== undefined) {
          const len: number = visibleLen(row[col]);
          if (len > maxLen) {
            maxLen = len;
          }
        }
      }
      weights.push(Math.max(1, Math.round(maxLen / 6)));
    }
    return weights.length > 0 ? weights : [1];
  }

  @Builder
  private inlineSpans(line: string) {
    ForEach(this.parseInline(line), (seg: MdSeg) => {
      Span(seg.text)
        .fontWeight(seg.bold ? FontWeight.Bold : FontWeight.Regular)
        .decoration({ type: seg.link.length > 0 ? TextDecorationType.Underline : TextDecorationType.None })
        .fontStyle(seg.italic ? FontStyle.Italic : FontStyle.Normal)
        .fontFamily(seg.code ? 'monospace' : lobbyFont(this.useMisans))
        .fontColor(seg.link.length > 0 ? accentHexFor(this.accentIndex) :
          (seg.code ? $r('sys.color.ohos_id_color_text_primary') : $r('sys.color.ohos_id_color_text_primary')))
        .onClick(() => {
          if (seg.link.length > 0) {
            this.openExternalUrl(seg.link);
          }
        })
    }, (seg: MdSeg, segIndex: number) => `${segIndex}-${seg.text}`)
  }

  @Builder
  private mdTextLine(line: string) {
    if (line.trim().length === 0) {
      Text('').fontSize(6).width('100%')
    } else if (line.trim().startsWith('### ')) {
      Text() {
        this.inlineSpans(line.trim().substring(4))
      }
      .fontFamily(lobbyFont(this.useMisans))
      .fontSize(15)
      .fontWeight(FontWeight.Bold)
      .width('100%')
    } else if (line.trim().startsWith('## ')) {
      Text() {
        this.inlineSpans(line.trim().substring(3))
      }
      .fontFamily(lobbyFont(this.useMisans))
      .fontSize(16)
      .fontWeight(FontWeight.Bold)
      .width('100%')
    } else if (line.trim().startsWith('# ')) {
      Text() {
        this.inlineSpans(line.trim().substring(2))
      }
      .fontFamily(lobbyFont(this.useMisans))
      .fontSize(18)
      .fontWeight(FontWeight.Bold)
      .width('100%')
    } else if (line.trim().startsWith('> ')) {
      Row({ space: 8 }) {
        Column().width(3).height(28).borderRadius(2).backgroundColor(accentHexFor(this.accentIndex))
        Text() {
          this.inlineSpans(line.trim().substring(2))
        }
        .fontFamily(lobbyFont(this.useMisans))
        .fontSize(14)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
        .layoutWeight(1)
      }
      .width('100%')
    } else if (line.trim().startsWith('- ') || line.trim().startsWith('* ') || line.trim().startsWith('+ ')) {
      Row({ space: 8 }) {
        Text('•').fontSize(14).width(14)
        Text() {
          this.inlineSpans(line.trim().substring(2))
        }
        .fontFamily(lobbyFont(this.useMisans))
        .fontSize(14)
        .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 4 })
    } else {
      Text() {
        this.inlineSpans(line.trim())
      }
      .fontFamily(lobbyFont(this.useMisans))
      .fontSize(14)
      .width('100%')
    }
  }

  @Builder
  private mdBlock(block: MdBlock) {
    if (block.kind === 'code') {
      Scroll() {
        Text(block.lines.join('\n'))
          .fontSize(12)
          .fontFamily('monospace')
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
          .padding(10)
      }
      .width('100%')
      .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
      .borderRadius(8)
      .scrollBar(BarState.Off)
    } else if (block.kind === 'table') {
      Scroll() {
        Column() {
          Row() {
            ForEach(block.header, (cell: string, col: number) => {
              Text() {
                this.inlineSpans(cell)
              }
              .fontFamily(lobbyFont(this.useMisans))
              .fontSize(12)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
              .layoutWeight(this.tableColumnWeights(block)[col] ?? 1)
              .padding({ left: 8, right: 8, top: 6, bottom: 6 })
            }, (cell: string, col: number) => `${col}-${cell}`)
          }
          .width('100%')
          .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
          Divider().color($r('sys.color.ohos_id_color_list_separator'))
          ForEach(block.rows, (row: string[], rowIndex: number) => {
            Row() {
              ForEach(row, (cell: string, col: number) => {
                Text() {
                  this.inlineSpans(cell)
                }
                .fontFamily(lobbyFont(this.useMisans))
                .fontSize(12)
                .fontColor($r('sys.color.ohos_id_color_text_primary'))
                .layoutWeight(this.tableColumnWeights(block)[col] ?? 1)
                .padding({ left: 8, right: 8, top: 6, bottom: 6 })
              }, (cell: string, col: number) => `${rowIndex}-${col}-${cell}`)
            }
            .width('100%')
            if (rowIndex < block.rows.length - 1) {
              Divider().color($r('sys.color.ohos_id_color_list_separator')).margin({ left: 8, right: 8 })
            }
          }, (row: string[], rowIndex: number) => `${rowIndex}`)
        }
      }
      .width('100%')
      .borderRadius(8)
      .scrollBar(BarState.Off)
    } else {
      Column({ space: 4 }) {
        ForEach(block.lines, (line: string, lineIndex: number) => {
          this.mdTextLine(line)
        }, (line: string, lineIndex: number) => `${lineIndex}-${line}`)
      }
      .width('100%')
    }
  }

  // 单个版本卡片的正文块：由 LobbyReleaseCard 的 bodyBuilder 槽位渲染，
  // 展开/折叠与箭头旋转状态归卡片自身管理。
  @Builder
  private releaseBlocks(release: MdRelease) {
    ForEach(release.blocks, (block: MdBlock, blockIndex: number) => {
      this.mdBlock(block)
    }, (block: MdBlock, blockIndex: number) => `${release.tag}-${blockIndex}`)
  }

  @Builder
  private changelogPage() {
    Scroll() {
      Row() {
        Column({ space: 12 }) {
        this.backHeader('更新日志')
        if (this.changelogLoading) {
          Row({ space: 8 }) {
            LoadingProgress().width(18).height(18).color(accentHexFor(this.accentIndex))
            Text('加载中…')
              .fontFamily(lobbyFont(this.useMisans))
              .fontSize(14)
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          }
          .width('100%')
          .padding({ left: 4 })
        } else if (this.changelogReleases.length === 0) {
          Text(this.changelogText.length > 0 ? this.changelogText : '暂无更新日志')
            .fontFamily(lobbyFont(this.useMisans))
            .fontSize(14)
            .fontColor($r('sys.color.ohos_id_color_text_primary'))
            .width('100%')
            .padding(16)
            .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
            .borderRadius(TOKEN_CARD_RADIUS)
        } else {
          Column() {
          ForEach(this.changelogReleases, (release: MdRelease) => {
            LobbyReleaseCard({
              release: release,
              bodyBuilder: (release: MdRelease) => {
                this.releaseBlocks(release);
              }
            })
          }, (release: MdRelease) => release.tag)
          }
          .width('100%')
          .opacity(this.changelogOpacity)
          .translate({ y: this.changelogSlideY })
        }
      }
      .width('100%')
      .padding({ left: this.contentPadding, right: this.contentPadding + (this.isWide ? TOKEN_SCROLL_GAP : 0), top: this.contentPadding, bottom: this.contentPadding })
      .constraintSize({ maxWidth: this.isWide ? 10000 : this.contentMaxWidth })
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height('100%')
    .margin({ right: this.isWide ? TOKEN_SCROLL_GAP : 0 })
    .scrollBar(BarState.Auto)
  }

  @Builder
  private newReleasePage() {
    Scroll() {
      Row() {
        Column({ space: 12 }) {
        LobbyBackHeader({
          title: this.newRelease !== null ? `新版本 ${this.newRelease.tag}` : '新版本',
          showBack: true,
          onBack: () => {
            this.onBack();
          }
        })
        if (this.newRelease !== null) {
          Column({ space: 8 }) {
            Text((this.newRelease?.date ?? '').length > 0 ? `${this.newRelease?.tag ?? ''}  ${this.newRelease?.date ?? ''}` : (this.newRelease?.tag ?? ''))
              .fontFamily(lobbyFontSemibold(this.useMisans))
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
              .width('100%')
            ForEach(this.newRelease.blocks, (block: MdBlock, blockIndex: number) => {
              this.mdBlock(block)
            }, (block: MdBlock, blockIndex: number) => `${this.newRelease?.tag ?? 'new'}-${blockIndex}`)
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(TOKEN_CARD_RADIUS)
        }
        Button('打开发布页')
          .width('100%')
          .height(48)
          .backgroundColor(accentHexFor(this.accentIndex))
          .fontColor(Color.White)
          .borderRadius(24)
          .onClick(() => {
            this.openExternalUrl(this.newReleaseUrl);
          })
        }
        .width('100%')
        .padding({ left: this.contentPadding, right: this.contentPadding + (this.isWide ? TOKEN_SCROLL_GAP : 0), top: this.contentPadding, bottom: this.contentPadding })
        .constraintSize({ maxWidth: this.isWide ? 10000 : this.contentMaxWidth })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      }
      .width('100%')
      .height('100%')
      .margin({ right: this.isWide ? TOKEN_SCROLL_GAP : 0 })
      .scrollBar(BarState.Auto)
  }

  build() {
    if (this.mode === 'newRelease') {
      this.newReleasePage()
    } else if (this.mode === 'storage') {
      this.storagePage()
    } else if (this.mode === 'changelog') {
      this.changelogPage()
    } else if (this.mode === 'proxy') {
      this.proxyPage()
    } else {
      this.aboutPage()
    }
  }
}

// 更新日志版本卡：头部点击展开/收起，正文淡入轻滑、箭头同曲线旋转，状态归卡片自管。
// 收起先播淡出再卸载正文，展开先挂载再下一帧播淡入，与页面切换同走 lobbySpring 标尺；
// 头部行保证 TOKEN_TOUCH_TARGET 高度并带按压反馈，不另造裸点击行。
@Component
struct LobbyReleaseCard {
  @StorageProp('lobbyUseMisans') useMisans: boolean = true;
  @Prop release: MdRelease = { tag: '', date: '', blocks: [] };
  @BuilderParam bodyBuilder: (release: MdRelease) => void;
  @State private expanded: boolean = true;
  @State private chevronAngle: number = 180;
  @State private contentOpacity: number = 1;
  @State private contentShiftY: number = 0;

  private toggleExpanded(): void {
    if (this.expanded) {
      animateTo({
        curve: lobbySpring(),
        onFinish: () => { this.expanded = false; }
      }, () => {
        this.chevronAngle = 0;
        this.contentOpacity = 0;
        this.contentShiftY = -6;
      });
      return;
    }
    this.expanded = true;
    this.contentOpacity = 0;
    this.contentShiftY = -6;
    this.getUIContext().postFrameCallback({
      onFrame: (_frameTimeInNano: number): void => {
        animateTo({ curve: lobbySpring() }, () => {
          this.chevronAngle = 180;
          this.contentOpacity = 1;
          this.contentShiftY = 0;
        });
      },
      onIdle: (_timeLeftInNano: number): void => {
      }
    });
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(this.release.date.length > 0 ? `${this.release.tag}  ${this.release.date}` : this.release.tag)
          .fontFamily(lobbyFont(this.useMisans))
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
          .layoutWeight(1)
        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(16)
          .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
          .rotate({ z: 1, angle: this.chevronAngle, centerX: '50%', centerY: '50%' })
      }
      .width('100%')
      .constraintSize({ minHeight: TOKEN_TOUCH_TARGET })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
      .accessibilityText(this.expanded ? '收起更新日志' : '展开更新日志')
      .onClick(() => {
        this.toggleExpanded();
      })
      if (this.expanded) {
        Column({ space: 8 }) {
          this.bodyBuilder(this.release)
        }
        .width('100%')
        .opacity(this.contentOpacity)
        .translate({ y: this.contentShiftY })
      }
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
    .borderRadius(TOKEN_CARD_RADIUS)
  }
}
