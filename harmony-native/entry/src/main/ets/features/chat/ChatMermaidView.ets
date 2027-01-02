import { webview } from '@kit.ArkWeb';
import { resourceText } from '../../design/SafeText';
import { pasteboard } from '@kit.BasicServicesKit';
import { Wire } from '../../core/herdr/HerdrModels';
import { IconButton } from '../../design/Controls';
import { pressCurve, pressDuration } from '../../design/Glass';
import { Palette, Tokens } from '../../design/Tokens';
import { Haptics } from '../../platform/Haptics';
import { SettingsStore } from '../settings/SettingsStore';
import { MermaidState } from '../../core/chat/MermaidState';

/** Keeps rows stable when the chat recycles a diagram, like both phone clients. */
class ChatMermaidCache {
  static readonly heights: Map<string, number> = new Map<string, number>();
  static readonly failed: Set<string> = new Set<string>();

  static key(code: string, dark: boolean): string {
    return MermaidState.key(code, dark);
  }
}

/** Mermaid renders only in the trusted local page bundled with this client. */
@Component
export struct ChatMermaidView {
  @Prop @Watch('refreshCache') code: string = '';
  @Prop @Watch('refreshCache') dark: boolean = false;

  @State private diagramHeight: number = 120;
  @State private measured: boolean = false;
  @State private failed: boolean = false;
  @State private showCode: boolean = false;
  @State private full: boolean = false;
  @State private copied: boolean = false;
  @State private copiedAt: number = 0;
  private copiedTimer: number = -1;
  private cacheKey: string = '';

  aboutToAppear(): void {
    this.refreshCache();
  }

  aboutToDisappear(): void {
    if (this.copiedTimer >= 0) {
      clearTimeout(this.copiedTimer);
      this.copiedTimer = -1;
    }
  }

  private refreshCache(): void {
    const key = ChatMermaidCache.key(this.code, this.dark);
    if (key === this.cacheKey) return;
    this.cacheKey = key;
    const cachedHeight = ChatMermaidCache.heights.get(key);
    this.diagramHeight = cachedHeight ?? 120;
    this.measured = cachedHeight !== undefined;
    this.failed = ChatMermaidCache.failed.has(key);
  }

  private label(resource: Resource, fallback: string): string {
    return resourceText(this.getUIContext().getHostContext()?.resourceManager, resource, fallback);
  }

  private surfaceColor(): string {
    return this.dark ? Palette.codeBlockDark : Palette.codeBlock;
  }

  private foreground(): string {
    return this.dark ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  build() {
    Column() {
      if (this.failed) {
        this.sourceBlock();
      } else {
        this.header();
        Rect()
          .width('100%')
          .height(0.7)
          .fill(this.dark ? Palette.borderDark : Palette.border);
        Stack({ alignContent: Alignment.TopStart }) {
          if (this.showCode) {
            Scroll() {
              this.sourceText();
            }
            .width('100%')
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off);
          } else {
            Stack({ alignContent: Alignment.Center }) {
              ChatMermaidWeb({
                code: this.code,
                dark: this.dark,
                full: false,
                onSize: (height: number): void => {
                  const accepted = MermaidState.acceptHeight(this.diagramHeight, height);
                  if (accepted !== this.diagramHeight) {
                    this.diagramHeight = accepted;
                    ChatMermaidCache.heights.set(this.cacheKey, accepted);
                  }
                  if (height > 0) this.measured = true;
                },
                onError: (): void => {
                  ChatMermaidCache.failed.add(this.cacheKey);
                  this.failed = true;
                }
              })
                .width('100%')
                .height(this.diagramHeight)
              if (!this.measured) {
                LoadingProgress().width(22).height(22)
              }
            }
            .width('100%')
            .height(this.diagramHeight)
            .hitTestBehavior(HitTestMode.Block)
            .onClick(() => { this.full = true; })
            .accessibilityText(this.label($r('app.string.chat_mermaid_open'), 'Open diagram'));
          }
          MermaidCopySweep({ copiedAt: this.copiedAt, dark: this.dark })
          .width('100%')
          .height('100%');
        }
        .width('100%');
      }
    }
    .width('100%')
    .backgroundColor(this.surfaceColor())
    .borderRadius(Tokens.radiusCard)
    .border({ width: 0.8, color: this.dark ? Palette.borderDark : Palette.border })
    .bindContentCover(this.full, this.fullScreen(), {
      modalTransition: ModalTransition.DEFAULT,
      enableSafeArea: true,
      onWillDismiss: (action: DismissContentCoverAction) => { action.dismiss(); },
      onDisappear: () => { this.full = false; }
    });
  }

