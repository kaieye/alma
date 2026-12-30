import { image } from '@kit.ImageKit';
import { Logger } from '../platform/Logger';

/**
 * An image whose bytes live behind the paired transport (a file part's
 * `url` is the host's own `/api/gallery/cache/…` or a `http://localhost:…`
 * address, or a `data:` URL), rather than a URL the phone can load directly:
 * the bytes are fetched by the shell's `loadImage` (AlmaApi.imageData) and
 * decoded to a PixelMap for `Image`.
 *
 * Port of `AlmaApi.imageData` + the image-bearing rows on iOS/Android: the
 * phone never assumes it can reach the computer's `localhost`.
 */
@Component
export struct RemoteImage {
  /** The image src (a path, a localhost URL, a data: URL, or a remote URL). */
  @Prop @Watch('sourceChanged') src: string = '';
  /** Fetches the bytes; supplied by the shell (AlmaApi.imageData). */
  loadImage: ((src: string) => Promise<Uint8Array | undefined>) | undefined = undefined;
  /** Opens the full-size picture in the chat viewer. */
  onTap: (() => void) | undefined = undefined;
  /** Called once when the bytes could not be loaded, so a preview can fall back. */
  @State private pixelMap: image.PixelMap | undefined = undefined;
  @State private failed: boolean = false;
  private request: number = 0;

  aboutToAppear(): void {
    this.load();
  }

  aboutToDisappear(): void {
    this.request += 1;
    const picture = this.pixelMap;
    this.pixelMap = undefined;
    if (picture !== undefined) {
      picture.release().catch(() => {});
    }
  }

  sourceChanged(): void {
    const picture = this.pixelMap;
    this.pixelMap = undefined;
    picture?.release().catch(() => {});
    this.failed = false;
    this.load();
  }

  private load(): void {
    const load = this.loadImage;
    const request = ++this.request;
    if (load === undefined || this.src.length === 0) {
      this.failed = true;
      return;
    }
    load(this.src)
      .then((bytes: Uint8Array | undefined) => {
        if (request !== this.request) {
          return;
        }
        if (bytes === undefined || bytes.length === 0) {
          this.failed = true;
          return;
        }
        this.decode(bytes, request).catch(() => {
          if (request === this.request) {
            this.failed = true;
          }
        });
      })
      .catch(() => {
        if (request === this.request) {
          this.failed = true;
        }
      });
  }

  /** A chat row is only a thumbnail; full-size bytes belong to the viewer. */
  private async decode(bytes: Uint8Array, request: number): Promise<void> {
    let source: image.ImageSource | undefined = undefined;
    try {
      const buffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
      source = image.createImageSource(buffer);
      const info = await source.getImageInfo();
      const scale = Math.min(1, 1024 / Math.max(info.size.width, info.size.height));
      const pixelMap = await source.createPixelMap({
        desiredSize: {
          width: Math.max(1, Math.round(info.size.width * scale)),
          height: Math.max(1, Math.round(info.size.height * scale))
        }
      });
      if (request === this.request) {
        this.pixelMap = pixelMap;
        this.failed = false;
      } else {
        await pixelMap.release();
      }
    } catch (e) {
      Logger.warn('could not decode the image');
      if (request === this.request) {
        this.failed = true;
      }
    } finally {
      if (source !== undefined) {
        await source.release().catch(() => {});
      }
    }
  }

  build() {
    if (this.pixelMap !== undefined) {
      Image(this.pixelMap)
        .width('100%')
        .constraintSize({ maxHeight: 240 })
        .objectFit(ImageFit.Contain)
        .borderRadius(8)
        .onClick(() => { this.onTap?.(); })
    } else if (this.failed) {
      Text('Image unavailable')
        .fontSize(11)
        .fontColor('#85858d')
        .width('100%')
        .padding(8)
    } else {
      Row() {
        LoadingProgress()
          .width(18)
          .height(18)
      }
      .width('100%')
      .height(60)
      .justifyContent(FlexAlign.Center)
    }
  }
}
