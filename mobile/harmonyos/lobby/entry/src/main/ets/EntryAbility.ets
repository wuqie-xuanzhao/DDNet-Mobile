import { UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ensureEngineAssets } from './EngineAssets';

export default class EntryAbility extends UIAbility {
  private mainWindow?: window.Window;

  onCreate(): void {
    try {
      ensureEngineAssets(this.context);
    } catch (error) {
      hilog.error(0, 'DDNet', 'Could not install engine assets: %{public}s', String(error));
    }
  }

  onWindowStageCreate(stage: window.WindowStage): void {
    try {
      this.mainWindow = stage.getMainWindowSync();
      this.mainWindow.setPreferredOrientation(window.Orientation.PORTRAIT);
    } catch (error) {
      hilog.warn(0, 'DDNet', 'Could not lock lobby to portrait: %{public}s', String(error));
    }
    stage.loadContent('pages/Index');
  }

  onForeground(): void {
    try {
      this.mainWindow?.setPreferredOrientation(window.Orientation.PORTRAIT);
    } catch (error) {
      hilog.warn(0, 'DDNet', 'Could not restore lobby portrait: %{public}s', String(error));
    }
  }
}
