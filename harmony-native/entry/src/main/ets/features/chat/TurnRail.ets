import { Palette } from '../../design/Tokens';
import { Haptics } from '../../platform/Haptics';
import { TurnRailStrings } from './TurnRailStrings';

/** The sent message a tick marks and the card previews. Port of both phones. */
export class TurnRailMark {
  id: string = '';
  text: string = '';

  constructor(id: string, text: string) {
    this.id = id;
    this.text = text;
  }

  static of(id: string, text: string, zh: boolean): TurnRailMark {
    const shown = TurnRailMark.shown(text, zh);
    const preview = TurnRailMark.firstLine(shown, 400);
    return new TurnRailMark(id, preview.length > 0 ? preview : TurnRailStrings.attachment(zh));
  }

  /** The first 400 characters with every whitespace run folded to one space. */
  private static firstLine(text: string, limit: number): string {
    let out: string = '';
    let gap: boolean = false;
    for (let i = 0; i < text.length; i++) {
      const ch = text.charAt(i);
      if (/\s/.test(ch)) {
        gap = out.length > 0;
        continue;
      }
      if (gap) {
        gap = false;
        out += ' ';
      }
      if (out.length >= limit) break;
      out += ch;
      if (out.length >= limit) break;
    }
    return out;
  }

  /**
   * The phones show a lead report or operation by its title in the rail.
   * This ports `RelayNote.shown`; other text remains the message's own text.
   */
  private static shown(text: string, zh: boolean): string {
    const trim = text.trim();
    if (trim.startsWith('<legion-op ')) {
      const body: string[] = [];
      let rest = trim;
      while (rest.length > 0) {
        const open = /^<legion-op id="[^"]*">\n?/.exec(rest);
        if (open === null) {
          // A clipped operation is still represented by its heading on both phones.
          if (!trim.includes('</legion-op>')) {
            const clipped = trim.substring(trim.indexOf('>') + 1).trim();
            return clipped.startsWith('You command the squad ')
              ? TurnRailStrings.operationBrief(zh) : TurnRailStrings.operationUpdate(zh);
          }
          return text;
        }
        const close = rest.indexOf('</legion-op>', open[0].length);
        if (close < 0) return text;
        const part = rest.substring(open[0].length, close).trim();
        if (part.length > 0) body.push(part);
        rest = rest.substring(close + '</legion-op>'.length).trim();
      }
      const joined = body.join('\n\n');
      return joined.startsWith('You command the squad ')
        ? TurnRailStrings.operationBrief(zh) : TurnRailStrings.operationUpdate(zh);
    }
    if (!trim.startsWith('<lead-report>')) return text;

    const complete = trim.endsWith('</lead-report>');
    if (complete) {
      const inner = trim.substring('<lead-report>'.length, trim.length - '</lead-report>'.length).trim();
      const lines = inner.split('\n');
      let end = lines.length;
      for (let i = lines.length - 1; i >= Math.max(1, lines.length - 3); i--) {
        if (lines[i] === 'No other thread is working.' || lines[i].endsWith(' still working.')) {
          end = i;
          break;
        }
      }
      const headings: string[][] = [];
      const head = /^#(\d+) "(.*)" \([^()]*(?:\([^()]*\)[^()]*)*\) (is starting|is working|needs the user \(a permission prompt or a question\)|finished|stopped with an error|stopped|was stopped|is gone \(its chat was closed\))\.$/;
      for (let i = 1; i < end; i++) {
        if (lines[i - 1].length === 0) {
          const found = head.exec(lines[i]);
          if (found !== null) headings.push([found[1], found[2], TurnRailMark.state(found[3])]);
        }
      }
      if (headings.length > 1) return TurnRailStrings.threadsReported(headings.length, zh);
      if (headings.length === 1) return `${headings[0][1]} · ${TurnRailStrings.leadState(headings[0][2], zh)}`;
      return TurnRailStrings.threadReport(zh);
    }

    // The host can return a clipped turn title. Match RelayNote.cut's count
    // and the first single-thread heading where available.
    const count = /^<lead-report> (?:A thread|(\d+) threads) of yours stopped\./.exec(trim);
    if (count !== null && count[1] !== undefined && count[1].length > 0) {
      const amount = Number(count[1]);
      return TurnRailStrings.threadsReported(Number.isFinite(amount) ? Math.min(amount, 999) : 999, zh);
    }
    if (count !== null) {
      const lines = trim.split('\n');
      const head = /^#(\d+) "(.*)" \([^()]*(?:\([^()]*\)[^()]*)*\) (is starting|is working|needs the user \(a permission prompt or a question\)|finished|stopped with an error|stopped|was stopped|is gone \(its chat was closed\))\.$/;
      const found = lines.length > 2 ? head.exec(lines[2]) : null;
      if (found !== null) return `${found[2]} · ${TurnRailStrings.leadState(TurnRailMark.state(found[3]), zh)}`;
      return TurnRailStrings.threadReport(zh);
    }
    return text;
  }

  private static state(words: string): string {
    switch (words) {
      case 'is starting': return 'starting';
      case 'is working': return 'working';
      case 'finished': return 'done';
      case 'stopped': return 'idle';
      case 'stopped with an error': return 'error';
      case 'was stopped': return 'stopped';
      case 'is gone (its chat was closed)': return 'missing';
      default: return 'needs_you';
    }
  }
}

