import { common } from '@kit.AbilityKit';
import { webview } from '@kit.ArkWeb';
import { pasteboard } from '@kit.BasicServicesKit';
import { resourceText } from '../../design/SafeText';
import { Palette, Tokens } from '../../design/Tokens';
import { AlmaApi, ToolCallPart, WidgetAssetData, WidgetShareInfo } from '../../core/networking/AlmaApi';
import { Sha256 } from '../../core/relay/Sha256';
import { openSystemBrowser, chatWebUrl } from './ChatBrowser';

const CARD_ASSET_HOST = 'alma-card.local';

/** The same companion-asset URL used by Android's WidgetAssetRewrite. */
function cardAssetHTML(html: string, cardId: string): string {
  if (cardId.length === 0 || !html.includes('./assets/')) return html;
  return html.replace(/\.\/assets\/([a-zA-Z0-9._-]+)/g,
    (_match: string, name: string) => `https://${CARD_ASSET_HOST}/api/cards/${encodeURIComponent(cardId)}/assets/${encodeURIComponent(name)}`);
}

/** One completed widgetRenderer HTML document backed by the paired host. */
@Component
struct ChatArtifactPage {
  tool: ToolCallPart = new ToolCallPart();
  api: AlmaApi | undefined = undefined;
  full: boolean = false;
  dark: boolean = false;

  private readonly controller: webview.WebviewController = new webview.WebviewController();
  private readonly schemeHandler: webview.WebSchemeHandler = new webview.WebSchemeHandler();
  private installed: boolean = false;

  private begin(): void {
    if (this.installed) return;
    this.installed = true;
    this.schemeHandler.onRequestStart((request: webview.WebSchemeHandlerRequest,
      handler: webview.WebResourceHandler): boolean => {
      const address = request.getRequestUrl();
      const origin = `https://${CARD_ASSET_HOST}`;
      if (!address.startsWith(`${origin}/`)) return false;
      const path = address.substring(origin.length);
      if (!/^\/api\/cards\/[^/]+\/assets\/[a-zA-Z0-9._-]+(?:\?.*)?$/.test(path)) return false;

      const finish = (asset: WidgetAssetData | undefined): void => {
        const response = new webview.WebSchemeHandlerResponse();
        response.setStatus(asset === undefined ? 404 : 200);
        response.setStatusText(asset === undefined ? 'Not Found' : 'OK');
        response.setMimeType(asset?.contentType ?? 'application/octet-stream');
        response.setHeaderByName('Access-Control-Allow-Origin', '*', true);
        handler.didReceiveResponse(response);
        const body = asset?.body ?? new Uint8Array(0);
        handler.didReceiveResponseBody(body.buffer.slice(body.byteOffset,
          body.byteOffset + body.byteLength) as ArrayBuffer);
        handler.didFinish();
      };
      const api = this.api;
      if (api === undefined) {
        finish(undefined);
      } else {
        api.widgetAssetData(path).then((asset: WidgetAssetData | undefined) => {
          finish(asset);
        }).catch(() => { finish(undefined); });
      }
      return true;
    });
    try {
      this.controller.setWebSchemeHandler('https', this.schemeHandler);
      this.controller.loadData(cardAssetHTML(this.tool.widgetHTML, this.tool.widgetCardId), 'text/html', 'UTF-8',
        `https://${CARD_ASSET_HOST}/`);
    } catch (_) {
      this.installed = false;
    }
  }

  build() {
    Web({ src: 'about:blank', controller: this.controller })
      .width('100%')
      .height(this.full ? '100%' : 260)
      .backgroundColor(Color.Transparent)
      .javaScriptAccess(true)
      .domStorageAccess(true)
      .fileAccess(false)
      .mixedMode(MixedMode.None)
      .onControllerAttached(() => { this.begin(); })
      .onLoadIntercept((event: OnLoadInterceptEvent) => {
        if (!event.data.isMainFrame()) return false;
        const address = event.data.getRequestUrl();
        if (address === 'about:blank' || address.startsWith('data:') ||
          address.startsWith(`https://${CARD_ASSET_HOST}/`)) return false;
        const safe = chatWebUrl(address);
        if (safe.length > 0) {
          const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
          openSystemBrowser(context, safe).catch(() => {});
        }
        return true;
      })
  }
}

