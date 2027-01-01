import { webview } from '@kit.ArkWeb';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { sensor } from '@kit.SensorServiceKit';
import { Palette, Tokens } from '../../design/Tokens';
import { Haptics } from '../../platform/Haptics';
import { Logger } from '../../platform/Logger';
import { openSystemBrowser } from '../chat/ChatBrowser';
import { AgentGames } from '../../core/herdr/AgentGames';

const GAME_LOAD_TIMEOUT_MS: number = 12000;

/**
 * Host for the exact Cat Trap and Chocolate Chips pages shipped by both
 * phone clients (`AgentGames/cat` and `AgentGames/cookie`), plus Bubble Wrap's
 * source-matched touch page. The pages own their game rules, artwork and
 * animation; this bridge carries the same save, score, link and haptic
 * messages as iOS `WebGame.swift` / `BubbleWrap.swift` and Android
 * `WebGame.kt` / `BubbleFilm.kt`.
 */
@Component
export struct AgentGameWebView {
  @Prop game: string = 'cat';
  @Prop @Watch('updateTheme') dark: boolean = false;
  @Prop zh: boolean = false;
  onScore: ((score: string) => void) | undefined = undefined;

  @State private loading: boolean = true;
  @State private failed: boolean = false;
  private controller: webview.WebviewController = new webview.WebviewController();
  private host: AgentGameWebHost = new AgentGameWebHost();
  private context: common.UIAbilityContext | undefined = undefined;
  private loadTimer: number = -1;
  private readonly prefsName: string = AgentGames.PREFS_NAME;

  aboutToAppear(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    this.context = context;
    let store: preferences.Preferences | undefined;
    try {
      if (context !== undefined) store = preferences.getPreferencesSync(context, { name: this.prefsName });
    } catch (_) {
      Logger.warn('agent game preferences unavailable');
    }
    this.host.configure(this.folder(), store, context, this.controller,
      (score: string) => { this.onScore?.(score); }, () => { this.pageReady(); });
    this.waitForGame();
  }

  aboutToDisappear(): void {
    this.clearLoadTimer();
    this.host.stopGyroscope();
  }

  private folder(): string {
    return this.game === 'cookie' || this.game === 'bubbles' ? this.game : 'cat';
  }

  private origin(): string {
    return `https://alma-${this.folder()}.local/`;
  }

  private url(): string {
    const language = this.zh ? 'zh' : 'en';
    const theme = this.dark ? 'dark' : 'light';
    return `${this.origin()}index.html?lang=${language}&theme=${theme}`;
  }

