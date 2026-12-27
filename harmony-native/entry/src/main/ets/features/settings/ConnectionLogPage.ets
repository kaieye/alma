import { pasteboard } from '@kit.BasicServicesKit';
import { ConnectionLog, LogEntry } from '../../core/logging/ConnectionLog';
import { SettingsStore } from './SettingsStore';
import { SettingsPageHeader, SettingsStyle } from './SettingsTheme';
import { Tokens } from '../../design/Tokens';

/** How far back a copied log reaches (iOS's `LogRange`). */
export class LogRangeChoice {
  readonly id: string;
  readonly title: string;
  /** Minutes back, or -1 for everything. */
  readonly minutes: number;

  constructor(id: string, title: string, minutes: number) {
    this.id = id;
    this.title = title;
    this.minutes = minutes;
  }

  static all(): LogRangeChoice[] {
    return [
      new LogRangeChoice('tenMinutes', 'Last 10 Minutes', 10),
      new LogRangeChoice('hour', 'Last Hour', 60),
      new LogRangeChoice('all', 'Everything', -1)
    ];
  }

  sinceMs(nowMs: number): number | undefined {
    if (this.minutes < 0) {
      return undefined;
    }
    return nowMs - this.minutes * 60 * 1000;
  }
}

/**
 * Settings → Connection log: the phone's own account of its tunnel, socket and
 * sends — a timestamped ring-buffer list with Clear, Copy and Export range.
 *
 * Port of `ios-native/Alma/Settings/ConnectionLogView.swift` and
 * `android-native/.../settings/ConnectionLogView.kt`.
 */
@Component
export struct ConnectionLogPage {
  dark: boolean = false;
  /** The device + status line for the exported header. */
  header: string = '';
  onBack: (() => void) | undefined = undefined;

  @State private entries: LogEntry[] = [];
  @State private copied: boolean = false;
  @State private rangeIndex: number = 2;
  private timer: number = -1;

  aboutToAppear(): void {
    this.entries = SettingsStore.log().snapshot();
    this.timer = setInterval(() => {
      const fresh = SettingsStore.log().snapshot();
      if (fresh.length !== this.entries.length) {
        this.entries = fresh;
      }
    }, 1000);
  }

  aboutToDisappear(): void {
    if (this.timer !== -1) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  build() {
    Column() {
      SettingsPageHeader({
        title: 'Connection log',
        dark: this.dark,
        trailing: this.entries.length > 0 ? (this.copied ? 'Copied' : 'Copy') : '',
        onBack: () => {
          this.onBack?.();
        },
        onTrailing: () => {
          this.copy();
        }
      })

      Row({ space: 4 }) {
        ForEach(LogRangeChoice.all(), (range: LogRangeChoice, index: number) => {
          Text(range.title)
            .fontSize(SettingsStyle.text(Tokens.textCaption))
            .fontColor(index === this.rangeIndex ? SettingsStyle.fg(this.dark) : SettingsStyle.secondary(this.dark))
            .backgroundColor(index === this.rangeIndex ? SettingsStyle.input(this.dark) : Color.Transparent)
            .borderRadius(8)
            .padding({ left: 8, right: 8, top: 4, bottom: 4 })
            .onClick(() => {
              this.rangeIndex = index;
            })
        }, (range: LogRangeChoice) => range.id)
        Blank()
        if (this.entries.length > 0) {
          Button('Clear')
            .fontSize(SettingsStyle.text(Tokens.textCaption))
            .height(28)
            .borderRadius(8)
            .fontColor(SettingsStyle.danger(this.dark))
            .backgroundColor(Color.Transparent)
            .onClick(() => {
              this.clear();
            })
        }
      }
      .width('100%')
      .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 4, bottom: 8 })

      if (this.entries.length === 0) {
        Column({ space: 8 }) {
          Text('Nothing logged yet')
            .fontSize(SettingsStyle.text(Tokens.textBody))
            .fontColor(SettingsStyle.secondary(this.dark))
          Text('Connection and send activity shows up here.')
            .fontSize(SettingsStyle.text(Tokens.textCaption))
            .fontColor(SettingsStyle.secondary(this.dark))
            .textAlign(TextAlign.Center)
            .padding({ left: Tokens.spaceLg, right: Tokens.spaceLg })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        List() {
          ForEach(this.entries, (entry: LogEntry) => {
            ListItem() {
              Column({ space: 2 }) {
                Row({ space: 6 }) {
                  Text(ConnectionLog.stamp(entry.at))
                    .fontSize(SettingsStyle.text(Tokens.textCaption))
                    .fontColor(SettingsStyle.secondary(this.dark))
                  Text(entry.category)
                    .fontSize(SettingsStyle.text(Tokens.textCaption))
                    .fontColor(SettingsStyle.secondary(this.dark))
                    .backgroundColor(SettingsStyle.input(this.dark))
                    .borderRadius(4)
                    .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                }

                Text(entry.message)
                  .fontSize(SettingsStyle.text(Tokens.textCaption))
                  .fontColor(entry.isError() ? SettingsStyle.danger(this.dark) : SettingsStyle.fg(this.dark))
                  .width('100%')
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')
              .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 6, bottom: 6 })
            }
          }, (entry: LogEntry) => entry.id)
        }
        .width('100%')
        .layoutWeight(1)
        .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark) })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(SettingsStyle.bg(this.dark))
  }

  private copy(): void {
    const range = LogRangeChoice.all()[this.rangeIndex];
    const entries = ConnectionLog.since(this.entries, range.sinceMs(Date.now()));
    const text = `${this.header}\n${ConnectionLog.text(entries)}`;
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
    pasteboard.getSystemPasteboard().setData(data)
      .then(() => {
        this.copied = true;
      })
      .catch(() => {
        this.copied = false;
      });
  }

  private clear(): void {
    SettingsStore.log().clear();
    this.entries = [];
    const context = this.getUIContext().getHostContext();
    if (context !== undefined) {
      SettingsStore.saveLog(context).catch(() => {
        // Clearing the in-memory buffer already shows the empty page.
      });
    }
  }
}
