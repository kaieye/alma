import { common } from '@kit.AbilityKit';
import { HerdrClient, HerdrEvent } from '../../core/networking/HerdrClient';
import { PaneScreenFeed } from '../../core/herdr/PaneFeeds';
import { HerdrToolCall, Wire } from '../../core/herdr/HerdrModels';
import { AgentTerminalPromptGate, PendingPrompt } from '../../core/herdr/AgentTerminalPromptModel';
import { TerminalPaintRow, TerminalPaintRun, TerminalPaintedScreen, TerminalScreen } from '../../core/herdr/TerminalScreen';
import { TerminalScheme } from '../../design/TerminalScheme';
import { TerminalSchemeStore } from '../../design/TerminalPrefs';
import { Palette, Tokens } from '../../design/Tokens';
import { SettingsStore } from '../settings/SettingsStore';
import { systemDark } from '../settings/SettingsTheme';
import { AgentTerminalPrompt } from './AgentTerminalPrompt';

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
  /** Parent's inputs for the mobile-equivalent gate (busy, asks, exclusions, answered). */
  @Prop promptGate: AgentTerminalPromptGate = new AgentTerminalPromptGate();
  /** Unanswered tool calls from the current chat, used to align the screen to exact copy. */
  @Prop pendingCalls: HerdrToolCall[] = [];
  /** The parent's persisted last answer failure, if this banner is being restored. */
  @Prop promptFailure: string = '';
  herdr: HerdrClient | undefined = undefined;
  /** Hide the answered question and let the parent advance its prompt queue. */
  onAnswer: ((prompt: PendingPrompt) => void) | undefined = undefined;
  /** Restore a question after a failed answer, or after the same question remains visible. */
  onNotSent: ((reason: string | undefined) => void) | undefined = undefined;
  /** The parent must leave terminal mode and focus the main chat composer. */
  onChat: (() => void) | undefined = undefined;

  @State private screen: TerminalScreen = new TerminalScreen([]);
  /** The screen resolved through the chosen TerminalScheme, as the grid draws it. */
  @State private paintedRows: TerminalPaintRow[] = [];
  @State private draft: string = '';
  @State private error: string = '';
  @State private sending: boolean = false;

  private active: boolean = false;
  private epoch: number = 0;
  private frameVersion: number = 0;
  private live: boolean = false;
  private gone: boolean = false;
  private loading: boolean = false;
  private pollTimer: number = -1;
  private retryTimer: number = -1;
  private firstFrameTimer: number = -1;
  private closeStream: (() => void) | undefined = undefined;
  private unsubscribe: (() => void) | undefined = undefined;
  private unsubscribeSettings: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    this.active = true;
    this.unsubscribe = this.herdr?.onEvent((event: HerdrEvent) => {
      if (event.type === 'disposed') {
        this.detach();
      }
    });
    // A new scheme / theme / size repaints the open screen (postmortem 495).
    this.unsubscribeSettings = SettingsStore.onChange(() => {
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
    this.unsubscribe?.();
    this.unsubscribe = undefined;
    this.unsubscribeSettings?.();
    this.unsubscribeSettings = undefined;
    this.stopFollowing();
    this.stopPolling();
    clearTimeout(this.retryTimer);
  }

  onPaneChanged(): void {
    if (!this.active) {
      return;
    }
    this.epoch += 1;
    this.stopFollowing();
    this.stopPolling();
    clearTimeout(this.retryTimer);
    this.screen = new TerminalScreen([]);
    this.paintedRows = [];
    this.draft = '';
    this.error = '';
    this.sending = false;
    this.loading = false;
    this.gone = false;
    this.load();
    this.follow();
  }

  private current(epoch: number, herdr: HerdrClient, paneID: string): boolean {
    return this.active && epoch === this.epoch && herdr === this.herdr && !herdr.isClosed() && paneID === this.paneID;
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
        this.error = 'Pane closed';
        return;
      }
      const frame = feed.take(event);
      if (frame !== undefined) {
        clearTimeout(this.firstFrameTimer);
        this.stopPolling();
        this.live = true;
        this.frameVersion += 1;
        this.screen = TerminalScreen.from(frame.text, frame.cols ?? 80, 400);
        this.repaint();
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
    herdr.screen(paneID, true)
      .then((text: string) => {
        if (!this.current(epoch, herdr, paneID)) {
          return;
        }
        this.loading = false;
        if (version !== this.frameVersion) {
          return;
        }
        this.screen = TerminalScreen.from(text, 80, 400);
        this.repaint();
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
    const herdr = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    const text = this.draft.trim();
    if (herdr === undefined || !this.current(epoch, herdr, paneID) || text.length === 0 || this.sending || this.gone) {
      return;
    }
    this.sending = true;
    herdr.sendText(paneID, text)
      .then(() => {
        if (!this.current(epoch, herdr, paneID)) {
          return;
        }
        this.sending = false;
        this.draft = '';
        this.load();
      })
      .catch((e: Error) => {
        if (!this.current(epoch, herdr, paneID) || this.gone) {
          return;
        }
        this.sending = false;
        this.error = e.message.length > 0 ? e.message : 'Could not type into the pane';
      });
  }

  private sendKey(name: string): void {
    const herdr = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (herdr === undefined || !this.current(epoch, herdr, paneID) || this.gone) {
      return;
    }
    herdr.sendKeys(paneID, [name])
      .then(() => {
        if (this.current(epoch, herdr, paneID)) {
          this.load();
        }
      })
      .catch((e: Error) => {
        if (!this.current(epoch, herdr, paneID) || this.gone) {
          return;
        }
        this.error = e.message.length > 0 ? e.message : 'Could not send the key';
      });
  }

  /**
   * Re-resolves the screen through the chosen TerminalScheme. Postmortem 495:
   * an agent's screen takes the Settings → Terminal colours and a new scheme
   * reaches a screen that is already open.
   */
  private repaint(): void {
    this.paintedRows = TerminalPaintedScreen.from(this.screen, this.scheme()).rows;
  }

  private scheme(): TerminalScheme {
    return TerminalSchemeStore.resolved(SettingsStore.terminalSchemeChoice(), this.dark(),
      SettingsStore.macDark(), SettingsStore.macLight());
  }

  build() {
    Column({ space: 6 }) {
      AgentTerminalPrompt({
        paneID: this.paneID,
        herdr: this.herdr,
        screenText: this.screen.text(),
        pendingCalls: this.pendingCalls,
        gate: this.promptGate,
        failure: this.promptFailure,
        dark: this.dark(),
        onAnswer: (prompt: PendingPrompt) => this.onAnswer?.(prompt),
        onNotSent: (reason: string | undefined) => this.onNotSent?.(reason),
        onChat: () => this.onChat?.()
      })
      if (this.error.length > 0) {
        Text(this.error)
          .fontSize(Tokens.textCaption)
          .fontColor(this.dark() ? '#f28b82' : '#d64545')
          .width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      }
      Scroll() {
        Column({ space: 0 }) {
          ForEach(this.paintedRows, (row: TerminalPaintRow, index: number) => {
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
            .fontSize(11)
            .fontFamily('monospace')
            .width('100%')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Clip })
          }, (row: TerminalPaintRow, index: number) => `${index}:${row.key}`)
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding(8)
      }
      .width('100%')
      .layoutWeight(1)
      .backgroundColor(this.scheme().backgroundHex())
      .borderRadius(10)
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })

      // The key row: Esc / Enter / Ctrl-C, the keys the mobile terminals offer.
      Row({ space: 6 }) {
        Button('Esc')
          .fontSize(Tokens.textCaption)
          .height(30)
          .borderRadius(8)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.sendKey('esc');
          })
        Button('Ctrl-C')
          .fontSize(Tokens.textCaption)
          .height(30)
          .borderRadius(8)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.sendKey('ctrl+c');
          })
        Button('Enter')
          .fontSize(Tokens.textCaption)
          .height(30)
          .borderRadius(8)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.sendKey('enter');
          })
      }
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })

      Row({ space: 8 }) {
        TextInput({ placeholder: 'Type in the terminal…', text: this.draft })
          .layoutWeight(1)
          .height(40)
          .borderRadius(10)
          .backgroundColor(this.inputColor())
          .fontColor(this.fg())
          .placeholderColor(this.secondary())
          .onChange((value: string) => {
            this.draft = value;
          })
        Button('Send')
          .fontSize(Tokens.textBody)
          .height(40)
          .borderRadius(10)
          .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
          .enabled(!this.sending && this.draft.trim().length > 0)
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
