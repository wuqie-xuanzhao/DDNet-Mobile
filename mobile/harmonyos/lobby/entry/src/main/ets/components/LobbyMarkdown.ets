export interface MdSeg {
  text: string;
  bold: boolean;
  italic: boolean;
  code: boolean;
  link: string;
}

export interface MdBlock {
  kind: string;
  lines: string[];
  header: string[];
  rows: string[][];
}

export interface MdRelease {
  tag: string;
  date: string;
  blocks: MdBlock[];
}

export function parseMarkdownInline(line: string): MdSeg[] {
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

function splitTableRow(line: string): string[] {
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

function isTableSeparator(line: string): boolean {
  return /^\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?$/.test(line.trim());
}

export function parseMarkdownBlocks(body: string): MdBlock[] {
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
    if (i + 1 < lines.length && trimmed.includes('|') && isTableSeparator(lines[i + 1])) {
      const header = splitTableRow(lines[i]);
      flush();
      const rows: string[][] = [];
      i += 2;
      while (i < lines.length && lines[i].includes('|') && lines[i].trim().length > 0) {
        const cells = splitTableRow(lines[i]);
        while (cells.length < header.length) {
          cells.push('');
        }
        rows.push(cells.slice(0, header.length));
        i++;
      }
      const headerText = header.join(' ');
      const artifactTable = (headerText.includes('平台') || headerText.toLowerCase().includes('platform')) &&
        (headerText.includes('构建产物') || headerText.includes('产物') || headerText.toLowerCase().includes('artifact'));
      if (!artifactTable) {
        blocks.push({ kind: 'table', lines: [], header, rows });
      }
      continue;
    }
    buffer.push(lines[i]);
    i++;
  }
  flush();
  return blocks;
}
