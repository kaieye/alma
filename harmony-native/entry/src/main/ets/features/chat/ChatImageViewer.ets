import { common } from '@kit.AbilityKit';
import { resourceText } from '../../design/SafeText';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { Logger } from '../../platform/Logger';
import { WorkspaceExportFile, WorkspaceFileTransfer } from '../../core/workspace/WorkspaceFileTransfer';
import { IconButton } from '../../design/Controls';
import { Tokens } from '../../design/Tokens';
import { ImageAnnotationResult } from '../../core/chat/ImageAnnotation';
import { ChatImageAnnotateView } from './ChatImageAnnotateView';

/** Full-screen image viewer with a one-page decode window and original bytes for export. */
@Component
export struct ChatImageViewer {
  @Prop urls: string[] = [];
  @Prop selectedIndex: number = 0;
  @Prop dark: boolean = true;
  @Prop zh: boolean = false;
  loadImage: ((src: string) => Promise<Uint8Array | undefined>) | undefined = undefined;
  onClose: (() => void) | undefined = undefined;
  onAnnotate: ((result: ImageAnnotationResult) => Promise<void>) | undefined = undefined;

  @State private index: number = 0;
  @State private picture: image.PixelMap | undefined = undefined;
  @State private loading: boolean = false;
  @State private error: string = '';
  @State private zoom: number = 1;
  @State private shiftX: number = 0;
  @State private shiftY: number = 0;
  @State private chromeShown: boolean = true;
  @State private saved: boolean = false;
  @State private annotating: boolean = false;
  @State private animatedUrl: string = '';
  private animatedPath: string = '';
  @State private currentWidth: number = 0;
  @State private currentHeight: number = 0;
  private request: number = 0;
  private pageWidth: number = 0;
  private pageHeight: number = 0;
  private pinchStart: number = 1;
  private dragStartX: number = 0;
  private dragStartY: number = 0;
  private currentBytes: Uint8Array | undefined = undefined;

  private label(resource: Resource, fallback: string): string {
    return resourceText(this.getUIContext().getHostContext()?.resourceManager, resource, fallback);
  }

  aboutToAppear(): void {
    this.index = Math.max(0, Math.min(this.urls.length - 1, this.selectedIndex));
    if (this.pageWidth > 0 && this.pageHeight > 0) {
      this.loadCurrent();
    }
  }

  aboutToDisappear(): void {
    this.request += 1;
    this.releasePicture();
    this.currentBytes = undefined;
    this.releaseAnimatedFile();
  }

  private source(): string {
    return this.urls[this.index] ?? '';
  }

  private releasePicture(): void {
    const old = this.picture;
    this.picture = undefined;
    if (old !== undefined) {
      old.release().catch(() => {});
    }
  }

  private releaseAnimatedFile(): void {
    const path = this.animatedPath;
    this.animatedPath = '';
    this.animatedUrl = '';
    if (path.length > 0) {
      try {
        fileIo.unlinkSync(path);
      } catch (_e) {}
    }
  }

  private async loadCurrent(): Promise<void> {
    const load = this.loadImage;
    const sourceUrl = this.source();
    const request = ++this.request;
    this.releasePicture();
    this.currentBytes = undefined;
    this.releaseAnimatedFile();
    this.currentWidth = 0;
    this.currentHeight = 0;
    this.annotating = false;
    this.loading = true;
    this.error = '';
    this.zoom = 1;
    this.shiftX = 0;
    this.shiftY = 0;
    if (load === undefined || sourceUrl.length === 0) {
      this.loading = false;
      this.error = this.label($r('app.string.chat_image_load_failed'), 'Could not load this image.');
      return;
    }
    if (this.pageWidth <= 0 || this.pageHeight <= 0) {
      this.loading = false;
      return;
    }
    let imageSource: image.ImageSource | undefined = undefined;
    try {
      const bytes = await load(sourceUrl);
      if (request !== this.request) {
        return;
      }
      if (bytes === undefined || bytes.length === 0) {
        throw new Error(this.label($r('app.string.chat_image_load_failed'), 'Could not load this image.'));
      }
      this.currentBytes = bytes;
      imageSource = image.createImageSource(bytes.buffer.slice(bytes.byteOffset,
        bytes.byteOffset + bytes.byteLength) as ArrayBuffer);
      const info = await imageSource.getImageInfo();
      if (request !== this.request) return;
      this.currentWidth = info.size.width;
      this.currentHeight = info.size.height;
      const animatedType = this.animatedMediaType(bytes);
      if (animatedType.length > 0 && info.size.width * info.size.height <= 4 * 1024 * 1024) {
        const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
        if (context !== undefined) {
          try {
            // API 24 animates local GIF/WebP files, but image/* data URIs require API 26.
            // Keep the original bytes in the sandbox and give Image their file URI.
            const path = WorkspaceFileTransfer.cacheFile(context, this.filename(), bytes);
            this.animatedPath = path;
            this.animatedUrl = fileUri.getUriFromPath(path);
          } catch (e) {
            Logger.warn(`chat animated image cache failed: ${JSON.stringify(e)}`);
          }
        }
      }
      const box = Math.max(1, Math.max(this.pageWidth, this.pageHeight) * 3);
      const scale = Math.min(1, Math.min(4096, box) / Math.max(info.size.width, info.size.height));
      const map = await imageSource.createPixelMap({
        desiredSize: {
          width: Math.max(1, Math.round(info.size.width * scale)),
          height: Math.max(1, Math.round(info.size.height * scale))
        }
      });
      if (request === this.request) {
        this.picture = map;
      } else {
        await map.release();
      }
    } catch (e) {
      Logger.warn(`chat image viewer failed: ${JSON.stringify(e)}`);
      if (request === this.request) {
        const failure = e as Error;
        this.error = failure.message || this.label($r('app.string.chat_image_load_failed'), 'Could not load this image.');
      }
    } finally {
      if (imageSource !== undefined) {
        await imageSource.release().catch(() => {});
      }
      if (request === this.request) {
        this.loading = false;
      }
    }
  }

