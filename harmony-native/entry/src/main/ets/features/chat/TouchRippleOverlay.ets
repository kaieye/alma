import { TouchRipples } from '../../core/chat/TouchRipple';

/**
 * Owns the non-consuming pan samples and frame clock for ChatView's list.
 * The recognizer remains the List's: this observer only reads its TouchEvent
 * stream and never stops propagation or prevents the default scroll.
 */
export class TouchRippleSession {
  readonly model: TouchRipples = new TouchRipples();

  private originX: number = 0;
  private originY: number = 0;
  private pointerID: number = -1;
  private startX: number = 0;
  private startY: number = 0;
  private tracking: boolean = false;
  private sliding: boolean = false;
  private wake: (() => void) | undefined = undefined;
  private changed: (() => void) | undefined = undefined;

  private static readonly TOUCH_SLOP: number = 8;

  get isRunning(): boolean {
    return this.model.isRunning;
  }

  connect(wake: () => void, changed: () => void): void {
    this.wake = wake;
    this.changed = changed;
    if (this.model.isRunning) {
      wake();
    }
  }

  disconnect(): void {
    this.wake = undefined;
    this.changed = undefined;
    this.cancelInput();
  }

  /** The overlay and its List share a frame; event window points are shifted into it. */
  cover(globalX: number, globalY: number, width: number, height: number): void {
    const hadFrame = this.model.frame !== undefined;
    this.originX = globalX;
    this.originY = globalY;
    this.model.cover(width, height);
    if (hadFrame && this.model.frame === undefined) {
      this.changed?.();
    }
  }

  /** Mirrors the Android/iOS pan lifecycle: ignore taps, press the first drag segment, then lift. */
  touch(event: TouchEvent): void {
    if (event.type === TouchType.Down) {
      if (this.tracking) {
        return;
      }
      const finger = event.changedTouches[0] ?? event.touches[0];
      if (finger === undefined) {
        return;
      }
      this.pointerID = finger.id;
      this.startX = Number(finger.windowX) - this.originX;
      this.startY = Number(finger.windowY) - this.originY;
      this.tracking = true;
      this.sliding = false;
      return;
    }
    if (!this.tracking) {
      return;
    }

    if (event.type === TouchType.Move) {
      // Harmony can batch high-rate samples before one onTouch callback.
      // Consume the historical path in order, then its latest point.
      for (const historical of event.getHistoricalPoints()) {
        const point = historical.touchObject;
        if (point.id === this.pointerID) {
          this.move(Number(point.windowX) - this.originX, Number(point.windowY) - this.originY);
        }
      }
      const finger = event.changedTouches.find((touch: TouchObject) => touch.id === this.pointerID)
        ?? event.touches.find((touch: TouchObject) => touch.id === this.pointerID);
      if (finger !== undefined) {
        this.move(Number(finger.windowX) - this.originX, Number(finger.windowY) - this.originY);
      }
      return;
    }

    if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      const finger = event.changedTouches.find((touch: TouchObject) => touch.id === this.pointerID);
      if (finger !== undefined) {
        this.move(Number(finger.windowX) - this.originX, Number(finger.windowY) - this.originY);
      }
      this.cancelInput();
    }
  }

  /** Advances the shared 120 Hz model; UI state changes only when its 60/30 Hz frame is published. */
  tick(monotonicSeconds: number): void {
    if (this.model.tick(monotonicSeconds)) {
      this.changed?.();
    }
  }

  cancelInput(): void {
    if (this.sliding) {
      this.model.lift();
    }
    this.tracking = false;
    this.sliding = false;
    this.pointerID = -1;
  }

  private move(x: number, y: number): void {
    if (!this.sliding) {
      if (Math.hypot(x - this.startX, y - this.startY) < TouchRippleSession.TOUCH_SLOP) {
        return;
      }
      this.model.down(this.startX, this.startY);
      this.model.slide(x, y);
      this.sliding = true;
      this.wake?.();
      return;
    }
    this.model.slide(x, y);
  }
}

/**
 * Rasterizes the two phones' directional water shade into a low-resolution
 * Canvas image and stretches it over the list. API 24 has no child-layer
 * sampler, so this component never moves or redraws the message text.
 */
@Component
export struct TouchRippleOverlay {
  @Prop session: TouchRippleSession = new TouchRippleSession();
  @Prop @Watch('inputsChanged') active: boolean = false;
  @State @Watch('paint') private frameRevision: number = 0;

  private readonly settings: RenderingContextSettings = new RenderingContextSettings(true);
  private readonly context: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private ready: boolean = false;
  private canvasWidth: number = 0;
  private canvasHeight: number = 0;
  private canvasGlobalX: number = 0;
  private canvasGlobalY: number = 0;
  private frameTimer: number = -1;
  private imageColumns: number = 0;
  private imageRows: number = 0;
  private surfaceCanvas: OffscreenCanvas | undefined = undefined;
  private surfaceContext: OffscreenCanvasRenderingContext2D | undefined = undefined;
  private surfaceImage: ImageData | undefined = undefined;

