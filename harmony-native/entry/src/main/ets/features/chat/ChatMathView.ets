import { webview } from '@kit.ArkWeb';
import { Wire } from '../../core/herdr/HerdrModels';
import { Palette } from '../../design/Tokens';

export class ChatMathRaster {
  readonly dataUrl: string;
  readonly width: number;
  readonly height: number;

  constructor(dataUrl: string, width: number, height: number) {
    this.dataUrl = dataUrl;
    this.width = width;
    this.height = height;
  }
}

/** MathJax output shared by inline and display formulas, keyed like phone caches. */
export class ChatMathCache {
  private static readonly MAX_RASTERS: number = 160;
  static readonly rasters: Map<string, ChatMathRaster> = new Map<string, ChatMathRaster>();
  static readonly blockHeights: Map<string, number> = new Map<string, number>();
  static readonly failedBlocks: Set<string> = new Set<string>();
  static readonly failedInline: Set<string> = new Set<string>();

  static key(latex: string, color: string, fontSize: number, display: boolean): string {
    return `${display ? 'd' : 'i'}|${color}|${fontSize}|${latex}`;
  }

  static storeRaster(key: string, raster: ChatMathRaster): void {
    ChatMathCache.rasters.set(key, raster);
    while (ChatMathCache.rasters.size > ChatMathCache.MAX_RASTERS) {
      let oldest = '';
      for (const current of ChatMathCache.rasters.keys()) {
        oldest = current;
        break;
      }
      if (oldest.length === 0) break;
      ChatMathCache.rasters.delete(oldest);
    }
  }

  /** Mobile MathImages.looksUnclosed: don't ask MathJax to parse partial TeX. */
  static looksUnclosed(latex: string): boolean {
    const text = latex.trim();
    if (text.length === 0) return true;
    let depth = 0;
    let escaped = false;
    for (let index = 0; index < text.length; index++) {
      const character = text.charAt(index);
      if (escaped) {
        escaped = false;
      } else if (character === '\\') {
        escaped = true;
      } else if (character === '{') {
        depth++;
      } else if (character === '}') {
        depth--;
        if (depth < 0) return true;
      }
    }
    if (escaped || depth !== 0) return true;
    if (text.indexOf('\\begin{') >= 0) {
      const begins = text.split('\\begin{').length - 1;
      const ends = text.split('\\end{').length - 1;
      if (begins > ends) return true;
    }
    return false;
  }
}

/** Display math rendered off the UI thread in the app's local MathJax page. */
@Component
export struct ChatMathView {
  @Prop @Watch('refreshCache') latex: string = '';
  @Prop @Watch('refreshCache') color: string = Palette.foreground;
  @Prop @Watch('refreshCache') dark: boolean = false;

  @State private mathHeight: number = 30;
  @State private measured: boolean = false;
  @State private failed: boolean = false;
  private cacheKey: string = '';

  aboutToAppear(): void {
    this.refreshCache();
  }

  private refreshCache(): void {
    const key = ChatMathCache.key(this.latex, this.color, 19, true);
    if (key === this.cacheKey) return;
    this.cacheKey = key;
    const height = ChatMathCache.blockHeights.get(key);
    this.mathHeight = height ?? 30;
    this.measured = height !== undefined;
    this.failed = ChatMathCache.failedBlocks.has(key);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      ChatMathWeb({
        latex: this.latex,
        color: this.color,
        display: true,
        onSize: (height: number): void => {
          if (height < 1 || this.failed) return;
          if (Math.abs(height - this.mathHeight) >= 1) {
            this.mathHeight = height;
            ChatMathCache.blockHeights.set(this.cacheKey, height);
          }
          this.measured = true;
        },
        onError: (): void => {
          this.failed = true;
          this.measured = false;
          ChatMathCache.failedBlocks.add(this.cacheKey);
        }
      })
        .width('100%')
        .height(this.measured && !this.failed ? this.mathHeight : 1)
        .opacity(this.measured && !this.failed ? 1 : 0)
        .hitTestBehavior(HitTestMode.None)
      if (!this.measured || this.failed) {
        Text(this.latex)
          .fontSize(14)
          .fontColor(this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground)
          .fontFamily('monospace')
          .width('100%')
          .textAlign(TextAlign.Center)
      }
    }
    .width('100%')
    .height(this.measured && !this.failed ? this.mathHeight : 30)
    .accessibilityText(this.latex)
  }
}

/** One hidden page rasterizes every pending inline formula from one prose line. */
@Component
export struct ChatMathInlineRasterizer {
  @Prop @Watch('refreshPage') formulas: string[] = [];
  @Prop @Watch('refreshPage') color: string = Palette.foreground;
  @Prop @Watch('refreshPage') fontSize: number = 17;
  onRaster: ((latex: string, raster: ChatMathRaster) => void) | undefined = undefined;

  private readonly controller: webview.WebviewController = new webview.WebviewController();
  private readonly proxy: ChatMathProxy = new ChatMathProxy((raw: string): void => { this.receive(raw); });
  private attached: boolean = false;
  private ready: boolean = false;
  private closed: boolean = false;
  private generation: number = 0;
  private sentKey: string = '';

  aboutToDisappear(): void {
    this.closed = true;
    this.ready = false;
    if (this.attached) {
      try {
        this.controller.deleteJavaScriptRegister('almaMathNative');
      } catch (_) {
        // The Web component may already have been torn down.
      }
    }
    this.attached = false;
  }

