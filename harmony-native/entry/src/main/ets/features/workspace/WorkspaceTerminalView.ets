import { common } from '@kit.AbilityKit';
import { Haptics } from '../../platform/Haptics';
import { KeyCode } from '@kit.InputKit';
import { HostTransport } from '../../core/networking/HostTransport';
import {
  TerminalClient,
  TerminalConnection,
  TerminalFrame,
  TerminalFrameKind,
  TerminalNotice,
  TerminalSessionInfo
} from '../../core/workspace/TerminalClient';
import { TerminalEmulator, TerminalRenderRow, TerminalRenderRun } from '../../core/workspace/TerminalEmulator';
import { TerminalKey, TerminalKeys, TerminalKeyInfo } from '../../core/workspace/TerminalKeys';
import { Palette, Tokens } from '../../design/Tokens';
import { TerminalFont, TerminalScheme, TerminalSchemeStore, TerminalTextSize } from '../../design/TerminalPrefs';
import { SettingsStore } from '../settings/SettingsStore';
import { systemDark } from '../settings/SettingsTheme';

/**
 * The Terminal tab: the computer's PTYs for this chat, mirrored on the phone.
 *
 * Behaviour reference: iOS `Artifacts/TerminalView.swift` (`TerminalTabView`,
 * `TerminalSessionView`, `TerminalHost.Coordinator`) and Android
 * `artifacts/TerminalView.kt` (`TerminalTabView`, `TerminalCoordinator`):
 *
 *  - the session strip: one chip per PTY (the active one filled, an ✕ on it to
 *    close) and a + to open one in this project;
 *  - each session is a socket (`/ws/terminal/<id>`, `TerminalConnection`) whose
 *    output feeds `TerminalEmulator` — the HarmonyOS stand-in for SwiftTerm /
 *    Termux's emulator;
 *  - sizing is tmux's: the host reports the grid its bounds fit (`reportFit`),
 *    the server runs the PTY at the smallest grid any attached client asked
 *    for, and `terminal_resize` lays this screen out at the server's answer;
 *  - typing is line input, as both phones' default-adjacent mode: a field above
 *    the keyboard is edited with no round trips, Return sends the line and
 *    "\r" as one `input` message, and a bar carries the keys that cannot wait
 *    (Esc, `, tab, ⌃C, arrows) with a ⌃ that arms the next character as a
 *    control chord (Discord: ylorn).
 *
 * What HarmonyOS cannot give the other two clients:
 *  - no Ctrl on a software keyboard, so the ⌃ key on the bar stands in for it
 *    (`TerminalKeys.control`), with the same xterm control table.
 */
@Component
export struct WorkspaceTerminalView {
  /** The project's id; empty for a chat with no project. */
  workspaceId: string = '';
  /** The chat these PTYs belong to (`GET /api/terminal/sessions?threadId=`). */
  threadId: string = '';
  cwd: string = '';
  /** The paired transport, supplied by the shell (a plain property: `@Prop`
   *  deep-copies class instances and loses their methods). */
  transport: HostTransport | undefined = undefined;
  /** Mirrored from SettingsStore by the shell so a theme change repaints. */
  themeMode: string = 'system';
  /** `terminal_created` / `terminal_closed` for this chat, as the shell's
   *  thread socket saw them; a new seq is a new notice. */
  @Prop @Watch('onTerminalNotice') notice: TerminalNotice = TerminalNotice.none();

  @State private sessions: TerminalSessionInfo[] = [];
  @State private activeId: string = '';
  @State private loaded: boolean = false;
  @State private note: string = '';
  @State private rows: TerminalRenderRow[] = [];
  @State private line: string = '';
  @State private ctrlArmed: boolean = false;
  @State private fitting: boolean = true;
  @State private fontSize: number = SettingsStore.terminalSize();
  @State private terminalFont: string = SettingsStore.terminalFontKey();
  @State private nerdFontReady: boolean = false;
  @State private swipeWheel: boolean = false;
  /** The last line-input character that still needs sending to the shell —
   *  see `onLineInserted`. */
  private chordTarget: string = '';

