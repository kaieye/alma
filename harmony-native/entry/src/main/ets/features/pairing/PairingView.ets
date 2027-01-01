import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { i18n } from '@kit.LocalizationKit';
import { window } from '@kit.ArkUI';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { PairingLink } from './PairingLink';
import { PairingStrings } from './PairingStrings';
import { Palette, Tokens } from '../../design/Tokens';
import { SettingsStore } from '../settings/SettingsStore';
import { Logger } from '../../platform/Logger';

/**
 * What the page is currently doing. The iOS client expresses this with four
 * loose `@State` variables and no loading state; naming it makes the ArkTS
 * re-render rules explicit.
 */
enum PairingPhase {
  Idle,
  Scanning,
  Pasting
}

/** Read once, so the page does not poll the system on every rebuild. */
function preferChinese(): boolean {
  try {
    return i18n.System.getSystemLanguage().toLowerCase().startsWith('zh');
  } catch (e) {
    return false;
  }
}

/**
 * Pairing: linking this phone to an Alma host.
 *
 * Behaviour and copy: `ios-native/Alma/Pairing/PairingView.swift`. The page
 * itself does no network work — it parses a link, hands it to the app, and the
 * shell swaps to the next screen. All connecting happens after, exactly as on
 * the iOS and Android clients.
 *
 * Scanning uses HarmonyOS's own Scan Kit (`@kit.ScanKit`) rather than a
 * hand-rolled camera preview: it brings the system scanning UI, needs no
 * CAMERA permission of its own, and degrades to the paste route when absent.
 */
@Component
export struct PairingView {
  /** Mirrored from SettingsStore by the shell so a theme change repaints this screen. */
  themeMode: string = 'system';
  /** Set when opened from Settings to add another host: shows a close button. */
  onDone: (() => void) | undefined = undefined;
  /** Called with a parsed link; the shell owns what happens next. */
  onPair: ((link: PairingLink) => void) | undefined = undefined;

  @State private phase: PairingPhase = PairingPhase.Idle;
  @State private pasted: string = '';
  @State private keyboardHeight: number = 0;
  private mainWindow: window.Window | undefined = undefined;
  private keyboardListener: ((height: number) => void) | undefined = undefined;

  private readonly zh: boolean = preferChinese();

  aboutToAppear(): void {
    this.listenForKeyboard();
  }

  aboutToDisappear(): void {
    if (this.mainWindow !== undefined && this.keyboardListener !== undefined) {
      try {
        this.mainWindow.off('keyboardHeightChange', this.keyboardListener);
      } catch (_) {
      }
    }
    this.keyboardListener = undefined;
    this.mainWindow = undefined;
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column() {
        Blank()
        Image($r('app.media.app_icon_display'))
          .width(88)
          .height(88)
          .borderRadius(22)
          .margin({ bottom: 28 })
        Text(PairingStrings.title(this.onDone === undefined, this.zh))
          .fontSize(34)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.fgColor())
        Text(PairingStrings.subtitle(this.onDone === undefined, this.zh))
          .fontSize(Tokens.textBody)
          .fontColor(this.secondaryColor())
          .margin({ top: 6 })
          .textAlign(TextAlign.Center)
          .padding({ left: Tokens.spaceLg, right: Tokens.spaceLg })
        Blank()
        this.actions()
        Text(PairingStrings.hint(this.zh))
          .fontSize(Tokens.textCaption)
          .fontColor(this.tertiaryColor())
          .textAlign(TextAlign.Center)
          .padding({ top: 18, bottom: 24, left: Tokens.spaceLg, right: Tokens.spaceLg })
      }
      .width('100%')
      .height('100%')

