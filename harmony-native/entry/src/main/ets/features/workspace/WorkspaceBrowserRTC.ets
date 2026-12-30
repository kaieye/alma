import { webview } from '@kit.ArkWeb';
import { Wire } from '../../core/herdr/HerdrModels';

/** A message returned by the local ArkWeb Browser RTC page. */
export type WorkspaceBrowserRTCEvent = Record<string, Object>;

/** ArkWeb endpoint for the computer's workspace browser WebRTC stream. */
export class WorkspaceBrowserRTC {
  readonly controller: webview.WebviewController = new webview.WebviewController();

  private eventHandler: (event: WorkspaceBrowserRTCEvent) => void = (_event: WorkspaceBrowserRTCEvent): void => {};
  private attached: boolean = false;
  private pageReady: boolean = false;
  private closed: boolean = false;
  private pending: string[] = [];
  private readonly proxy: WorkspaceBrowserRTCProxy = new WorkspaceBrowserRTCProxy((raw: string): void => {
    const event = Wire.parseObject(raw);
    if (event !== undefined) this.eventHandler(event);
  });

  setEventHandler(handler: (event: WorkspaceBrowserRTCEvent) => void): void {
    this.eventHandler = handler;
  }

  stop(): void {
    this.pending = [];
    this.enqueue(JSON.stringify({ 'op': 'close' }));
  }

  attach(): void {
    if (this.attached || this.closed) return;
    this.attached = true;
    try {
      this.controller.registerJavaScriptProxy(this.proxy, 'almaBrowserRTCNative', ['event']);
    } catch (_) {
      this.eventHandler({ 'type': 'state', 'state': 'failed' });
    }
  }

  pageDidLoad(): void {
    if (this.closed) return;
    this.pageReady = true;
    const queued = this.pending;
    this.pending = [];
    for (const command of queued) this.execute(command);
  }

  pageFailed(): void {
    this.eventHandler({ 'type': 'state', 'state': 'failed' });
  }

  accept(offer: string, iceServersJson: string, relayOnly: boolean): void {
    const message: Record<string, Object> = {
      'op': 'accept',
      'offer': offer,
      'iceServers': iceServersJson,
      'relayOnly': relayOnly,
    };
    this.enqueue(JSON.stringify(message));
  }

  addIce(candidateJson: string): void {
    this.enqueue(JSON.stringify({ 'op': 'ice', 'candidate': candidateJson }));
  }

  async sendInput(messageJson: string): Promise<boolean> {
    if (!this.pageReady || this.closed) return false;
    try {
      const result = await this.controller.runJavaScript(
        `window.AlmaBrowserRTC ? window.AlmaBrowserRTC.sendInput(${JSON.stringify(messageJson)}) : false`);
      return result === 'true';
    } catch (_) {
      return false;
    }
  }

  close(): void {
    if (this.closed) return;
    this.closed = true;
    this.pending = [];
    if (this.pageReady) this.execute(JSON.stringify({ 'op': 'close' }));
    if (this.attached) {
      try {
        this.controller.deleteJavaScriptRegister('almaBrowserRTCNative');
      } catch (_) {
        // The Web component may already be torn down.
      }
    }
    this.attached = false;
    this.pageReady = false;
  }

  private enqueue(command: string): void {
    if (this.closed) return;
    if (!this.pageReady) {
      this.pending.push(command);
      return;
    }
    this.execute(command);
  }

  private execute(command: string): void {
    const encoded = JSON.stringify(command);
    this.controller.runJavaScript(`window.AlmaBrowserRTC && window.AlmaBrowserRTC.dispatch(${encoded})`)
      .catch(() => {
        if (!this.closed) this.eventHandler({ 'type': 'state', 'state': 'failed' });
      });
  }
}

class WorkspaceBrowserRTCProxy {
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
export struct WorkspaceBrowserRTCWeb {
  bridge: WorkspaceBrowserRTC = new WorkspaceBrowserRTC();

  aboutToDisappear(): void {
    this.bridge.close();
  }

  build() {
    Web({ src: $rawfile('workspace_browser_rtc.html'), controller: this.bridge.controller })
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