  @Builder
  private header() {
    Row({ space: 2 }) {
      Text('mermaid')
        .fontSize(Tokens.textCaption)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.secondary());
      Blank();
      MermaidHeaderButton({
        icon: this.showCode ? $r('app.media.mermaid_points3') : $r('app.media.mermaid_code_xml'),
        iconSize: 14,
        dark: this.dark,
        label: this.label(this.showCode
          ? $r('app.string.chat_mermaid_show_diagram')
          : $r('app.string.chat_mermaid_show_source'), this.showCode ? 'Show diagram' : 'Show source'),
        onTap: () => { this.showCode = !this.showCode; }
      });
      MermaidHeaderButton({
        icon: this.copied ? $r('app.media.mermaid_check') : $r('app.media.mermaid_doc_on_doc'),
        iconSize: 15,
        tint: this.copied ? (this.dark ? '#8DB19A' : '#62846D') : '',
        dark: this.dark,
        label: this.label(this.copied
          ? $r('app.string.chat_mermaid_copied')
          : $r('app.string.chat_mermaid_copy'), this.copied ? 'Copied diagram source' : 'Copy diagram source'),
        onTap: () => { this.copySource(); }
      });
    }
    .width('100%')
    .height(36)
    .alignItems(VerticalAlign.Center)
    .padding({ left: 12, right: 12 });
  }

  @Builder
  private sourceBlock() {
    Column() {
      Row() {
        Text('mermaid')
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary());
        Blank();
        MermaidHeaderButton({
          icon: this.copied ? $r('app.media.mermaid_check') : $r('app.media.mermaid_doc_on_doc'),
          iconSize: 15,
          tint: this.copied ? (this.dark ? '#8DB19A' : '#62846D') : '',
          dark: this.dark,
          label: this.label(this.copied
            ? $r('app.string.chat_mermaid_copied')
            : $r('app.string.chat_mermaid_copy'), this.copied ? 'Copied diagram source' : 'Copy diagram source'),
          onTap: () => { this.copySource(); }
        });
      }
      .width('100%')
      .height(36)
      .alignItems(VerticalAlign.Center)
      .padding({ left: 12, right: 12 });
      Rect()
        .width('100%')
        .height(0.7)
        .fill(this.dark ? Palette.borderDark : Palette.border);
      Stack({ alignContent: Alignment.TopStart }) {
        Scroll() {
          this.sourceText();
        }
        .width('100%')
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off);
        MermaidCopySweep({ copiedAt: this.copiedAt, dark: this.dark })
          .width('100%')
          .height('100%');
      }
      .width('100%');
    }
    .width('100%');
  }

  @Builder
  private sourceText() {
    // Both phone clients pass "mermaid" to their shared code highlighter.
    // Harmony has no shared code highlighter, so preserve the source as text.
    Text(this.code)
      .fontSize(Tokens.textCaption)
      .fontFamily('monospace')
      .fontColor(this.foreground())
      .width('100%')
      .padding(Tokens.spaceMd);
  }

  @Builder
  private fullScreen() {
    Stack({ alignContent: Alignment.TopEnd }) {
      ChatMermaidWeb({
        code: this.code,
        dark: this.dark,
        full: true,
        onSize: (_height: number): void => {}
      })
        .width('100%')
        .height('100%');
      IconButton({
        icon: $r('sys.symbol.xmark'),
        iconSize: 18,
        diameter: 40,
        dark: this.dark,
        filled: true,
        haptic: false,
        label: this.label($r('app.string.chat_mermaid_close'), 'Close diagram'),
        onTap: () => { this.full = false; }
      })
        .margin({ top: Tokens.spaceMd, right: Tokens.spaceMd });
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.surfaceColor());
  }

  private copySource(): void {
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.code);
    pasteboard.getSystemPasteboard().setData(data).then(() => {
      this.copied = true;
      this.copiedAt = Date.now();
      Haptics.light();
      if (this.copiedTimer >= 0) clearTimeout(this.copiedTimer);
      this.copiedTimer = setTimeout(() => {
        this.copied = false;
        this.copiedTimer = -1;
      }, MermaidState.copiedMs);
    }).catch(() => {});
  }
}

/** Diagram/source/copy actions use the same SF-mapped outlines as Android. */
@Component
struct MermaidHeaderButton {
  @Prop icon: Resource = $r('app.media.mermaid_code_xml');
  @Prop iconSize: number = 15;
  @Prop tint: string = '';
  @Prop dark: boolean = false;
  @Prop label: string = '';
  onTap: (() => void) | undefined = undefined;

  @State private pressed: boolean = false;

