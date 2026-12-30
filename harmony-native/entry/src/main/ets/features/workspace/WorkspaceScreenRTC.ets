import { webview } from '@kit.ArkWeb';
import { Wire } from '../../core/herdr/HerdrModels';

/** A message returned by the trusted local ArkWeb RTC page. */
export type WorkspaceRTCEvent = Record<string, Object>;

/**
 * ArkWeb's WebRTC endpoint for Workspace Screen. The peer is created by the
 * computer, so the phone receives its offer and returns an answer, ICE, video,
 * audio, and the same two input data channels used by iOS and Android.
 *
 * Socket signaling stays in WorkspaceScreenView. Keeping this bridge separate
 * lets that view retain the existing JPEG path and choose it whenever RTC
 * fails or a send cannot use a data channel.
 */
export class WorkspaceScreenRTC {
  readonly controller: webview.WebviewController = new webview.WebviewController();

  private eventHandler: (event: WorkspaceRTCEvent) => void = (_event: WorkspaceRTCEvent): void => {};
  private attached: boolean = false;
  private pageReady: boolean = false;
  private closed: boolean = false;
  private surfaceVisible: boolean = false;
  private surfaceShown: boolean = false;
  private generationValue: number = 0;
  private pending: string[] = [];
  private readonly proxy: WorkspaceRTCProxy = new WorkspaceRTCProxy((raw: string): void => {
    const event = Wire.parseObject(raw);
    if (event !== undefined) {
      this.eventHandler(event);
    }
  });

  setEventHandler(handler: (event: WorkspaceRTCEvent) => void): void {
    this.eventHandler = handler;
  }

  get currentGeneration(): number {
    return this.generationValue;
  }

  /** Opens a signaling generation before rtc_start, so early ICE belongs to it. */
  beginSession(): number {
    this.generationValue += 1;
    return this.generationValue;
  }

  /** Drops the current peer while keeping the hidden Web component reusable. */
  stop(): void {
    const generation = ++this.generationValue;
    this.enqueue(JSON.stringify({ 'op': 'close', 'generation': generation }));
  }

  /** Called when this component's Web controller is attached. */
  attach(): void {
    if (this.attached || this.closed) {
      return;
    }
    this.attached = true;
    try {
      this.controller.registerJavaScriptProxy(this.proxy, 'almaScreenRTCNative', ['event']);
    } catch (_) {
      this.eventHandler({ 'type': 'state', 'state': 'failed' });
    }
  }

  /** Called after the local RTC page has loaded. */
  pageDidLoad(): void {
    if (this.closed) {
      return;
    }
    this.pageReady = true;
    const queued = this.pending;
    this.pending = [];
    for (const command of queued) {
      this.execute(command);
    }
    this.execute(this.surfaceCommand());
  }

  pageFailed(): void {
    this.eventHandler({ 'type': 'state', 'state': 'failed' });
  }

  accept(offer: string, iceServersJson: string, relayOnly: boolean, motion: boolean): void {
    const generation = this.generationValue;
    const message: Record<string, Object> = {
      'op': 'accept',
      'generation': generation,
      'offer': offer,
      'iceServers': iceServersJson,
      'relayOnly': relayOnly,
      'motion': motion,
    };
    this.enqueue(JSON.stringify(message));
  }

  addIce(candidateJson: string): void {
    this.enqueue(JSON.stringify({ 'op': 'ice', 'generation': this.generationValue, 'candidate': candidateJson }));
  }

  setMuted(muted: boolean): void {
    this.enqueue(JSON.stringify({ 'op': 'mute', 'generation': this.generationValue, 'muted': muted }));
  }

  /** Gates first-frame readiness while ArkUI reports this page area visible. */
  setSurfaceVisible(visible: boolean): void {
    this.surfaceVisible = visible;
    if (!visible) this.surfaceShown = false;
    this.enqueue(this.surfaceCommand());
  }

  /** Counts video-frame callbacks only after the video layer is revealed. */
  setSurfaceShown(shown: boolean): void {
    this.surfaceShown = shown && this.surfaceVisible;
    this.enqueue(this.surfaceCommand());
  }

  /**
   * Tries the ordered `input` data channel. Await the result and send the same
   * JSON through `/ws/screen` when it returns false, as the mobile clients do.
   */
  async sendInput(messageJson: string, motion: boolean = false): Promise<boolean> {
    if (!this.pageReady || this.closed) {
      return false;
    }
    const operation = motion ? 'sendMotion' : 'sendInput';
    try {
      const result = await this.controller.runJavaScript(
        `window.AlmaScreenRTC ? window.AlmaScreenRTC.${operation}(${JSON.stringify(messageJson)}) : false`);
      return result === 'true';
    } catch (_) {
      return false;
    }
  }

  close(): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    const generation = ++this.generationValue;
    this.pending = [];
    if (this.pageReady) {
      this.execute(JSON.stringify({ 'op': 'close', 'generation': generation }));
    }
    if (this.attached) {
      try {
        this.controller.deleteJavaScriptRegister('almaScreenRTCNative');
      } catch (_) {
        // The Web component may already be torn down.
      }
    }
    this.attached = false;
    this.pageReady = false;
  }

  private enqueue(command: string): void {
    if (this.closed) {
      return;
    }
    if (!this.pageReady) {
      this.pending.push(command);
      return;
    }
    this.execute(command);
  }

  private execute(command: string): void {
    const encoded = JSON.stringify(command);
    this.controller.runJavaScript(`window.AlmaScreenRTC && window.AlmaScreenRTC.dispatch(${encoded})`)
      .catch(() => {
        if (!this.closed) {
          this.eventHandler({ 'type': 'state', 'state': 'failed' });
        }
      });
  }

  private surfaceCommand(): string {
    return JSON.stringify({ 'op': 'surface', 'visible': this.surfaceVisible, 'shown': this.surfaceShown });
  }
}

/** ArkWeb invokes this object from the local, bundled page only. */
class WorkspaceRTCProxy {
  private readonly deliver: (raw: string) => void;

  constructor(deliver: (raw: string) => void) {
    this.deliver = deliver;
  }

  event(raw: string): void {
    this.deliver(raw);
  }
}

/** Transparent Web layer that paints video only after its first decoded frame. */
@Component
export struct WorkspaceScreenRTCWeb {
  bridge: WorkspaceScreenRTC = new WorkspaceScreenRTC();

  aboutToDisappear(): void {
    this.bridge.close();
  }

  build() {
    Web({ src: $rawfile('workspace_screen_rtc.html'), controller: this.bridge.controller })
      .width('100%')
      .height('100%')
      .backgroundColor(Color.Transparent)
      .javaScriptAccess(true)
      .domStorageAccess(false)
      .hitTestBehavior(HitTestMode.None)
      .onControllerAttached(() => { this.bridge.attach(); })
      .onPageEnd(() => { this.bridge.pageDidLoad(); })
      .onErrorReceive(() => { this.bridge.pageFailed(); })
  }
}
