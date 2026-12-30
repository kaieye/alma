/**
 * CPU side of the chat finger wake, ported from iOS
 * `Design/TouchRipple.swift` / `TouchRipple.metal` and Android
 * `design/TouchRipple.kt`.
 *
 * Coordinates and dimensions are in window dp. `down` records the pan's
 * starting point; `slide` presses along the previous-to-current segment and
 * starts the clock; `lift` lets the existing water settle. `tick` takes a
 * monotonic timestamp in seconds and returns true only when the published
 * surface changed. It never owns a gesture recognizer, frame clock, Canvas,
 * bitmap, or ArkUI state.
 *
 * A published frame contains one alpha byte per 6 dp cell (128 is still
 * water), with two extra border cells on each dimension. `wet` is in the
 * same window coordinates as the input points. A renderer can upload those
 * bytes to its height texture and use `slope`, `refraction`, and `shade` for
 * the two shader calculations from the phone clients.
 */
export class TouchRippleRect {
  readonly active: boolean;
  readonly x: number;
  readonly y: number;
  readonly width: number;
  readonly height: number;

  constructor(active: boolean, x: number = 0, y: number = 0, width: number = 0, height: number = 0) {
    this.active = active;
    this.x = x;
    this.y = y;
    this.width = width;
    this.height = height;
  }
}

export class TouchRippleVector {
  readonly x: number;
  readonly y: number;

  constructor(x: number, y: number) {
    this.x = x;
    this.y = y;
  }
}

export class TouchRippleFrame {
  readonly columns: number;
  readonly rows: number;
  readonly cell: number;
  readonly alpha: Uint8Array;
  readonly wet: TouchRippleRect;

  constructor(columns: number, rows: number, cell: number, alpha: Uint8Array, wet: TouchRippleRect) {
    this.columns = columns;
    this.rows = rows;
    this.cell = cell;
    this.alpha = alpha;
    this.wet = wet;
  }
}

export class TouchRippleShade {
  /** `black` darkens a slope facing away from the source light; `white` brightens it. */
  readonly color: string;
  readonly alpha: number;

  constructor(color: string, alpha: number) {
    this.color = color;
    this.alpha = alpha;
  }
}

export class TouchRipples {
  static readonly CELL: number = 6;
  static readonly MAX_SHIFT: number = 3;
  static readonly RATE: number = 120;
  static readonly SPEED: number = 130;
  static readonly DAMPING: number = 1.4;
  static readonly RADIUS: number = 12;
  static readonly PUSH: number = 0.0045;
  static readonly FINGER_PUBLISH_RATE: number = 60;
  static readonly CALM_PUBLISH_RATE: number = 30;
  static readonly REFRACTION: number = 1.8;
  static readonly SHADE: number = 0.07;
  private static readonly MAX_STEPS: number = 4;
  private static readonly DRY_HEIGHT: number = 0.006;
  private static readonly STEP: number = 1 / TouchRipples.RATE;

  private columns: number = 0;
  private rows: number = 0;
  private height: Float32Array = new Float32Array(0);
  private before: Float32Array = new Float32Array(0);
  private after: Float32Array = new Float32Array(0);
  private fingerX: number = 0;
  private fingerY: number = 0;
  private hasFinger: boolean = false;
  private lastTick: number = 0;
  private hasTick: boolean = false;
  private lastPublish: number = -1;
  private owed: number = 0;
  private peak: number = 0;
  private running: boolean = false;
  private currentFrame: TouchRippleFrame | undefined = undefined;

  /** True while the caller should keep its frame clock running. */
  get isRunning(): boolean {
    return this.running;
  }

  /** Most recently published immutable-by-convention frame, if water is visible. */
  get frame(): TouchRippleFrame | undefined {
    return this.currentFrame;
  }

  /** The window surface the finger can stir, in dp. Resizing clears the water. */
  cover(width: number, height: number): void {
    if (!Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0) {
      return;
    }
    const columns = Math.ceil(width / TouchRipples.CELL) + 2;
    const rows = Math.ceil(height / TouchRipples.CELL) + 2;
    if ((columns === this.columns && rows === this.rows) || columns <= 2 || rows <= 2) {
      return;
    }
    this.columns = columns;
    this.rows = rows;
    this.height = new Float32Array(columns * rows);
    this.before = new Float32Array(columns * rows);
    this.after = new Float32Array(columns * rows);
    this.calm();
  }

  /** The beginning of the scroll view's already-recognized pan, in window dp. */
  down(x: number, y: number): void {
    if (!Number.isFinite(x) || !Number.isFinite(y)) {
      this.hasFinger = false;
      return;
    }
    this.fingerX = x;
    this.fingerY = y;
    this.hasFinger = true;
  }

