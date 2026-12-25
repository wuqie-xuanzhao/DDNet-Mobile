import { accentHexFor } from '../LobbyTheme';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import session from 'libmain.so';

// 工坊缩略图组件与 PixelMap 加载：自 LobbySettingsPage 拆出以控制单文件行数。

// 与 Android decodePreviewBitmap 同口径：从绝对路径解码 PixelMap，失败返回 undefined。
export async function loadPixelMapFromPath(path: string): Promise<image.PixelMap | undefined> {
  try {
    const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
    try {
      const stat = fileIo.statSync(path);
      const buffer = new ArrayBuffer(stat.size);
      const read = fileIo.readSync(file.fd, buffer);
      const source = image.createImageSource(read === stat.size ? buffer : buffer.slice(0, read));
      return await source.createPixelMap();
    } finally {
      fileIo.closeSync(file);
    }
  } catch {
    return undefined;
  }
}

// 本地条目缩略图：优先 WebP 预览（kind=1），无预览时用贴图本体（kind=0，经 ABI 解析绝对路径）。
@Component
export struct ResourceThumb {
  @StorageProp('lobbyAccent') accentIndex: number = 0;
  @Prop slot: number = 0;
  @Prop entryId: string = '';
  @State private image: image.PixelMap | undefined = undefined;
  @State private failed: boolean = false;

  private async loadThumb(): Promise<void> {
    let path = session.resourceLocalPath(this.slot, this.entryId, 1) as string;
    if (path.length === 0) {
      path = session.resourceLocalPath(this.slot, this.entryId, 0) as string;
    }
    if (path.length === 0) {
      this.failed = true;
      return;
    }
    this.image = await loadPixelMapFromPath(path);
    this.failed = this.image === undefined;
  }

  aboutToAppear(): void {
    void this.loadThumb();
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.image !== undefined) {
        Image(this.image)
          .width(56)
          .height(56)
          .objectFit(ImageFit.Contain)
      } else if (!this.failed) {
        LoadingProgress().width(18).height(18).color(accentHexFor(this.accentIndex))
      } else {
        Image($r('app.media.ph_image'))
          .width(22)
          .height(22)
          .objectFit(ImageFit.Contain)
          .fillColor($r('sys.color.ohos_id_color_text_secondary'))
      }
    }
    .width(56)
    .height(56)
    .borderRadius(10)
    .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
  }
}



@Component
export struct WorkshopPreview {
  @StorageProp('lobbyAccent') accentIndex: number = 0;
  @Prop url: string = '';
  @Prop hash: string = '';
  @State private image: image.PixelMap | undefined = undefined;
  @State private failed: boolean = false;

  private async loadPreview(): Promise<void> {
    if (this.url.length === 0) {
      this.failed = true;
      return;
    }
    try {
      let path = '';
      for (let attempt = 0; attempt < 14; attempt++) {
        path = session.resourcePreviewPath(this.hash, this.url) as string;
        if (path.length > 0) {
          break;
        }
        await new Promise<void>((resolve) => setTimeout(resolve, 600));
      }
      if (path.length === 0) {
        this.failed = true;
        return;
      }
      const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      try {
        const stat = fileIo.statSync(path);
        const buffer = new ArrayBuffer(stat.size);
        const read = fileIo.readSync(file.fd, buffer);
        const source = image.createImageSource(read === stat.size ? buffer : buffer.slice(0, read));
        this.image = await source.createPixelMap();
      } finally {
        fileIo.closeSync(file);
      }
    } catch {
      this.failed = true;
    }
  }

  aboutToAppear(): void {
    void this.loadPreview();
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.image !== undefined) {
        Image(this.image)
          .width(56)
          .height(56)
          .objectFit(ImageFit.Contain)
      } else if (!this.failed) {
        LoadingProgress().width(18).height(18).color(accentHexFor(this.accentIndex))
      } else {
        Image($r('app.media.ph_magnifying_glass'))
          .width(22)
          .height(22)
          .objectFit(ImageFit.Contain)
          .fillColor($r('sys.color.ohos_id_color_text_secondary'))
      }
    }
    .width(56)
    .height(56)
    .borderRadius(10)
    .backgroundColor($r('sys.color.ohos_id_color_component_normal'))
  }
}
