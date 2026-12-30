import { image } from '@kit.ImageKit';
import { preferences } from '@kit.ArkData';
import { resourceText } from '../../design/SafeText';
import { pasteboard } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { WebNetErrorList, webview } from '@kit.ArkWeb';
import { i18n } from '@kit.LocalizationKit';
import { WorkspaceFileContent, WorkspaceFilePath } from '../../core/workspace/WorkspaceFiles';
import { WorkspaceRequestError } from '../../core/networking/WorkspaceClient';
import { ImageAnnotationResult } from '../../core/chat/ImageAnnotation';
import { Utf8 } from '../../core/markdown/Utf8';
import { WorkspaceMarkdownHtml } from '../../core/workspace/WorkspaceMarkdownHtml';
import { WorkspaceFileTransfer } from '../../core/workspace/WorkspaceFileTransfer';
import { WorkspacePageOrigin } from '../../core/workspace/WorkspacePageOrigin';
import { IconButton } from '../../design/Controls';
import { Palette, Tokens } from '../../design/Tokens';
import { ChatImageViewer } from '../chat/ChatImageViewer';
import { WorkspaceSourceView } from './WorkspaceSourceView';

/** A pushed file page from the project tree, matching the mobile Artifacts preview. */
@Component
export struct WorkspaceFilePreview {
  path: string = '';
  @Prop @Watch('refresh') revision: number = 0;
  readText: ((path: string) => Promise<WorkspaceFileContent>) | undefined = undefined;
  readBytes: ((path: string) => Promise<Uint8Array>) | undefined = undefined;
  startPreview: ((path: string) => Promise<string>) | undefined = undefined;
  onSaveFile: ((path: string) => Promise<boolean>) | undefined = undefined;
  onShareFile: ((path: string) => Promise<boolean>) | undefined = undefined;
  /** A file quoted for a chat's composer (`AgentFileQuote`); shown when set. */
  onQuoteFile: ((path: string, text: string, kind: string) => void) | undefined = undefined;
  /** Annotate & Edit sends the marked-up image through the owning chat. */
  onImageEdit: ((result: ImageAnnotationResult) => Promise<void>) | undefined = undefined;
  @Prop exportingFile: boolean = false;
  @Prop exportNotice: string = '';
  @Prop exportError: string = '';
  onBack: (() => void) | undefined = undefined;
  onOpenBrowser: ((address: string) => void) | undefined = undefined;

  @State private imagePreview: image.PixelMap | undefined = undefined;
  @State private imageBytes: Uint8Array | undefined = undefined;
  @State private animatedImageUrl: string = '';
  @State private imageViewerShown: boolean = false;
  @State private textPreview: WorkspaceFileContent | undefined = undefined;
  @State private localPreviewPath: string = '';
  @State private previewKind: string = '';
  @State private showSource: boolean = false;
  @State private loading: boolean = false;
  @State private error: string = '';
  @State private copyLabel: string = 'Copy contents';
  @State private openingBrowser: boolean = false;
  @State private openingExternalFile: boolean = false;
  @State private desktopSite: boolean = false;
  private settings: preferences.Preferences | undefined = undefined;
  private animatedImagePath: string = '';
  private readonly mediaController: VideoController = new VideoController();
  private request: number = 0;
  private browserRequest: number = 0;
  private previewRefresh: number = -1;

