import { abilityAccessCtrl, UIAbility, Want } from '@kit.AbilityKit';
import { i18n } from '@kit.LocalizationKit';
import { inputMethod } from '@kit.IMEKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import pointer from '@ohos.multimodalInput.pointer';
import session from 'libmain.so';
import sdl from 'libSDL3.so';
import { ensureEngineAssets } from './EngineAssets';

export default class GameAbility extends UIAbility {
  onCreate(want: Want): void {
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
    const requestedFrameRate = typeof frameRate === 'number' ? frameRate : 60;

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
        autoDemo !== false, typeof autoDemoMax === 'number' ? autoDemoMax : 10,
        Array.isArray(gameOptions) ? gameOptions.filter((value: object): boolean => typeof value === 'number') as number[] : []);
      sdl.provideArkTSObjects(this, abilityAccessCtrl.createAtManager(), i18n.System,
        pointer.setPointerVisibleSync, inputMethod.getController());
    } catch (error) {
      hilog.error(0, 'DDNet', 'Could not start game: %{public}s', String(error));
      void this.context.terminateSelf();
    }
  }
}