/** Completed widgetRenderer card with the mobile full-screen and share entry points. */
@Component
export struct ChatArtifactCard {
  tool: ToolCallPart = new ToolCallPart();
  api: AlmaApi | undefined = undefined;
  dark: boolean = false;
  onShareUrl: ((url: string) => void) | undefined = undefined;
  onShareFailure: (() => void) | undefined = undefined;

  @State private fullScreenShown: boolean = false;
  @State private sharing: boolean = false;
  @State private shareManageShown: boolean = false;
  @State private shareInfo: WidgetShareInfo | undefined = undefined;
  @State private shareBusy: boolean = false;
  @State private sharePasscode: string = '';
  @State private sharePasscodeSaved: boolean = false;
  @State private shareCopied: boolean = false;
  @State private shareError: string = '';

  aboutToAppear(): void {
    this.refreshShare(false);
  }

  private label(key: string, fallback: string): string {
    try {
      const manager = this.getUIContext().getHostContext()?.resourceManager;
      if (manager === undefined) return fallback;
      if (key === 'chat_artifact_title') return resourceText(manager, $r('app.string.chat_artifact_title'), fallback);
      if (key === 'chat_artifact_fullscreen') return resourceText(manager, $r('app.string.chat_artifact_fullscreen'), fallback);
      if (key === 'chat_artifact_share') return resourceText(manager, $r('app.string.chat_artifact_share'), fallback);
      if (key === 'chat_artifact_share_link') return resourceText(manager, $r('app.string.chat_artifact_share_link'), fallback);
      if (key === 'chat_artifact_manage_share') return resourceText(manager, $r('app.string.chat_artifact_manage_share'), fallback);
      if (key === 'chat_artifact_shared') return resourceText(manager, $r('app.string.chat_artifact_shared'), fallback);
      if (key === 'chat_artifact_public_link') return resourceText(manager, $r('app.string.chat_artifact_public_link'), fallback);
      if (key === 'chat_artifact_views') return resourceText(manager, $r('app.string.chat_artifact_views'), fallback);
      if (key === 'chat_artifact_passcode_protected') return resourceText(manager, $r('app.string.chat_artifact_passcode_protected'), fallback);
      if (key === 'chat_artifact_anyone_link') return resourceText(manager, $r('app.string.chat_artifact_anyone_link'), fallback);
      if (key === 'chat_artifact_expiration') return resourceText(manager, $r('app.string.chat_artifact_expiration'), fallback);
      if (key === 'chat_artifact_never_expires') return resourceText(manager, $r('app.string.chat_artifact_never_expires'), fallback);
      if (key === 'chat_artifact_expire_7_days') return resourceText(manager, $r('app.string.chat_artifact_expire_7_days'), fallback);
      if (key === 'chat_artifact_expire_30_days') return resourceText(manager, $r('app.string.chat_artifact_expire_30_days'), fallback);
      if (key === 'chat_artifact_passcode_placeholder') return resourceText(manager, $r('app.string.chat_artifact_passcode_placeholder'), fallback);
      if (key === 'chat_artifact_set_passcode') return resourceText(manager, $r('app.string.chat_artifact_set_passcode'), fallback);
      if (key === 'chat_artifact_change_passcode') return resourceText(manager, $r('app.string.chat_artifact_change_passcode'), fallback);
      if (key === 'chat_artifact_remove_passcode') return resourceText(manager, $r('app.string.chat_artifact_remove_passcode'), fallback);
      if (key === 'chat_artifact_stop_sharing') return resourceText(manager, $r('app.string.chat_artifact_stop_sharing'), fallback);
      if (key === 'chat_artifact_copied') return resourceText(manager, $r('app.string.chat_artifact_copied'), fallback);
      if (key === 'chat_artifact_saved') return resourceText(manager, $r('app.string.chat_artifact_saved'), fallback);
      if (key === 'chat_artifact_update') return resourceText(manager, $r('app.string.chat_artifact_update'), fallback);
    } catch (_) {
      return fallback;
    }
    return fallback;
  }

