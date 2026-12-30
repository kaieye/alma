import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { url } from '@kit.ArkTS';
import { systemShare } from '@kit.ShareKit';
import { webview } from '@kit.ArkWeb';
import { FloatingActionSurface } from '../../design/Glass';
import { Theme, Tokens } from '../../design/Tokens';

/** Resolve only web destinations from the conversation. */
export function chatWebUrl(value: string): string {
  if (!/^https?:\/\/[^\s<>]+$/i.test(value)) {
    return '';
  }
  try {
    const parsed = url.URL.parseURL(value);
    return parsed.hostname.length > 0 ? parsed.href : '';
  } catch (e) {
    return '';
  }
}

export async function openSystemBrowser(context: common.UIAbilityContext | undefined, address: string): Promise<void> {
  if (context === undefined) {
    return;
  }
  try {
    await context.startAbility({
      action: 'ohos.want.action.viewData',
      entities: ['entity.system.browsable'],
      uri: address
    });
  } catch (_) {
  }
}

/** Local full-screen cover, matching the bottom controls in iOS WebBrowserView. */
@Component
export struct ChatBrowser {
  address: string = '';
  @Prop dark: boolean = false;
  @Prop effects: boolean = false;
  @Prop zh: boolean = false;
  onClose: () => void = () => {};

  @State private canGoBack: boolean = false;
  @State private canGoForward: boolean = false;
  @State private progress: number = 0;
  @State private controlsShown: boolean = true;
  @State private loadFailed: boolean = false;
  private readonly controller: webview.WebviewController = new webview.WebviewController();
  private lastOffset: number = 0;
  private travel: number = 0;

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Web({ src: this.address, controller: this.controller, renderMode: RenderMode.SYNC_RENDER })
        .width('100%')
        .height('100%')
        .fileAccess(false)
        .mixedMode(MixedMode.None)
        .javaScriptAccess(true)
        .domStorageAccess(true)
        .onLoadIntercept((event: OnLoadInterceptEvent) => {
          return event.data.isMainFrame() && chatWebUrl(event.data.getRequestUrl()).length === 0;
        })
        .onPageBegin(() => {
          this.progress = 0;
          this.loadFailed = false;
          this.controlsShown = true;
          this.lastOffset = 0;
          this.travel = 0;
        })
        .onPageEnd(() => {
          this.syncHistory();
          this.progress = 100;
        })
        .onProgressChange((event: OnProgressChangeEvent) => {
          this.progress = event.newProgress;
        })
        .onErrorReceive((event: OnErrorReceiveEvent) => {
          if (event.request.isMainFrame()) {
            this.loadFailed = true;
            this.controlsShown = true;
            this.progress = 100;
            this.syncHistory();
          }
        })
        .onScroll((event: OnScrollEvent) => {
          this.onPageScroll(event.yOffset);
        })
      if (this.progress > 0 && this.progress < 100) {
        Progress({ value: this.progress, total: 100, type: ProgressType.Linear })
          .width('100%')
          .style({ strokeWidth: 2 })
          .color(Theme.of(this.dark).control)
          .position({ x: 0, y: 0 })
          .hitTestBehavior(HitTestMode.None)
      }
      if (this.loadFailed) {
        Text(this.zh ? '无法打开网页' : 'Could not open the web page')
          .fontSize(Tokens.textBody)
          .fontColor(Theme.of(this.dark).fg)
          .padding(Tokens.spaceMd)
          .backgroundColor(Theme.of(this.dark).bg)
          .margin({ bottom: 68 })
      }
      if (this.controlsShown) {
        this.controls()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.of(this.dark).bg)
  }

  @Builder
  private controls() {
    Row({ space: 10 }) {
      this.circle($r('sys.symbol.xmark'), this.zh ? '关闭' : 'Close', 'inAppBrowserClose', () => {
        this.onClose();
      })
      Blank()
      if (this.canGoBack) {
        this.circle($r('sys.symbol.chevron_backward'), this.zh ? '返回' : 'Back', 'inAppBrowserBack', () => {
          this.controller.backward();
        })
      }
      if (this.canGoForward) {
        this.circle($r('sys.symbol.chevron_forward'), this.zh ? '前进' : 'Forward', 'inAppBrowserForward', () => {
          this.controller.forward();
        })
      }
      FloatingActionSurface({
        dark: this.dark,
        effects: this.effects,
        label: this.zh ? '更多' : 'More',
        actionId: 'inAppBrowserMore',
        onTap: () => { this.more(); }
      }) {
        Text('⋯')
          .fontSize(22)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.of(this.dark).fg)
      }
    }
    .width('100%')
    .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  private circle(icon: Resource, label: string, id: string, action: () => void) {
    FloatingActionSurface({
      dark: this.dark,
      effects: this.effects,
      label: label,
      actionId: id,
      onTap: action
    }) {
      SymbolGlyph(icon)
        .fontSize(18)
        .fontColor([Theme.of(this.dark).fg])
    }
  }

  private onPageScroll(offset: number): void {
    const delta = offset - this.lastOffset;
    this.lastOffset = offset;
    if (offset <= 4) {
      this.travel = 0;
      this.controlsShown = true;
      return;
    }
    this.travel = this.travel * delta >= 0 ? this.travel + delta : delta;
    if (this.travel > 24) {
      this.controlsShown = false;
    } else if (this.travel < -24) {
      this.controlsShown = true;
    }
  }

  private syncHistory(): void {
    try {
      this.canGoBack = this.controller.accessBackward();
      this.canGoForward = this.controller.accessForward();
    } catch (_) {
      this.canGoBack = false;
      this.canGoForward = false;
    }
  }

  private currentAddress(): string {
    let raw = '';
    try {
      raw = this.controller.getUrl() ?? '';
    } catch (_) {
      raw = '';
    }
    const current = chatWebUrl(raw);
    return current.length > 0 ? current : this.address;
  }

  private more(): void {
    const sheets: SheetInfo[] = [
      {
        title: this.zh ? '重新加载' : 'Reload',
        action: () => { this.controller.refresh(); }
      },
      {
        title: this.zh ? '复制链接' : 'Copy Link',
        action: () => { this.copyLink(); }
      }
    ];
    if (canIUse('SystemCapability.Collaboration.SystemShare')) {
      sheets.push({
        title: this.zh ? '分享' : 'Share',
        action: () => { this.share(); }
      });
    }
    sheets.push({
      title: this.zh ? '在浏览器中打开' : 'Open in Browser',
      action: () => {
        openSystemBrowser(this.getUIContext().getHostContext() as common.UIAbilityContext | undefined,
          this.currentAddress()).catch(() => { this.loadFailed = true; });
      }
    });
    this.getUIContext().showActionSheet({
      title: this.zh ? '更多' : 'More',
      message: this.currentAddress(),
      autoCancel: true,
      sheets: sheets
    });
  }

  private async copyLink(): Promise<void> {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.currentAddress());
      await pasteboard.getSystemPasteboard().setData(data);
    } catch (e) {
      try {
        this.getUIContext().getPromptAction().showToast({ message: this.zh ? '无法复制链接' : 'Could not copy the link' });
      } catch (_) {
      }
    }
  }

  private async share(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (context === undefined) {
      return;
    }
    try {
      const data = new systemShare.SharedData({
        utd: uniformTypeDescriptor.UniformDataType.HYPERLINK,
        content: this.currentAddress()
      });
      await new systemShare.ShareController(data).show(context, {});
    } catch (e) {
      try {
        this.getUIContext().getPromptAction().showToast({ message: this.zh ? '无法分享链接' : 'Could not share the link' });
      } catch (_) {
      }
    }
  }
}