export class TurnRailPoint {
  readonly x: number;
  readonly y: number;

  constructor(x: number, y: number) {
    this.x = x;
    this.y = y;
  }
}

/** The right-edge sent-message rail; a hold scrubs and release jumps. */
@Component
export struct TurnRail {
  @Prop @Watch('inputChanged') marks: TurnRailMark[] = [];
  @Prop @Watch('inputChanged') current: number = -1;
  @Prop @Watch('inputChanged') dark: boolean = false;
  @Prop @Watch('inputChanged') zh: boolean = false;
  onJump: ((id: string) => void) | undefined = undefined;

  @State private pick: number = -1;
  @State private fingerY: number = -1;
  @State private railWidth: number = 0;
  @State private railHeight: number = 0;
  private ready: boolean = false;
  private readonly canvas: RenderingContextSettings = new RenderingContextSettings(true);
  private readonly context: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.canvas);
  private holdTimer: number = -1;
  private holding: boolean = false;
  private dropped: boolean = false;
  private startX: number = 0;
  private startY: number = 0;
  private lastY: number = 0;

  aboutToDisappear(): void {
    this.clearHoldTimer();
    this.holding = false;
  }

  build() {
    if (this.marks.length > 1) {
      Stack({ alignContent: Alignment.TopEnd }) {
        Canvas(this.context)
          .width('100%')
          .height('100%')
          .hitTestBehavior(HitTestMode.None)
          .onReady(() => {
            this.ready = true;
            this.railWidth = this.context.width;
            this.railHeight = this.context.height;
            this.paint();
          })
          .onAreaChange((_before: Area, after: Area) => {
            this.railWidth = Number(after.width);
            this.railHeight = Number(after.height);
            this.paint();
          })
        if (this.pick >= 0 && this.pick < this.marks.length) {
          this.previewCard()
        }
        Column() {
          Blank()
        }
        .width(30)
        .height(this.touchHeight())
        .offset({ x: 0, y: this.touchTop() })
        .hitTestBehavior(HitTestMode.Transparent)
        .parallelGesture(
          PanGesture({ fingers: 1, distance: 0 })
            .onActionStart((event: GestureEvent) => { this.pressStart(event); })
            .onActionUpdate((event: GestureEvent) => { this.pressMove(event); })
            .onActionEnd(() => { this.pressEnd(true); })
            .onActionCancel(() => { this.pressEnd(false); })
        )
        .accessibilityGroup(true)
        .accessibilityText(TurnRailStrings.yourMessages(this.zh))
        .accessibilityDescription(this.accessibilityValue())
      }
      .width('100%')
      .height('100%')
      .onAreaChange((_before: Area, after: Area) => {
        this.railWidth = Number(after.width);
        this.railHeight = Number(after.height);
        this.paint();
      })
    }
  }

  @Builder
  private previewCard() {
    Column({ space: 6 }) {
      Text(`${this.pick + 1} / ${this.marks.length}`)
        .fontSize(11)
        .fontColor(this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground)
        .maxLines(1)
      Text(this.marks[this.pick].text)
        .fontSize(14)
        .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground)
        .maxLines(4)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
    }
    .width(this.previewWidth())
    .height(112)
    .padding({ left: 16, right: 16, top: 13, bottom: 13 })
    .justifyContent(FlexAlign.Start)
    .alignItems(HorizontalAlign.Start)
    .borderRadius(18)
    .backgroundColor(this.dark ? Palette.cardDark : Palette.card)
    .shadow({ radius: 14, color: '#26000000', offsetX: 0, offsetY: 5 })
    .offset({ x: -48, y: this.previewCenterY() - 56 })
    .hitTestBehavior(HitTestMode.None)
  }

  private previewWidth(): number {
    return Math.max(0, Math.min(320, this.railWidth - 64));
  }

  private previewCenterY(): number {
    const tickY = this.tickY(this.pick);
    return Math.max(Math.min(Math.max(tickY, 70), this.railHeight - 64), 0);
  }

  private inputChanged(): void {
    if (this.pick >= this.marks.length) this.pick = this.marks.length - 1;
    this.paint();
  }

  private accessibilityValue(): string {
    const index = this.pick >= 0 ? this.pick : this.current;
    return index >= 0 && index < this.marks.length
      ? `${TurnRailStrings.yourMessages(this.zh)}, ${index + 1} / ${this.marks.length}`
      : TurnRailStrings.yourMessages(this.zh);
  }

  private pressStart(event: GestureEvent): void {
    this.clearHoldTimer();
    const point = this.point(event);
    this.startX = point.x;
    this.startY = point.y;
    this.lastY = point.y;
    this.dropped = false;
    this.holding = false;
    this.holdTimer = setTimeout(() => {
      this.holdTimer = -1;
      this.holding = true;
      this.fingerY = this.lastY;
      this.pick = this.indexAt(this.lastY);
      Haptics.selection();
    }, 220);
  }

  private pressMove(event: GestureEvent): void {
    const point = this.point(event);
    this.lastY = point.y;
    const dx = point.x - this.startX;
    const dy = point.y - this.startY;
    if (!this.holding) {
      if (Math.hypot(dx, dy) > 14) this.clearHoldTimer();
      return;
    }
    if (this.dropped) return;
    if (dx < -14 && Math.abs(dx) > 2 * Math.abs(dy)) {
      this.dropped = true;
      this.fingerY = -1;
      this.pick = -1;
      return;
    }
    this.fingerY = point.y;
    const next = this.indexAt(point.y);
    if (next !== this.pick) {
      this.pick = next;
      Haptics.selection();
    }
  }

  private pressEnd(lifted: boolean): void {
    this.clearHoldTimer();
    const picked = this.pick;
    const shouldJump = this.holding && lifted && !this.dropped && picked >= 0 && picked < this.marks.length;
    this.holding = false;
    this.dropped = false;
    this.pick = -1;
    this.fingerY = -1;
    if (shouldJump) this.onJump?.(this.marks[picked].id);
  }

  private point(event: GestureEvent): TurnRailPoint {
    const finger = event.fingerList.length > 0 ? event.fingerList[0] : undefined;
    return new TurnRailPoint(
      Number(finger?.localX ?? this.startX),
      Number(finger?.localY ?? this.lastY)
    );
  }

  private clearHoldTimer(): void {
    if (this.holdTimer !== -1) {
      clearTimeout(this.holdTimer);
      this.holdTimer = -1;
    }
  }

  private indexAt(y: number): number {
    if (this.marks.length < 1) return -1;
    const top = this.railTop();
    const step = this.step();
    if (step <= 0) return 0;
    return Math.max(0, Math.min(this.marks.length - 1, Math.round((y - top) / step)));
  }

  private step(): number {
    const n = Math.max(this.marks.length - 1, 1);
    const room = Math.max(this.railHeight - 160, 40);
    return Math.min(15, room / n);
  }

  private railTop(): number {
    return (this.railHeight - this.step() * (this.marks.length - 1)) / 2;
  }

  private tickY(index: number): number {
    return this.railTop() + index * this.step();
  }

  private touchTop(): number {
    return Math.max(this.railTop() - 44, 0);
  }

  private touchHeight(): number {
    const top = this.railTop();
    const span = this.step() * (this.marks.length - 1);
    const hitTop = this.touchTop();
    const bottom = Math.max(Math.min(top + span + 44, this.railHeight - 20), hitTop + span);
    return Math.max(bottom - hitTop, 0);
  }

  private paint(): void {
    if (!this.ready || this.railWidth <= 0 || this.railHeight <= 0) return;
    this.context.clearRect(0, 0, this.railWidth, this.railHeight);
    if (this.marks.length < 2) return;
    const n = this.marks.length;
    const current = this.pick >= 0 ? this.pick : this.current;
    const ink = this.dark ? Palette.foregroundDark : Palette.foreground;
    const edge = 4;
    const tick = 6;
    const litTick = 11;
    const swell = 18;
    const active = this.pick >= 0;
    if (!active && n > 21) {
      const cap = Math.min(21, Math.max(3, Math.floor((this.railHeight - 16) / 15) + 1));
      const start = Math.min(Math.floor(Math.max(current, 0) / cap) * cap, n - cap);
      const top = (this.railHeight - 15 * (cap - 1)) / 2;
      for (let k = 0; k < cap; k++) {
        const i = start + k;
        const fromTop = start > 0 ? k : cap;
        const fromBottom = start + cap < n ? cap - 1 - k : cap;
        const fade = Math.min(1, (Math.min(fromTop, fromBottom) + 1) / 4);
        const on = Math.max(0, 1 - Math.abs(i - current));
        const width = tick + (litTick - tick) * on;
        this.context.fillStyle = ink;
        this.context.globalAlpha = 0.28 * fade * (1 - on) + 0.95 * on;
        this.context.fillRect(this.railWidth - edge - width, top + k * 15 - 1, width, 2);
      }
      this.context.globalAlpha = 1;
      return;
    }
    for (let i = 0; i < n; i++) {
      const y = this.tickY(i);
      const distance = (y - this.fingerY) / 26;
      const near = active ? Math.exp(-distance * distance) : 0;
      const on = Math.max(0, 1 - Math.abs(i - current));
      const width = tick + (litTick - tick) * on + swell * near;
      this.context.fillStyle = ink;
      this.context.globalAlpha = (0.28 + 0.5 * near) * (1 - on) + 0.95 * on;
      this.context.fillRect(this.railWidth - edge - width, y - 1, width, 2);
    }
    this.context.globalAlpha = 1;
  }
}
