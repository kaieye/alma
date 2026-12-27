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
  @Prop src: string = '';
  /** Fetches the bytes; supplied by the shell (AlmaApi.imageData). */
  loadImage: ((src: string) => Promise<Uint8Array | undefined>) | undefined = undefined;
  /** Called once when the bytes could not be loaded, so a preview can fall back. */
  @State private pixelMap: image.PixelMap | undefined = undefined;
  @State private failed: boolean = false;

  aboutToAppear(): void {
    this.load();
  }

  private load(): void {
    const load = this.loadImage;
    if (load === undefined || this.src.length === 0) {
      this.failed = true;
      return;
    }
    load(this.src)
      .then((bytes: Uint8Array | undefined) => {
        if (bytes === undefined || bytes.length === 0) {
          this.failed = true;
          return;
        }
        this.decode(bytes);
      })
      .catch(() => {
        this.failed = true;
      });
  }

  private decode(bytes: Uint8Array): void {
    try {
      const source = image.createImageSource(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer);
      source.createPixelMap()
        .then((pixelMap: image.PixelMap) => {
          this.pixelMap = pixelMap;
          this.failed = false;
        })
        .catch(() => {
          this.failed = true;
        });
    } catch (e) {
      Logger.warn('could not decode the image');
      this.failed = true;
    }
  }

  build() {
    if (this.pixelMap !== undefined) {
      Image(this.pixelMap)
        .width('100%')
        .constraintSize({ maxHeight: 240 })
        .objectFit(ImageFit.Contain)
        .borderRadius(8)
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