  /** One pan sample in window dp; presses the path and wakes the simulation. */
  slide(x: number, y: number): void {
    if (!Number.isFinite(x) || !Number.isFinite(y)) {
      return;
    }
    if (this.hasFinger) {
      this.press(this.fingerX, this.fingerY, x, y);
    }
    this.fingerX = x;
    this.fingerY = y;
    this.hasFinger = true;
    if (!this.running && this.columns > 0) {
      this.running = true;
      this.lastTick = 0;
      this.hasTick = false;
      this.lastPublish = -1;
      this.owed = 0;
    }
  }

  /** Ends input while leaving the last wake to decay under subsequent ticks. */
  lift(): void {
    this.hasFinger = false;
  }

  /**
   * Advances the 120 Hz wave simulation and publishes at most 60 Hz under a
   * finger or 30 Hz while settling. Pass a monotonic clock in seconds; the
   * first tick after a slide pays one step.
   */
  tick(monotonicSeconds: number): boolean {
    if (!this.running || !Number.isFinite(monotonicSeconds)) {
      return false;
    }
    if (!this.hasTick) {
      this.owed += TouchRipples.STEP;
      this.hasTick = true;
    } else {
      this.owed += Math.min(0.05, Math.max(0, monotonicSeconds - this.lastTick));
    }
    this.lastTick = monotonicSeconds;

    let steps = 0;
    while (this.owed >= TouchRipples.STEP && steps < TouchRipples.MAX_STEPS) {
      this.step();
      this.owed -= TouchRipples.STEP;
      steps++;
    }
    // Android caps debt to one frame's catch-up budget; without this a long
    // stall would keep spending frames replaying old time instead of staying
    // beside the scroll gesture.
    const maxOwed = TouchRipples.STEP * TouchRipples.MAX_STEPS;
    if (this.owed > maxOwed) {
      this.owed = maxOwed;
    }

    if (!this.hasFinger && this.peak < 0.004) {
      const hadSurface = this.currentFrame !== undefined;
      this.calm();
      return hadSurface;
    }

    const publishRate = this.hasFinger ? TouchRipples.FINGER_PUBLISH_RATE : TouchRipples.CALM_PUBLISH_RATE;
    if (steps > 0 && (this.lastPublish < 0 || monotonicSeconds - this.lastPublish >= 1 / publishRate - 0.002)) {
      this.publish();
      this.lastPublish = monotonicSeconds;
      return true;
    }
    return false;
  }

  /** Bilinear surface height at a window point, matching the phone shaders. */
  surfaceAt(x: number, y: number): number {
    const frame = this.currentFrame;
    if (frame === undefined || frame.columns === 0 || frame.rows === 0) {
      return 0;
    }
    const gx = Math.max(0, Math.min(frame.columns - 1, x / frame.cell));
    const gy = Math.max(0, Math.min(frame.rows - 1, y / frame.cell));
    const x0 = Math.floor(gx);
    const y0 = Math.floor(gy);
    const x1 = Math.min(frame.columns - 1, x0 + 1);
    const y1 = Math.min(frame.rows - 1, y0 + 1);
    const fx = gx - x0;
    const fy = gy - y0;
    const h00 = this.surfaceByte(frame.alpha[y0 * frame.columns + x0]);
    const h10 = this.surfaceByte(frame.alpha[y0 * frame.columns + x1]);
    const h01 = this.surfaceByte(frame.alpha[y1 * frame.columns + x0]);
    const h11 = this.surfaceByte(frame.alpha[y1 * frame.columns + x1]);
    const upper = h00 + (h10 - h00) * fx;
    const lower = h01 + (h11 - h01) * fx;
    return upper + (lower - upper) * fy;
  }

  /** Central difference one cell either side, as in TouchRipple.metal. */
  slope(x: number, y: number): TouchRippleVector {
    const cell = TouchRipples.CELL;
    const dx = (this.surfaceAt(x + cell, y) - this.surfaceAt(x - cell, y)) * 0.5;
    const dy = (this.surfaceAt(x, y + cell) - this.surfaceAt(x, y - cell)) * 0.5;
    return new TouchRippleVector(dx, dy);
  }

  /** Layer displacement for text below water, capped to the source's 3 dp. */
  refraction(x: number, y: number): TouchRippleVector {
    const gradient = this.slope(x, y);
    let shiftX = -gradient.x * TouchRipples.REFRACTION * TouchRipples.CELL;
    let shiftY = -gradient.y * TouchRipples.REFRACTION * TouchRipples.CELL;
    const length = Math.hypot(shiftX, shiftY);
    if (length > TouchRipples.MAX_SHIFT) {
      const scale = TouchRipples.MAX_SHIFT / length;
      shiftX *= scale;
      shiftY *= scale;
    }
    return new TouchRippleVector(shiftX, shiftY);
  }