  private color(): string {
    if (this.tint.length > 0) return this.tint;
    return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  private reduceMotion(): boolean {
    return SettingsStore.reduceMotionEnabled();
  }

  build() {
    Row() {
      Image(this.icon)
        .width(this.iconSize)
        .height(this.iconSize)
        .objectFit(ImageFit.Contain)
        .fillColor(this.color());
    }
    .width(28)
    .height(24)
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .borderRadius(16)
    .scale({
      x: this.reduceMotion() || !this.pressed ? 1 : 0.92,
      y: this.reduceMotion() || !this.pressed ? 1 : 0.92
    })
    .opacity(this.pressed ? 0.75 : 1)
    .animation({
      duration: this.reduceMotion() ? 120 : pressDuration(this.pressed),
      curve: this.reduceMotion() ? Curve.EaseOut : pressCurve(this.pressed)
    })
    .accessibilityText(this.label)
    .onTouch((event: TouchEvent) => {
      if (event.type === TouchType.Down) {
        this.pressed = true;
        return;
      }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) this.pressed = false;
    })
    .onClick(() => { this.onTap?.(); });
  }
}

/** Monochrome top-to-bottom confirmation sweep from iOS/Android copySweep. */
@Component
struct MermaidCopySweep {
  @Prop @Watch('inputsChanged') copiedAt: number = 0;
  @Prop @Watch('inputsChanged') dark: boolean = false;

  private readonly settings: RenderingContextSettings = new RenderingContextSettings(true);
  private readonly context: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private ready: boolean = false;
  private canvasWidth: number = 0;
  private canvasHeight: number = 0;
  private frameTimer: number = -1;

  aboutToAppear(): void {
    this.sync();
  }

  aboutToDisappear(): void {
    this.stop();
  }

  build() {
    Canvas(this.context)
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.None)
      .onReady(() => {
        this.ready = true;
        this.canvasWidth = this.context.width;
        this.canvasHeight = this.context.height;
        this.sync();
      })
      .onAreaChange((_before: Area, after: Area) => {
        this.canvasWidth = Number(after.width);
        this.canvasHeight = Number(after.height);
        this.paint();
      })
  }

  private inputsChanged(): void {
    this.sync();
  }

  private sync(): void {
    this.stop();
    this.paint();
    if (!this.ready || this.copiedAt <= 0) return;
    const elapsed = Date.now() - this.copiedAt;
    const total = this.plainEffects() ? 320 : 960;
    if (elapsed < 0 || elapsed >= total) return;
    this.frameTimer = setInterval(() => { this.paint(); }, 33);
  }

  private stop(): void {
    if (this.frameTimer >= 0) {
      clearInterval(this.frameTimer);
      this.frameTimer = -1;
    }
  }

  private plainEffects(): boolean {
    return !SettingsStore.visualEffectsEnabled() || SettingsStore.reduceMotionEnabled();
  }

  private alpha(elapsed: number, index: number, count: number, reduce: boolean): number {
    const easeOut = (value: number): number => {
      const t = Math.min(Math.max(value, 0), 1);
      const u = 1 - t;
      return 1 - u * u * u;
    };
    if (reduce) {
      if (elapsed >= 0.32) return 0;
      return 0.55 * (1 - easeOut(elapsed / 0.32));
    }
    if (elapsed >= 0.96) return 0;
    const inWindow = 0.34 - 0.11;
    const start = count > 1 ? inWindow * index / (count - 1) : 0;
    if (elapsed <= start) return 0;
    const fadeIn = elapsed < start + 0.11 ? easeOut((elapsed - start) / 0.11) : 1;
    const fadeStart = 0.34 + 0.20;
    if (elapsed <= fadeStart) return fadeIn;
    return fadeIn * (1 - easeOut((elapsed - fadeStart) / 0.42));
  }

  private paint(): void {
    if (!this.ready || this.canvasWidth <= 0 || this.canvasHeight <= 0) return;
    this.context.clearRect(0, 0, this.canvasWidth, this.canvasHeight);
    if (this.copiedAt <= 0) return;
    const elapsed = (Date.now() - this.copiedAt) / 1000;
    const reduce = this.plainEffects();
    const total = reduce ? 0.32 : 0.96;
    if (elapsed < 0 || elapsed >= total) {
      this.stop();
      return;
    }
    const peak = this.dark ? 0.125 : 0.105;
    this.context.fillStyle = this.dark ? '#ffffff' : '#000000';
    if (reduce) {
      const alpha = this.alpha(elapsed, 0, 1, true);
      if (alpha > 0.004) {
        this.context.globalAlpha = peak * alpha;
        this.context.fillRect(0, 0, this.canvasWidth, this.canvasHeight);
        this.context.globalAlpha = 1;
      }
      return;
    }
    const hasInset = this.canvasHeight - 20 >= 12;
    const usableHeight = hasInset ? this.canvasHeight - 20 : this.canvasHeight;
    const top = hasInset ? 10 : 0;
    const count = Math.min(48, Math.max(1, Math.ceil(usableHeight / 20)));
    const bandHeight = usableHeight / count;
    const padX = Math.min(8, this.canvasWidth * 0.04);
    const width = this.canvasWidth - 2 * padX;
    const gap = bandHeight > 6 ? 1 : 0;
    for (let index = 0; index < count; index++) {
      const alpha = this.alpha(elapsed, index, count, false);
      if (alpha <= 0.004) continue;
      const y = top + index * bandHeight;
      const height = Math.min(bandHeight - gap, top + usableHeight - y);
      if (height <= 0) continue;
      this.context.globalAlpha = peak * alpha;
      this.drawRoundedBand(padX, y, width, height);
    }
    this.context.globalAlpha = 1;
  }

  /** Same 4 dp rounded bands as Android; arcTo keeps this available below API 20. */
  private drawRoundedBand(x: number, y: number, width: number, height: number): void {
    const radius = Math.min(4, width / 2, height / 2);
    const right = x + width;
    const bottom = y + height;
    this.context.beginPath();
    this.context.moveTo(x + radius, y);
    this.context.lineTo(right - radius, y);
    this.context.arcTo(right, y, right, y + radius, radius);
    this.context.lineTo(right, bottom - radius);
    this.context.arcTo(right, bottom, right - radius, bottom, radius);
    this.context.lineTo(x + radius, bottom);
    this.context.arcTo(x, bottom, x, bottom - radius, radius);
    this.context.lineTo(x, y + radius);
    this.context.arcTo(x, y, x + radius, y, radius);
    this.context.closePath();
    this.context.fill();
  }
}