  aboutToAppear(): void {
    const context = this.getUIContext().getHostContext();
    if (context !== undefined) {
      try {
        this.settings = preferences.getPreferencesSync(context, { name: 'alma.workspace' });
        this.desktopSite = this.settings.getSync('filePreview.desktopSite', false) === true;
      } catch (_) {
        this.settings = undefined;
      }
    }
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
    this.releaseAnimatedImage();
    this.imagePreview = undefined;
    this.imageBytes = undefined;
    this.imageViewerShown = false;
    this.textPreview = undefined;
    this.localPreviewPath = '';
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
    this.releaseAnimatedImage();
    const kind = WorkspaceFilePath.kind(WorkspaceFilePath.basename(this.path));
    this.imageViewerShown = false;
    this.imageBytes = undefined;
    this.loading = !quiet;
    this.error = '';
    this.localPreviewPath = '';
    this.previewKind = kind;
    try {
      if (kind === 'image') {
        const bytes = await readBytes(this.path);
        if (request !== this.request) {
          return;
        }
        this.imageBytes = bytes;
        const picture = await this.decodeImage(bytes, request);
        if (request === this.request) {
          const old = this.imagePreview;
          this.imagePreview = picture;
          old?.release().catch(() => {});
        } else {
          await picture.release();
        }
      } else {
        if (kind === 'pdf' || kind === 'media' || kind === 'document' || kind === 'binary') {
          const bytes = await readBytes(this.path);
          if (request !== this.request) {
            return;
          }
          const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
          if (context !== undefined) {
            this.localPreviewPath = WorkspaceFileTransfer.cacheFile(context, WorkspaceFilePath.basename(this.path), bytes);
          }
        } else {
          const preview = await readText(this.path);
          if (request !== this.request) {
            return;
          }
          this.textPreview = preview.content.includes('\u0000') ? undefined : preview;
          if (this.textPreview === undefined || this.textPreview.tooLarge) {
            this.showSource = false;
          }
          if (kind === 'markdown' && !preview.tooLarge) {
            const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
            if (context !== undefined) {
              const html = WorkspaceMarkdownHtml.render(preview.content, this.dark());
              const encoded = Utf8.encode(html);
              this.localPreviewPath = WorkspaceFileTransfer.cacheFile(context,
                `${WorkspaceFilePath.basename(this.path)}.html`, encoded);
            }
          }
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

  private releaseAnimatedImage(): void {
    const path = this.animatedImagePath;
    this.animatedImagePath = '';
    this.animatedImageUrl = '';
    if (path.length > 0) {
      try { fileIo.unlinkSync(path); } catch (_) {}
    }
  }

  private isAnimatedImage(bytes: Uint8Array): boolean {
    if (bytes.length >= 6 && bytes[0] === 0x47 && bytes[1] === 0x49 &&
      bytes[2] === 0x46 && bytes[3] === 0x38) return true;
    return bytes.length >= 21 && bytes[0] === 0x52 && bytes[1] === 0x49 && bytes[2] === 0x46 && bytes[3] === 0x46 &&
      bytes[8] === 0x57 && bytes[9] === 0x45 && bytes[10] === 0x42 && bytes[11] === 0x50 &&
      bytes[12] === 0x56 && bytes[13] === 0x50 && bytes[14] === 0x38 && bytes[15] === 0x58 &&
      (bytes[20] & 0x02) !== 0;
  }

  private async decodeImage(bytes: Uint8Array, request: number): Promise<image.PixelMap> {
    const buffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
    let source: image.ImageSource | undefined = undefined;
    try {
      source = image.createImageSource(buffer);
      const info = await source.getImageInfo();
      if (request === this.request && info.size.width * info.size.height <= 4 * 1024 * 1024 && this.isAnimatedImage(bytes)) {
        const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
        if (context !== undefined) {
          try {
            this.animatedImagePath = WorkspaceFileTransfer.cacheFile(context, WorkspaceFilePath.basename(this.path), bytes);
            this.animatedImageUrl = fileUri.getUriFromPath(this.animatedImagePath);
          } catch (_) {
            this.releaseAnimatedImage();
          }
        }
      }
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

  private async openWithAnotherApp(): Promise<void> {
    if (this.localPreviewPath.length === 0 || this.openingExternalFile) return;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (context === undefined) return;
    this.openingExternalFile = true;
    try {
      await context.startAbility({
        action: 'ohos.want.action.viewData',
        uri: fileUri.getUriFromPath(this.localPreviewPath),
        flags: 1
      });
    } catch (error) {
      this.error = (error as Error).message || 'Could not open this file in another app.';
    } finally {
      this.openingExternalFile = false;
    }
  }

  private toggleDesktopSite(): void {
    this.desktopSite = !this.desktopSite;
    try {
      this.settings?.putSync('filePreview.desktopSite', this.desktopSite);
      this.settings?.flush().catch(() => {});
    } catch (_) {}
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
        IconButton({
          icon: $r('sys.symbol.chevron_backward'),
          iconSize: 20,
          immersive: true,
          label: 'Back',
          dark: this.dark(),
          onTap: () => this.onBack?.()
        })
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
        if (this.onImageEdit !== undefined && this.imagePreview !== undefined && this.imageBytes !== undefined) {
          IconButton({
            icon: $r('sys.symbol.square_and_pencil'),
            immersive: true,
            label: this.label($r('app.string.chat_image_annotate'), 'Annotate image'),
            dark: this.dark(),
            onTap: () => { this.imageViewerShown = true; }
          })
        }
        if ((this.previewKind === 'document' || this.previewKind === 'binary') && this.localPreviewPath.length > 0) {
          Button(this.label($r('app.string.chat_file_open_with_app'), 'Open with another app'))
            .fontSize(Tokens.textCaption)
            .height(36)
            .fontColor(this.fg())
            .backgroundColor(Color.Transparent)
            .enabled(!this.openingExternalFile)
            .onClick(() => { this.openWithAnotherApp(); })
        }
        if (this.onSaveFile !== undefined) {
          Button(this.exportingFile ? 'Saving…' : 'Save')
            .fontSize(Tokens.textCaption)
            .height(36)
            .fontColor(this.fg())
            .backgroundColor(Color.Transparent)
            .enabled(!this.exportingFile)
            .onClick(() => { this.onSaveFile?.(this.path); })
        }
        if (this.onShareFile !== undefined && canIUse('SystemCapability.Collaboration.SystemShare')) {
          Button(this.exportingFile ? 'Sharing…' : 'Share')
            .fontSize(Tokens.textCaption)
            .height(36)
            .fontColor(this.fg())
            .backgroundColor(Color.Transparent)
            .enabled(!this.exportingFile)
            .onClick(() => { this.onShareFile?.(this.path); })
        }
        if (this.onQuoteFile !== undefined && this.textPreview !== undefined && !this.textPreview.tooLarge) {
          Button('Add to Chat')
            .fontSize(Tokens.textCaption)
            .height(36)
            .fontColor(this.fg())
            .backgroundColor(Color.Transparent)
            .onClick(() => { this.onQuoteFile?.(this.path, this.textPreview?.content ?? '', 'mention'); })
        }
      }
      .width('100%')
      .padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm })

      if (this.exportError.length > 0 || this.exportNotice.length > 0) {
        Text(this.exportError.length > 0 ? this.exportError : this.exportNotice)
          .fontSize(Tokens.textCaption)
          .fontColor(this.exportError.length > 0 ? (this.dark() ? '#f28b82' : '#d64545') : this.fg())
          .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      }

      if ((this.previewKind === 'markdown' && this.textPreview !== undefined && !this.textPreview.tooLarge && this.localPreviewPath.length > 0) ||
        (this.previewKind === 'page' && this.textPreview !== undefined && !this.textPreview.tooLarge)) {
        Button(this.showSource ? (this.previewKind === 'page' ? 'Show page' : 'Show rendered') : 'Show source')
          .fontSize(Tokens.textCaption).height(36).fontColor(this.fg())
          .backgroundColor(Color.Transparent).onClick(() => { this.showSource = !this.showSource; })
      }
      if (this.previewKind === 'page' && !this.showSource && WorkspacePageOrigin.isHTML(this.path) && this.textPreview !== undefined) {
        Button(this.label(this.desktopSite ? $r('app.string.workspace_mobile_layout') : $r('app.string.workspace_desktop_layout'),
          this.desktopSite ? 'Mobile Layout' : 'Desktop Layout'))
          .fontSize(Tokens.textCaption).height(36).fontColor(this.fg())
          .backgroundColor(Color.Transparent)
          .onClick(() => { this.toggleDesktopSite(); })
      }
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
        if (this.animatedImageUrl.length > 0) {
          Image(this.animatedImageUrl)
            .objectFit(ImageFit.Contain)
            .width('100%')
            .layoutWeight(1)
            .padding(Tokens.spaceMd)
        } else {
          Image(this.imagePreview)
            .objectFit(ImageFit.Contain)
            .width('100%')
            .layoutWeight(1)
            .padding(Tokens.spaceMd)
        }
      } else if (this.localPreviewPath.length > 0 && this.previewKind === 'media') {
        Video({ src: this.localPreviewPath, controller: this.mediaController })
          .width('100%')
          .layoutWeight(1)
          .controls(true)
          .autoPlay(false)
          .objectFit(ImageFit.Contain)
          .onError(() => { this.error = 'This media file could not be played on this device.'; })
      } else if (this.previewKind === 'page' && !this.showSource) {
        WorkspacePageWeb({
          path: this.path,
          revision: this.revision,
          readBytes: this.readBytes,
          desktop: this.desktopSite && WorkspacePageOrigin.isHTML(this.path)
        })
          .width('100%')
          .layoutWeight(1)
      } else if (this.localPreviewPath.length > 0 && (this.previewKind === 'pdf' || this.previewKind === 'markdown' && !this.showSource)) {
        WorkspacePreviewWeb({ path: this.localPreviewPath, dark: this.dark() })
          .width('100%')
          .layoutWeight(1)
      } else if (this.previewKind === 'document' || this.previewKind === 'binary') {
        Column({ space: Tokens.spaceSm }) {
          SymbolGlyph($r('sys.symbol.doc_text'))
            .fontSize(28)
            .fontColor([this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground])
          Text(this.previewKind === 'document' ? 'Preview with another app' : 'File preview unavailable')
            .fontSize(Tokens.textBody)
            .fontColor(this.fg())
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.textPreview !== undefined && !this.textPreview.tooLarge) {
        Column() {
          if (this.textPreview.truncated) {
            Text('Preview truncated')
              .fontSize(Tokens.textCaption)
              .fontColor(this.fg())
              .width('100%')
              .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
          }
          WorkspaceSourceView({ path: this.path, content: this.textPreview.content, dark: this.dark() })
            .width('100%')
            .layoutWeight(1)
        }
        .width('100%')
        .layoutWeight(1)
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
    .bindContentCover(this.imageViewerShown, this.imageViewer(), {
      modalTransition: ModalTransition.DEFAULT,
      enableSafeArea: true,
      onWillDismiss: (action: DismissContentCoverAction) => { action.dismiss(); },
      onDisappear: () => { this.imageViewerShown = false; }
    })
  }

  @Builder
  private imageViewer() {
    ChatImageViewer({
      urls: [this.path],
      selectedIndex: 0,
      dark: this.dark(),
      zh: i18n.System.getSystemLanguage().toLowerCase().startsWith('zh'),
      loadImage: (_src: string) => Promise.resolve(this.imageBytes),
      onAnnotate: async (result: ImageAnnotationResult) => {
        const onImageEdit = this.onImageEdit;
        if (onImageEdit === undefined) {
          throw new Error(this.label($r('app.string.chat_image_edit_not_connected'), 'Not connected to the computer.'));
        }
        await onImageEdit(result);
      },
      onClose: () => { this.imageViewerShown = false; }
    })
  }

  private fg(): string {
    return this.dark() ? Palette.foregroundDark : Palette.foreground;
  }

  private label(resource: Resource, fallback: string): string {
    return resourceText(this.getUIContext().getHostContext()?.resourceManager, resource, fallback);
  }

  private dark(): boolean {
    const context = this.getUIContext().getHostContext();
    return context?.resourceManager.getConfigurationSync().colorMode === 0;
  }
}

/** Web-backed preview for PDF and rendered Markdown cached in the app sandbox. */
@Component
struct WorkspacePreviewWeb {
  @Prop @Watch('reload') path: string = '';
  @Prop dark: boolean = false;
  private readonly controller: webview.WebviewController = new webview.WebviewController();

  private attached: boolean = false;
  aboutToDisappear(): void { this.attached = false; }

  reload(): void {
    if (this.attached && this.path.length > 0) {
      try {
        this.controller.loadUrl(this.path);
      } catch (_) {
        this.attached = false;
      }
    }
  }

  build() {
    Web({ src: 'about:blank', controller: this.controller })
      .onControllerAttached(() => { this.attached = true; this.reload(); })
      .width('100%')
      .height('100%')
      .fileAccess(true)
      .domStorageAccess(true)
      .javaScriptAccess(false)
      .mixedMode(MixedMode.None)
      .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
  }
}

/** Serves a workspace page and its relative assets under the phone clients' private origin. */
@Component
struct WorkspacePageWeb {
  @Prop @Watch('reload') path: string = '';
  @Prop @Watch('reload') revision: number = 0;
  @Prop @Watch('reload') desktop: boolean = false;
  readBytes: ((path: string) => Promise<Uint8Array>) | undefined = undefined;

  @State private failed: boolean = false;
  @State private attached: boolean = false;
  private readonly controller: webview.WebviewController = new webview.WebviewController();
  private readonly schemeHandler: webview.WebSchemeHandler = new webview.WebSchemeHandler();
  private handlerReady: boolean = false;
  private defaultUserAgent: string = '';
  private closed: boolean = false;

  aboutToAppear(): void {
    this.closed = false;
  }

  aboutToDisappear(): void {
    this.closed = true;
    this.attached = false;
  }

  private configureHandler(): void {
    if (this.handlerReady) return;
    this.schemeHandler.onRequestStart((request: webview.WebSchemeHandlerRequest,
      handler: webview.WebResourceHandler): boolean => {
      const address = request.getRequestUrl();
      if (!WorkspacePageOrigin.isWorkspaceURL(address)) return false;
      void this.serve(address, request.isMainFrame(), handler);
      return true;
    });
    this.handlerReady = true;
  }

  private async serve(address: string, mainFrame: boolean, handler: webview.WebResourceHandler): Promise<void> {
    const path = WorkspacePageOrigin.requestPath(address);
    if (path === undefined) {
      this.respond(handler, 403, 'text/plain', new Uint8Array());
      return;
    }
    const framed = WorkspacePageOrigin.isSvgFrameRequest(address);
    if (framed && !WorkspacePageOrigin.isSVG(path)) {
      this.respond(handler, 403, 'text/plain', new Uint8Array());
      return;
    }
    try {
      const reader = this.readBytes;
      if (reader === undefined) {
        this.respond(handler, 503, 'text/plain', Utf8.encode('Not connected to your computer.'));
        return;
      }
      let bytes: Uint8Array;
      let mime: string;
      if (framed) {
        bytes = Utf8.encode(WorkspacePageOrigin.svgFrame(WorkspaceFilePath.basename(path)));
        mime = 'text/html';
      } else {
        bytes = await reader(path);
        mime = WorkspacePageOrigin.mimeType(path);
      }
      if (!this.closed) this.respond(handler, 200, mime, bytes);
    } catch (error) {
      if (!this.closed) {
        const status = error instanceof WorkspaceRequestError ? error.status : 0;
        const notFound = status === 404;
        this.respond(handler, notFound ? 404 : 502, 'text/plain',
          Utf8.encode(mainFrame ? 'Could not load this workspace page.' : 'Could not load this page resource.'));
      }
    }
  }

  private respond(handler: webview.WebResourceHandler, status: number, mime: string, bytes: Uint8Array): void {
    try {
      const response = new webview.WebSchemeHandlerResponse();
      response.setNetErrorCode(WebNetErrorList.NET_OK);
      response.setStatus(status);
      response.setStatusText(status === 200 ? 'OK' : status === 403 ? 'Forbidden' :
        status === 404 ? 'Not Found' : status === 502 ? 'Bad Gateway' : status === 503 ? 'Service Unavailable' : 'Error');
      response.setMimeType(mime);
      response.setEncoding(WorkspacePageOrigin.isTextual(mime) ? 'utf-8' : '');
      response.setHeaderByName('Content-Length', `${bytes.byteLength}`, false);
      response.setHeaderByName('Cache-Control', 'no-store', false);
      handler.didReceiveResponse(response);
      handler.didReceiveResponseBody(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer);
      handler.didFinish();
    } catch (_) {
      // ArkWeb can stop a request while its file bytes are still arriving.
    }
  }

  private pageURL(): string {
    const url = WorkspacePageOrigin.isSVG(this.path)
      ? WorkspacePageOrigin.frameUrl(this.path)
      : WorkspacePageOrigin.url(this.path);
    return url ?? 'about:blank';
  }

  private reload(): void {
    if (!this.attached || this.closed || this.path.length === 0) return;
    try {
      const base = this.defaultUserAgent.length > 0 ? this.defaultUserAgent : this.controller.getUserAgent();
      const desktopAgent = base.replace(/\([^)]*\)/, '(X11; Linux x86_64)').replace(' Mobile', '');
      this.controller.setCustomUserAgent(this.desktop ? desktopAgent : base);
      this.failed = false;
      this.controller.loadUrl(this.pageURL());
    } catch (_) {
      this.failed = true;
    }
  }

  private openExternal(address: string): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    context?.startAbility({ action: 'ohos.want.action.viewData', entities: ['entity.system.browsable'], uri: address })
      .catch(() => {});
  }

  build() {
    Stack() {
      Web({ src: 'about:blank', controller: this.controller })
        .width('100%')
        .height('100%')
        .fileAccess(false)
        .domStorageAccess(true)
        .javaScriptAccess(true)
        .mixedMode(MixedMode.None)
        .backgroundColor('#ffffff')
        .onControllerAttached(() => {
          if (this.attached || this.closed) return;
          this.attached = true;
          try {
            this.defaultUserAgent = this.controller.getUserAgent();
            this.configureHandler();
            this.controller.setWebSchemeHandler('https', this.schemeHandler);
          } catch (_) {
            this.failed = true;
            return;
          }
          this.reload();
        })
        .onPageEnd(() => {
          if (this.desktop && WorkspacePageOrigin.isHTML(this.path)) {
            this.controller.runJavaScript(WorkspacePageOrigin.desktopViewport()).catch(() => {});
          }
        })
        .onErrorReceive((event: OnErrorReceiveEvent) => {
          if (event.request.isMainFrame()) this.failed = true;
        })
        .onOverrideUrlLoading((request: WebResourceRequest): boolean => {
          const address = request.getRequestUrl();
          if (WorkspacePageOrigin.isWorkspaceURL(address) || address.startsWith('about:') ||
            address.startsWith('data:') || address.startsWith('blob:')) return false;
          if (request.isMainFrame()) {
            this.openExternal(address);
            return true;
          }
          return false;
        })
      if (this.failed) {
        Column({ space: Tokens.spaceSm }) {
          Text('Could not open this page.')
            .fontSize(Tokens.textBody)
            .fontColor(Palette.foreground)
          Button('Try Again').onClick(() => { this.reload(); })
        }
        .width('100%').height('100%').justifyContent(FlexAlign.Center)
      }
    }
    .width('100%')
    .height('100%')
  }
}
