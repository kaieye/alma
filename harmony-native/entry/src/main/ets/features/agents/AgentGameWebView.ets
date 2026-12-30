import { webview } from '@kit.ArkWeb';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { sensor } from '@kit.SensorServiceKit';
import { Haptics } from '../../platform/Haptics';
import { Logger } from '../../platform/Logger';
import { openSystemBrowser } from '../chat/ChatBrowser';
import { AgentGames } from '../../core/herdr/AgentGames';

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
  @Prop dark: boolean = false;
  @Prop zh: boolean = false;
  onScore: ((score: string) => void) | undefined = undefined;

  @State private ready: boolean = false;
  private controller: webview.WebviewController = new webview.WebviewController();
  private host: AgentGameWebHost | undefined = undefined;
  private readonly prefsName: string = AgentGames.PREFS_NAME;

  aboutToAppear(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (context === undefined) return;
    try {
      const store = preferences.getPreferencesSync(context, { name: this.prefsName });
      this.host = new AgentGameWebHost(this.game, store, context, this.controller, (score: string) => {
        this.onScore?.(score);
      });
    } catch (e) {
      Logger.warn('agent game preferences unavailable');
      this.host = new AgentGameWebHost(this.game, undefined, context, this.controller, (score: string) => {
        this.onScore?.(score);
      });
    }
  }

  aboutToDisappear(): void {
    this.ready = false;
    this.host?.stopGyroscope();
    try {
      this.controller.deleteJavaScriptRegister('AlmaHost');
      // Stops page audio before the underlying Web component is collected.
      this.controller.loadUrl('about:blank');
    } catch (_) {}
  }

  private url(): string {
    const language = this.zh ? 'zh' : 'en';
    const theme = this.dark ? 'dark' : 'light';
    const folder = this.game === 'cookie' ? 'cookie' : this.game === 'bubbles' ? 'bubbles' : 'cat';
    return `resource://rawfile/agent_games/${folder}/index.html?lang=${language}&theme=${theme}`;
  }

  private attach(): void {
    if (this.host === undefined) return;
    try {
      this.controller.registerJavaScriptProxy(this.host, 'AlmaHost', ['post', 'load']);
      this.controller.loadUrl(this.url());
    } catch (e) {
      Logger.warn('agent game web bridge unavailable');
    }
  }

  private changed(): void {
    if (!this.ready) return;
    const theme = this.dark ? 'dark' : 'light';
    this.controller.runJavaScript(`window.__setTheme && __setTheme('${theme}')`).catch(() => {});
  }

  build() {
    Web({ src: 'about:blank', controller: this.controller })
      .width('100%')
      .height('100%')
      .backgroundColor(Color.Transparent)
      .javaScriptAccess(true)
      .domStorageAccess(false)
      .fileAccess(false)
      .mixedMode(MixedMode.None)
      .zoomAccess(false)
      .onControllerAttached(() => { this.attach(); })
      .onPageEnd(() => { this.ready = true; this.changed(); })
      .onOverrideUrlLoading((request: WebResourceRequest): boolean => {
        const address = request.getRequestUrl();
        return !address.startsWith('resource://rawfile/agent_games/') && address !== 'about:blank';
      })
      .onErrorReceive(() => { this.ready = false; });
  }
}

/** JS messages from the shared game page. */
class AgentGameWebHost {
  private readonly game: string;
  private readonly store: preferences.Preferences | undefined;
  private readonly context: common.UIAbilityContext;
  private readonly controller: webview.WebviewController;
  private readonly scoreChanged: (score: string) => void;
  private lastHaptic: number = 0;
  private gyroActive: boolean = false;
  private gyroListener: (data: sensor.GyroscopeResponse) => void = (data: sensor.GyroscopeResponse) => {
    const rate = Math.abs(data.z) >= Math.abs(data.x) ? data.z : -data.x;
    this.controller.runJavaScript(`window.__agentGyro && __agentGyro(${rate})`).catch(() => {});
  };

  constructor(game: string, store: preferences.Preferences | undefined, context: common.UIAbilityContext,
    controller: webview.WebviewController, scoreChanged: (score: string) => void) {
    this.game = game === 'cookie' || game === 'bubbles' ? game : 'cat';
    this.store = store;
    this.context = context;
    this.controller = controller;
    this.scoreChanged = scoreChanged;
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
    if (type === 'score') {
      const score = message['text'];
      if (typeof score === 'string') this.scoreChanged(score);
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
      if (typeof address === 'string' && address.startsWith('https://')) {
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