  private client: TerminalClient | undefined = undefined;
  private connection: TerminalConnection | undefined = undefined;
  private emulator: TerminalEmulator | undefined = undefined;
  private sessionRequest: number = 0;
  private openRequest: number = 0;
  private screenScroller: Scroller = new Scroller();
  private field: TextInputController = new TextInputController();
  /** The last grid reported to the host, so a repeated layout pass is not a
   *  new report. */
  private reportedCols: number = -1;
  private reportedRows: number = -1;
  /** The cell size of the `monospace` face at the current text size, in vp. */
  private cellWidth: number = 8;
  private cellHeight: number = 16;
  private cellMeasuredAt: number = -1;
  private cellMeasuredFont: string = '';
  private pinchBase: number = 0;
  private wheelCarry: number = 0;
  private wheelLastOffset: number = 0;
  /** The picture's last measured bounds, so a new session or a reconnect re-fits
   *  without waiting for `onAreaChange` (which does not fire when the layout
   *  did not change). */
  private lastWidth: number = 0;
  private lastHeight: number = 0;
  private unsubscribeSettings: (() => void) | undefined = undefined;
  private connectedFor: string = '';

  aboutToAppear(): void {
    this.client = this.transport !== undefined ? new TerminalClient(this.transport) : undefined;
    this.fontSize = SettingsStore.terminalSize();
    this.terminalFont = SettingsStore.terminalFontKey();
    this.nerdFontReady = this.registerFont(this.terminalFont);
    this.unsubscribeSettings = SettingsStore.onChange(() => {
      this.fontSize = SettingsStore.terminalSize();
      this.terminalFont = SettingsStore.terminalFontKey();
      this.nerdFontReady = this.registerFont(this.terminalFont);
      // A new face or text size re-measures the cell and re-reports the fit.
      this.cellMeasuredAt = -1;
      this.reflow();
      this.fitScreen(this.lastWidth, this.lastHeight);
    });
    this.loadSessions();
  }

  private registerFont(raw: string): boolean {
    try {
      this.getUIContext().getFont().registerFont({
        familyName: TerminalFont.family(raw),
        familySrc: $rawfile(TerminalFont.rawFile(raw))
      });
      return true;
    } catch (e) {
      // Keep the emulator usable with the system monospace if font registration
      // is unavailable on a previewer or an older system image.
      return false;
    }
  }

  aboutToDisappear(): void {
    this.sessionRequest += 1;
    this.openRequest += 1;
    this.disconnect();
    this.unsubscribeSettings?.();
    this.unsubscribeSettings = undefined;
  }

  private dark(): boolean {
    if (this.themeMode === 'dark') {
      return true;
    }
    if (this.themeMode === 'light') {
      return false;
    }
    return systemDark(this.getUIContext().getHostContext() as common.Context | undefined);
  }