  /** Surface tint and opacity for the source's top-left directional light. */
  shade(x: number, y: number): TouchRippleShade {
    const gradient = this.slope(x, y);
    const light = Math.max(-1, Math.min(1, (gradient.x * 0.6 + gradient.y * 0.8) * 5));
    return new TouchRippleShade(light > 0 ? 'black' : 'white', TouchRipples.SHADE * Math.abs(light));
  }

  private press(ax: number, ay: number, bx: number, by: number): void {
    if (this.columns === 0) {
      return;
    }
    const dx = bx - ax;
    const dy = by - ay;
    const length = Math.hypot(dx, dy);
    if (length <= 0 || !Number.isFinite(length)) {
      return;
    }
    const reach = Math.ceil(3 * TouchRipples.RADIUS / TouchRipples.CELL);
    const samples = Math.max(1, Math.ceil(length / 2));
    const depth = TouchRipples.PUSH * length / samples;
    const spread = 1 / (2 * TouchRipples.RADIUS * TouchRipples.RADIUS);
    for (let sample = 1; sample <= samples; sample++) {
      const fraction = sample / samples;
      const cx = ax + dx * fraction;
      const cy = ay + dy * fraction;
      if (!Number.isFinite(cx) || !Number.isFinite(cy)) {
        continue;
      }
      const gx = Math.trunc(cx / TouchRipples.CELL);
      const gy = Math.trunc(cy / TouchRipples.CELL);
      const y0 = Math.max(1, gy - reach);
      const y1 = Math.min(this.rows - 2, gy + reach + 1);
      const x0 = Math.max(1, gx - reach);
      const x1 = Math.min(this.columns - 2, gx + reach + 1);
      if (y0 > y1 || x0 > x1) {
        continue;
      }
      for (let row = y0; row <= y1; row++) {
        const py = row * TouchRipples.CELL - cy;
        for (let column = x0; column <= x1; column++) {
          const px = column * TouchRipples.CELL - cx;
          const index = row * this.columns + column;
          this.height[index] -= depth * Math.exp(-(px * px + py * py) * spread);
        }
      }
    }
  }

  private step(): void {
    const wave = Math.pow(TouchRipples.SPEED / TouchRipples.RATE / TouchRipples.CELL, 2);
    const keep = Math.exp(-TouchRipples.DAMPING / TouchRipples.RATE);
    let top = 0;
    for (let y = 1; y < this.rows - 1; y++) {
      for (let x = 1; x < this.columns - 1; x++) {
        const index = y * this.columns + x;
        const here = this.height[index];
        const around = this.height[index - 1] + this.height[index + 1]
          + this.height[index - this.columns] + this.height[index + this.columns] - 4 * here;
        const value = (here + (here - this.before[index]) * keep + wave * around) * keep;
        this.after[index] = value;
        top = Math.max(top, Math.abs(value));
      }
    }
    this.peak = top;
    const previous = this.before;
    this.before = this.height;
    this.height = this.after;
    this.after = previous;
  }

  private publish(): void {
    const alpha = new Uint8Array(this.columns * this.rows);
    let minX = this.columns;
    let minY = this.rows;
    let maxX = -1;
    let maxY = -1;
    for (let index = 0; index < alpha.length; index++) {
      const value = this.height[index];
      alpha[index] = Math.floor(Math.max(0, Math.min(1, 0.5 + value * 0.5)) * 255 + 0.5);
      if (Math.abs(value) > TouchRipples.DRY_HEIGHT) {
        const x = index % this.columns;
        const y = Math.floor(index / this.columns);
        minX = Math.min(minX, x);
        minY = Math.min(minY, y);
        maxX = Math.max(maxX, x);
        maxY = Math.max(maxY, y);
      }
    }
    const wet = maxX < 0
      ? new TouchRippleRect(false)
      : new TouchRippleRect(true,
        (minX - 2) * TouchRipples.CELL,
        (minY - 2) * TouchRipples.CELL,
        (maxX - minX + 5) * TouchRipples.CELL,
        (maxY - minY + 5) * TouchRipples.CELL);
    this.currentFrame = new TouchRippleFrame(this.columns, this.rows, TouchRipples.CELL, alpha, wet);
  }

  private surfaceByte(alpha: number): number {
    return (alpha / 255 - 0.5) * 2;
  }

  private calm(): void {
    this.height.fill(0);
    this.before.fill(0);
    this.after.fill(0);
    this.peak = 0;
    this.lastTick = 0;
    this.hasTick = false;
    this.lastPublish = -1;
    this.owed = 0;
    this.running = false;
    this.currentFrame = undefined;
  }
}
