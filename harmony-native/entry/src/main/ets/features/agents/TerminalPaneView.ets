import { HerdrClient } from '../../core/networking/HerdrClient';
import { TerminalScreen } from '../../core/herdr/TerminalScreen';
import { Palette, Tokens } from '../../design/Tokens';
import { Logger } from '../../platform/Logger';

/**
 * One herdr pane's terminal screen: the visible text as it changes, read with
 * `pane.read` (`HerdrClient.screen`), plus a composer that types into the pane
 * (`pane.send_text`) and a small key row (`pane.send_keys`).
 *
 * Behaviour reference: `android-native/.../artifacts/TerminalView.kt` and
 * `ios-native/Alma/Artifacts/TerminalView.swift`, reduced to the pane's screen
 * (no colour attributes, no scrollback). The screen is polled every second
 * while the view is visible, as the mobile clients' terminal views do.
 */
@Component
export struct TerminalPaneView {
  /** The pane whose screen is shown. */
  @Prop @Watch('onPaneChanged') paneID: string = '';
  herdr: HerdrClient | undefined = undefined;

  @State private screen: TerminalScreen = new TerminalScreen([]);
  @State private draft: string = '';
  @State private error: string = '';
  @State private sending: boolean = false;

  private timer: number = -1;
  private loading: boolean = false;

  aboutToAppear(): void {
    this.startPolling();
  }

  aboutToDisappear(): void {
    this.stopPolling();
  }

  onPaneChanged(): void {
    this.screen = new TerminalScreen([]);
    this.error = '';
    this.load();
  }

  private startPolling(): void {
    this.load();
    if (this.timer === -1) {
      this.timer = setInterval(() => {
        this.load();
      }, 1000);
    }
  }

  private stopPolling(): void {
    if (this.timer !== -1) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  private load(): void {
    const herdr = this.herdr;
    if (herdr === undefined || this.paneID.length === 0 || this.loading) {
      return;
    }
    this.loading = true;
    herdr.screen(this.paneID, true)
      .then((text: string) => {
        this.loading = false;
        this.screen = TerminalScreen.from(text, 80, 400);
        this.error = '';
      })
      .catch((e: Error) => {
        this.loading = false;
        this.error = e.message.length > 0 ? e.message : 'Could not read the screen';
      });
  }

  private send(): void {
    const herdr = this.herdr;
    const text = this.draft.trim();
    if (herdr === undefined || text.length === 0 || this.sending) {
      return;
    }
    this.sending = true;
    herdr.sendText(this.paneID, text)
      .then(() => {
        this.sending = false;
        this.draft = '';
        this.load();
      })
      .catch((e: Error) => {
        this.sending = false;
        this.error = e.message.length > 0 ? e.message : 'Could not type into the pane';
      });
  }

  private sendKey(name: string): void {
    const herdr = this.herdr;
    if (herdr === undefined) {
      return;
    }
    herdr.sendKeys(this.paneID, [name])
      .then(() => {
        this.load();
      })
      .catch((e: Error) => {
        this.error = e.message.length > 0 ? e.message : 'Could not send the key';
      });
  }

  build() {
    Column({ space: 6 }) {
      if (this.error.length > 0) {
        Text(this.error)
          .fontSize(Tokens.textCaption)
          .fontColor(this.dark() ? '#f28b82' : '#d64545')
          .width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      }
      Scroll() {
        Column({ space: 0 }) {
          ForEach(this.screen.rows, (row: string, index: number) => {
            Text(row.length > 0 ? row : ' ')
              .fontSize(11)
              .fontFamily('monospace')
              .fontColor(this.fg())
              .width('100%')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Clip })
          }, (row: string, index: number) => `${index}-${row.length}`)
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding(8)
      }
      .width('100%')
      .layoutWeight(1)
      .backgroundColor(this.dark() ? '#111114' : '#f4f4f6')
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
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return false;
    }
    return context.resourceManager.getConfigurationSync().colorMode === 0;
  }
}