  private turn(direction: number): void {
    const next = this.index + direction;
    if (next < 0 || next >= this.urls.length) {
      this.shiftX = 0;
      return;
    }
    this.index = next;
    this.loadCurrent();
  }

  private async save(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    const bytes = this.currentBytes;
    if (context === undefined || bytes === undefined) {
      return;
    }
    try {
      const name = this.filename();
      const saved = await WorkspaceFileTransfer.save(context, [new WorkspaceExportFile(name, bytes)]);
      if (saved) {
        this.saved = true;
        setTimeout(() => { this.saved = false; }, 1600);
      }
    } catch (e) {
      Logger.warn(`chat image save failed: ${JSON.stringify(e)}`);
      this.error = this.label($r('app.string.chat_image_save_failed'), 'Could not save this image.');
    }
  }

  private async share(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    const bytes = this.currentBytes;
    if (context === undefined || bytes === undefined) {
      return;
    }
    try {
      await WorkspaceFileTransfer.share(context, [new WorkspaceExportFile(this.filename(), bytes)]);
    } catch (e) {
      Logger.warn(`chat image share failed: ${JSON.stringify(e)}`);
      this.error = this.label($r('app.string.chat_image_share_failed'), 'Could not share this image.');
    }
  }

  private filename(): string {
    const raw = this.source().split('?')[0];
    const path = raw.substring(raw.lastIndexOf('/') + 1);
    if (path.length > 0) {
      try {
        const decoded = decodeURIComponent(path);
        if (decoded.indexOf('.') >= 0) return decoded;
      } catch (_e) {}
    }
    return 'image.jpg';
  }

  private animatedMediaType(bytes: Uint8Array): string {
    if (bytes.length >= 6 && bytes[0] === 0x47 && bytes[1] === 0x49 &&
      bytes[2] === 0x46 && bytes[3] === 0x38) return 'image/gif';
    if (bytes.length >= 21 && bytes[0] === 0x52 && bytes[1] === 0x49 && bytes[2] === 0x46 && bytes[3] === 0x46 &&
      bytes[8] === 0x57 && bytes[9] === 0x45 && bytes[10] === 0x42 && bytes[11] === 0x50 &&
      bytes[12] === 0x56 && bytes[13] === 0x50 && bytes[14] === 0x38 && bytes[15] === 0x58 &&
      (bytes[20] & 0x02) !== 0) return 'image/webp';
    // Harmony's Image component does not animate APNG; keep its decoded still frame.
    return '';
  }

  private pinchStartAt(event: GestureEvent): void {
    this.pinchStart = this.zoom;
  }

  private pinchUpdate(event: GestureEvent): void {
    this.zoom = Math.max(1, Math.min(5, this.pinchStart * Number(event.scale)));
    if (this.zoom === 1) {
      this.shiftX = 0;
      this.shiftY = 0;
    }
  }

  private dragStart(event: GestureEvent): void {
    this.dragStartX = this.shiftX;
    this.dragStartY = this.shiftY;
  }

  private dragUpdate(event: GestureEvent): void {
    const dx = Number(event.offsetX);
    const dy = Number(event.offsetY);
    if (this.zoom > 1) {
      this.shiftX = this.dragStartX + dx;
      this.shiftY = this.dragStartY + dy;
    } else {
      this.shiftX = dx;
    }
  }