  // Serve the page and its relative assets on one local origin, like Android.
  private asset(request: WebResourceRequest): WebResourceResponse {
    const response = new WebResourceResponse();
    const url = request.getRequestUrl();
    if (url.startsWith(this.origin())) {
      const path = url.slice(this.origin().length).split(/[?#]/, 1)[0];
      const folder = this.folder();
      const allowed = path === 'index.html' ||
        (folder === 'bubbles' && /^((intact|popped)\.webp|pop\d{2}\.wav)$/.test(path)) ||
        (folder === 'cookie' && /^(a\/[a-zA-Z0-9_-]+\.webp|s\/[a-zA-Z0-9_-]+\.wav)$/.test(path));
      const resources = this.context?.resourceManager;
      if (allowed && resources !== undefined) {
        try {
          const data = resources.getRawFileContentSync(`agent_games/${folder}/${path}`);
          response.setResponseData(data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength) as ArrayBuffer);
          response.setResponseMimeType(path === 'index.html' ? 'text/html' :
            path.endsWith('.webp') ? 'image/webp' : 'audio/wav');
          if (path === 'index.html') response.setResponseEncoding('utf-8');
          response.setResponseCode(200);
          response.setReasonMessage('OK');
          return response;
        } catch (_) {
          Logger.warn(`could not read game asset ${folder}/${path}`);
        }
      }
    }
    response.setResponseData('');
    response.setResponseMimeType('text/plain');
    response.setResponseCode(404);
    response.setReasonMessage('Not Found');
    return response;
  }

  private waitForGame(): void {
    this.clearLoadTimer();
    this.loading = true;
    this.failed = false;
    this.loadTimer = setTimeout(() => { this.pageFailed(); }, GAME_LOAD_TIMEOUT_MS);
  }

  private clearLoadTimer(): void {
    if (this.loadTimer !== -1) clearTimeout(this.loadTimer);
    this.loadTimer = -1;
  }

  private pageReady(): void {
    this.clearLoadTimer();
    this.loading = false;
    this.failed = false;
    this.updateTheme();
  }

  private pageFailed(): void {
    this.clearLoadTimer();
    this.loading = false;
    this.failed = true;
  }

  private retry(): void {
    this.waitForGame();
    try {
      this.controller.loadUrl(this.url());
    } catch (_) {
      this.pageFailed();
    }
  }

  private updateTheme(): void {
    if (this.loading || this.failed) return;
    const theme = this.dark ? 'dark' : 'light';
    this.controller.runJavaScript(`window.__setTheme && __setTheme('${theme}')`).catch(() => {});
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Web({ src: this.url(), controller: this.controller, renderMode: RenderMode.SYNC_RENDER })
        .id(`agentGamePage-${this.game}`)
        .width('100%')
        .height('100%')
        .backgroundColor(Color.Transparent)
        .javaScriptAccess(true)
        .domStorageAccess(false)
        .fileAccess(false)
        .mixedMode(MixedMode.None)
        .zoomAccess(false)
        .javaScriptProxy({ object: this.host, name: 'AlmaHost', methodList: ['load'],
          asyncMethodList: ['post'], controller: this.controller })
        .onInterceptRequest((event: OnInterceptRequestEvent): WebResourceResponse => {
          return this.asset(event.request);
        })
        .onOverrideUrlLoading((request: WebResourceRequest): boolean => {
          return !request.getRequestUrl().startsWith(this.origin());
        })
        .onErrorReceive((event: OnErrorReceiveEvent) => {
          if (event.request.isMainFrame()) this.pageFailed();
        })
        .onHttpErrorReceive((event: OnHttpErrorReceiveEvent) => {
          if (event.request.isMainFrame()) this.pageFailed();
        })
      if (this.loading || this.failed) {
        Column({ space: Tokens.spaceSm }) {
          if (this.failed) {
            Text(this.zh ? '小游戏无法加载' : 'Couldn’t load the game')
              .fontSize(Tokens.textBody)
              .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground)
            Button(this.zh ? '重试' : 'Try Again')
              .height(36)
              .padding({ left: 14, right: 14 })
              .borderRadius(18)
              .fontSize(Tokens.textCaption)
              .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
              .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
              .onClick(() => this.retry())
          } else {
            LoadingProgress().width(24).height(24)
            Text(this.zh ? '正在加载小游戏…' : 'Loading game…')
              .fontSize(Tokens.textCaption)
              .fontColor(this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground)
          }
        }
        .alignItems(HorizontalAlign.Center)
        .padding(Tokens.spaceLg)
        .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
      }
    }
    .width('100%')
    .height('100%')
  }
}

/** JS messages from the shared game page. */
class AgentGameWebHost {
  private game: string = 'cat';
  private store: preferences.Preferences | undefined = undefined;
  private context: common.UIAbilityContext | undefined = undefined;
  private controller: webview.WebviewController | undefined = undefined;
  private scoreChanged: ((score: string) => void) | undefined = undefined;
  private ready: (() => void) | undefined = undefined;
  private lastHaptic: number = 0;
  private gyroActive: boolean = false;
  private gyroListener: (data: sensor.GyroscopeResponse) => void = (data: sensor.GyroscopeResponse) => {
    const rate = Math.abs(data.z) >= Math.abs(data.x) ? data.z : -data.x;
    this.controller?.runJavaScript(`window.__agentGyro && __agentGyro(${rate})`).catch(() => {});
  };