      if (this.onDone !== undefined) {
        this.closeButton()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.bgColor())
    .bindContentCover(
      this.phase === PairingPhase.Pasting,
      this.pasteSheet(),
      { modalTransition: ModalTransition.DEFAULT }
    )
  }

  /**
   * The paste route: a plain text field, not the system clipboard.
   *
   * Neither existing client reads the clipboard here, so this one does not
   * either; a phone that knows the host's link can paste it, one that does not
   * scans the QR instead.
   *
   * Drawn as a sheet rising from the bottom rather than a card floating in the
   * middle of an empty page, which is what a full-screen cover with a small
   * child looks like.
   */
  @Builder
  private pasteSheet() {
    Column() {
      Blank()
      Column() {
        Column({ space: 10 }) {
          Image($r('app.media.app_icon_display'))
            .width(28)
            .height(28)
            .borderRadius(7)
          Text(PairingStrings.pasteTitle(this.zh))
            .fontSize(Tokens.textHeadline)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.fgColor())
            .textAlign(TextAlign.Center)
          Text(this.zh ? '粘贴电脑上显示的配对链接。' : 'Paste the pairing link shown on your computer.')
            .fontSize(Tokens.textCaption)
            .fontColor(this.tertiaryColor())
            .textAlign(TextAlign.Center)
            .maxLines(2)
        }
        .width('100%')
        .padding({ top: Tokens.spaceMd })

        TextInput({ placeholder: PairingStrings.pastePlaceholder(), text: this.pasted })
          .width('100%')
          .height(46)
          .margin({ top: Tokens.spaceMd })
          .padding({ left: 14, right: 14 })
          .borderRadius(12)
          .border({ width: 1, color: this.dark() ? Palette.borderDark : Palette.border })
          .backgroundColor(this.inputColor())
          .fontColor(this.fgColor())
          .placeholderColor(this.tertiaryColor())
          .fontSize(Tokens.textBody)
          .enableAutoFill(false)
          .type(InputType.URL)
          .onChange((value: string) => {
            this.pasted = value;
          })

        Row({ space: Tokens.spaceSm }) {
          Button(PairingStrings.cancel(this.zh))
            .layoutWeight(1)
            .height(44)
            .fontSize(Tokens.textBody)
            .fontColor(this.secondaryColor())
            .backgroundColor(this.softButtonColor())
            .borderRadius(12)
            .onClick(() => {
              this.phase = PairingPhase.Idle;
              this.pasted = '';
            })
          Button(PairingStrings.connect(this.zh))
            .layoutWeight(1)
            .height(44)
            .fontSize(Tokens.textBody)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.primaryFgColor())
            .backgroundColor(this.primaryColor())
            .borderRadius(12)
            .onClick(() => {
              const candidate = this.pasted;
              this.phase = PairingPhase.Idle;
              this.pasted = '';
              this.apply(candidate);
            })
        }
        .width('100%')
        .margin({ top: Tokens.spaceMd })
      }
      .width('100%')
      .padding({ top: 20, bottom: 20, left: 20, right: 20 })
      .borderRadius(22)
      .backgroundColor(this.dark() ? Palette.popoverDark : Palette.popover)
      .shadow({ radius: 28, color: this.dark() ? '#66000000' : '#26000000', offsetX: 0, offsetY: 10 })
      .margin({ left: 20, right: 20, bottom: this.keyboardHeight + 20 })
    }
    .width('100%')
    .height('100%')
  }

  private listenForKeyboard(): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) return;
    window.getLastWindow(context).then((main: window.Window) => {
      this.mainWindow = main;
      this.keyboardListener = (height: number): void => {
        this.keyboardHeight = this.getUIContext().px2vp(height);
      };
      try {
        main.on('keyboardHeightChange', this.keyboardListener);
      } catch (_) {
        this.keyboardListener = undefined;
      }
    }).catch(() => {
      Logger.warn('could not listen for keyboard height');
    });
  }

  @Builder
  private actions() {
    Column({ space: 12 }) {
      Button() {
        Row({ space: 8 }) {
          Image($r('sys.media.ohos_ic_public_scan'))
            .width(20)
            .height(20)
            .fillColor(this.primaryFgColor())
          Text(PairingStrings.scanButton(this.zh))
            .fontSize(Tokens.textBody)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.primaryFgColor())
        }
      }
      .width('100%')
      // Android's ProminentButton is measured at 64dp after its bordered
      // style adds vertical padding to the 50dp content frame.
      .height(64)
      .borderRadius(14)
      .backgroundColor(this.primaryColor())
      .onClick(() => {
        this.startScan();
      })

      Text(PairingStrings.pasteButton(this.zh))
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.secondaryColor())
        .padding({ top: 6, bottom: 6 })
        .onClick(() => {
          this.pasted = '';
          this.phase = PairingPhase.Pasting;
        })
    }
    .width('100%')
    .padding({ left: Tokens.spaceLg, right: Tokens.spaceLg })
  }

  @Builder
  private closeButton() {
    Button() {
      Image($r('sys.media.ohos_ic_public_cancel'))
        .width(13)
        .height(13)
        .fillColor(this.secondaryColor())
    }
    .width(30)
    .height(30)
    .borderRadius(15)
    .backgroundColor(this.closeButtonColor())
    .margin(Tokens.spaceMd)
    .accessibilityText(this.zh ? '关闭' : 'Close')
    .onClick(() => {
      this.onDone?.();
    })
  }

  /**
   * The system scanning UI reports cancellation and absence through the same
   * failure path Scan Kit documents, so both land on one recoverable message
   * instead of a silent no-op.
   */
  private startScan(): void {
    this.phase = PairingPhase.Scanning;
    const context = this.getUIContext().getHostContext() as common.Context;
    const options: scanBarcode.ScanOptions = {
      scanTypes: [scanCore.ScanType.QR_CODE],
      enableMultiMode: false,
      enableAlbum: false
    };
    scanBarcode.startScanForResult(context, options)
      .then((result: scanBarcode.ScanResult) => {
        this.phase = PairingPhase.Idle;
        this.apply(result.originalValue);
      })
      .catch((err: BusinessError) => {
        this.phase = PairingPhase.Idle;
        // 1000500002 is the user backing out; not an error worth a dialog.
        if (err.code === 1000500002) {
          Logger.info('scan cancelled');
          return;
        }
        Logger.warn(`scan failed: ${err.code} ${err.message}`);
        this.showError(err.code === 1000500001 ? PairingStrings.scanFailed(this.zh) : PairingStrings.scanUnavailable(this.zh));
      });
  }

  /** One message for every kind of unusable link, as both clients do. */
  private apply(raw: string): void {
    const link = PairingLink.parse(raw);
    if (link === undefined) {
      this.showError(PairingStrings.notAPairingLink(this.zh));
      return;
    }
    this.phase = PairingPhase.Idle;
    this.onPair?.(link);
  }

  /**
   * One dialog for every failure, as both clients show.
   *
   * `AlertDialog.show` is the command form; there is no declarative
   * `bindAlertDialog` attribute on a container in this ArkUI version.
   */
  private showError(message: string): void {
    this.getUIContext().showAlertDialog({
      title: PairingStrings.cannotPair(this.zh),
      message: message,
      autoCancel: false,
      confirm: {
        value: PairingStrings.ok(this.zh),
        action: () => {
        }
      }
    });
  }

  private bgColor(): string {
    return this.dark() ? Palette.backgroundDark : Palette.background;
  }

  private fgColor(): string {
    return this.dark() ? Palette.foregroundDark : Palette.foreground;
  }

  private primaryColor(): string {
    return this.dark() ? Palette.primaryDark : Palette.primary;
  }

  private primaryFgColor(): string {
    return this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground;
  }

  private secondaryColor(): string {
    return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  private tertiaryColor(): string {
    return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  private closeButtonColor(): string {
    return this.dark() ? '#ffffff1f' : '#00000012';
  }

  private inputColor(): string {
    return this.dark() ? Palette.pillDark : Palette.pill;
  }

  private softButtonColor(): string {
    return this.dark() ? Palette.pillDark : Palette.pill;
  }

  /**
   * Dark mode from the host context, which can be absent while the page is
   * being torn down; a light page is the safe answer then.
   */
  /** Dark mode: the saved Appearance choice (System / Light / Dark) applied
   *  over the device's colour mode. */
  private dark(): boolean {
    const context = this.getUIContext().getHostContext();
    const mode = this.themeMode;
    if (mode === 'dark') {
      return true;
    }
    if (mode === 'light') {
      return false;
    }
    if (context === undefined) {
      return false;
    }
    return context.resourceManager.getConfigurationSync().colorMode === 0;
  }
}
