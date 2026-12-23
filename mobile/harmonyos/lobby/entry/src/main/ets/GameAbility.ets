import { abilityAccessCtrl, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { i18n } from '@kit.LocalizationKit';
import { inputMethod } from '@kit.IMEKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import pointer from '@ohos.multimodalInput.pointer';
import session from 'libmain.so';
import sdl from 'libSDL3.so';
import { ensureEngineAssets } from './EngineAssets';
import { installCrashWatcher } from './CrashLogs';

export default class GameAbility extends UIAbility {
  onCreate(want: Want): void {
    installCrashWatcher(this.context, 'game');
    const source = want.parameters ?? {};
    try {
      const safe: Record<string, Object> = {};
      const keys: string[] = ['server', 'followName', 'demo', 'frameRate', 'autoSpectate', 'hideHud', 'vsync',
        'playerName', 'playerClan', 'skinSource', 'skinUrl', 'languageFile', 'autoDemo', 'autoDemoMax',
        'gameOptions', 'accent', 'useMisans', 'appearance', 'backend'];
      for (const key of keys) {
        const value = source[key];
        if (value !== undefined) {
          safe[key] = value as Object;
        }
      }
      AppStorage.setOrCreate('gameLaunchParams', JSON.stringify(safe));
    } catch (error) {
    }
    const rconLivePort = source['rconLivePort'];
    const rconLiveToken = source['rconLiveToken'];
    const livePort = typeof rconLivePort === 'number' ? rconLivePort : 0;
    const liveToken = typeof rconLiveToken === 'string' ? rconLiveToken : '';
    let rconLiveAttached = false;
    if (livePort > 0 && liveToken.length > 0) {
      try {
        rconLiveAttached = (session.rconAttachLiveShare(livePort, liveToken) as number) === 0;
      } catch (error) {
        hilog.warn(0, 'DDNet', 'Could not attach live RCON share: %{public}s', String(error));
      }
    }
    AppStorage.setOrCreate('gameRconLiveAttached', rconLiveAttached);
    const server = want.parameters?.['server'];
    const followName = want.parameters?.['followName'];
    const demo = want.parameters?.['demo'];
    const frameRate = want.parameters?.['frameRate'];
    const autoSpectate = want.parameters?.['autoSpectate'];
    const hideHud = want.parameters?.['hideHud'];
    const vsync = want.parameters?.['vsync'];
    const playerName = want.parameters?.['playerName'];
    const playerClan = want.parameters?.['playerClan'];
    const skinSource = want.parameters?.['skinSource'];
    const skinUrl = want.parameters?.['skinUrl'];
    const languageFile = want.parameters?.['languageFile'];
    const autoDemo = want.parameters?.['autoDemo'];
    const autoDemoMax = want.parameters?.['autoDemoMax'];
    const gameOptions = want.parameters?.['gameOptions'];
    const backend = want.parameters?.['backend'];
    // 游戏进程独立，AppStorage 不跨进程：由大厅经会话参数带入外观偏好并播种。
    const accent = want.parameters?.['accent'];
    const useMisans = want.parameters?.['useMisans'];
    const appearance = want.parameters?.['appearance'];
    AppStorage.setOrCreate('lobbyAccent', typeof accent === 'number' ? accent : 0);
    AppStorage.setOrCreate('lobbyUseMisans', useMisans !== false);
    const appearanceIndex = typeof appearance === 'number' ? appearance : 0;
    const colorModes = [ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET,
      ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT, ConfigurationConstant.ColorMode.COLOR_MODE_DARK];
    const colorMode = colorModes[appearanceIndex === 1 || appearanceIndex === 2 ? appearanceIndex : 0];
    try {
      this.context.setColorMode(colorMode);
    } catch (error) {
      try {
        this.context.getApplicationContext().setColorMode(colorMode);
      } catch (innerError) {
        hilog.warn(0, 'DDNet', 'Could not apply game color mode: %{public}s', String(innerError));
      }
    }
    const requestedFrameRate = typeof frameRate === 'number' ? frameRate : 60;

    try {
      const cacheDir = `${this.context.filesDir}/lobby-cache`;
      if (!fileIo.accessSync(cacheDir)) {
        fileIo.mkdirSync(cacheDir);
      }
      session.setCacheDir(cacheDir);
      session.setUserRoot(`${this.context.filesDir}/engine/user`);
    } catch (error) {
    }
    try {
      const directory = ensureEngineAssets(this.context);
      hilog.info(0, 'DDNet', 'Game session frameRate=%{public}d', requestedFrameRate);
      session.prepareSession(directory, typeof server === 'string' ? server : '',
        typeof followName === 'string' ? followName : '', typeof demo === 'string' ? demo : '',
        typeof playerName === 'string' ? playerName : '', typeof playerClan === 'string' ? playerClan : '',
        typeof skinUrl === 'string' ? skinUrl : 'https://skins.ddnet.org/skin/',
        typeof languageFile === 'string' ? languageFile : '',
        requestedFrameRate,
        typeof skinSource === 'number' ? skinSource : 0,
        autoSpectate !== false, hideHud === true, vsync === true,
        autoDemo !== false, typeof autoDemoMax === 'number' ? autoDemoMax : 20,
        Array.isArray(gameOptions) ? gameOptions.filter((value: object): boolean => typeof value === 'number') as number[] : [],
        typeof backend === 'string' ? backend : '');
      sdl.provideArkTSObjects(this, abilityAccessCtrl.createAtManager(), i18n.System,
        pointer.setPointerVisibleSync, inputMethod.getController());
    } catch (error) {
      hilog.error(0, 'DDNet', 'Could not start game: %{public}s', String(error));
      void this.context.terminateSelf();
    }
  }
}