@Component
struct ChatMermaidWeb {
  @Prop @Watch('refreshPage') code: string = '';
  @Prop @Watch('refreshPage') dark: boolean = false;
  @Prop full: boolean = false;
  onSize: (height: number) => void = (_height: number): void => {};
  onError: () => void = (): void => {};

  private readonly controller: webview.WebviewController = new webview.WebviewController();
  private readonly proxy: ChatMermaidProxy = new ChatMermaidProxy((raw: string): void => {
    this.receive(raw);
  });
  private attached: boolean = false;
  private ready: boolean = false;
  private closed: boolean = false;
  private generation: number = 0;

  aboutToDisappear(): void {
    this.closed = true;
    this.ready = false;
    if (this.attached) {
      try {
        this.controller.deleteJavaScriptRegister('almaMermaidNative');
      } catch (_) {
        // The Web component may already have been torn down.
      }
    }
    this.attached = false;
  }

  private refreshPage(): void {
    if (!this.ready || this.closed) return;
    this.generation += 1;
    const code = JSON.stringify(this.code).replace(/\u2028/g, '\\u2028').replace(/\u2029/g, '\\u2029');
    const script = `window.AlmaMermaidPage && window.AlmaMermaidPage.render(${code}, ${this.dark}, ${this.full}, ${this.generation})`;
    this.controller.runJavaScript(script).catch(() => { this.onError(); });
  }

  private receive(raw: string): void {
    if (this.closed) return;
    const event = Wire.parseObject(raw);
    if (event === undefined) return;
    const eventGeneration = Wire.num(event, 'generation');
    if (eventGeneration !== undefined && eventGeneration !== this.generation) return;
    const type = Wire.str(event, 'type');
    if (type === 'size') {
      const height = Wire.num(event, 'height');
      if (height !== undefined && height > 0) this.onSize(Math.ceil(height));
    } else if (type === 'error') {
      this.onError();
    }
  }

  build() {
    Web({ src: $rawfile('chat_mermaid.html'), controller: this.controller })
      .width('100%')
      .height('100%')
      .backgroundColor(Color.Transparent)
      .javaScriptAccess(true)
      .domStorageAccess(false)
      .fileAccess(false)
      .mixedMode(MixedMode.None)
      .zoomAccess(this.full)
      .hitTestBehavior(this.full ? HitTestMode.Default : HitTestMode.None)
      .onControllerAttached(() => {
        if (this.attached || this.closed) return;
        this.attached = true;
        try {
          this.controller.registerJavaScriptProxy(this.proxy, 'almaMermaidNative', ['event']);
        } catch (_) {
          this.onError();
        }
      })
      .onPageEnd(() => {
        this.ready = true;
        this.refreshPage();
      })
      .onOverrideUrlLoading((request: WebResourceRequest): boolean => {
        return !request.getRequestUrl().startsWith('resource://rawfile/chat_mermaid.');
      })
      .onErrorReceive(() => { this.onError(); });
  }
}

class ChatMermaidProxy {
  private readonly deliver: (raw: string) => void;

  constructor(deliver: (raw: string) => void) {
    this.deliver = deliver;
  }

  event(raw: string): void {
    this.deliver(raw);
  }
}