  aboutToAppear(): void {
    this.session.connect(() => this.startTicker(), () => { this.frameRevision++; });
    if (!this.active) {
      this.session.cancelInput();
    }
  }

  aboutToDisappear(): void {
    this.stopTicker();
    this.session.disconnect();
  }

  build() {
    Canvas(this.context)
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.None)
      .opacity(this.active ? 1 : 0)
      .onReady(() => {
        this.ready = true;
        this.paint();
      })
      .onAreaChange((_before: Area, after: Area) => {
        this.canvasWidth = Number(after.width);
        this.canvasHeight = Number(after.height);
        this.canvasGlobalX = Number(after.globalPosition.x);
        this.canvasGlobalY = Number(after.globalPosition.y);
        this.session.cover(this.canvasGlobalX, this.canvasGlobalY, this.canvasWidth, this.canvasHeight);
        this.paint();
      })
  }

  private inputsChanged(): void {
    if (!this.active) {
      this.session.cancelInput();
    } else if (this.session.isRunning) {
      this.startTicker();
    }
    this.frameRevision++;
  }

  private startTicker(): void {
    if (!this.active || this.frameTimer !== -1 || !this.session.isRunning) {
      return;
    }
    // ArkUI's public frame callback is Form-only in the API 24 SDK. The
    // 8 ms clock lets the CPU field step at 120 Hz; TouchRipples itself
    // publishes no more than 60 Hz under the finger and 30 Hz after lift.
    this.frameTimer = setInterval(() => {
      this.session.tick(Date.now() / 1000);
      if (!this.session.isRunning) {
        this.stopTicker();
      }
    }, 8);
  }

  private stopTicker(): void {
    if (this.frameTimer !== -1) {
      clearInterval(this.frameTimer);
      this.frameTimer = -1;
    }
  }

  private paint(): void {
    if (!this.ready || this.canvasWidth <= 0 || this.canvasHeight <= 0) {
      return;
    }
    this.context.clearRect(0, 0, this.canvasWidth, this.canvasHeight);
    if (!this.active) {
      return;
    }
    const frame = this.session.model.frame;
    if (frame === undefined || !frame.wet.active || !this.prepareSurface(frame.columns, frame.rows)) {
      return;
    }
    const offscreen = this.surfaceContext;
    const pixels = this.surfaceImage;
    const surface = this.surfaceCanvas;
    if (offscreen === undefined || pixels === undefined || surface === undefined) {
      return;
    }

    const bytes = pixels.data;
    bytes.fill(0);
    const cell = frame.cell;
    const wetX0 = Math.max(0, Math.floor(frame.wet.x / cell));
    const wetY0 = Math.max(0, Math.floor(frame.wet.y / cell));
    const wetX1 = Math.min(frame.columns, Math.ceil((frame.wet.x + frame.wet.width) / cell));
    const wetY1 = Math.min(frame.rows, Math.ceil((frame.wet.y + frame.wet.height) / cell));
    for (let row = wetY0; row < wetY1; row++) {
      for (let column = wetX0; column < wetX1; column++) {
        const shade = this.session.model.shade(column * cell, row * cell);
        const alpha = Math.round(shade.alpha * 255);
        if (alpha <= 0) {
          continue;
        }
        const index = (row * frame.columns + column) * 4;
        if (shade.color === 'white') {
          bytes[index] = 255;
          bytes[index + 1] = 255;
          bytes[index + 2] = 255;
        }
        bytes[index + 3] = alpha;
      }
    }

    offscreen.putImageData(pixels, 0, 0);
    const bitmap = surface.transferToImageBitmap();
    this.context.imageSmoothingEnabled = true;
    // Session coordinates were already shifted into this Canvas's window
    // origin by cover()/touch(). Canvas drawing coordinates are local too.
    this.context.drawImage(bitmap, 0, 0,
      frame.columns * cell, frame.rows * cell);
    bitmap.close();
  }

  private prepareSurface(columns: number, rows: number): boolean {
    if (columns === this.imageColumns && rows === this.imageRows && this.surfaceContext !== undefined &&
      this.surfaceImage !== undefined && this.surfaceCanvas !== undefined) {
      return true;
    }
    if (columns <= 0 || rows <= 0) {
      return false;
    }
    this.surfaceCanvas = new OffscreenCanvas(columns, rows);
    this.surfaceContext = this.surfaceCanvas.getContext('2d', new RenderingContextSettings(true));
    this.surfaceImage = this.surfaceContext.createImageData(columns, rows);
    this.imageColumns = columns;
    this.imageRows = rows;
    return true;
  }
}
