import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { resourceManager } from '@kit.LocalizationKit';
import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const LOG_TAG = 'DDNetTeeAvatar';
const RAW_SKIN_DIRECTORY = 'engine/data/skins';
const REMOTE_SKIN_BASE = 'https://skins.ddnet.org/skin/';
const DDSTATS_SKIN_BASE = 'https://skins.ddstats.tw/';
const REMOTE_SKIN_LIMIT = 2 * 1024 * 1024;
const REMOTE_CACHE_LIMIT = 24;
const TEE_CANVAS_SIZE = 64;
const TEE_ORIGIN_X = 32;
const TEE_ORIGIN_Y = 37.865;
const FORBIDDEN_SKIN_CHARACTERS = '\\/:*?"<>|';

const remoteSkinCache: Map<string, ArrayBuffer> = new Map<string, ArrayBuffer>();

interface SkinSourceData {
  path: string;
  buffer: ArrayBuffer;
}

function sanitizeSkinName(value: string): string {
  let result = '';
  let previousSpace = false;
  for (const character of value.trim()) {
    const code = character.charCodeAt(0);
    if (FORBIDDEN_SKIN_CHARACTERS.includes(character) || code < 0x20 || code === 0x7f) {
      continue;
    }
    if (/\s/.test(character)) {
      if (result.length > 0 && !previousSpace) {
        result += ' ';
        previousSpace = true;
      }
      continue;
    }
    result += character;
    previousSpace = false;
    if (result.length >= 64) {
      break;
    }
  }
  const trimmed = result.trim();
  return trimmed.length > 0 ? trimmed : 'default';
}

function readSandboxSkin(directory: string, name: string): SkinSourceData | undefined {
  const path = `${directory}/${name}.png`;
  try {
    if (!fileIo.accessSync(path)) {
      return undefined;
    }
    const stat = fileIo.statSync(path);
    if (!stat.isFile() || stat.size <= 0) {
      return undefined;
    }
    const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
    try {
      const buffer = new ArrayBuffer(stat.size);
      const read = fileIo.readSync(file.fd, buffer);
      if (read <= 0) {
        return undefined;
      }
      return { path, buffer: read === stat.size ? buffer : buffer.slice(0, read) };
    } finally {
      fileIo.closeSync(file);
    }
  } catch {
    return undefined;
  }
}

function readRawSkin(resources: resourceManager.ResourceManager, name: string): SkinSourceData | undefined {
  const path = `${RAW_SKIN_DIRECTORY}/${name}.png`;
  try {
    const content = resources.getRawFileContentSync(path);
    return { path, buffer: content.buffer as ArrayBuffer };
  } catch {
    return undefined;
  }
}

async function readRemoteSkin(name: string, baseUrl: string = REMOTE_SKIN_BASE): Promise<SkinSourceData | undefined> {
  const cacheKey = `${baseUrl}|${name}`;
  const cached = remoteSkinCache.get(cacheKey);
  if (cached) {
    return { path: `remote:${cacheKey}`, buffer: cached };
  }
  const client = http.createHttp();
  try {
    const response = await client.request(`${baseUrl}${encodeURIComponent(name)}.png`, {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      connectTimeout: 5000,
      readTimeout: 8000
    });
    if (response.responseCode !== 200) {
      return undefined;
    }
    const buffer = response.result as ArrayBuffer;
    if (!buffer || buffer.byteLength === 0 || buffer.byteLength > REMOTE_SKIN_LIMIT) {
      return undefined;
    }
    if (remoteSkinCache.size >= REMOTE_CACHE_LIMIT) {
      remoteSkinCache.clear();
    }
    remoteSkinCache.set(cacheKey, buffer);
    return { path: `remote:${cacheKey}`, buffer };
  } catch {
    return undefined;
  } finally {
    client.destroy();
  }
}

async function skinCandidates(context: common.UIAbilityContext, name: string, offlineProfile: boolean = false): Promise<SkinSourceData[]> {
  const directory = `${context.filesDir}/engine/data/skins`;
  const candidates: SkinSourceData[] = [];
  const sandboxSkin = readSandboxSkin(directory, name);
  if (sandboxSkin) {
    candidates.push(sandboxSkin);
  }
  const rawSkin = readRawSkin(context.resourceManager, name);
  if (rawSkin) {
    candidates.push(rawSkin);
  }
  if (name !== 'default') {
    if (offlineProfile) {
      const ddstatsSkin = await readRemoteSkin(name, DDSTATS_SKIN_BASE);
      if (ddstatsSkin) {
        candidates.push(ddstatsSkin);
      }
    }
    const remoteSkin = await readRemoteSkin(name, REMOTE_SKIN_BASE);
    if (remoteSkin) {
      candidates.push(remoteSkin);
    }
    const sandboxDefault = readSandboxSkin(directory, 'default');
    if (sandboxDefault) {
      candidates.push(sandboxDefault);
    }
    const rawDefault = readRawSkin(context.resourceManager, 'default');
    if (rawDefault) {
      candidates.push(rawDefault);
    }
  }
  return candidates;
}