  configure(game: string, store: preferences.Preferences | undefined, context: common.UIAbilityContext | undefined,
    controller: webview.WebviewController, scoreChanged: (score: string) => void, ready: () => void): void {
    this.game = game;
    this.store = store;
    this.context = context;
    this.controller = controller;
    this.scoreChanged = scoreChanged;
    this.ready = ready;
  }

  load(requested?: string): string {
    let key = this.game === 'bubbles' ? 'agentGames.bubbles.sheet' : `agentGames.${this.game}.save`;
    if (this.game === 'bubbles' && (requested === 'agentGames.bubbles.kept' || requested === 'bubbleWrap.total')) {
      key = requested;
    }
    let raw = '';
    try {
      raw = String(this.store?.getSync(key, '') ?? '');
    } catch (_) {
      raw = '';
    }
    if (raw.length === 0 || raw.length >= 200_000) return 'null';
    if (key === 'bubbleWrap.total' && /^\d+$/.test(raw)) return raw;
    try {
      const value = JSON.parse(raw) as Object;
      return value !== null && typeof value === 'object' && !Array.isArray(value) || Array.isArray(value) ? raw : 'null';
    } catch (e) {
      return 'null';
    }
  }

  post(raw: string): void {
    if (raw.length === 0 || raw.length >= 200_000) return;
    let message: Record<string, Object>;
    try {
      message = JSON.parse(raw) as Record<string, Object>;
    } catch (e) {
      return;
    }
    const type = String(message['t'] ?? '');
    if (type === 'ready') {
      this.ready?.();
    } else if (type === 'score') {
      const score = message['text'];
      if (typeof score === 'string') this.scoreChanged?.(score);
    } else if (type === 'save') {
      const value = message['json'];
      if (typeof value === 'string' && value.length > 0 && value.length < 200_000) {
        const requested = message['key'];
        const key = typeof requested === 'string' && this.game === 'bubbles' &&
          (requested === 'agentGames.bubbles.sheet' || requested === 'agentGames.bubbles.kept' || requested === 'bubbleWrap.total')
          ? requested as string
          : this.game === 'bubbles' ? 'agentGames.bubbles.sheet' : `agentGames.${this.game}.save`;
        this.persist(key, value);
      }
    } else if (type === 'open') {
      const address = message['url'];
      if (this.context !== undefined && typeof address === 'string' && address.startsWith('https://')) {
        openSystemBrowser(this.context, address).catch(() => {});
      }
    } else if (type === 'haptic') {
      const rawMs = Number(message['ms'] ?? 10);
      const ms = Number.isFinite(rawMs) ? rawMs : 10;
      const now = Date.now();
      if (!(ms < 6 && now - this.lastHaptic < 50)) {
        this.lastHaptic = now;
        if (ms < 6) Haptics.tick(6);
        else if (ms < 12) Haptics.tick(10);
        else if (ms < 20) Haptics.tick(20);
        else Haptics.tick(30);
      }
    } else if (type === 'gyro' && this.game === 'bubbles') {
      if (message['on'] === true) this.startGyroscope();
      else this.stopGyroscope();
    }
  }

  startGyroscope(): void {
    if (this.gyroActive) return;
    try {
      sensor.on(sensor.SensorId.GYROSCOPE, this.gyroListener, { interval: 'game' });
      this.gyroActive = true;
    } catch (e) {
      Logger.warn('Bubble Wrap gyroscope unavailable');
    }
  }

  stopGyroscope(): void {
    if (!this.gyroActive) return;
    try {
      sensor.off(sensor.SensorId.GYROSCOPE, this.gyroListener);
    } catch (e) {
      Logger.warn('Bubble Wrap gyroscope could not stop');
    }
    this.gyroActive = false;
  }

  private persist(key: string, value: string): void {
    const store = this.store;
    if (store === undefined) return;
    store.put(key, value)
      .then(() => store.flush())
      .catch(() => { Logger.warn('agent game save failed'); });
  }
}
