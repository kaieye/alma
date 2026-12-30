import { webview } from '@kit.ArkWeb';
import { common } from '@kit.AbilityKit';
import { openSystemBrowser } from '../chat/ChatBrowser';
import { Palette, Tokens } from '../../design/Tokens';

/**
 * Keeps shapiro500's Firewood page in one WebView for the life of the Agents
 * surface, like iOS FirewoodKeeper and Android FirewoodKeeper. Its owner must
 * stay mounted while the Games surface is closed; active only moves the page
 * on and off screen and holds/resumes its Web Audio.
 */
@Component
export struct AgentFirewoodWebView {
  @Prop @Watch('onActiveChanged') active: boolean = false;
  @Prop dark: boolean = false;
  @Prop zh: boolean = false;

  @State private attached: boolean = false;
  @State private loaded: boolean = false;
  @State private failed: boolean = false;
  private readonly controller: webview.WebviewController = new webview.WebviewController();
  private context: common.UIAbilityContext | undefined = undefined;
  private readonly address: string = 'https://screen.toys/firewood/';
  private readonly soundHold: string =
    '(() => { const all = []; let held = false; for (const k of [\"AudioContext\", \"webkitAudioContext\"]) { const C = window[k]; if (!C) continue; window[k] = class extends C { constructor(...a) { super(...a); all.push(this); if (held) this.suspend(); } }; } window.__almaHold = h => { held = h; for (const c of all) { try { h ? c.suspend() : c.resume(); } catch (e) {} } }; })();';

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
  }

  aboutToDisappear(): void {
    this.hold(true);
  }

  onActiveChanged(): void {
    if (this.active) this.showPage();
    else this.hold(true);
  }

  private showPage(): void {
    if (!this.attached) return;
    if (!this.loaded) {
      this.failed = false;
      try {
        this.controller.loadUrl(this.address);
      } catch (_) {
        this.failed = true;
      }
      this.loaded = true;
    } else {
      this.hold(false);
    }
  }

  private hold(value: boolean): void {
    if (!this.loaded) return;
    this.controller.runJavaScript('window.__almaHold && __almaHold(' + (value ? 'true' : 'false') + ')').catch(() => {});
  }

  private external(address: string): void {
    const context = this.context;
    if (context === undefined) return;
    if (address.startsWith('http://') || address.startsWith('https://') || address.startsWith('itms-apps://')) {
      openSystemBrowser(context, address).catch(() => {});
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Web({ src: 'about:blank', controller: this.controller })
        .width('100%')
        .height('100%')
        .backgroundColor(Color.Transparent)
        .javaScriptAccess(true)
        .domStorageAccess(true)
        .fileAccess(false)
        .mixedMode(MixedMode.None)
        .zoomAccess(false)
        .onControllerAttached(() => {
          this.attached = true;
          this.showPage();
        })
        .onPageBegin(() => { this.failed = false; })
        .onPageEnd(() => {
          this.controller.runJavaScript(this.soundHold).then(() => {
            this.hold(!this.active);
          }).catch(() => {});
        })
        .onErrorReceive((event: OnErrorReceiveEvent) => {
          if (event.request.isMainFrame()) this.failed = true;
        })
        .onOverrideUrlLoading((request: WebResourceRequest): boolean => {
          const address = request.getRequestUrl();
          if (address === 'about:blank') return false;
          if (address.startsWith('https://screen.toys/firewood')) return false;
          this.external(address);
          return true;
        })
      if (!this.loaded && this.active) {
        LoadingProgress().width(22).height(22)
      } else if (this.failed) {
        Column({ space: Tokens.spaceSm }) {
          Text(this.zh ? '无法加载' : 'Couldn’t load')
            .fontSize(Tokens.textCaption).fontColor(this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground)
          Button(this.zh ? '重试' : 'Try Again')
            .height(32).borderRadius(16).fontSize(Tokens.textCaption)
            .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground)
            .backgroundColor(this.dark ? Palette.pillDark : Palette.pill)
            .onClick(() => {
              this.failed = false;
              this.loaded = false;
              this.showPage();
            })
        }
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark ? Palette.backgroundDark : '#0a000000')
  }
}