  private dragEnd(event: GestureEvent): void {
    if (this.zoom > 1) {
      return;
    }
    const dx = Number(event.offsetX);
    if (Math.abs(dx) >= Math.max(72, this.pageWidth * 0.22)) {
      this.turn(dx < 0 ? 1 : -1);
    } else {
      this.shiftX = 0;
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column() {
        if (this.animatedUrl.length > 0) {
          Image(this.animatedUrl)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Contain)
            .scale({ x: this.zoom, y: this.zoom, centerX: 0, centerY: 0 })
            .translate({ x: this.shiftX, y: this.shiftY })
            .gesture(GestureGroup(GestureMode.Parallel,
              PinchGesture({ fingers: 2 })
                .onActionStart((event: GestureEvent) => { this.pinchStartAt(event); })
                .onActionUpdate((event: GestureEvent) => { this.pinchUpdate(event); }),
              PanGesture({ fingers: 1 })
                .onActionStart((event: GestureEvent) => { this.dragStart(event); })
                .onActionUpdate((event: GestureEvent) => { this.dragUpdate(event); })
                .onActionEnd((event: GestureEvent) => { this.dragEnd(event); })
                .onActionCancel(() => { this.shiftX = 0; })
            ))
            .onClick(() => { this.chromeShown = !this.chromeShown; })
        } else if (this.picture !== undefined) {
          Image(this.picture)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Contain)
            .scale({ x: this.zoom, y: this.zoom, centerX: 0, centerY: 0 })
            .translate({ x: this.shiftX, y: this.shiftY })
            .gesture(GestureGroup(GestureMode.Parallel,
              PinchGesture({ fingers: 2 })
                .onActionStart((event: GestureEvent) => { this.pinchStartAt(event); })
                .onActionUpdate((event: GestureEvent) => { this.pinchUpdate(event); }),
              PanGesture({ fingers: 1 })
                .onActionStart((event: GestureEvent) => { this.dragStart(event); })
                .onActionUpdate((event: GestureEvent) => { this.dragUpdate(event); })
                .onActionEnd((event: GestureEvent) => { this.dragEnd(event); })
                .onActionCancel(() => { this.shiftX = 0; })
            ))
            .onClick(() => { this.chromeShown = !this.chromeShown; })
        } else if (this.loading) {
          LoadingProgress().width(32).height(32)
        } else {
          Text(this.error.length > 0 ? this.error : this.label($r('app.string.chat_image_unavailable'), 'Image unavailable'))
            .fontSize(Tokens.textBody)
            .fontColor('#ffffff')
            .textAlign(TextAlign.Center)
        }
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      if (this.chromeShown) {
        Column() {
          Row({ space: Tokens.spaceSm }) {
            IconButton({ icon: $r('sys.symbol.xmark'), immersive: true, label: this.label($r('app.string.chat_image_close'), 'Close image'), dark: true,
              onTap: () => { this.onClose?.(); } })
            Blank()
            if (this.onAnnotate !== undefined) {
              IconButton({ icon: $r('sys.symbol.square_and_pencil'),
                immersive: true,
                label: this.label($r('app.string.chat_image_annotate'), 'Annotate image'), dark: true,
                interactive: this.currentBytes !== undefined && !this.annotating,
                onTap: () => { this.annotating = true; } })
            }
            IconButton({ icon: $r('sys.symbol.square_and_pencil'), immersive: true, label: this.label($r('app.string.chat_image_share'), 'Share image'), dark: true,
              interactive: this.currentBytes !== undefined, onTap: () => { this.share(); } })
            IconButton({ icon: this.saved ? $r('sys.symbol.checkmark') : $r('sys.symbol.arrow_down_to_line'),
              immersive: true,
              label: this.label($r('app.string.chat_image_save'), 'Save image'), dark: true,
              interactive: this.currentBytes !== undefined, onTap: () => { this.save(); } })
          }
          .width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm })
          Blank().layoutWeight(1)
          if (this.urls.length > 1) {
            Text(`${this.index + 1} / ${this.urls.length}`)
              .fontSize(Tokens.textCaption)
              .fontColor('#ffffff')
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(18)
              .backgroundColor('#88232327')
              .margin({ bottom: Tokens.spaceLg })
          }
        }
        .width('100%')
        .height('100%')
        .hitTestBehavior(HitTestMode.Transparent)
      }
      if (this.annotating && this.picture !== undefined && this.currentBytes !== undefined) {
        ChatImageAnnotateView({
          picture: this.picture,
          imageBytes: this.currentBytes,
          imageWidth: this.currentWidth,
          imageHeight: this.currentHeight,
          onCancel: () => { this.annotating = false; },
          onApply: async (result: ImageAnnotationResult) => {
            if (this.onAnnotate !== undefined) await this.onAnnotate(result);
            this.annotating = false;
          }
        }).width('100%').height('100%')
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Black)
    .onAreaChange((_before: Area, after: Area) => {
      const width = Number(after.width);
      const height = Number(after.height);
      if (width !== this.pageWidth || height !== this.pageHeight) {
        this.pageWidth = width;
        this.pageHeight = height;
        if (width > 0 && height > 0 && this.picture === undefined && !this.loading) {
          this.loadCurrent();
        }
      }
    })
  }
}