async function tintAtlas(source: image.PixelMap, colorBody: number, colorFeet: number): Promise<image.PixelMap> {
  try {
    const info = await source.getImageInfo();
    const width = info.size.width;
    const height = info.size.height;
    if (width !== 256 || height !== 128 || info.pixelFormat !== image.PixelMapFormat.RGBA_8888) {
      return source;
    }
    const buffer = new ArrayBuffer(source.getPixelBytesNumber());
    await source.readPixelsToBuffer(buffer);
    const bytes = new Uint8Array(buffer);
    const bodyRed = colorBody >= 0 ? (colorBody >> 16) & 0xff : 255;
    const bodyGreen = colorBody >= 0 ? (colorBody >> 8) & 0xff : 255;
    const bodyBlue = colorBody >= 0 ? colorBody & 0xff : 255;
    const feetRed = colorFeet >= 0 ? (colorFeet >> 16) & 0xff : 255;
    const feetGreen = colorFeet >= 0 ? (colorFeet >> 8) & 0xff : 255;
    const feetBlue = colorFeet >= 0 ? colorFeet & 0xff : 255;
    for (let y = 0; y < height; y++) {
      for (let x = 0; x < width; x++) {
        let red = 255;
        let green = 255;
        let blue = 255;
        if (x < 192 && y < 96) {
          red = bodyRed;
          green = bodyGreen;
          blue = bodyBlue;
        } else if (x >= 192 && y >= 32 && y < 96) {
          red = feetRed;
          green = feetGreen;
          blue = feetBlue;
        } else if (x >= 64 && x < 96 && y >= 96) {
          red = bodyRed;
          green = bodyGreen;
          blue = bodyBlue;
        } else {
          continue;
        }
        const offset = (y * width + x) * 4;
        if (bytes[offset + 3] === 0) {
          continue;
        }
        const gray = 0.299 * bytes[offset] + 0.587 * bytes[offset + 1] + 0.114 * bytes[offset + 2];
        bytes[offset] = Math.round(gray * red / 255);
        bytes[offset + 1] = Math.round(gray * green / 255);
        bytes[offset + 2] = Math.round(gray * blue / 255);
      }
    }
    const tinted = await image.createPixelMap(buffer, {
      size: { width, height },
      pixelFormat: image.PixelMapFormat.RGBA_8888,
      alphaType: info.alphaType
    });
    await source.release();
    return tinted;
  } catch {
    return source;
  }
}

@Component
struct TeeSkinCanvas {
  pixelMap: image.PixelMap | null = null;
  sizeVp: number = 46;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private context: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);

  private drawPart(context: CanvasRenderingContext2D, pixelMap: image.PixelMap, centerX: number,
    centerY: number, width: number, height: number, sourceX: number, sourceY: number,
    sourceWidth: number, sourceHeight: number, flipX: boolean, scale: number): void {
    const left = (TEE_ORIGIN_X + centerX - width / 2) * scale;
    const top = (TEE_ORIGIN_Y + centerY - height / 2) * scale;
    const drawWidth = width * scale;
    const drawHeight = height * scale;
    if (flipX) {
      context.save();
      context.translate(left + drawWidth, top);
      context.scale(-1, 1);
      context.drawImage(pixelMap, sourceX, sourceY, sourceWidth, sourceHeight, 0, 0, drawWidth, drawHeight);
      context.restore();
      return;
    }
    context.drawImage(pixelMap, sourceX, sourceY, sourceWidth, sourceHeight,
      left, top, drawWidth, drawHeight);
  }

  private draw(): void {
    const pixelMap = this.pixelMap;
    if (!pixelMap) {
      return;
    }
    const scale = this.sizeVp / TEE_CANVAS_SIZE;
    this.context.clearRect(0, 0, this.sizeVp, this.sizeVp);
    this.context.imageSmoothingEnabled = true;

    this.drawPart(this.context, pixelMap, -7, 10, 64, 32, 192, 64, 64, 32, false, scale);
    this.drawPart(this.context, pixelMap, 0, -4, 64, 64, 96, 0, 96, 96, false, scale);
    this.drawPart(this.context, pixelMap, 7, 10, 64, 32, 192, 64, 64, 32, false, scale);

    this.drawPart(this.context, pixelMap, -7, 10, 64, 32, 192, 32, 64, 32, false, scale);
    this.drawPart(this.context, pixelMap, 0, -4, 64, 64, 0, 0, 96, 96, false, scale);
    this.drawPart(this.context, pixelMap, 3.84, -7.2, 25.6, 25.6, 64, 96, 32, 32, false, scale);
    this.drawPart(this.context, pixelMap, 12.16, -7.2, 25.6, 25.6, 64, 96, 32, 32, true, scale);
    this.drawPart(this.context, pixelMap, 7, 10, 64, 32, 192, 32, 64, 32, false, scale);
  }

  build() {
    Canvas(this.context)
      .width(this.sizeVp)
      .height(this.sizeVp)
      .onReady(() => {
        this.draw();
      });
  }
}

