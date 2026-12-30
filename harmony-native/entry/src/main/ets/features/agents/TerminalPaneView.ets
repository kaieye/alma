import { common } from '@kit.AbilityKit';
import { deviceInfo, pasteboard } from '@kit.BasicServicesKit';
import { window } from '@kit.ArkUI';
import { KeyCode } from '@kit.InputKit';
import { HerdrClient, HerdrEvent, PaneScreenDimensions, PaneWheelState } from '../../core/networking/HerdrClient';
import { Wire } from '../../core/herdr/HerdrModels';
import { PaneScreenFeed } from '../../core/herdr/PaneFeeds';
import { TerminalReflow } from '../../core/herdr/TerminalReflow';
import { TerminalCursor, TerminalPaintRow, TerminalPaintRun, TerminalPaintedScreen, TerminalScreen } from '../../core/herdr/TerminalScreen';
import { TerminalFont, TerminalScheme, TerminalSchemeStore, TerminalTextSize, TerminalWidth, TerminalWidthMode } from '../../design/TerminalPrefs';
import { Haptics } from '../../platform/Haptics';
import { Palette, Tokens } from '../../design/Tokens';
import { SettingsStore } from '../settings/SettingsStore';
import { systemDark } from '../settings/SettingsTheme';
import { AgentTerminalPromptBanner } from './AgentTerminalPromptBanner';
import { TerminalSelectTextSheet } from './TerminalSelectTextSheet';

const TERMINAL_GRID_INSET: number = 10;
const TERMINAL_GRID_TOTAL_INSET: number = TERMINAL_GRID_INSET * 2;
const TERMINAL_RESIZE_DEBOUNCE_MS: number = 200;

class TerminalRequestedSize {
  readonly cols: number;
  readonly rows: number;

  constructor(cols: number, rows: number) {
    this.cols = cols;
    this.rows = rows;
  }
}

class TerminalHistoryRead {
  readonly text: string;
  readonly count: number;

  constructor(text: string, count: number) {
    this.text = text;
    this.count = count;
  }
}

class PendingTerminalHistory {
  readonly text: string;
  readonly lines: number;
  readonly full: boolean;
  readonly epoch: number;

  constructor(text: string, lines: number, full: boolean, epoch: number) {
    this.text = text;
    this.lines = lines;
    this.full = full;
    this.epoch = epoch;
  }
}

/** A lazy List source keeps the terminal view from creating every history row. */
class TerminalPaintRows implements IDataSource {
  private rows: TerminalPaintRow[] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number { return this.rows.length; }
  getData(index: number): TerminalPaintRow { return this.rows[index]; }
  registerDataChangeListener(listener: DataChangeListener): void { this.listeners.push(listener); }
  unregisterDataChangeListener(listener: DataChangeListener): void {
    this.listeners = this.listeners.filter((item: DataChangeListener) => item !== listener);
  }

  replace(rows: TerminalPaintRow[]): void {
    this.rows = rows;
    for (const listener of this.listeners) {
      listener.onDatasetChange([{ type: DataOperationType.RELOAD }]);
    }
  }
}

/**
 * One herdr pane's terminal screen: visible text pushed over `/ws/herdr/screen`
 * with a `pane.read` fallback, plus a composer that types into the pane
 * (`pane.send_text`) and a small key row (`pane.send_keys`).
 *
 * The subscription follows both mobile clients' `AgentScreenFeed`.
 */
@Component
export struct TerminalPaneView {
  /** The pane whose screen is shown. */
  @Prop @Watch('onPaneChanged') paneID: string = '';
  herdr: HerdrClient | undefined = undefined;

  @State private screen: TerminalScreen = new TerminalScreen([]);
  @State private cursor: TerminalCursor | undefined = undefined;
  @State private historyText: string = '';
  @State private pausedText: string | undefined = undefined;
  @State private pausedCursor: TerminalCursor | undefined = undefined;
  /** The screen resolved through the chosen TerminalScheme, as the grid draws it. */
  @State private paintedRows: TerminalPaintRow[] = [];
  @State private draft: string = '';
  @State private error: string = '';
  @State private sending: boolean = false;
  @State private terminalFont: string = SettingsStore.terminalFontKey();
  @State private fontSize: number = SettingsStore.terminalSize();
  @State private widthMode: TerminalWidthMode = SettingsStore.terminalWidth();
  @State private paneColumns: number = 80;
  @State private paneRows: number = 0;
  @State private viewportWidth: number = 0;
  @State private keyboardHeight: number = 0;
  @State private selectTextShown: boolean = false;
  @State private cellWidth: number = 0;
  @State private cellHeight: number = SettingsStore.terminalSize() * 1.35;
  @State private registeredFont: boolean = false;
  @State private altScreen: boolean = false;
  @State private sgrMouse: boolean = false;
  @State private wheelToApp: boolean = false;
  @State private inputFocused: boolean = false;
  @State private ctrlArmed: boolean = false;
  @State private ctrlLocked: boolean = false;
  @State private pinchSize: number = 0;