  private title(): string {
    const title = this.tool.widgetTitle.trim();
    return title.length > 0 ? title : this.label('chat_artifact_title', 'Interactive Card');
  }

  private sourceKey(): string {
    return this.tool.widgetCardId.length > 0 ? `card:${this.tool.widgetCardId}`
      : `widget:${this.tool.toolCallId}`;
  }

  private async refreshShare(refresh: boolean): Promise<void> {
    const api = this.api;
    if (api === undefined) return;
    try {
      this.shareInfo = await api.widgetShare(this.sourceKey(), refresh);
    } catch (_) {
      this.shareInfo = undefined;
    }
  }

  private async share(): Promise<void> {
    const api = this.api;
    if (api === undefined || this.sharing) {
      if (api === undefined) this.onShareFailure?.();
      return;
    }
    if (this.shareInfo !== undefined) {
      this.shareError = '';
      this.shareManageShown = true;
      this.refreshShare(true);
      return;
    }
    this.sharing = true;
    let info: WidgetShareInfo | undefined = undefined;
    try {
      info = await api.shareWidget(this.sourceKey(), this.title(), this.tool.widgetDescription,
        this.tool.widgetHTML, this.dark, this.tool.widgetCardId);
    } catch (_) {
      info = undefined;
    }
    this.sharing = false;
    if (info === undefined || info.shareUrl.length === 0) {
      this.onShareFailure?.();
    } else {
      this.shareInfo = info;
      this.onShareUrl?.(info.shareUrl);
    }
  }

  private async updatePublished(): Promise<void> {
    const api = this.api;
    if (api === undefined || this.sharing) return;
    this.sharing = true;
    let info: WidgetShareInfo | undefined = undefined;
    try {
      info = await api.shareWidget(this.sourceKey(), this.title(), this.tool.widgetDescription,
        this.tool.widgetHTML, this.dark, this.tool.widgetCardId);
    } catch (_) {
      info = undefined;
    }
    this.sharing = false;
    if (info === undefined) {
      this.shareError = this.label('chat_artifact_share_failed', 'Could not share this card.');
      this.onShareFailure?.();
    } else {
      this.shareInfo = info;
      this.shareError = '';
    }
  }

  private async updateExpiry(days: number): Promise<void> {
    const api = this.api;
    const share = this.shareInfo;
    if (api === undefined || share === undefined || this.shareBusy) return;
    this.shareBusy = true;
    let info: WidgetShareInfo | undefined = undefined;
    try { info = await api.updateWidgetShareExpiry(share.sourceKey, share.slug, days); } catch (_) { info = undefined; }
    this.shareBusy = false;
    if (info === undefined) this.shareError = this.label('chat_artifact_share_failed', 'Could not share this card.');
    else { this.shareInfo = info; this.shareError = ''; }
  }

  private async updatePasscode(passcode: string): Promise<void> {
    const api = this.api;
    const share = this.shareInfo;
    if (api === undefined || share === undefined || this.shareBusy) return;
    this.shareBusy = true;
    let info: WidgetShareInfo | undefined = undefined;
    try { info = await api.updateWidgetSharePasscode(share.sourceKey, share.slug, passcode); } catch (_) { info = undefined; }
    this.shareBusy = false;
    if (info === undefined) {
      this.shareError = this.label('chat_artifact_share_failed', 'Could not share this card.');
      this.sharePasscodeSaved = false;
    } else {
      this.shareInfo = info;
      this.sharePasscode = '';
      this.sharePasscodeSaved = true;
      this.shareError = '';
    }
  }

  private async stopSharing(): Promise<void> {
    const api = this.api;
    const share = this.shareInfo;
    if (api === undefined || share === undefined || this.shareBusy) return;
    this.shareBusy = true;
    let stopped = false;
    try { stopped = await api.unshareWidget(share.sourceKey, share.slug); } catch (_) { stopped = false; }
    this.shareBusy = false;
    if (!stopped) {
      this.shareError = this.label('chat_artifact_share_failed', 'Could not share this card.');
      return;
    }
    this.shareInfo = undefined;
    this.shareManageShown = false;
  }