@Component
export struct TeeAvatar {
  @Prop @Watch('onSkinNameChanged') skinName: string = 'default';
  @Prop @Watch('onSkinNameChanged') colorBody: number = -1;
  @Prop @Watch('onSkinNameChanged') colorFeet: number = -1;
  @Prop sizeVp: number = 46;
  @Prop @Watch('onSkinNameChanged') offlineProfile: boolean = false;

  @State private ready: boolean = false;
  private skinImage: image.PixelMap | null = null;
  private active: boolean = true;
  private loadGeneration: number = 0;

  aboutToAppear(): void {
    this.active = true;
    void this.loadSkin();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.loadGeneration++;
    this.releaseLoadedSkin();
  }

  private onSkinNameChanged(): void {
    if (!this.active) {
      return;
    }
    this.loadGeneration++;
    this.releaseLoadedSkin();
    void this.loadSkin();
  }

  private releaseLoadedSkin(): void {
    const pixelMap = this.skinImage;
    this.skinImage = null;
    this.ready = false;
    if (pixelMap) {
      void pixelMap.release().catch(() => {
      });
    }
  }

  // 1.0 draws the original 0.6 atlas. colorBody/colorFeet stay in the API for server
  // data, but no grayscale/modulate tinting is applied yet.
  private async loadSkin(): Promise<void> {
    const generation = ++this.loadGeneration;
    const hostContext = this.getUIContext().getHostContext();
    if (!hostContext) {
      return;
    }
    const context = hostContext as common.UIAbilityContext;
    const name = sanitizeSkinName(this.skinName);
    const candidates = await skinCandidates(context, name, this.offlineProfile);
    if (generation !== this.loadGeneration || !this.active) {
      return;
    }
    for (const candidate of candidates) {
      let source: image.ImageSource | undefined;
      try {
        source = image.createImageSource(candidate.buffer);
        if (!source) {
          continue;
        }
        let pixelMap = await source.createPixelMap({
          desiredPixelFormat: image.PixelMapFormat.RGBA_8888
        });
        if (generation !== this.loadGeneration || !this.active) {
          void pixelMap.release().catch(() => {
          });
          return;
        }
        if (this.colorBody >= 0 || this.colorFeet >= 0) {
          pixelMap = await tintAtlas(pixelMap, this.colorBody, this.colorFeet);
        }
        if (generation !== this.loadGeneration || !this.active) {
          void pixelMap.release().catch(() => {
          });
          return;
        }
        this.skinImage = pixelMap;
        this.ready = true;
        return;
      } catch {
        hilog.warn(0, LOG_TAG, 'Could not decode skin from %{public}s', candidate.path);
      } finally {
        if (source) {
          try {
            await source.release();
          } catch {
          }
        }
      }
    }
  }

  private avatarSize(): number {
    return this.sizeVp > 0 ? this.sizeVp : 46;
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.ready) {
        TeeSkinCanvas({ pixelMap: this.skinImage, sizeVp: this.avatarSize() })
      } else {
        Column()
          .width(this.avatarSize() * 0.78)
          .height(this.avatarSize() * 0.78)
          .borderRadius(this.avatarSize() * 0.39)
          .backgroundColor($r('sys.color.ohos_id_color_foreground_contrary'))
        Column()
          .width(this.avatarSize() * 0.28)
          .height(this.avatarSize() * 0.28)
          .borderRadius(this.avatarSize() * 0.14)
          .backgroundColor($r('sys.color.ohos_id_color_text_secondary'))
          .opacity(0.65)
      }
    }
    .width(this.avatarSize())
    .height(this.avatarSize())
  }
}
