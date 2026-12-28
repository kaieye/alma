import { image } from '@kit.ImageKit';
import { BotsClient } from '../../core/networking/BotsClient';
import { AvatarStyle, BotAvatarSpec } from '../../core/personal/PersonalModels';
import { Logger } from '../../platform/Logger';

/**
 * One bot's avatar: the bot's own picture when its token carries a picture id
 * (`f:<shape>:<expr>:<id>`), fetched through the paired transport the same
 * way `design/RemoteImage.ets` + `AlmaApi.imageData` fetch `/api/*` bytes and
 * decoded to a PixelMap; otherwise the name's initial (or a custom emoji) on
 * the bot's tint. Port of iOS `BotAvatarCircle` / `BotPictureCircle` and
 * Android `BotAvatarCircle` / `BotPictureCircle`, reduced to what the personal
 * screens draw (no live face animation).
 */
@Component
export struct BotAvatarView {
  @Prop @Watch('onAvatarChanged') avatar: string = '';
  name: string = '';
  color: string = '';
  diameter: number = 38;
  dark: boolean = false;
  /** The paired client whose transport fetches the picture bytes. */
  client: BotsClient | undefined = undefined;
  /** What the letter / emoji falls back to when no tint is set. */
  fallbackBg: string = '';
  /** The theme's ink, used when no tint is set or the letter contrasts better. */
  ink: string = '';
  secondaryInk: string = '';

  @State private pixelMap: image.PixelMap | undefined = undefined;
  @State private pictureFailed: boolean = false;
  private loadedKey: string = '';
  private generation: number = 0;

  aboutToAppear(): void {
    this.load();
  }

  aboutToDisappear(): void {
    this.generation += 1;
    const picture = this.pixelMap;
    this.pixelMap = undefined;
    if (picture !== undefined) {
      picture.release().catch(() => {});
    }
  }

  /** A new token (shape change, picked picture): frees the old bitmap and refetches. */
  private onAvatarChanged(): void {
    const old = this.pixelMap;
    this.pixelMap = undefined;
    if (old !== undefined) {
      old.release().catch(() => {});
    }
    this.loadedKey = '';
    this.load();
  }

  /** Loads the picture the token names, once per picture id. */
  private load(): void {
    const spec = BotAvatarSpec.resolve(this.avatar, this.name);
    const key = `${spec.picture}`;
    if (key === this.loadedKey) {
      return;
    }
    this.loadedKey = key;
    this.pictureFailed = false;
    if (spec.picture.length === 0 || this.client === undefined) {
      return;
    }
    const request = ++this.generation;
    this.client.pictureBytes(this.avatar)
      .then((bytes: Uint8Array | undefined) => {
        if (request !== this.generation) {
          return;
        }
        if (bytes === undefined || bytes.length === 0) {
          this.pictureFailed = true;
          return;
        }
        this.decode(bytes, request);
      })
      .catch(() => {
        if (request === this.generation) {
          this.pictureFailed = true;
        }
      });
  }

  private decode(bytes: Uint8Array, request: number): void {
    let source: image.ImageSource | undefined = undefined;
    try {
      const buffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
      source = image.createImageSource(buffer);
      source.createPixelMap()
        .then((pixelMap: image.PixelMap) => {
          if (request !== this.generation) {
            pixelMap.release().catch(() => {});
            return;
          }
          const old = this.pixelMap;
          this.pixelMap = pixelMap;
          old?.release().catch(() => {});
          this.pictureFailed = false;
        })
        .catch(() => {
          if (request === this.generation) {
            this.pictureFailed = true;
          }
        });
    } catch (e) {
      Logger.warn('could not decode the bot picture');
      if (request === this.generation) {
        this.pictureFailed = true;
      }
    }
  }

  build() {
    if (this.pixelMap !== undefined) {
      Image(this.pixelMap)
        .width(this.diameter)
        .height(this.diameter)
        .borderRadius(this.diameter / 2)
        .objectFit(ImageFit.Cover)
        .clip(true)
    } else {
      this.letter()
    }
  }

  @Builder
  private letter() {
    Text(AvatarStyle.label(this.avatar, this.name))
      .fontSize(this.diameter > 40 ? 24 : Math.max(12, Math.round(this.diameter * 0.45)))
      .fontWeight(FontWeight.Medium)
      .fontColor(this.avatarInk(this.color))
      .textAlign(TextAlign.Center)
      .width(this.diameter)
      .height(this.diameter)
      .borderRadius(this.diameter / 2)
      .backgroundColor(this.color.length > 0 ? this.color : (this.fallbackBg.length > 0 ? this.fallbackBg : (this.dark ? '#393940' : '#e8e8ec')))
      // A deeply tinted avatar needs a rim or it melts into a dark page, as
      // iOS strokes a dark face (BotAvatar.swift:305).
      .border({
        width: AvatarStyle.luminance(this.color) >= 0 && AvatarStyle.luminance(this.color) < 0.22 ? 1 : 0,
        color: this.dark ? '#faf9f657' : 'transparent'
      })
  }

  /**
   * The letter's colour on an avatar: whichever ink the tint contrasts with
   * more, the same choice iOS makes (`BotAvatar.swift:309`).
   */
  private avatarInk(color: string): string {
    const lum = AvatarStyle.luminance(color);
    if (lum < 0) {
      return this.ink.length > 0 ? this.ink : (this.dark ? '#ededf1' : '#1c1c21');
    }
    const ratioTo = (other: number): number => {
      const a = Math.max(lum, other);
      const b = Math.min(lum, other);
      return (a + 0.05) / (b + 0.05);
    };
    return ratioTo(0.975) >= ratioTo(0.012) ? '#faf9f6' : '#1f1f23';
  }
}