  private rawText: string = '';
  private ownColumns: number = 0;
  private ownRows: number = 0;
  private requestedSize: TerminalRequestedSize | undefined = undefined;
  private requestedPaneID: string = '';
  private pendingRequestedSize: TerminalRequestedSize | undefined = undefined;
  private pendingRequestedPaneID: string = '';
  private resizeTimer: number = -1;
  private mainWindow: window.Window | undefined = undefined;
  private keyboardListener: ((height: number) => void) | undefined = undefined;
  private agentName: string | undefined = undefined;
  private linesAbove: number | undefined = undefined;
  private lastCtrlTap: number = 0;
  private pinchWidthBefore: TerminalWidthMode = TerminalWidthMode.Reflow;
  private wheelLastOffsetY: number = 0;
  private wheelCarry: number = 0;
  private axisWheelCarry: number = 0;
  private screenReflow: TerminalReflow = new TerminalReflow();
  private readonly screenScroller: Scroller = new Scroller();
  private readonly horizontalScroller: Scroller = new Scroller();
  private readonly paintedRowSource: TerminalPaintRows = new TerminalPaintRows();
  private screenContentHeight: number = 0;
  private screenViewportHeight: number = 0;
  private preserveFromBottom: number | undefined = undefined;
  private scrolling: boolean = false;
  private pendingHistory: PendingTerminalHistory | undefined = undefined;
  private followLive: boolean = true;
  private historyLines: number = 0;
  private historyFull: boolean = false;
  private historyLoading: boolean = false;
  private historyEpoch: number = 0;
  private historyLoadArmed: boolean = true;
  private restoringHistory: boolean = false;
  private mirroredDraft: string = '';
  private mirrorQueued: boolean = false;
  private inputRevision: number = 0;
  private inputQueue: Promise<void> = Promise.resolve();
  private active: boolean = false;
  private epoch: number = 0;
  private frameVersion: number = 0;
  private live: boolean = false;
  private gone: boolean = false;
  private loading: boolean = false;
  private pollTimer: number = -1;
  private retryTimer: number = -1;
  private firstFrameTimer: number = -1;
  private paneStateTimer: number = -1;
  private closeStream: (() => void) | undefined = undefined;
  private unsubscribe: (() => void) | undefined = undefined;
  private unsubscribeSettings: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    this.active = true;
    this.listenForKeyboard();
    this.syncTerminalTypography();
    this.unsubscribe = this.herdr?.onEvent((event: HerdrEvent) => {
      if (event.type === 'disposed') {
        this.detach();
      }
    });
    // A new scheme / theme / size repaints the open screen (postmortem 495).
    this.unsubscribeSettings = SettingsStore.onChange(() => {
      this.syncTerminalTypography();
      this.repaint();
    });
    this.onPaneChanged();
  }

  aboutToDisappear(): void {
    this.detach();
  }

  private detach(): void {
    this.active = false;
    this.epoch += 1;
    this.clearPendingResize();
    this.stopListeningForKeyboard();
    this.releaseRequestedSize();
    this.unsubscribe?.();
    this.unsubscribe = undefined;
    this.unsubscribeSettings?.();
    this.unsubscribeSettings = undefined;
    this.stopFollowing();
    this.stopPolling();
    clearTimeout(this.retryTimer);
    clearTimeout(this.paneStateTimer);
  }

  onPaneChanged(): void {
    if (!this.active) {
      return;
    }
    this.epoch += 1;
    this.clearPendingResize();
    this.releaseRequestedSize();
    this.stopFollowing();
    this.stopPolling();
    clearTimeout(this.retryTimer);
    clearTimeout(this.paneStateTimer);
    this.screen = new TerminalScreen([]);
    this.paintedRows = [];
    this.rawText = '';
    this.cursor = undefined;
    this.historyText = '';
    this.pausedText = undefined;
    this.pausedCursor = undefined;
    this.historyLines = 0;
    this.historyFull = false;
    this.historyLoading = false;
    this.historyEpoch += 1;
    this.historyLoadArmed = true;
    this.restoringHistory = false;
    this.preserveFromBottom = undefined;
    this.scrolling = false;
    this.pendingHistory = undefined;
    this.followLive = true;
    this.mirroredDraft = '';
    this.mirrorQueued = false;
    this.inputRevision += 1;
    this.paneColumns = 80;
    this.paneRows = 0;
    this.ownColumns = 0;
    this.ownRows = 0;
    this.altScreen = false;
    this.sgrMouse = false;
    this.wheelToApp = false;
    this.agentName = undefined;
    this.linesAbove = undefined;
    this.inputFocused = false;
    this.selectTextShown = false;
    this.wheelCarry = 0;
    this.axisWheelCarry = 0;
    this.wheelLastOffsetY = 0;
    this.ctrlArmed = false;
    this.ctrlLocked = false;
    this.draft = '';
    this.error = '';
    this.sending = false;
    this.loading = false;
    this.gone = false;
    this.load();
    this.refreshPaneState();
    this.schedulePaneStateRefresh();
    this.follow();
  }

  private current(epoch: number, herdr: HerdrClient, paneID: string): boolean {
    return this.active && epoch === this.epoch && herdr === this.herdr && !herdr.isClosed() && paneID === this.paneID;
  }

  /** The mobiles recheck pane.layout and pane.get while a screen is open. */
  private refreshPaneState(): void {
    const herdr = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (herdr === undefined || !this.current(epoch, herdr, paneID) || paneID.length === 0 || this.gone) return;
    const dimensionsRead: Promise<PaneScreenDimensions | undefined> = herdr.paneScreenDimensions(paneID);
    const wheelRead: Promise<PaneWheelState | undefined> = herdr.paneWheelState(paneID);
    Promise.all([dimensionsRead, wheelRead])
      .then((values: [PaneScreenDimensions | undefined, PaneWheelState | undefined]) => {
        if (!this.current(epoch, herdr, paneID) || this.gone) return;
        const dimensions = values[0];
        if (dimensions !== undefined) {
          this.paneColumns = dimensions.cols;
          this.paneRows = dimensions.rows;
          if (this.requestedSize === undefined) {
            this.ownColumns = dimensions.cols;
            this.ownRows = dimensions.rows;
          }
          this.layoutScreen();
        }
        const wheel = values[1];
        if (wheel !== undefined) {
          this.agentName = wheel.agent;
          this.linesAbove = wheel.linesAbove;
          this.updateWheelRouting();
        }
        this.requestScreenSize();
      });
  }

  private schedulePaneStateRefresh(): void {
    clearTimeout(this.paneStateTimer);
    if (!this.active || this.gone) return;
    this.paneStateTimer = setTimeout(() => {
      this.paneStateTimer = -1;
      this.refreshPaneState();
      this.schedulePaneStateRefresh();
    }, 4000);
  }

  private updateWheelRouting(): void {
    this.wheelToApp = HerdrClient.wheelGoesToApp(this.agentName, this.linesAbove, this.altScreen, this.sgrMouse);
    if (!this.wheelToApp) {
      this.wheelCarry = 0;
      this.axisWheelCarry = 0;
    }
  }

  /** Mirrors AgentScreenFeed.askSize: size keyboard rows or an alternate screen for the phone. */
  private requestScreenSize(): void {
    const herdr = this.herdr;
    const paneID = this.paneID;
    if (herdr === undefined || !this.active || this.gone || paneID.length === 0 || this.ownColumns < 2 || this.ownRows < 2) return;

    const keyboardRows = this.keyboardHeight > 0 && this.screenViewportHeight > 0
      ? Math.max(2, Math.floor((this.screenViewportHeight - TERMINAL_GRID_TOTAL_INSET) / Math.max(1, this.cellHeight))) : undefined;
    const phoneGrid = this.widthMode === TerminalWidthMode.Reflow && this.altScreen &&
      this.viewportWidth > 0 && this.screenViewportHeight > 0;
    if (keyboardRows === undefined && !phoneGrid) {
      this.releaseRequestedSize();
      return;
    }

    let cols = this.ownColumns;
    let rows = this.ownRows;
    if (phoneGrid) {
      cols = Math.min(cols, Math.max(12, this.phoneColumns()));
      rows = Math.min(rows, Math.max(2, Math.floor((this.screenViewportHeight - TERMINAL_GRID_TOTAL_INSET) / Math.max(1, this.cellHeight))));
    }
    if (keyboardRows !== undefined) rows = Math.min(rows, keyboardRows);
    if (cols === this.ownColumns && rows === this.ownRows) {
      this.clearPendingResize();
      this.releaseRequestedSize();
      return;
    }
    if (this.requestedPaneID === paneID && this.requestedSize?.cols === cols && this.requestedSize?.rows === rows) {
      this.clearPendingResize();
      return;
    }
    if (this.pendingRequestedPaneID === paneID && this.pendingRequestedSize?.cols === cols &&
      this.pendingRequestedSize?.rows === rows) return;

    this.clearPendingResize();
    this.pendingRequestedPaneID = paneID;
    this.pendingRequestedSize = new TerminalRequestedSize(cols, rows);
    const epoch = this.epoch;
    this.resizeTimer = setTimeout(() => {
      this.resizeTimer = -1;
      const pendingPaneID = this.pendingRequestedPaneID;
      const pendingSize = this.pendingRequestedSize;
      this.pendingRequestedPaneID = '';
      this.pendingRequestedSize = undefined;
      if (pendingSize === undefined || pendingPaneID !== paneID ||
        !this.current(epoch, herdr, paneID) || this.gone) return;
      if (this.requestedPaneID === paneID && this.requestedSize?.cols === pendingSize.cols &&
        this.requestedSize?.rows === pendingSize.rows) return;
      if (this.requestedPaneID.length > 0 && this.requestedPaneID !== paneID) this.releaseRequestedSize();
      if (herdr.sendScreenSize(paneID, pendingSize.cols, pendingSize.rows, true)) {
        this.requestedPaneID = paneID;
        this.requestedSize = pendingSize;
      }
    }, TERMINAL_RESIZE_DEBOUNCE_MS);
  }

  private clearPendingResize(): void {
    if (this.resizeTimer >= 0) {
      clearTimeout(this.resizeTimer);
      this.resizeTimer = -1;
    }
    this.pendingRequestedPaneID = '';
    this.pendingRequestedSize = undefined;
  }

  private listenForKeyboard(): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) return;
    window.getLastWindow(context).then((main: window.Window) => {
      if (!this.active) return;
      this.mainWindow = main;
      this.keyboardListener = (height: number): void => {
        if (!this.active) return;
        this.keyboardHeight = Math.max(0, this.getUIContext().px2vp(height));
        this.requestScreenSize();
      };
      try {
        main.on('keyboardHeightChange', this.keyboardListener);
      } catch (_) {
        this.keyboardListener = undefined;
      }
    }).catch(() => {
      this.keyboardListener = undefined;
    });
  }

  private stopListeningForKeyboard(): void {
    if (this.mainWindow !== undefined && this.keyboardListener !== undefined) {
      try {
        this.mainWindow.off('keyboardHeightChange', this.keyboardListener);
      } catch (_) {
      }
    }
    this.keyboardListener = undefined;
    this.mainWindow = undefined;
    this.keyboardHeight = 0;
  }

  /** A requested grid is always released when its pane closes or leaves. */
  private releaseRequestedSize(): void {
    const herdr = this.herdr;
    if (this.requestedPaneID.length > 0) herdr?.releaseScreenSize(this.requestedPaneID);
    this.requestedPaneID = '';
    this.requestedSize = undefined;
  }

  private wheelPan(event: GestureEvent): void {
    // PanGesture also recognizes mouse-wheel and touchpad axis input. Keep
    // this path for direct finger drags; onAxisEvent owns indirect scrolling.
    if (!this.wheelToApp || event.source !== SourceType.TouchScreen) return;
    const delta = event.offsetY - this.wheelLastOffsetY;
    this.wheelLastOffsetY = event.offsetY;
    this.wheelCarry += delta;
    const step = Math.max(1, this.cellHeight * 1.5);
    const herdr = this.herdr;
    if (herdr === undefined) return;
    while (Math.abs(this.wheelCarry) >= step) {
      const up = this.wheelCarry > 0;
      this.wheelCarry += up ? -step : step;
      void herdr.sendWheel(this.paneID, up, 1, this.paneColumns, this.paneRows);
    }
  }

  /** Route hardware wheel input only while the terminal program owns SGR wheel turns. */
  private axisWheel(event: AxisEvent): void {
    if (!this.wheelToApp) {
      this.axisWheelCarry = 0;
      return;
    }
    const axisVertical = event.axisVertical;
    if (axisVertical === undefined || !Number.isFinite(axisVertical) || axisVertical === 0) return;
    const delta = axisVertical;
    const herdr = this.herdr;
    if (herdr === undefined) return;

    if (event.source === SourceType.Mouse && event.sourceTool === SourceTool.MOUSE) {
      // A mouse wheel reports one signed angle delta per scroll action. The
      // The compatible SDK exposes one wheel tick per AxisEvent.
      this.axisWheelCarry = 0;
      void herdr.sendWheel(this.paneID, delta < 0, 1, this.paneColumns, this.paneRows);
      return;
    }

    if (event.source === SourceType.Mouse && event.sourceTool === SourceTool.TOUCHPAD) {
      // Touchpad axis values are pixel deltas; keep partial smooth motion
      // until it reaches the same 1.5-row terminal wheel step as finger pans.
      // ArkUI reports an upward two-finger axis delta as positive (the system's
      // natural-scroll setting can reverse it); map that indirect axis direction
      // to wheel-up. TouchScreen PanGesture uses its own offset sign below.
      this.axisWheelCarry += this.getUIContext().px2vp(delta);
      const step = Math.max(1, this.cellHeight * 1.5);
      while (Math.abs(this.axisWheelCarry) >= step) {
        const up = this.axisWheelCarry > 0;
        this.axisWheelCarry += up ? -step : step;
        void herdr.sendWheel(this.paneID, up, 1, this.paneColumns, this.paneRows);
      }
    }
  }

  private beginPinch(): void {
    this.pinchWidthBefore = this.widthMode;
    const start = TerminalWidth.pinchStart(this.widthMode, this.fontSize, this.fitSize());
    this.pinchSize = start.size;
    if (start.mode !== this.widthMode) this.widthMode = start.mode;
  }

  private updatePinch(event: GestureEvent): void {
    if (this.pinchSize <= 0 || !Number.isFinite(event.scale)) return;
    this.fontSize = TerminalTextSize.pinched(this.pinchSize, event.scale);
    this.measureCell();
    this.layoutScreen();
    this.requestScreenSize();
  }

  private endPinch(commit: boolean): void {
    if (this.pinchSize <= 0) return;
    this.pinchSize = 0;
    const context = this.getUIContext().getHostContext() as common.Context | undefined;
    if (context !== undefined) {
      void SettingsStore.setTerminalSize(context, this.fontSize);
      if (this.widthMode !== this.pinchWidthBefore) void SettingsStore.setTerminalWidth(context, this.widthMode);
      if (commit) Haptics.selection();
    }
    this.measureCell();
    this.layoutScreen();
    this.requestScreenSize();
  }

  private stepSize(direction: number): void {
    const context = this.getUIContext().getHostContext() as common.Context | undefined;
    if (this.widthMode === TerminalWidthMode.Fit) {
      this.widthMode = TerminalWidthMode.Reflow;
      if (context !== undefined) void SettingsStore.setTerminalWidth(context, this.widthMode);
    }
    this.fontSize = TerminalTextSize.stepped(this.fontSize, direction);
    this.measureCell();
    this.layoutScreen();
    this.requestScreenSize();
    if (context !== undefined) void SettingsStore.setTerminalSize(context, this.fontSize);
  }

  private cycleWidthMode(): void {
    const context = this.getUIContext().getHostContext() as common.Context | undefined;
    if (this.widthMode === TerminalWidthMode.Reflow) this.widthMode = TerminalWidthMode.Original;
    else if (this.widthMode === TerminalWidthMode.Original) this.widthMode = TerminalWidthMode.Fit;
    else this.widthMode = TerminalWidthMode.Reflow;
    this.layoutScreen();
    this.requestScreenSize();
    if (context !== undefined) void SettingsStore.setTerminalWidth(context, this.widthMode);
  }

  private withControl(key: string): string {
    if (key.length === 1) return this.controlHerdrKey(key) ?? `ctrl+${key}`;
    return key.toLowerCase().split('+').indexOf('ctrl') >= 0 ? key : `ctrl+${key}`;
  }

  private pressBarKey(key: string): void {
    const held = this.ctrlArmed || this.ctrlLocked;
    const send = held ? this.withControl(key) : key;
    if (!this.ctrlLocked) this.ctrlArmed = false;
    this.sendKey(send);
  }

  private toggleControl(): void {
    const now = Date.now();
    if (this.ctrlLocked) {
      this.ctrlLocked = false;
      this.ctrlArmed = false;
    } else if (this.ctrlArmed) {
      if (now - this.lastCtrlTap < 350) this.ctrlLocked = true;
      else this.ctrlArmed = false;
    } else {
      this.ctrlArmed = true;
    }
    this.lastCtrlTap = now;
  }

  private pressSymbol(symbol: string): void {
    const held = this.ctrlArmed || this.ctrlLocked;
    if (held) {
      const key = this.controlHerdrKey(symbol);
      if (key !== undefined) this.sendKey(key);
      if (!this.ctrlLocked) this.ctrlArmed = false;
      return;
    }
    this.draft += symbol;
    this.mirrorDraft();
  }

  private pasteClipboard(): void {
    const herdr = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (herdr === undefined || !this.current(epoch, herdr, paneID) || this.gone) return;
    try {
      pasteboard.getSystemPasteboard().getData().then((contents) => {
        if (!this.current(epoch, herdr, paneID) || this.gone) return;
        const text = contents.getPrimaryText();
        if (text !== undefined && text.length > 0) {
          const from = this.mirroredDraft;
          const to = this.draft;
          this.inputRevision += 1;
          this.mirrorQueued = false;
          this.mirroredDraft = '';
          this.draft = '';
          this.resumeLive();
          this.queueInput(async () => {
            if (!this.current(epoch, herdr, paneID)) return;
            await this.retype(herdr, paneID, from, to);
            await herdr.sendText(paneID, text);
          }, epoch, herdr, paneID).then(() => {
            if (!this.current(epoch, herdr, paneID)) return;
            this.load();
          });
        }
      });
    } catch (e) {
      // The temporary authorization may be unavailable in a previewer.
    }
  }

  private onInserted(value: InsertValue): void {
    const inserted = value.insertValue;
    const graphemes = TerminalScreen.graphemes(inserted);
    if (this.ctrlArmed && graphemes.length === 1) {
      const key = this.controlHerdrKey(graphemes[0]);
      if (key !== undefined) {
        this.ctrlArmed = false;
        setTimeout(() => {
          this.draft = this.mirroredDraft;
          this.sendKey(key);
        }, 0);
        return;
      }
    }
    this.mirrorDraft();
  }

  private follow(): void {
    const client = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (client === undefined || !this.current(epoch, client, paneID) || paneID.length === 0 || this.gone) {
      return;
    }
    const feed = new PaneScreenFeed();
    this.closeStream = client.followScreen(paneID, (text: string) => {
      if (!this.current(epoch, client, paneID)) {
        return;
      }
      const event = Wire.parseObject(text);
      if (event === undefined) {
        return;
      }
      if (Wire.str(event, 'type') === 'closed') {
        this.gone = true;
        this.frameVersion += 1;
        this.stopFollowing();
        this.stopPolling();
        this.releaseRequestedSize();
        clearTimeout(this.paneStateTimer);
        this.error = 'Pane closed';
        return;
      }
      const frame = feed.take(event);
      if (feed.requiresReconnect) {
        this.stopFollowing();
        this.startPolling();
        this.scheduleFollow(500);
        return;
      }
      if (frame !== undefined) {
        clearTimeout(this.firstFrameTimer);
        this.stopPolling();
        this.live = true;
        this.frameVersion += 1;
        this.rawText = this.trimTrailingBlankLines(frame.text);
        this.cursor = frame.cursor;
        this.altScreen = frame.alt;
        this.sgrMouse = frame.sgrMouse;
        if (frame.cols !== undefined && frame.cols > 0) {
          this.paneColumns = Math.floor(frame.cols);
          if (this.requestedSize === undefined) this.ownColumns = this.paneColumns;
        }
        if (frame.rows !== undefined && frame.rows > 0) {
          this.paneRows = Math.floor(frame.rows);
          if (this.requestedSize === undefined) this.ownRows = this.paneRows;
        }
        this.layoutScreen();
        this.updateWheelRouting();
        this.requestScreenSize();
        this.error = '';
      }
    }, () => {
      if (!this.current(epoch, client, paneID)) {
        return;
      }
      if (this.live) {
        this.stopFollowing();
        this.scheduleFollow(500);
      } else {
        this.fallback();
      }
    });
    if (this.closeStream === undefined) {
      this.fallback();
      return;
    }
    this.firstFrameTimer = setTimeout(() => this.fallback(), 6000);
  }

  private fallback(): void {
    this.stopFollowing();
    this.startPolling();
    this.scheduleFollow(30000);
  }

  private scheduleFollow(ms: number): void {
    clearTimeout(this.retryTimer);
    this.retryTimer = setTimeout(() => this.follow(), ms);
  }

  private stopFollowing(): void {
    clearTimeout(this.firstFrameTimer);
    this.closeStream?.();
    this.closeStream = undefined;
    this.live = false;
  }

  private startPolling(): void {
    this.load();
    if (this.pollTimer === -1) {
      this.pollTimer = setInterval(() => {
        this.load();
      }, 1000);
    }
  }

  private stopPolling(): void {
    if (this.pollTimer !== -1) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  private load(): void {
    const herdr = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (herdr === undefined || !this.current(epoch, herdr, paneID) || paneID.length === 0 ||
      this.loading || this.live || this.gone) {
      return;
    }
    const version = this.frameVersion;
    this.loading = true;
    herdr.screenRead(paneID, true)
      .then((read: Record<string, Object> | undefined) => {
        if (!this.current(epoch, herdr, paneID)) {
          return;
        }
        this.loading = false;
        if (version !== this.frameVersion) {
          return;
        }
        if (read === undefined) {
          return;
        }
        const text = Wire.str(read, 'text');
        if (text === undefined) {
          return;
        }
        this.rawText = this.trimTrailingBlankLines(text);
        this.cursor = TerminalCursor.from(Wire.obj(read, 'cursor'));
        this.altScreen = Wire.bool(read, 'alt') === true;
        const mouse = Wire.obj(read, 'mouse');
        this.sgrMouse = mouse !== undefined && Wire.str(mouse, 'tracking') !== undefined && Wire.bool(mouse, 'sgr') === true;
        this.layoutScreen();
        this.updateWheelRouting();
        this.requestScreenSize();
        this.error = '';
      })
      .catch((e: Error) => {
        if (!this.current(epoch, herdr, paneID)) {
          return;
        }
        this.loading = false;
        if (version !== this.frameVersion) {
          return;
        }
        this.error = e.message.length > 0 ? e.message : 'Could not read the screen';
      });
  }

  private send(): void {
    if (this.draft.length === 0 || this.sending) return;
    this.sendKey('enter');
  }

  private sendKey(name: string): void {
    const herdr = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (herdr === undefined || !this.current(epoch, herdr, paneID) || this.gone) {
      return;
    }
    const from = this.mirroredDraft;
    const to = this.draft;
    this.inputRevision += 1;
    this.mirrorQueued = false;
    this.mirroredDraft = '';
    this.draft = '';
    this.resumeLive();
    this.sending = true;
    this.queueInput(async () => {
      if (!this.current(epoch, herdr, paneID)) return;
      await this.retype(herdr, paneID, from, to);
      await herdr.sendKeys(paneID, [name]);
    }, epoch, herdr, paneID).then(() => {
      if (!this.current(epoch, herdr, paneID)) return;
      this.sending = false;
      this.load();
    });
  }

  private queueInput(work: () => Promise<void>, epoch: number, herdr: HerdrClient, paneID: string): Promise<void> {
    const next = this.inputQueue.then(work);
    this.inputQueue = next.catch((e: Error) => {
      if (this.current(epoch, herdr, paneID) && !this.gone) {
        this.error = e.message.length > 0 ? e.message : 'Could not type into the pane';
      }
    });
    return this.inputQueue;
  }

  private mirrorDraft(): void {
    const herdr = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (herdr === undefined || !this.current(epoch, herdr, paneID) || this.gone || this.mirrorQueued) return;
    this.mirrorQueued = true;
    const revision = this.inputRevision;
    this.queueInput(async () => {
      if (!this.current(epoch, herdr, paneID) || revision !== this.inputRevision) return;
      this.mirrorQueued = false;
      const from = this.mirroredDraft;
      const to = this.draft;
      if (from === to) return;
      this.mirroredDraft = to;
      await this.retype(herdr, paneID, from, to);
    }, epoch, herdr, paneID);
  }

  private async retype(herdr: HerdrClient, paneID: string, oldText: string, newText: string): Promise<void> {
    const old = TerminalScreen.graphemes(oldText);
    const next = TerminalScreen.graphemes(newText);
    let same = 0;
    while (same < old.length && same < next.length && old[same] === next[same]) same += 1;
    const keys: string[] = [];
    for (let i = same; i < old.length; i++) keys.push('backspace');
    if (keys.length > 0) await herdr.sendKeys(paneID, keys);
    const rest = next.slice(same).join('');
    if (rest.length > 0) await herdr.sendText(paneID, rest);
  }

  private keyEvent(event: KeyEvent): boolean {
    if (event.type !== KeyType.Down) return false;
    if (event.getModifierKeyState?.(['ctrl']) === true) {
      const control = this.controlHerdrKey(event.keyText);
      if (control !== undefined) {
        this.sendKey(control);
        return true;
      }
    }
    if (event.keyCode === KeyCode.KEYCODE_ESCAPE) {
      this.sendKey('esc');
      return true;
    }
    if (event.keyCode === KeyCode.KEYCODE_TAB) {
      this.sendKey(event.getModifierKeyState?.(['shift']) === true ? 'shift+tab' : 'tab');
      return true;
    }
    if (event.keyCode === KeyCode.KEYCODE_DPAD_UP) {
      this.sendKey('up');
      return true;
    }
    if (event.keyCode === KeyCode.KEYCODE_DPAD_DOWN) {
      this.sendKey('down');
      return true;
    }
    if (event.keyCode === KeyCode.KEYCODE_DPAD_LEFT) {
      this.sendKey('left');
      return true;
    }
    if (event.keyCode === KeyCode.KEYCODE_DPAD_RIGHT) {
      this.sendKey('right');
      return true;
    }
    if (event.keyCode === KeyCode.KEYCODE_C && (event.getModifierKeyState?.(['ctrl']) ?? false)) {
      this.sendKey('ctrl+c');
      return true;
    }
    return false;
  }

  /** The phones map a hardware Ctrl chord through herdr's key spelling. */
  private controlHerdrKey(raw: string): string | undefined {
    const graphemes = TerminalScreen.graphemes(raw);
    if (graphemes.length !== 1) return undefined;
    const ch = graphemes[0];
    if (ch.length === 1) {
      const code = ch.charCodeAt(0);
      if ((code >= 0x41 && code <= 0x5a) || (code >= 0x61 && code <= 0x7a)) {
        return `ctrl+${ch.toLowerCase()}`;
      }
    }
    switch (ch) {
      case ' ':
      case '@':
      case '2':
      case '`':
        return 'ctrl+space';
      case '[':
      case '{':
      case '3':
        return 'esc';
      case '\\':
      case '|':
      case '4':
        return 'ctrl+backslash';
      case ']':
      case '}':
      case '5':
        return 'ctrl+]';
      case '^':
      case '~':
      case '6':
        return 'ctrl+6';
      case '_':
      case '/':
      case '-':
      case '7':
        return 'ctrl+/';
      case '?':
      case '8':
        return 'backspace';
      default:
        return "0123456789`\\[],=-.';/".indexOf(ch) >= 0 ? `ctrl+${ch}` : undefined;
    }
  }

  /**
   * Re-resolves the screen through the chosen TerminalScheme. Postmortem 495:
   * an agent's screen takes the Settings → Terminal colours and a new scheme
   * reaches a screen that is already open.
   */
  private repaint(): void {
    this.paintedRows = TerminalPaintedScreen.from(this.screen, this.scheme()).rows;
    this.paintedRowSource.replace(this.paintedRows);
    this.screenContentHeight = this.paintedRows.length * this.screenRowHeight() + 16;
    this.restoreHistoryPlace();
  }

  /** The pane uses the same persisted width and text size as both phone clients. */
  private syncTerminalTypography(): void {
    this.terminalFont = SettingsStore.terminalFontKey();
    this.fontSize = SettingsStore.terminalSize();
    this.widthMode = SettingsStore.terminalWidth();
    try {
      this.getUIContext().getFont().registerFont({
        familyName: TerminalFont.family(this.terminalFont),
        familySrc: $rawfile(TerminalFont.rawFile(this.terminalFont))
      });
      this.registeredFont = true;
    } catch (e) {
      this.registeredFont = false;
    }
    this.measureCell();
    this.layoutScreen();
    this.requestScreenSize();
  }

  /** Measure the selected monospace face with the same ArkUI metric used by the Terminal tab. */
  private measureCell(): void {
    const size = Math.max(1, this.fontSize);
    this.cellHeight = size * 1.35;
    const family = this.fontFamily();
    try {
      const px = this.getUIContext().getMeasureUtils().measureText({
        textContent: 'W', fontSize: size, fontFamily: family
      });
      this.cellWidth = Math.max(1, this.getUIContext().px2vp(px));
    } catch (e) {
      this.cellWidth = size * 0.62;
    }
  }

  private phoneColumns(): number {
    if (this.viewportWidth <= 0 || this.cellWidth <= 0) return this.paneColumns;
    return Math.max(12, Math.floor((this.viewportWidth - TERMINAL_GRID_TOTAL_INSET) / this.cellWidth));
  }

  private fitSize(): number {
    if (this.viewportWidth <= TERMINAL_GRID_TOTAL_INSET || this.fontSize <= 0) return this.fontSize;
    const perPoint = this.cellWidth / this.fontSize;
    return TerminalTextSize.fit(this.paneColumns, this.viewportWidth - TERMINAL_GRID_TOTAL_INSET, perPoint).size;
  }

  private fitIsClamped(): boolean {
    if (this.viewportWidth <= TERMINAL_GRID_TOTAL_INSET || this.fontSize <= 0) return false;
    const perPoint = this.cellWidth / this.fontSize;
    return TerminalTextSize.fit(this.paneColumns, this.viewportWidth - TERMINAL_GRID_TOTAL_INSET, perPoint).clamped;
  }

  private shownSize(): number {
    return this.widthMode === TerminalWidthMode.Fit ? this.fitSize() : this.fontSize;
  }

  private pansSideways(): boolean {
    return this.widthMode === TerminalWidthMode.Original ||
      (this.widthMode === TerminalWidthMode.Fit && this.fitIsClamped());
  }

  private contentWidth(): number {
    const columns = Math.max(1, this.screen.columns);
    const pointWidth = this.cellWidth > 0 && this.fontSize > 0 ? this.cellWidth / this.fontSize : 0.62;
    return Math.max(this.viewportWidth - TERMINAL_GRID_TOTAL_INSET,
      columns * pointWidth * this.shownSize() + TERMINAL_GRID_TOTAL_INSET);
  }

  private layoutScreen(): void {
    const raw = this.historyText.length > 0 ? this.historyText : (this.pausedText ?? this.rawText);
    const cursor = this.historyText.length > 0 ? undefined : (this.pausedText !== undefined ? this.pausedCursor : this.cursor);
    if (raw.length === 0 && cursor === undefined) {
      this.screen = new TerminalScreen([]);
      this.paintedRows = [];
      return;
    }
    const reflow = this.widthMode === TerminalWidthMode.Reflow;
    const columns = Math.max(12, reflow ? this.phoneColumns() : this.paneColumns);
    const marked = cursor !== undefined ? cursor.marking(raw) : raw;
    const text = this.screenReflow.reflow(marked, this.paneColumns, reflow ? columns : undefined);
    this.screen = TerminalScreen.from(text, columns, Math.max(400, text.length + 1));
    this.repaint();
    if (this.followLive && this.historyText.length === 0 && this.pausedText === undefined) {
      setTimeout(() => {
        if (this.active && this.followLive && this.historyText.length === 0 && this.pausedText === undefined) {
          this.screenScroller.scrollEdge(Edge.Bottom);
        }
      }, 0);
    }
  }

  private screenContentArea(after: Area): void {
    // List reports its viewport here; the lazy rows' full extent is known
    // from their fixed terminal-cell height.
    this.screenContentHeight = this.paintedRows.length * this.screenRowHeight() + 16;
    this.restoreHistoryPlace();
  }

  private screenViewportArea(after: Area, widthIsViewport: boolean): void {
    const width = Number(after.width);
    const height = Number(after.height);
    if (height > 0) this.screenViewportHeight = height;
    if (widthIsViewport && width > 0 && Math.abs(width - this.viewportWidth) >= 1) {
      this.viewportWidth = width;
      this.measureCell();
      this.layoutScreen();
    }
    this.restoreHistoryPlace();
    this.requestScreenSize();
  }

  private restoreHistoryPlace(): void {
    if (this.preserveFromBottom === undefined || this.screenContentHeight <= 0 || this.screenViewportHeight <= 0) return;
    const target = Math.max(0, this.screenContentHeight - this.screenViewportHeight - this.preserveFromBottom);
    this.preserveFromBottom = undefined;
    this.restoringHistory = true;
    setTimeout(() => { this.restoringHistory = false; }, 300);
    setTimeout(() => {
      this.screenScroller.scrollTo({ xOffset: 0, yOffset: target, animation: false });
    }, 0);
  }

  private reachScreenEnd(): void {
    if (!this.restoringHistory) this.resumeLive();
  }

  private onScreenScroll(): void {
    const offset = this.screenScroller.currentOffset()?.yOffset ?? 0;
    if (offset > 1) this.historyLoadArmed = true;
    if (!this.screenScroller.isAtEnd() && this.followLive) {
      this.followLive = false;
      this.pausedText = this.rawText;
      this.pausedCursor = this.cursor;
      this.layoutScreen();
    }
  }

  private onScreenScrollStart(): void {
    this.scrolling = true;
  }

  private onScreenScrollStop(): void {
    this.scrolling = false;
    const pending = this.pendingHistory;
    this.pendingHistory = undefined;
    if (pending !== undefined && pending.epoch === this.historyEpoch) {
      this.applyHistory(pending.text, pending.lines, pending.full);
    }
  }

  private reachHistoryStart(): void {
    if (!this.historyLoadArmed || this.historyLoading) return;
    this.historyLoadArmed = false;
    this.loadHistory();
  }

  private resumeLive(): void {
    if (this.historyText.length === 0 && this.pausedText === undefined && this.followLive) return;
    this.historyEpoch += 1;
    this.historyText = '';
    this.pausedText = undefined;
    this.pausedCursor = undefined;
    this.historyLines = 0;
    this.historyFull = false;
    this.historyLoading = false;
    this.historyLoadArmed = true;
    this.restoringHistory = false;
    this.preserveFromBottom = undefined;
    this.pendingHistory = undefined;
    this.scrolling = false;
    this.followLive = true;
    this.layoutScreen();
  }

  private trimTrailingBlankLines(raw: string): string {
    const rows = raw.split('\n');
    while (rows.length > 0) {
      const row = TerminalScreen.stripAnsi(rows[rows.length - 1]);
      let blank = true;
      for (let i = 0; i < row.length; i++) {
        if (row.charAt(i) !== ' ' && row.charAt(i) !== '\t') {
          blank = false;
          break;
        }
      }
      if (!blank) break;
      rows.pop();
    }
    return rows.join('\n');
  }

  private async loadHistory(): Promise<void> {
    const herdr = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (herdr === undefined || !this.current(epoch, herdr, paneID) || paneID.length === 0 || this.historyLoading) return;
    const lines = this.historyText.length === 0 ? 500 : (this.historyFull && this.historyLines < 20000
      ? Math.min(20000, this.historyLines * 4) : 0);
    if (lines <= 0) return;
    this.historyLoading = true;
    const historyEpoch = this.historyEpoch;
    const shown = Math.max(this.rawText.split('\n').length, (this.cursor?.row ?? -1) + 1);
    let landed = false;
    try {
      const read = async (ansi: boolean): Promise<TerminalHistoryRead | undefined> => {
        const result = await herdr.screenRecentRead(paneID, ansi, lines);
        if (result === undefined || !this.current(epoch, herdr, paneID) || historyEpoch !== this.historyEpoch) return undefined;
        const raw = Wire.str(result, 'text');
        if (raw === undefined) return undefined;
        const text = this.trimTrailingBlankLines(raw);
        return new TerminalHistoryRead(text, text.split('\n').length);
      };
      let got = await read(true);
      if (got === undefined) return;
      if (got.count <= shown) {
        got = await read(false);
        if (got === undefined) return;
      }
      if (historyEpoch !== this.historyEpoch || got.count <= shown) return;
      if (this.historyText.length > 0 && got.text.length <= this.historyText.length) {
        this.historyFull = false;
        return;
      }
      const full = got.count >= lines;
      if (this.scrolling) {
        this.pendingHistory = new PendingTerminalHistory(got.text, lines, full, historyEpoch);
      } else {
        this.applyHistory(got.text, lines, full);
      }
      landed = true;
    } catch (e) {
      // A missing recent read leaves the live screen available.
    } finally {
      if (!landed && historyEpoch === this.historyEpoch) this.preserveFromBottom = undefined;
      if (historyEpoch === this.historyEpoch) this.historyLoading = false;
    }
  }

  private applyHistory(text: string, lines: number, full: boolean): void {
    const offset = this.screenScroller.currentOffset()?.yOffset ?? 0;
    this.preserveFromBottom = Math.max(0, this.screenContentHeight - this.screenViewportHeight - offset);
    this.historyText = text;
    this.historyLines = lines;
    this.historyFull = full;
    this.layoutScreen();
  }

  @Builder
  private terminalRows() {
    LazyForEach(this.paintedRowSource, (row: TerminalPaintRow, index: number) => {
      ListItem() {
        Text() {
          ForEach(row.runs, (run: TerminalPaintRun) => {
            Span(run.text.length > 0 ? run.text : ' ')
              .fontColor(run.fg)
              .textBackgroundStyle({ color: run.bg, radius: 0 })
              .decoration({ type: run.underline ? TextDecorationType.Underline : TextDecorationType.None })
              .fontWeight(run.bold ? FontWeight.Bold : FontWeight.Normal)
              .fontStyle(run.italic ? FontStyle.Italic : FontStyle.Normal)
          }, (run: TerminalPaintRun, runIndex: number) => `${runIndex}:${run.key()}`)
        }
        .fontSize(this.shownSize())
        .fontFamily(this.fontFamily())
        .width('100%')
        .height(this.screenRowHeight())
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Clip })
        .copyOption(CopyOptions.InApp)
        .textSelectable(this.keyboardHeight > 0
          ? TextSelectableMode.UNSELECTABLE : TextSelectableMode.SELECTABLE_FOCUSABLE)
      }
      .width(this.contentWidth())
      .height(this.screenRowHeight())
    }, (row: TerminalPaintRow, index: number) => `${index}:${row.key}`)
  }

  private screenRowHeight(): number {
    return Math.max(1, this.shownSize() * 1.35);
  }

  private fontFamily(): string {
    return this.registeredFont ? TerminalFont.family(this.terminalFont) : 'monospace';
  }

  @Builder
  private verticalScreen() {
    if (deviceInfo.sdkApiVersion >= 17) {
      List({ scroller: this.screenScroller }) {
        this.terminalRows()
      }
      .listDirection(Axis.Vertical)
      .width(this.pansSideways() ? this.contentWidth() : '100%')
      .layoutWeight(1)
      .scrollBar(this.pansSideways() ? BarState.Auto : BarState.Off)
      .edgeEffect(EdgeEffect.None)
      .backgroundColor(this.scheme().backgroundHex())
      .borderRadius(10)
      .padding(8)
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      .onAreaChange((_before: Area, after: Area) => {
        this.screenViewportArea(after, !this.pansSideways());
        this.screenContentArea(after);
      })
      .onDidScroll(() => this.onScreenScroll())
      .onScrollStart(() => this.onScreenScrollStart())
      .onScrollStop(() => this.onScreenScrollStop())
      .onReachStart(() => this.reachHistoryStart())
      .onReachEnd(() => this.reachScreenEnd())
      .onScrollFrameBegin((offset: number) => ({ offsetRemain: this.wheelToApp ? 0 : offset }))
      .onAxisEvent((event: AxisEvent) => this.axisWheel(event))
      .parallelGesture(GestureGroup(GestureMode.Exclusive,
        PinchGesture({ fingers: 2 })
          .onActionStart(() => { this.beginPinch(); })
          .onActionUpdate((event: GestureEvent) => { this.updatePinch(event); })
          .onActionEnd(() => { this.endPinch(true); })
          .onActionCancel(() => { this.endPinch(false); }),
        PanGesture({ fingers: 1 })
          .tag('agent-terminal-wheel')
          .onActionStart((event: GestureEvent) => {
            this.wheelCarry = 0;
            this.wheelLastOffsetY = event.offsetY;
          })
          .onActionUpdate((event: GestureEvent) => { this.wheelPan(event); })
          .onActionEnd(() => { this.wheelCarry = 0; this.wheelLastOffsetY = 0; })
          .onActionCancel(() => { this.wheelCarry = 0; this.wheelLastOffsetY = 0; })
      ))
    } else {
      // API 15/16 do not expose onAxisEvent. Keep native List scrolling
      // available so wheel/trackpad can read history locally; touch-only
      // PanGesture still sends SGR turns. Hardware wheel routing starts at API 17.
      List({ scroller: this.screenScroller }) {
        this.terminalRows()
      }
      .listDirection(Axis.Vertical)
      .width(this.pansSideways() ? this.contentWidth() : '100%')
      .layoutWeight(1)
      .scrollBar(this.pansSideways() ? BarState.Auto : BarState.Off)
      .edgeEffect(EdgeEffect.None)
      .backgroundColor(this.scheme().backgroundHex())
      .borderRadius(10)
      .padding(8)
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      .onAreaChange((_before: Area, after: Area) => {
        this.screenViewportArea(after, !this.pansSideways());
        this.screenContentArea(after);
      })
      .onDidScroll(() => this.onScreenScroll())
      .onScrollStart(() => this.onScreenScrollStart())
      .onScrollStop(() => this.onScreenScrollStop())
      .onReachStart(() => this.reachHistoryStart())
      .onReachEnd(() => this.reachScreenEnd())
      .parallelGesture(GestureGroup(GestureMode.Exclusive,
        PinchGesture({ fingers: 2 })
          .onActionStart(() => { this.beginPinch(); })
          .onActionUpdate((event: GestureEvent) => { this.updatePinch(event); })
          .onActionEnd(() => { this.endPinch(true); })
          .onActionCancel(() => { this.endPinch(false); }),
        PanGesture({ fingers: 1 })
          .tag('agent-terminal-wheel')
          .onActionStart((event: GestureEvent) => {
            this.wheelCarry = 0;
            this.wheelLastOffsetY = event.offsetY;
          })
          .onActionUpdate((event: GestureEvent) => { this.wheelPan(event); })
          .onActionEnd(() => { this.wheelCarry = 0; this.wheelLastOffsetY = 0; })
          .onActionCancel(() => { this.wheelCarry = 0; this.wheelLastOffsetY = 0; })
      ))
    }
  }

  @Builder
  private keyButton(key: string) {
    Button(this.keyLabel(key))
      .fontSize(Tokens.textCaption)
      .height(30)
      .borderRadius(8)
      .fontColor(this.secondary())
      .backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
      .onClick(() => this.pressBarKey(key))
  }

  private keyLabel(key: string): string {
    switch (key) {
      case 'ctrl+c': return '⌃C';
      case 'shift+tab': return '⇧⇥';
      case 'tab': return '⇥';
      case 'up': return '↑';
      case 'down': return '↓';
      case 'left': return '←';
      case 'right': return '→';
      case 'enter': return '⏎';
      case 'backspace': return '⌫';
      default: return 'Esc';
    }
  }

  @Builder
  private widthModeButton() {
    if (this.widthMode === TerminalWidthMode.Original) {
      Button($r('app.string.terminal_width_original')).onClick(() => this.cycleWidthMode());
    } else if (this.widthMode === TerminalWidthMode.Fit) {
      Button($r('app.string.terminal_width_fit')).onClick(() => this.cycleWidthMode());
    } else {
      Button($r('app.string.terminal_width_wrap')).onClick(() => this.cycleWidthMode());
    }
  }

  @Builder
  private terminalKeyBar() {
    Scroll() {
      Row({ space: 6 }) {
        Button('⌃')
          .fontSize(Tokens.textCaption)
          .height(30)
          .borderRadius(8)
          .fontColor(this.ctrlArmed || this.ctrlLocked ? Palette.primaryForeground : this.secondary())
          .backgroundColor(this.ctrlArmed || this.ctrlLocked ? Palette.primary : (this.dark() ? Palette.pillDark : Palette.pill))
          .onClick(() => this.toggleControl())
        ForEach(['esc', 'ctrl+c', 'shift+tab', 'tab', 'up', 'down', 'left', 'right', 'enter', 'backspace'], (key: string) => {
          this.keyButton(key);
        }, (key: string) => key)
        ForEach(['~', '/', '|', '-', '_', '`'], (symbol: string) => {
          Button(symbol)
            .fontSize(Tokens.textCaption)
            .height(30)
            .borderRadius(8)
            .fontColor(this.secondary())
            .backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
            .onClick(() => this.pressSymbol(symbol));
        }, (symbol: string) => symbol)
        PasteButton()
          .height(30)
          .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
            if (result === PasteButtonOnClickResult.SUCCESS) this.pasteClipboard();
          })
        Button('−')
          .fontSize(Tokens.textCaption)
          .height(30)
          .onClick(() => this.stepSize(-1))
        Text(TerminalTextSize.label(this.shownSize()))
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
        Button($r('app.string.agent_terminal_select_text'))
          .fontSize(Tokens.textCaption)
          .height(30)
          .borderRadius(8)
          .fontColor(this.secondary())
          .backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
          .onClick(() => { this.selectTextShown = true; })
        Button('+')
          .fontSize(Tokens.textCaption)
          .height(30)
          .onClick(() => this.stepSize(1))
        this.widthModeButton()
      }
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
    }
    .width('100%')
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .align(Alignment.Start)
  }

  private scheme(): TerminalScheme {
    return TerminalSchemeStore.resolved(SettingsStore.terminalSchemeChoice(), this.dark(),
      SettingsStore.macDark(), SettingsStore.macLight());
  }

  /** The selectable sheet follows the same history/paused/live text as the grid. */
  private fullTerminalText(): string {
    const raw = this.historyText.length > 0 ? this.historyText : (this.pausedText ?? this.rawText);
    return TerminalScreen.stripAnsi(raw).trimEnd();
  }

  build() {
    if (this.selectTextShown) {
      TerminalSelectTextSheet({
        text: this.fullTerminalText(),
        dark: this.dark(),
        onClose: () => { this.selectTextShown = false; }
      })
    } else {
      Column({ space: 6 }) {
      if (this.error.length > 0) {
        Text(this.error)
          .fontSize(Tokens.textCaption)
          .fontColor(this.dark() ? '#f28b82' : '#d64545')
          .width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      }
      AgentTerminalPromptBanner({ paneID: this.paneID, herdr: this.herdr, screenText: this.rawText })
      if (this.pansSideways()) {
        Scroll(this.horizontalScroller) {
          this.verticalScreen()
        }
        .width('100%')
        .layoutWeight(1)
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.None)
        .onAreaChange((_before: Area, after: Area) => this.screenViewportArea(after, true))
      } else {
        this.verticalScreen()
      }

      this.terminalKeyBar()

      Row({ space: 8 }) {
        TextInput({ placeholder: 'Type in the terminal…', text: this.draft })
          .layoutWeight(1)
          .height(40)
          .borderRadius(10)
          .backgroundColor(this.inputColor())
          .fontColor(this.fg())
          .placeholderColor(this.secondary())
          .enterKeyType(EnterKeyType.Send)
          .onChange((value: string) => {
            this.draft = value;
          })
          .onDidInsert((_value: InsertValue) => {
            this.onInserted(_value);
          })
          .onWillDelete((): boolean => {
            if (this.draft.length === 0) {
              this.pressBarKey('backspace');
              return false;
            }
            setTimeout(() => this.mirrorDraft(), 0);
            return true;
          })
          .onSubmit(() => this.sendKey('enter'))
          .onKeyEvent((event: KeyEvent) => this.keyEvent(event))
          .onFocus(() => {
            this.inputFocused = true;
            this.requestScreenSize();
          })
          .onBlur(() => {
            this.inputFocused = false;
            this.requestScreenSize();
          })
        Button('Send')
          .fontSize(Tokens.textBody)
          .height(40)
          .borderRadius(10)
          .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
          .enabled(!this.sending && this.draft.length > 0)
          .onClick(() => {
            this.send();
          })
      }
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceMd })
      }
      .width('100%')
      .height('100%')
    }
  }

  private fg(): string {
    return this.dark() ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  private inputColor(): string {
    return this.dark() ? Palette.borderDark : '#f1f1f4';
  }

  private dark(): boolean {
    const context = this.getUIContext().getHostContext() as common.Context | undefined;
    return SettingsStore.isDark(systemDark(context));
  }
}
