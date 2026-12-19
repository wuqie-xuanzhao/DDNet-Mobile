import { common, Want } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

const RETRY_KEY = 'pendingGameRetry';

export function persistPendingGameRetry(store: preferences.Preferences, parametersJson: string): void {
  store.putSync(RETRY_KEY, parametersJson);
  store.flushSync();
}

export function takePendingGameRetry(store: preferences.Preferences): Record<string, Object> | undefined {
  let raw = '';
  try {
    raw = store.getSync(RETRY_KEY, '') as string;
    if (raw.length === 0) {
      return undefined;
    }
    store.deleteSync(RETRY_KEY);
    store.flushSync();
  } catch (error) {
    return undefined;
  }
  try {
    return JSON.parse(raw) as Record<string, Object>;
  } catch (error) {
    return undefined;
  }
}

export async function startGameWithParameters(context: common.UIAbilityContext,
  parameters: Record<string, Object>): Promise<void> {
  const want: Want = {
    bundleName: context.abilityInfo.bundleName,
    abilityName: 'GameAbility',
    parameters
  };
  await context.startAbility(want);
}
