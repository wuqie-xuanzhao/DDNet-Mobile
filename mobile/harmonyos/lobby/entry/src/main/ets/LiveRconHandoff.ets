import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';

const LIVE_TOKEN_PATTERN = /^[a-z0-9]+$/;

function livePath(context: common.UIAbilityContext, token: string): string {
  return `${context.filesDir}/live-rcon-${token}.json`;
}

// 大厅进程只把一次性 token 交给 Want，密码落在应用沙箱内临时文件；
// GameAbility 读取后立即删除，避免密码进入 Want/重试持久化。
export function writeLiveRconCredential(context: common.UIAbilityContext, password: string): string {
  if (password.length === 0) {
    return '';
  }
  const token = `${Date.now().toString(36)}${Math.floor(Math.random() * 1000000000).toString(36)}`;
  const path = livePath(context, token);
  try {
    const file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
    try {
      fileIo.writeSync(file.fd, JSON.stringify({ password }));
    } finally {
      fileIo.closeSync(file);
    }
    return token;
  } catch {
    try {
      fileIo.unlinkSync(path);
    } catch {
    }
    return '';
  }
}

export function clearLiveRconCredential(context: common.UIAbilityContext, token: string): void {
  if (token.length === 0 || !LIVE_TOKEN_PATTERN.test(token)) {
    return;
  }
  try {
    fileIo.unlinkSync(livePath(context, token));
  } catch {
  }
}

export function takeLiveRconCredential(context: common.UIAbilityContext, token: string): string {
  if (token.length === 0 || token.length > 128 || !LIVE_TOKEN_PATTERN.test(token)) {
    return '';
  }
  const path = livePath(context, token);
  let secret = '';
  try {
    const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
    try {
      const stat = fileIo.statSync(path);
      if (stat.size > 8192) {
        return '';
      }
      const buffer = new ArrayBuffer(stat.size);
      const bytesRead = fileIo.readSync(file.fd, buffer, { offset: 0, length: buffer.byteLength });
      const decoder = new util.TextDecoder('utf-8');
      const parsed = JSON.parse(decoder.decode(new Uint8Array(buffer, 0, bytesRead))) as Record<string, Object>;
      secret = typeof parsed['password'] === 'string' ? parsed['password'] as string : '';
    } finally {
      fileIo.closeSync(file);
    }
  } catch {
    secret = '';
  } finally {
    clearLiveRconCredential(context, token);
  }
  return secret;
}
