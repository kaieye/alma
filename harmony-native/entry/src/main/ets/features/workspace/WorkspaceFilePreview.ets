import { image } from '@kit.ImageKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { WorkspaceFileContent, WorkspaceFilePath } from '../../core/workspace/WorkspaceFiles';
import { Palette, Tokens } from '../../design/Tokens';

/** A pushed file page from the project tree, matching the mobile Artifacts preview. */
@Component
export struct WorkspaceFilePreview {
  path: string = '';
  @Prop @Watch('refresh') revision: number = 0;
  readText: ((path: string) => Promise<WorkspaceFileContent>) | undefined = undefined;
  readBytes: ((path: string) => Promise<Uint8Array>) | undefined = undefined;
  startPreview: ((path: string) => Promise<string>) | undefined = undefined;
  onBack: (() => void) | undefined = undefined;
  onOpenBrowser: ((address: string) => void) | undefined = undefined;

  @State private imagePreview: image.PixelMap | undefined = undefined;
  @State private textPreview: WorkspaceFileContent | undefined = undefined;
  @State private loading: boolean = false;
  @State private error: string = '';
  @State private copyLabel: string = 'Copy contents';
  @State private openingBrowser: boolean = false;
  private request: number = 0;
  private browserRequest: number = 0;
  private previewRefresh: number = -1;

  aboutToAppear(): void {
    this.load();
  }

  aboutToDisappear(): void {
    this.request += 1;
    this.browserRequest += 1;
    if (this.previewRefresh !== -1) {
      clearTimeout(this.previewRefresh);
      this.previewRefresh = -1;
    }
    const picture = this.imagePreview;
    this.imagePreview = undefined;
    this.textPreview = undefined;
    if (picture !== undefined) {
      picture.release().catch(() => {});
    }
  }

  refresh(): void {
    if (this.previewRefresh === -1) {
      this.previewRefresh = setTimeout(() => {
        this.previewRefresh = -1;
        this.load(true);
      }, 250);
    }
  }

  private async load(quiet: boolean = false): Promise<void> {
    const readText = this.readText;
    const readBytes = this.readBytes;
    if (readText === undefined || readBytes === undefined) {
      this.error = 'Not connected to your computer.';
      return;
    }
    const request = ++this.request;
    const kind = WorkspaceFilePath.kind(WorkspaceFilePath.basename(this.path));
    if (kind === 'binary') {
      return;
    }
    this.loading = !quiet;
    this.error = '';
    try {
      if (kind === 'image') {
        const bytes = await readBytes(this.path);
        if (request !== this.request) {
          return;
        }
        const picture = await this.decodeImage(bytes);
        if (request === this.request) {
          const old = this.imagePreview;
          this.imagePreview = picture;
          old?.release().catch(() => {});
        } else {
          await picture.release();
        }
      } else {
        const preview = await readText(this.path);
        if (request === this.request) {
          this.textPreview = preview.content.includes('\u0000') ? undefined : preview;
        }
      }
    } catch (e) {
      if (request === this.request && (!quiet || (this.imagePreview === undefined && this.textPreview === undefined))) {
        const error = e as Error;
        this.error = error.message || 'Could not read this file.';
      }
    } finally {
      if (request === this.request) {
        this.loading = false;
      }
    }
  }

  private async decodeImage(bytes: Uint8Array): Promise<image.PixelMap> {
    const buffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
    let source: image.ImageSource | undefined = undefined;
    try {
      source = image.createImageSource(buffer);
      const info = await source.getImageInfo();
      const scale = Math.min(1, 2048 / Math.max(info.size.width, info.size.height));
      const options: image.DecodingOptions = {
        desiredSize: {
          width: Math.max(1, Math.round(info.size.width * scale)),
          height: Math.max(1, Math.round(info.size.height * scale))
        }
      };
      return await source.createPixelMap(options);
    } catch (e) {
      throw new Error('Not a readable image.');
    } finally {
      if (source !== undefined) {
        await source.release().catch(() => {});
      }
    }
  }

  private async openInBrowser(): Promise<void> {
    const start = this.startPreview;
    if (start === undefined || this.openingBrowser) {
      return;
    }
    const request = ++this.browserRequest;
    this.openingBrowser = true;
    try {
      const address = await start(this.path);
      if (request === this.browserRequest) {
        this.onOpenBrowser?.(address);
      }
    } catch (error) {
      if (request === this.browserRequest) {
        this.error = (error as Error).message;
      }
    } finally {
      if (request === this.browserRequest) {
        this.openingBrowser = false;
      }
    }
  }

  private async copyContents(): Promise<void> {
    const preview = this.textPreview;
    if (preview === undefined || preview.tooLarge) {
      return;
    }
    const request = this.request;
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, preview.content);
      await pasteboard.getSystemPasteboard().setData(data);
      if (request === this.request) {
        this.copyLabel = 'Copied';
      }
    } catch (e) {
      if (request === this.request) {
        this.copyLabel = 'Could not copy';
      }
    }
  }

  build() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Button('‹')
          .accessibilityText('Back')
          .fontSize(22)
          .width(36)
          .height(36)
          .fontColor(this.fg())
          .backgroundColor(Color.Transparent)
          .onClick(() => this.onBack?.())
        Text(WorkspaceFilePath.basename(this.path))
          .fontSize(Tokens.textBody)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.fg())
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.textPreview !== undefined && !this.textPreview.tooLarge) {
          Button(this.copyLabel)
            .fontSize(Tokens.textCaption)
            .height(36)
            .fontColor(this.fg())
            .backgroundColor(Color.Transparent)
            .onClick(() => { this.copyContents(); })
        }
      }
      .width('100%')
      .padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm })

      if (this.startPreview !== undefined && this.onOpenBrowser !== undefined && /\.html?$/i.test(this.path)) {
        Button('Open in Browser')
          .fontSize(Tokens.textCaption).height(36).fontColor(this.fg())
          .backgroundColor(Color.Transparent).enabled(!this.openingBrowser)
          .onClick(() => { this.openInBrowser(); })
      }
      if (this.loading) {
        Column() {
          LoadingProgress().width(28).height(28)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.error.length > 0) {
        Column({ space: 8 }) {
          Text(this.error)
            .fontSize(Tokens.textBody)
            .fontColor(this.fg())
            .textAlign(TextAlign.Center)
          Button('Try Again').onClick(() => { this.load(); })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .padding(Tokens.spaceMd)
      } else if (this.imagePreview !== undefined) {
        Image(this.imagePreview)
          .objectFit(ImageFit.Contain)
          .width('100%')
          .layoutWeight(1)
          .padding(Tokens.spaceMd)
      } else if (this.textPreview !== undefined && !this.textPreview.tooLarge) {
        if (this.textPreview.truncated) {
          Text('Preview truncated')
            .fontSize(Tokens.textCaption)
            .fontColor(this.fg())
            .width('100%')
            .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
        }
        Scroll() {
          Text(this.textPreview.content)
            .fontSize(12)
            .fontFamily('monospace')
            .fontColor(this.fg())
            .width('100%')
        }
        .align(Alignment.TopStart)
        .width('100%')
        .layoutWeight(1)
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      } else {
        Text(this.textPreview?.tooLarge === true ? 'Too large to preview' : 'Preview unavailable')
          .fontSize(Tokens.textBody)
          .fontColor(this.fg())
          .textAlign(TextAlign.Center)
          .width('100%')
          .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
  }

  private fg(): string {
    const context = this.getUIContext().getHostContext();
    return context?.resourceManager.getConfigurationSync().colorMode === 0 ? Palette.foregroundDark : Palette.foreground;
  }
}
