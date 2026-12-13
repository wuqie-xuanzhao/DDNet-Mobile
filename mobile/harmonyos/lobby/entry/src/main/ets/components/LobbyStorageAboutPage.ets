import { bundleManager, common } from '@kit.AbilityKit';
import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { collectLogFiles, copyLogText, loadLogContent } from './LogExport';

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
  @Prop @Watch('onModeChange') mode: string = 'storage';
  @Prop contentPadding: number = 0;
  onBack: () => void = () => {
  };
  @State private storageRows: StorageRow[] = [];
  @State private storageTotal: string = '';
  @State private aboutVersion: string = '';
  @State private changelogText: string = '';
  @State private changelogReleases: MdRelease[] = [];
  @State private changelogLoading: boolean = false;

  aboutToAppear(): void {
    this.onModeChange();
  }

  private onModeChange(): void {
    if (this.mode === 'storage') {
      this.collectStorage();
    } else if (this.mode === 'about') {
      this.loadAboutVersion();
    } else if (this.mode === 'changelog') {
      void this.loadChangelog();
    }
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

  private storageGroupPaths(label: string): string[] {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const files = context.filesDir;
      if (label === '地图') {
        return [`${files}/engine/user/downloadedmaps`];
      }
      if (label === '皮肤') {
        return [`${files}/engine/user/downloadedskins`, `${files}/cache/skins`];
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
    let lastError = '';
    for (const prefix of prefixes) {
      try {
        return await this.fetchJsonText(prefix + url, limit);
      } catch (error) {
        lastError = `${error}`;
      }
    }
    throw new Error(lastError.length > 0 ? lastError : 'fetch failed');
  }

  private async fetchJsonText(url: string, limit: number): Promise<string> {
    const client = http.createHttp();
    try {
      const response = await client.request(url, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 8000,
        readTimeout: 15000,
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
      primaryButton: { value: '关闭', action: () => {} },
    });
  }

  private compareReleaseVersions(a: string, b: string): number {
    const splitVersion = (value: string): string[] =>
      value.replace(/^v/, '').split('-').filter((part: string) => part.length > 0);
    const left = splitVersion(a);
    const right = splitVersion(b);
    const leftCore = (left[0] ?? '').split('.');
    const rightCore = (right[0] ?? '').split('.');
    const size = Math.max(leftCore.length, rightCore.length);
    for (let i = 0; i < size; i++) {
      const x = parseInt(leftCore[i] ?? '0', 10) || 0;
      const y = parseInt(rightCore[i] ?? '0', 10) || 0;
      if (x !== y) {
        return x > y ? 1 : -1;
      }
    }
    const leftSuffix = left[1] ?? '';
    const rightSuffix = right[1] ?? '';
    if (leftSuffix === rightSuffix) {
      return 0;
    }
    if (leftSuffix.length === 0) {
      return 1;
    }
    if (rightSuffix.length === 0) {
      return -1;
    }
    return leftSuffix > rightSuffix ? 1 : -1;
  }

  private async checkUpdates(): Promise<void> {
    try {
      const raw = await this.fetchJsonTextMirrors(
        'https://api.github.com/repos/wuqie-xuanzhao/DDNet-Mobile/releases?per_page=30', 1024 * 1024);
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
        this.showAboutDialog('检查更新', '尚未发布可更新版本');
        return;
      }
      const body = `${item['body'] ?? ''}`;
      if (this.aboutVersion.length > 0 && this.compareReleaseVersions(tag, this.aboutVersion) <= 0) {
        this.showAboutDialog('检查更新', '当前已是最新版本');
        return;
      }
      const pageUrl = `${item['html_url'] ?? 'https://github.com/wuqie-xuanzhao/DDNet-Mobile/releases'}`;
      AlertDialog.show({
        title: `新版本 ${tag}`,
        message: body.length > 0 ? body : '发现新版本',
        primaryButton: {
          value: '打开发布页',
          action: () => {
            this.openExternalUrl(pageUrl);
          }
        },
        secondaryButton: { value: '关闭', action: () => {} },
      });
    } catch {
      this.showAboutDialog('检查更新', '无法获取版本信息，请稍后重试');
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
    Row({ space: 8 }) {
      SymbolGlyph($r('sys.symbol.chevron_left'))
        .fontSize(22)
        .fontColor([$r('sys.color.ohos_id_color_text_primary')])
        .onClick(() => {
          this.onBack();
        })
      Text(title)
        .fontSize(20)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.ohos_id_color_text_primary'))
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 2, bottom: 10 })
  }

  @Builder
  private actionRow(title: string, summary: string, onTap: () => void) {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text(title)
          .fontSize(16)
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
        if (summary.length > 0) {
          Text(summary)
            .fontSize(12)
            .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(18)
        .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
    .borderRadius(14)
    .margin({ bottom: 8 })
    .onClick(() => {
      onTap();
    })
  }

  @Builder
  private storagePage() {
    Scroll() {
      Column({ space: 12 }) {
        this.backHeader('存储与缓存')
        if (this.storageRows.length === 0) {
          Row() {
            LoadingProgress().width(18).height(18)
            Text(' 统计中…')
              .fontSize(14)
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          }
          .width('100%')
          .padding({ left: 4 })
        }
        ForEach(this.storageRows, (row: StorageRow) => {
          Row({ space: 8 }) {
            Text(row.label)
              .fontSize(16)
              .fontColor($r('sys.color.ohos_id_color_text_primary'))
              .layoutWeight(1)
            Text(this.formatBytes(row.bytes))
              .fontSize(14)
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            if (row.bytes > 0) {
              Button('清理', { buttonStyle: ButtonStyleMode.TEXTUAL })
                .height(36)
                .onClick(() => {
                  this.clearStorageGroup(row.label);
                })
            }
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
          .borderRadius(14)
        }, (row: StorageRow) => row.label)
        Button('查看诊断日志', { buttonStyle: ButtonStyleMode.NORMAL })
          .width('100%')
          .height(44)
          .onClick(() => {
            const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
            const content = loadLogContent(context);
            AlertDialog.show({
              title: '诊断日志',
              message: content,
              primaryButton: { value: '关闭', action: () => {} },
              secondaryButton: {
                value: '复制日志',
                action: () => {
                  void copyLogText(content);
                }
              },
            });
          })
        Button('清理全部', { buttonStyle: ButtonStyleMode.TEXTUAL })
          .width('100%')
          .height(44)
          .onClick(() => {
            for (const row of this.storageRows) {
              this.clearStorageGroup(row.label);
            }
          })
      }
      .width('100%')
      .padding(this.contentPadding)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
  }

  @Builder
  private aboutPage() {
    Scroll() {
      Column({ space: 12 }) {
        this.backHeader('关于')
        Column({ space: 6 }) {
          Text('DDNet Mobile')
            .fontSize(22)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('sys.color.ohos_id_color_text_primary'))
          Text(this.aboutVersion.length > 0 ? `版本 ${this.aboutVersion}` : '版本未知')
            .fontSize(14)
            .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          Text('作者 DYL · DDraceNetwork 观战、回放与服务器管理')
            .fontSize(13)
            .fontColor($r('sys.color.ohos_id_color_text_secondary'))
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
        .borderRadius(14)
        this.actionRow('检查更新', this.changelogLoading ? '检查中…' : '', () => {
          void this.checkUpdates();
        })
        this.actionRow('更新日志', '', () => {
          this.onBackChangelog();
        })
        this.actionRow('源代码', 'GitHub', () => {
          this.openExternalUrl('https://github.com/wuqie-xuanzhao/DDNet-Mobile');
        })
        this.actionRow('开源许可证', '', () => {
          this.showAboutDialog('开源许可证', this.licenseText());
        })
        this.actionRow('第三方许可证', '', () => {
          this.showAboutDialog('第三方许可证',
            'DDNet 引擎（Teeworlds / DDRace / DDNet）\n开源许可证见「开源许可证」\n\n' +
            'SDL3\nzlib 许可证 · https://www.libsdl.org/\n\n' +
            'HarmonyOS ArkUI 与系统组件\n随系统许可证\n\n' +
            'ddnet-libs 预编译依赖\n随上游各自许可证，见源代码仓库');
        })
      }
      .width('100%')
      .padding(this.contentPadding)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
  }

  onBackChangelog: () => void = () => {
  };

  @Builder
  private inlineSpans(line: string) {
    ForEach(this.parseInline(line), (seg: MdSeg) => {
      Span(seg.text)
        .fontWeight(seg.bold ? FontWeight.Bold : FontWeight.Regular)
        .fontStyle(seg.italic ? FontStyle.Italic : FontStyle.Normal)
        .fontFamily(seg.code ? 'monospace' : 'sans-serif')
        .fontColor(seg.link.length > 0 ? $r('sys.color.ohos_id_color_emphasize') :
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
      .fontSize(15)
      .fontWeight(FontWeight.Bold)
      .width('100%')
    } else if (line.trim().startsWith('## ')) {
      Text() {
        this.inlineSpans(line.trim().substring(3))
      }
      .fontSize(16)
      .fontWeight(FontWeight.Bold)
      .width('100%')
    } else if (line.trim().startsWith('# ')) {
      Text() {
        this.inlineSpans(line.trim().substring(2))
      }
      .fontSize(18)
      .fontWeight(FontWeight.Bold)
      .width('100%')
    } else if (line.trim().startsWith('> ')) {
      Row({ space: 8 }) {
        Column().width(3).backgroundColor($r('sys.color.ohos_id_color_emphasize'))
        Text() {
          this.inlineSpans(line.trim().substring(2))
        }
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
        .fontSize(14)
        .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 4 })
    } else {
      Text() {
        this.inlineSpans(line.trim())
      }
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
              .fontSize(12)
              .fontWeight(FontWeight.Bold)
              .layoutWeight(1)
              .padding({ left: 8, right: 8, top: 6, bottom: 6 })
            }, (cell: string, col: number) => `${col}-${cell}`)
          }
          .width('100%')
          .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
          ForEach(block.rows, (row: string[], rowIndex: number) => {
            Divider().color($r('sys.color.ohos_id_color_list_separator'))
            Row() {
              ForEach(row, (cell: string, col: number) => {
                Text() {
                  this.inlineSpans(cell)
                }
                .fontSize(12)
                .layoutWeight(1)
                .padding({ left: 8, right: 8, top: 6, bottom: 6 })
              }, (cell: string, col: number) => `${rowIndex}-${col}-${cell}`)
            }
            .width('100%')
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

  @Builder
  private changelogPage() {
    Scroll() {
      Column({ space: 12 }) {
        this.backHeader('更新日志')
        if (this.changelogLoading) {
          Row({ space: 8 }) {
            LoadingProgress().width(18).height(18)
            Text('加载中…')
              .fontSize(14)
              .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          }
          .width('100%')
          .padding({ left: 4 })
        } else if (this.changelogReleases.length === 0) {
          Text(this.changelogText.length > 0 ? this.changelogText : '暂无更新日志')
            .fontSize(14)
            .fontColor($r('sys.color.ohos_id_color_text_primary'))
            .width('100%')
            .padding(16)
            .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
            .borderRadius(14)
        } else {
          ForEach(this.changelogReleases, (release: MdRelease) => {
            Column({ space: 8 }) {
              Text(release.date.length > 0 ? `${release.tag}  ${release.date}` : release.tag)
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('sys.color.ohos_id_color_text_primary'))
                .width('100%')
              ForEach(release.blocks, (block: MdBlock, blockIndex: number) => {
                this.mdBlock(block)
              }, (block: MdBlock, blockIndex: number) => `${release.tag}-${blockIndex}`)
            }
            .width('100%')
            .padding(16)
            .backgroundColor($r('sys.color.ohos_id_color_list_card_bg'))
            .borderRadius(14)
          }, (release: MdRelease) => release.tag)
        }
      }
      .width('100%')
      .padding(this.contentPadding)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
  }

  build() {
    if (this.mode === 'storage') {
      this.storagePage()
    } else if (this.mode === 'changelog') {
      this.changelogPage()
    } else {
      this.aboutPage()
    }
  }
}