  private refreshPage(): void {
    if (!this.ready || this.closed) return;
    const formulas: string[] = [];
    for (const latex of this.formulas) {
      const key = ChatMathCache.key(latex, this.color, this.fontSize, false);
      if (ChatMathCache.rasters.has(key) || ChatMathCache.failedInline.has(key) || ChatMathCache.looksUnclosed(latex)) continue;
      if (!formulas.includes(latex)) formulas.push(latex);
    }
    const batchKey = `${this.color}|${this.fontSize}|${formulas.join('\u0000')}`;
    if (batchKey === this.sentKey) return;
    this.sentKey = batchKey;
    if (formulas.length === 0) return;

    this.generation += 1;
    const latexes = JSON.stringify(formulas).replace(/\u2028/g, '\\u2028').replace(/\u2029/g, '\\u2029');
    const color = JSON.stringify(this.color);
    const script = `window.AlmaMathPage && window.AlmaMathPage.rasterize(${latexes}, ${color}, ${this.fontSize}, ${this.generation})`;
    this.controller.runJavaScript(script).catch(() => { this.fail(formulas); });
  }

  private receive(raw: string): void {
    if (this.closed) return;
    const event = Wire.parseObject(raw);
    if (event === undefined) return;
    const eventGeneration = Wire.num(event, 'generation');
    if (eventGeneration !== undefined && eventGeneration !== this.generation) return;
    const type = Wire.str(event, 'type');
    if (type === 'raster') {
      const latex = Wire.str(event, 'latex');
      const dataUrl = Wire.str(event, 'dataUrl');
      const width = Wire.num(event, 'width');
      const height = Wire.num(event, 'height');
      if (latex === undefined || latex.length === 0 || dataUrl === undefined || dataUrl.length === 0 ||
        width === undefined || height === undefined ||
        width < 1 || height < 1) return;
      const key = ChatMathCache.key(latex, this.color, this.fontSize, false);
      const raster = new ChatMathRaster(dataUrl, width, height);
      ChatMathCache.storeRaster(key, raster);
      this.onRaster?.(latex, raster);
    } else if (type === 'error') {
      this.fail(this.formulas);
    }
  }

  private fail(formulas: string[]): void {
    for (const latex of formulas) {
      ChatMathCache.failedInline.add(ChatMathCache.key(latex, this.color, this.fontSize, false));
    }
  }

  build() {
    Web({ src: $rawfile('chat_math.html'), controller: this.controller })
      .width(1)
      .height(1)
      .opacity(0)
      .hitTestBehavior(HitTestMode.None)
      .backgroundColor(Color.Transparent)
      .javaScriptAccess(true)
      .domStorageAccess(false)
      .fileAccess(false)
      .mixedMode(MixedMode.None)
      .onControllerAttached(() => {
        if (this.attached || this.closed) return;
        this.attached = true;
        try {
          this.controller.registerJavaScriptProxy(this.proxy, 'almaMathNative', ['event']);
        } catch (_) {
          this.fail(this.formulas);
        }
      })
      .onPageEnd(() => {
        this.ready = true;
        this.refreshPage();
      })
      .onOverrideUrlLoading((request: WebResourceRequest): boolean => {
        return !request.getRequestUrl().startsWith('resource://rawfile/');
      })
      .onErrorReceive(() => { this.fail(this.formulas); });
  }
}

@Component
struct ChatMathWeb {
  @Prop @Watch('refreshPage') latex: string = '';
  @Prop @Watch('refreshPage') color: string = Palette.foreground;
  @Prop @Watch('refreshPage') display: boolean = true;
  onSize: (height: number) => void = (_height: number): void => {};
  onError: () => void = (): void => {};

  private readonly controller: webview.WebviewController = new webview.WebviewController();
  private readonly proxy: ChatMathProxy = new ChatMathProxy((raw: string): void => { this.receive(raw); });
  private attached: boolean = false;
  private ready: boolean = false;
  private closed: boolean = false;
  private generation: number = 0;

  aboutToDisappear(): void {
    this.closed = true;
    this.ready = false;
    if (this.attached) {
      try {
        this.controller.deleteJavaScriptRegister('almaMathNative');
      } catch (_) {
        // The Web component may already have been torn down.
      }
    }
    this.attached = false;
  }

  private refreshPage(): void {
    if (!this.ready || this.closed) return;
    this.generation += 1;
    const latex = JSON.stringify(this.latex).replace(/\u2028/g, '\\u2028').replace(/\u2029/g, '\\u2029');
    const color = JSON.stringify(this.color);
    const script = `window.AlmaMathPage && window.AlmaMathPage.render(${latex}, ${color}, ${this.display}, ${this.generation})`;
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
    Web({ src: $rawfile('chat_math.html'), controller: this.controller })
      .width('100%')
      .height('100%')
      .backgroundColor(Color.Transparent)
      .javaScriptAccess(true)
      .domStorageAccess(false)
      .fileAccess(false)
      .mixedMode(MixedMode.None)
      .hitTestBehavior(HitTestMode.None)
      .onControllerAttached(() => {
        if (this.attached || this.closed) return;
        this.attached = true;
        try {
          this.controller.registerJavaScriptProxy(this.proxy, 'almaMathNative', ['event']);
        } catch (_) {
          this.onError();
        }
      })
      .onPageEnd(() => {
        this.ready = true;
        this.refreshPage();
      })
      .onOverrideUrlLoading((request: WebResourceRequest): boolean => {
        return !request.getRequestUrl().startsWith('resource://rawfile/');
      })
      .onErrorReceive(() => { this.onError(); });
  }
}

class ChatMathProxy {
  private readonly deliver: (raw: string) => void;

  constructor(deliver: (raw: string) => void) {
    this.deliver = deliver;
  }

  event(raw: string): void {
    this.deliver(raw);
  }
}