  private fg(): string {
    return this.dark() ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  private scheme(): TerminalScheme {
    return TerminalSchemeStore.resolved(SettingsStore.terminalSchemeChoice(), this.dark(),
      SettingsStore.macDark(), SettingsStore.macLight());
  }

  // MARK: - Sessions

  private async loadSessions(): Promise<void> {
    const client = this.client;
    if (client === undefined || this.threadId.length === 0) {
      this.loaded = true;
      return;
    }
    const request = ++this.sessionRequest;
    const list = await client.sessions(this.threadId);
    if (request !== this.sessionRequest) {
      return;
    }
    // A grid the server reported (`terminal_resize`) belongs to this socket;
    // the listing must not reopen it on every refresh.
    const sameSocket = this.activeId.length > 0 && this.connectedFor === this.activeId;
    const confirmed = list.some((s: TerminalSessionInfo) => s.id === this.activeId);
    const reconciled: TerminalSessionInfo[] = [];
    for (const session of list) {
      if (sameSocket && session.id === this.activeId) {
        // Keep the live grid (and its text already drawn) for the open session.
        const previous = this.activeSession();
        if (previous !== undefined) {
          session.cols = previous.cols;
          session.rows = previous.rows;
        }
        reconciled.push(session);
        continue;
      }
      reconciled.push(session);
    }
    this.sessions = reconciled;
    this.loaded = true;
    if (sameSocket && confirmed) {
      // The socket stays; its coarser snapshot grid is not worth a replay.
      return;
    }
    // A new listing without the open session follows its last one.
    const next = confirmed ? this.activeId : (list.length > 0 ? list[list.length - 1].id : '');
    this.select(next);
  }

  private select(id: string): void {
    if (id === this.activeId && this.connectedFor === id) {
      return;
    }
    this.activeId = id;
    this.note = '';
    this.line = '';
    this.ctrlArmed = false;
    this.rows = [];
    this.fitting = true;
    this.reportedCols = -1;
    this.reportedRows = -1;
    this.connectActive();
  }

  private activeSession(): TerminalSessionInfo | undefined {
    for (const session of this.sessions) {
      if (session.id === this.activeId) {
        return session;
      }
    }
    return undefined;
  }

  private disconnect(): void {
    this.connection?.stop();
    this.connection = undefined;
    this.connectedFor = '';
  }

  private connectActive(): void {
    this.disconnect();
    const transport = this.transport;
    const session = this.activeSession();
    if (transport === undefined || session === undefined) {
      return;
    }
    this.connectedFor = session.id;
    // The snapshot's grid is only the first frame; the socket has the live one
    // (`terminal_resize` arrives before the replay).
    this.emulator = new TerminalEmulator(session.cols, session.rows);
    this.connection = new TerminalConnection(transport, session.id,
      (frame: TerminalFrame) => this.onFrame(frame),
      (note: string, ended: boolean) => {
        this.note = note;
        if (ended) {
          this.refreshRows();
        }
      });
    this.fitting = true;
    this.connection.connect();
    this.refreshRows();
    // A session entered after the view was already laid out gets no fresh
    // `onAreaChange`, so its grid is fitted here: without this the emulator kept
    // the snapshot's rows (24) and painted a strip in the top third of the
    // screen while the shell's grid was 80 rows long.
    if (this.lastWidth > 0 && this.lastHeight > 0) {
      this.fitScreen(this.lastWidth, this.lastHeight);
    }
  }

  private async createTerminal(): Promise<void> {
    const client = this.client;
    if (client === undefined || this.workspaceId.length === 0 || this.threadId.length === 0) {
      return;
    }
    const request = ++this.openRequest;
    const name = `Terminal ${this.sessions.length + 1}`;
    const id = await client.create(this.workspaceId, this.threadId, name, this.cwd);
    if (request !== this.openRequest) {
      return;
    }
    if (id === undefined) {
      this.note = 'Could not open a terminal on your computer.';
      return;
    }
    // The id is the truth even if the listing lags: show it, then let the
    // listing confirm its grid (iOS sets activeTerminalId before reloading).
    this.sessions = this.sessions.slice();
    this.activeId = id;
    await this.loadSessions();
    if (this.connectedFor !== this.activeId) {
      this.connectActive();
    }
  }

  private async closeTerminal(id: string): Promise<void> {
    const client = this.client;
    if (client === undefined) {
      return;
    }
    Haptics.light();
    await client.kill(id);
    this.removeSession(id);
  }

  private removeSession(id: string): void {
    const next: TerminalSessionInfo[] = [];
    for (const session of this.sessions) {
      if (session.id !== id) {
        next.push(session);
      }
    }
    this.sessions = next;
    if (this.activeId === id) {
      this.select(next.length > 0 ? next[next.length - 1].id : '');
    }
  }

  /**
   * `terminal_created` / `terminal_closed` for this chat (iOS
   * `WorkspaceModel.handleTerminalEvent`).
   */
  onTerminalNotice(): void {
    const notice = this.notice;
    if (notice.seq === 0 || notice.threadId !== this.threadId) {
      return;
    }
    if (notice.type === 'terminal_created') {
      // The listing carries the PTY's grid; the event does not.
      this.activeId = notice.sessionId;
      this.loadSessions();
      return;
    }
    if (notice.type === 'terminal_closed') {
      this.removeSession(notice.sessionId);
    }
  }

  // MARK: - Frames

  private onFrame(frame: TerminalFrame): void {
    if (frame.kind === TerminalFrameKind.Output) {
      this.emulator?.feed(frame.data);
      if (this.note.length > 0 && this.connection?.didEnd() !== true) {
        this.note = '';
      }
      this.refreshRows();
      return;
    }
    if (frame.kind === TerminalFrameKind.Resize) {
      this.emulator?.resize(frame.cols, frame.rows);
      this.fitting = false;
      this.refreshRows();
      this.reflow();
      return;
    }
    if (frame.kind === TerminalFrameKind.Ended || frame.kind === TerminalFrameKind.Error) {
      this.note = frame.note;
      this.refreshRows();
    }
  }

  private refreshRows(): void {
    const emulator = this.emulator;
    if (emulator === undefined) {
      this.rows = [];
      this.swipeWheel = false;
      return;
    }
    this.rows = emulator.render(this.scheme(), true, this.nerdFontReady);
    this.swipeWheel = emulator.swipeIsWheel();
    this.pinToEnd();
  }

  /** Output and a new fit re-lay the screen: stay at the live end unless the
   *  reader scrolled up into the scrollback. */
  private pinToEnd(): void {
    this.autoscroll();
  }

  /** Sends the screen to the live end and resumes following it. */
  private autoscroll(): void {
    this.fitting = true;
    setTimeout(() => {
      this.screenScroller.scrollEdge(Edge.Bottom);
    }, 0);
  }

  // MARK: - Fitting the grid

  /** Measures one `monospace` cell at the current terminal text size, once per
   *  size, and reports the grid the view fits to the host. */
  private measureCell(): void {
    const size = this.fontSize;
    const family = TerminalFont.family(this.terminalFont);
    if (this.cellMeasuredAt === size && this.cellMeasuredFont === family) {
      return;
    }
    this.cellMeasuredAt = size;
    this.cellMeasuredFont = family;
    try {
      // measureText answers px; the fit is in vp, so convert. The line height
      // is the size plus the selected monospace face's own leading.
      const px = this.getUIContext().getMeasureUtils()
        .measureText({ textContent: 'W', fontSize: size, fontFamily: family });
      const cellW = this.getUIContext().px2vp(px);
      this.cellWidth = Math.max(1, cellW);
    } catch (e) {
      this.cellWidth = size * 0.62;
    }
    this.cellHeight = size * TerminalMetrics.LINE_RATIO;
  }

  /** The bounds settled (rotation, keyboard, a first frame): report the grid
   *  that fits, as `TerminalHostView.refit` does. */
  private fitScreen(width: number, height: number): void {
    if (width <= 0 || height <= 0) {
      return;
    }
    this.measureCell();
    // 8vp of padding each side, as both hosts inset their grid.
    const cols = Math.max(2, Math.floor((width - TerminalMetrics.PADDING * 2) / this.cellWidth));
    const rows = Math.max(1, Math.floor((height - TerminalMetrics.PADDING * 2) / this.cellHeight));
    if (cols === this.reportedCols && rows === this.reportedRows) {
      return;
    }
    this.reportedCols = cols;
    this.reportedRows = rows;
    // The local picture follows this fit at once, not only once the host
    // echoes `terminal_resize` back: on a fresh entry the emulator still holds
    // the grid its session snapshot carried (often 24 rows), which painted a
    // strip of output in the top third of a tall phone screen until the echo
    // arrived — and never at all when the session had gone quiet.
    this.emulator?.resize(cols, rows);
    this.refreshRows();
    this.connection?.reportFit(cols, rows);
  }

  /** A new text size or server grid: the rows are re-laid at the new metrics
   *  and the screen returns to the live end. */
  private reflow(): void {
    this.fitting = true;
    this.refreshRows();
  }

  private beginPinch(): void {
    this.pinchBase = this.fontSize;
  }

  private updatePinch(event: GestureEvent): void {
    if (this.pinchBase <= 0 || !Number.isFinite(event.scale)) {
      return;
    }
    this.fontSize = TerminalTextSize.pinched(this.pinchBase, event.scale);
    this.cellMeasuredAt = -1;
    this.measureCell();
    this.fitScreen(this.lastWidth, this.lastHeight);
  }

  private endPinch(commit: boolean): void {
    const base = this.pinchBase;
    this.pinchBase = 0;
    if (!commit) {
      this.fontSize = SettingsStore.terminalSize();
    } else if (base > 0 && this.fontSize !== base) {
      const context = this.getUIContext().getHostContext() as common.Context | undefined;
      if (context !== undefined) {
        SettingsStore.setTerminalSize(context, this.fontSize);
      }
      Haptics.selection();
    }
    this.cellMeasuredAt = -1;
    this.fitScreen(this.lastWidth, this.lastHeight);
  }

  private wheelPan(event: GestureEvent): void {
    if (!this.swipeWheel) {
      return;
    }
    const delta = event.offsetY - this.wheelLastOffset;
    this.wheelLastOffset = event.offsetY;
    this.wheelCarry += delta;
    const info = event.fingerList.length > 0 ? event.fingerList[0] : undefined;
    const x = info !== undefined ? info.localX : this.lastWidth / 2;
    const y = info !== undefined ? info.localY : this.lastHeight / 2;
    while (Math.abs(this.wheelCarry) >= this.cellHeight) {
      const up = this.wheelCarry > 0;
      this.wheelCarry += up ? -this.cellHeight : this.cellHeight;
      this.sendWheel(up, x, y);
    }
  }

  private sendWheel(up: boolean, x: number, y: number): void {
    const emulator = this.emulator;
    if (emulator === undefined) {
      return;
    }
    const column = Math.floor((x - TerminalMetrics.PADDING) / Math.max(1, this.cellWidth));
    const row = Math.floor((y - TerminalMetrics.PADDING) / Math.max(1, this.cellHeight));
    this.send(emulator.wheelInput(up, column, row));
  }

  // MARK: - Typing

  private send(text: string): boolean {
    return this.connection?.sendInput(text) === true;
  }

  /** The whole line and its Return, as one message. An empty line is just the
   *  Return (both clients' `submitLine`). */
  private submitLine(): void {
    if (this.send(this.line + '\r')) {
      this.line = '';
      // The answer streams at the live end: follow it (iOS pins on send).
      this.autoscroll();
    }
  }

  /**
   * A character arrived in the line field while ⌃ was armed: the chord's
   * control byte goes out instead of the text, so the field never shows it.
   * Detected on the insert because a one-shot re-render cannot race the
   * input method the way a value diff could.
   */
  private onLineInserted(value: string): void {
    const inserted = value;
    if (!this.ctrlArmed || inserted.length === 0) {
      this.chordTarget = '';
      return;
    }
    this.ctrlArmed = false;
    this.chordTarget = inserted;
    this.send(TerminalKeys.control(inserted.substring(0, 1)));
    // Take the character back out of the field once the input pass is over.
    setTimeout(() => {
      if (this.chordTarget.length > 0 && this.line === this.chordTarget) {
        this.line = '';
      }
      this.chordTarget = '';
    }, 0);
  }

  /** A strip key pressed; ⌃ armed turns the keys that are characters into
   *  their chord (both clients' `TerminalSessionState.press`). */
  private press(key: TerminalKey): void {
    Haptics.light();
    this.autoscroll();
    const application = this.emulator?.applicationCursor() ?? false;
    if (this.ctrlArmed) {
      if (key === TerminalKey.Left || key === TerminalKey.Up || key === TerminalKey.Down || key === TerminalKey.Right) {
        this.ctrlArmed = false;
        // Ctrl-arrow: xterm's modifier 5 (word left/right in a shell).
        const plain = TerminalKeys.sequence(key, false);
        this.send('\u001b[1;5' + plain.substring(plain.length - 1));
        return;
      }
      if (key === TerminalKey.Backtick) {
        this.ctrlArmed = false;
        this.send(TerminalKeys.control('`'));
        return;
      }
    }
    switch (key) {
      case TerminalKey.Tab:
        // Tab completes what has been typed so far: it goes with the line.
        if (this.send(this.line + '\t')) {
          this.line = '';
        }
        return;
      case TerminalKey.Backtick:
        // A literal ` (a common tmux prefix), after what has been typed.
        if (this.send(this.line + '`')) {
          this.line = '';
        }
        return;
      case TerminalKey.Interrupt:
        // Ctrl-C drops the line, as the shell would.
        if (this.send('\u0003')) {
          this.line = '';
        }
        return;
      default:
        this.send(TerminalKeys.sequence(key, application));
        return;
    }
  }

  /** A hardware keyboard's shortcut on the field: Ctrl-C, Tab, Esc and the
   *  up/down arrows reach the shell; left/right stay in the field to edit
   *  (both clients' line fields). */
  private onLineKey(event: KeyEvent): boolean {
    if (event.type !== KeyType.Down) {
      return false;
    }
    if (event.keyCode === KeyCode.KEYCODE_TAB) {
      this.press(TerminalKey.Tab);
      return true;
    }
    if (event.keyCode === KeyCode.KEYCODE_ESCAPE) {
      this.press(TerminalKey.Escape);
      return true;
    }
    if (event.keyCode === KeyCode.KEYCODE_DPAD_UP) {
      this.press(TerminalKey.Up);
      return true;
    }
    if (event.keyCode === KeyCode.KEYCODE_DPAD_DOWN) {
      this.press(TerminalKey.Down);
      return true;
    }
    if (event.keyCode === KeyCode.KEYCODE_C && (event.getModifierKeyState?.(['ctrl']) ?? false)) {
      this.press(TerminalKey.Interrupt);
      return true;
    }
    return false;
  }

  @Builder
  private sessionChip(session: TerminalSessionInfo, active: boolean) {
    Row({ space: 6 }) {
      Text('❯')
        .fontSize(Tokens.textCaption)
        .fontColor(active ? this.fg() : this.secondary())
      Text(session.name)
        .fontSize(Tokens.textCaption)
        .fontColor(active ? this.fg() : this.secondary())
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 140 })
      if (active) {
        Text('✕')
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
          .padding({ left: 4, right: 4 })
          .accessibilityText(`Close ${session.name}`)
          .onClick(() => {
            this.closeTerminal(session.id);
          })
      }
    }
    .height(30)
    .padding({ left: 10, right: active ? 4 : 10 })
    .borderRadius(15)
    .backgroundColor(active ? (this.dark() ? Palette.pillDark : Palette.pill) : Color.Transparent)
    .border(active ? { width: 0 } : { width: 1, color: this.dark() ? Palette.borderDark : Palette.border })
    .onClick(() => {
      if (!active) {
        Haptics.selection();
        this.select(session.id);
      }
    })
  }

  @Builder
  private sessionStrip() {
    Scroll() {
      Row({ space: 6 }) {
        ForEach(this.sessions, (session: TerminalSessionInfo) => {
          this.sessionChip(session, session.id === this.activeId)
        }, (session: TerminalSessionInfo) => `${session.id}:${session.name}`)
        Text('+')
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.secondary())
          .width(30)
          .height(30)
          .textAlign(TextAlign.Center)
          .borderRadius(15)
          .backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
          .accessibilityText('New Terminal')
          .onClick(() => {
            Haptics.selection();
            this.createTerminal();
          })
      }
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 8, bottom: 8 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private screen() {
    Scroll(this.screenScroller) {
      Column({ space: 0 }) {
        ForEach(this.rows, (row: TerminalRenderRow) => {
          Text() {
            ForEach(row.runs, (run: TerminalRenderRun) => {
              Span(run.text.length > 0 ? run.text : ' ')
                .fontColor(run.fg)
                .textBackgroundStyle({ color: run.bg, radius: 0 })
                .decoration({ type: run.underline ? TextDecorationType.Underline : TextDecorationType.None })
                .fontWeight(run.bold ? FontWeight.Bold : FontWeight.Normal)
                .fontStyle(run.italic ? FontStyle.Italic : FontStyle.Normal)
            }, (run: TerminalRenderRun, index: number) => `${index}:${run.cursor}:${run.fg}:${run.bg}:${run.text}`)
          }
          .fontSize(this.fontSize)
          .fontFamily(TerminalFont.family(this.terminalFont))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Clip })
          .lineHeight(this.fontSize * TerminalMetrics.LINE_RATIO)
          .copyOption(CopyOptions.InApp)
          .textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
        }, (row: TerminalRenderRow, index: number) => `${index}:${row.key()}`)
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .padding(TerminalMetrics.PADDING)
    }
    .width('100%')
    .layoutWeight(1)
    .scrollable(this.swipeWheel ? ScrollDirection.None : ScrollDirection.Vertical)
    .scrollBar(BarState.Auto)
    .edgeEffect(EdgeEffect.None)
    .backgroundColor(this.scheme().backgroundHex())
    .onAreaChange((before: Area, after: Area) => {
      const width = Number(after.width);
      const height = Number(after.height);
      this.lastWidth = width;
      this.lastHeight = height;
      this.fitScreen(width, height);
    })
    .onWillScroll((dx: number, dy: number) => {
      // The reader moving the picture stops it following the live end; the
      // key bar and a sent line bring it back.
      if (dy !== 0) {
        this.fitting = false;
      }
    })
    .onReachEnd(() => {
      this.fitting = true;
    })
    .parallelGesture(GestureGroup(GestureMode.Exclusive,
      PinchGesture({ fingers: 2 })
        .onActionStart(() => { this.beginPinch(); })
        .onActionUpdate((event: GestureEvent) => { this.updatePinch(event); })
        .onActionEnd(() => { this.endPinch(true); })
        .onActionCancel(() => { this.endPinch(false); }),
      PanGesture({ fingers: 1 })
        .tag('terminal-wheel')
        .onActionStart((event: GestureEvent) => {
          this.wheelCarry = 0;
          this.wheelLastOffset = event.offsetY;
        })
        .onActionUpdate((event: GestureEvent) => { this.wheelPan(event); })
        .onActionEnd(() => { this.wheelCarry = 0; this.wheelLastOffset = 0; })
        .onActionCancel(() => { this.wheelCarry = 0; this.wheelLastOffset = 0; })
    ))
  }

  @Builder
  private keyBar() {
    Column({ space: 0 }) {
      Scroll() {
        Row({ space: 6 }) {
          ForEach(TerminalKeys.ALL, (info: TerminalKeyInfo) => {
            Text(info.label)
              .fontSize(Tokens.textCaption)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.fg())
              .constraintSize({ minWidth: 34 })
              .height(30)
              .padding({ left: 8, right: 8 })
              .textAlign(TextAlign.Center)
              .borderRadius(8)
              .backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
              .accessibilityText(info.accessibilityName)
              .onClick(() => {
                this.press(info.key);
              })
          }, (info: TerminalKeyInfo) => info.key)
        }.padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 8, bottom: 2 })
      }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).align(Alignment.Start)

      Row({ space: 8 }) {
        Text('⌃')
          .fontSize(Tokens.textCaption)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.ctrlArmed
            ? (this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
            : this.fg())
          .width(34)
          .height(30)
          .textAlign(TextAlign.Center)
          .borderRadius(8)
          .backgroundColor(this.ctrlArmed
            ? (this.dark() ? Palette.primaryDark : Palette.primary)
            : (this.dark() ? Palette.pillDark : Palette.pill))
          .accessibilityText('Control')
          .onClick(() => {
            Haptics.selection();
            this.ctrlArmed = !this.ctrlArmed;
          })
        TextInput({ text: this.line, placeholder: 'Type a command', controller: this.field })
          .layoutWeight(1)
          .height(36)
          .padding({ left: 12, right: 12 })
          .borderRadius(18)
          .backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
          .fontColor(this.fg())
          .placeholderColor(this.secondary())
          .fontSize(Tokens.textBody)
          .fontFamily(TerminalFont.family(this.terminalFont))
          .caretColor(this.dark() ? Palette.primaryDark : Palette.primary)
          .type(InputType.Normal)
          .enterKeyType(EnterKeyType.Send)
          .onChange((value: string) => {
            this.line = value;
          })
          .onDidInsert((value: InsertValue) => {
            this.onLineInserted(value.insertValue);
          })
          // Backspace in an empty field deletes on the computer's line and
          // keeps the field empty (iOS's TerminalLineField does the same).
          .onWillDelete((): boolean => {
            if (this.line.length === 0) {
              this.send('\u007f');
              return false;
            }
            return true;
          })
          .onSubmit(() => {
            this.submitLine();
          })
          .onKeyEvent((event: KeyEvent) => this.onLineKey(event))
        Text(this.line.length === 0 ? '⏎' : '↑')
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.line.length === 0 ? this.fg() : (this.dark() ? Palette.primaryDark : Palette.primary))
          .width(36)
          .height(36)
          .textAlign(TextAlign.Center)
          .accessibilityText('Send line')
          .onClick(() => {
            Haptics.medium();
            this.submitLine();
          })
      }
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 2, bottom: 8 })
    }
    .width('100%')
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
    .border({ width: { top: 0.5 }, color: this.dark() ? Palette.borderDark : Palette.border })
  }

  @Builder
  private message(title: string, detail: string, action: string | undefined) {
    Column({ space: 8 }) {
      Text(title)
        .fontSize(Tokens.textBody)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.fg())
      Text(detail)
        .fontSize(Tokens.textCaption)
        .fontColor(this.secondary())
        .textAlign(TextAlign.Center)
      if (action !== undefined) {
        Button(action)
          .fontSize(Tokens.textBody)
          .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
          .borderRadius(14)
          .height(30)
          .onClick(() => {
            Haptics.selection();
            this.createTerminal();
          })
      }
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .padding(Tokens.spaceLg)
  }

  build() {
    Column({ space: 0 }) {
      if (this.workspaceId.length === 0 || this.threadId.length === 0) {
        this.message('No project', 'This chat is not in a project, so there is nowhere to open a terminal.', undefined)
      } else if (!this.loaded) {
        Column() {
          LoadingProgress().width(28).height(28)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.sessions.length === 0) {
        this.message('No terminals', 'Open one here and it opens on your computer too, in this project.', 'New Terminal')
      } else {
        this.sessionStrip()
        Row()
          .width('100%')
          .height(0.5)
          .backgroundColor(this.dark() ? Palette.borderDark : Palette.border)
        if (this.note.length > 0) {
          Text(this.note)
            .fontSize(Tokens.textCaption)
            .fontColor(this.secondary())
            .width('100%')
            .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 4, bottom: 4 })
            .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
        }
        this.screen()
        this.keyBar()
      }
    }
    .width('100%')
    .layoutWeight(1)
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }
}

/** Layout constants the fit and the grid share. */
class TerminalMetrics {
  /** The grid's inset, as both hosts' 8pt. */
  static readonly PADDING: number = 8;
  /** Line height as a multiple of the text size (`monospace`'s own leading is
   *  close: measureTextSize gives the cell, this keeps rows tight). */
  static readonly LINE_RATIO: number = 1.35;
}
