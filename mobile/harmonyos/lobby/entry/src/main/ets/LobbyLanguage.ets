import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { i18n } from '@kit.LocalizationKit';
import { util } from '@kit.ArkTS';
import { GameLanguageOption } from './LobbyData';

export function loadGameLanguageOptions(context: common.UIAbilityContext): GameLanguageOption[] {
  const fallback: GameLanguageOption[] = [
    { file: 'system', label: '跟随系统' },
    { file: '', label: 'English' },
    { file: 'languages/simplified_chinese.txt', label: '简体中文' },
    { file: 'languages/traditional_chinese.txt', label: '繁體中文' },
    { file: 'languages/japanese.txt', label: '日本語' },
    { file: 'languages/korean.txt', label: '한국어' },
  ];
  try {
    const path = `${context.filesDir}/engine/data/languages/index.txt`;
    const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
    let text = '';
    try {
      const stat = fileIo.statSync(path);
      const buffer = new ArrayBuffer(Math.min(stat.size, 65536));
      const bytesRead = fileIo.readSync(file.fd, buffer, { offset: 0, length: buffer.byteLength });
      const decoder = new util.TextDecoder('utf-8');
      text = decoder.decode(new Uint8Array(buffer, 0, bytesRead));
    } finally {
      fileIo.closeSync(file);
    }
    const lines = text.split('\n').map((line: string) => line.trim()).filter((line: string) => line.length > 0 && !line.startsWith('#'));
    if (lines.length >= 4) {
      const options: GameLanguageOption[] = [
        { file: 'system', label: '跟随系统' },
        { file: '', label: 'English' },
      ];
      for (let i = 0; i + 3 < lines.length; i += 4) {
        const label = lines[i + 1].startsWith('== ') ? lines[i + 1].substring(3) : lines[i + 1];
        options.push({ file: `languages/${lines[i]}.txt`, label });
      }
      if (options.length > 2) {
        return options;
      }
    }
  } catch {
  }
  return fallback;
}

export function resolveLanguageFile(selection: string): string {
  if (selection === 'english') {
    return '';
  }
  if (selection !== 'system') {
    return selection;
  }
  try {
    const language = i18n.System.getSystemLanguage().toLowerCase();
    const region = i18n.System.getSystemRegion().toUpperCase();
    if (language.startsWith('zh')) {
      return region === 'TW' || region === 'HK' || region === 'MO' || language.includes('hant') ?
        'languages/traditional_chinese.txt' : 'languages/simplified_chinese.txt';
    }
    if (language.startsWith('ja')) {
      return 'languages/japanese.txt';
    }
    if (language.startsWith('ko')) {
      return 'languages/korean.txt';
    }
  } catch {
  }
  return '';
}

export function languageLabelFor(options: GameLanguageOption[], selection: string): string {
  for (const option of options) {
    if (option.file === selection) {
      return option.label;
    }
  }
  return selection === 'system' ? '跟随系统' : 'English';
}