  private copyShareUrl(): void {
    const address = this.shareInfo?.shareUrl ?? '';
    if (address.length === 0) return;
    pasteboard.getSystemPasteboard().setData(
      pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, address)).then(() => {
      this.shareCopied = true;
      setTimeout(() => { this.shareCopied = false; }, 1400);
    }).catch(() => {});
  }

  private openShareUrl(): void {
    const address = this.shareInfo?.shareUrl ?? '';
    if (address.length === 0) return;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    openSystemBrowser(context, address).catch(() => {});
  }

  private expiryText(): string {
    const expiresAt = this.shareInfo?.expiresAt ?? '';
    return expiresAt.length > 0 ? expiresAt.substring(0, 10)
      : this.label('chat_artifact_never_expires', 'Never expires');
  }

  private hasUpdate(): boolean {
    const share = this.shareInfo;
    if (share === undefined || share.publishedHash.length === 0) return false;
    if (share.currentHash.length > 0) return share.currentHash.toLowerCase() !== share.publishedHash.toLowerCase();
    if (this.tool.widgetCardId.length === 0 && this.tool.widgetHTML.length > 0) {
      return Sha256.hexOf(this.tool.widgetHTML).toLowerCase() !== share.publishedHash.toLowerCase();
    }
    return false;
  }

  @Builder
  private actions(close: boolean) {
    Row({ space: 8 }) {
      Button(this.label('chat_artifact_fullscreen', 'Full screen'))
        .fontSize(Tokens.textCaption)
        .height(34)
        .padding({ left: 10, right: 10 })
        .borderRadius(17)
        .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground)
        .backgroundColor(this.dark ? Palette.cardDark : Palette.card)
        .onClick(() => {
          if (close) this.fullScreenShown = false;
          else this.fullScreenShown = true;
        })
      Button(this.sharing ? '…' : this.label(
        this.shareInfo === undefined ? 'chat_artifact_share' : 'chat_artifact_manage_share',
        this.shareInfo === undefined ? 'Share as web page' : 'Manage shared link'))
        .fontSize(Tokens.textCaption)
        .height(34)
        .padding({ left: 10, right: 10 })
        .borderRadius(17)
        .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground)
        .backgroundColor(this.dark ? Palette.cardDark : Palette.card)
        .enabled(!this.sharing)
        .onClick(() => {
          if (close) {
            this.fullScreenShown = false;
            setTimeout(() => { this.share(); }, 80);
          } else {
            this.share();
          }
        })
      if (close) {
        Button('×')
          .fontSize(22)
          .height(34)
          .width(38)
          .borderRadius(17)
          .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground)
          .backgroundColor(this.dark ? Palette.cardDark : Palette.card)
          .onClick(() => { this.fullScreenShown = false; })
      }
    }
  }

  @Builder
  private fullScreenCard() {
    Column() {
      Row({ space: 10 }) {
        Text(this.title())
          .fontSize(Tokens.textBody)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        this.actions(true)
      }
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
      ChatArtifactPage({ tool: this.tool, api: this.api, full: true, dark: this.dark })
        .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private shareManageSheet() {
    Scroll() {
      Column({ space: 10 }) {
        if (this.shareError.length > 0) {
          Text(this.shareError)
            .fontSize(Tokens.textCaption)
            .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
            .width('100%')
        }
        if (this.shareInfo !== undefined) {
          Text(this.label('chat_artifact_public_link', 'Public Web Link'))
            .fontSize(Tokens.textCaption)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground)
            .width('100%')
          Text(this.shareInfo.shareUrl)
            .fontSize(Tokens.textCaption)
            .fontFamily('monospace')
            .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground)
            .width('100%')
            .padding(8)
            .borderRadius(8)
            .backgroundColor(this.dark ? Palette.cardDark : Palette.card)
          Text(`${this.label('chat_artifact_views', 'Views')}: ${this.shareInfo.viewCount}`)
            .fontSize(Tokens.textCaption)
            .fontColor(this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground)
            .width('100%')
          Row({ space: 8 }) {
            Button(this.shareCopied ? this.label('chat_artifact_copied', 'Copied') :
              this.label('chat_copy_link', 'Copy Link'))
              .onClick(() => { this.copyShareUrl(); })
            Button(this.label('chat_artifact_share_link', 'Share link'))
              .onClick(() => { this.onShareUrl?.(this.shareInfo?.shareUrl ?? ''); })
            Button(this.label('chat_open_in_browser', 'Open in Browser'))
              .onClick(() => { this.openShareUrl(); })
          }
          .width('100%')
          .justifyContent(FlexAlign.SpaceBetween)
          Text(`${this.label('chat_artifact_expiration', 'Expiration')}: ${this.expiryText()}`)
            .fontSize(Tokens.textCaption)
            .fontColor(this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground)
            .width('100%')
          Text(this.shareInfo.visibility === 'passcode'
            ? this.label('chat_artifact_passcode_protected', 'Protected with a passcode')
            : this.label('chat_artifact_anyone_link', 'Anyone with the link can view'))
            .fontSize(Tokens.textCaption)
            .fontColor(this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground)
            .width('100%')
          Row({ space: 6 }) {
            Button(this.label('chat_artifact_never_expires', 'Never expires'))
              .onClick(() => { this.updateExpiry(0); })
            Button(this.label('chat_artifact_expire_7_days', '7 days'))
              .onClick(() => { this.updateExpiry(7); })
            Button(this.label('chat_artifact_expire_30_days', '30 days'))
              .onClick(() => { this.updateExpiry(30); })
          }
          .width('100%')
          .justifyContent(FlexAlign.SpaceBetween)
          TextInput({
            placeholder: this.label('chat_artifact_passcode_placeholder', 'Enter passcode'),
            text: this.sharePasscode
          })
            .type(InputType.Password)
            .onChange((value: string) => { this.sharePasscode = value; this.sharePasscodeSaved = false; })
          Button(this.sharePasscodeSaved ? this.label('chat_artifact_saved', 'Saved') : this.label(
            this.shareInfo.visibility === 'passcode' ? 'chat_artifact_change_passcode' : 'chat_artifact_set_passcode',
            this.shareInfo.visibility === 'passcode' ? 'Change Passcode' : 'Set Passcode'))
            .enabled(!this.shareBusy && this.sharePasscode.trim().length > 0)
            .onClick(() => { this.updatePasscode(this.sharePasscode.trim()); })
          if (this.shareInfo.visibility === 'passcode') {
            Button(this.label('chat_artifact_remove_passcode', 'Remove Passcode'))
              .enabled(!this.shareBusy)
              .onClick(() => { this.updatePasscode(''); })
          }
          if (this.hasUpdate()) {
            Button(this.label('chat_artifact_update', 'Update Published Page'))
              .enabled(!this.sharing)
              .onClick(() => { this.updatePublished(); })
          }
          Button(this.label('chat_artifact_stop_sharing', 'Stop Sharing'))
            .enabled(!this.shareBusy)
            .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
            .onClick(() => { this.stopSharing(); })
        }
      }
      .width('100%')
      .padding(16)
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text(this.title())
          .fontSize(Tokens.textCaption)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (this.shareInfo !== undefined) {
          Text(this.label('chat_artifact_shared', 'Shared'))
            .fontSize(Tokens.textCaption)
            .fontColor(this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground)
        }
        this.actions(false)
      }
      .width('100%')
      ChatArtifactPage({ tool: this.tool, api: this.api, full: false, dark: this.dark })
        .width('100%')
      if (this.tool.widgetDescription.trim().length > 0) {
        Text(this.tool.widgetDescription)
          .fontSize(Tokens.textCaption)
          .fontColor(this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .width('100%')
    .padding(8)
    .borderRadius(Tokens.radiusCard)
    .backgroundColor(this.dark ? Palette.cardDark : Palette.card)
    .bindContentCover(this.fullScreenShown, this.fullScreenCard(), {
      modalTransition: ModalTransition.DEFAULT,
      enableSafeArea: true,
      onWillDismiss: (action: DismissContentCoverAction) => { action.dismiss(); },
      onDisappear: () => { this.fullScreenShown = false; }
    })
    .bindSheet(this.shareManageShown, this.shareManageSheet(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      showClose: true,
      backgroundColor: this.dark ? Palette.backgroundDark : Palette.background,
      onDisappear: () => { this.shareManageShown = false; }
    })
  }
}
