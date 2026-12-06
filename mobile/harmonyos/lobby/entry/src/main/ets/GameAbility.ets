import { abilityAccessCtrl, UIAbility, Want } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { i18n } from '@kit.LocalizationKit';
import { inputMethod } from '@kit.IMEKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import pointer from '@ohos.multimodalInput.pointer';
import session from 'libmain.so';
import sdl from 'libSDL3.so';

export default class GameAbility extends UIAbility {
  onCreate(want: Want): void {
    const server = want.parameters?.['server'];
    const followName = want.parameters?.['followName'];
    const demo = want.parameters?.['demo'];

    try {
      const directory = `${this.context.filesDir}/engine`;
      this.installAssets(directory, 'engine');
      session.prepareSession(directory, typeof server === 'string' ? server : '',
        typeof followName === 'string' ? followName : '', typeof demo === 'string' ? demo : '');
      sdl.provideArkTSObjects(this, abilityAccessCtrl.createAtManager(), i18n.System,
        pointer.setPointerVisibleSync, inputMethod.getController());
    } catch (error) {
      hilog.error(0, 'DDNet', 'Could not start game: %{public}s', String(error));
      void this.context.terminateSelf();
    }
  }

  private installAssets(directory: string, resourcePath: string): void {
    if (!fileIo.accessSync(directory)) {
      fileIo.mkdirSync(directory, true);
    }
    const resources = this.context.resourceManager;
    for (const name of resources.getRawFileListSync(resourcePath)) {
      const source = `${resourcePath}/${name}`;
      const destination = `${directory}/${name}`;
      if (resources.isRawDir(source)) {
        this.installAssets(destination, source);
        continue;
      }

      const content = resources.getRawFileContentSync(source);
      const file = fileIo.openSync(destination, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY |
        fileIo.OpenMode.TRUNC);
      try {
        fileIo.writeSync(file.fd, content.buffer, { length: content.byteLength });
      } finally {
        fileIo.closeSync(file);
      }
    }
  }
}
