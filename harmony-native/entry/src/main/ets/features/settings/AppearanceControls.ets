import { Appearance, TextSizeChoice } from '../../design/Appearance';
import { SettingsStyle } from './SettingsTheme';
import { Tokens } from '../../design/Tokens';

/**
 * Settings → Appearance controls, shared by the Settings root:
 *   - the Theme picker (System / Light / Dark)
 *   - the Text Size picker (Small / Standard / Large / Extra Large)
 *
 * Both write locally (the phone's own appearance and text scale), exactly as
 * iOS's `@AppStorage("appearance")` / `@AppStorage(TextSize.defaultsKey)` and
 * Android's `Appearance` / `TextSizePref` do. The host's own theme
 * (`general.theme`) is a separate picker on the Settings root that PUTs
 * `/api/settings`.
 */

/** Theme picker: System / Light / Dark. */
@Component
export struct AppearanceThemePicker {
  dark: boolean = false;
  onPick: ((mode: string) => void) | undefined = undefined;
  @Prop mode: string = 'system';

  build() {
    Row({ space: 4 }) {
      ForEach(Appearance.ALL_MODES, (option: string) => {
        Text(Appearance.modeTitle(option))
          .fontSize(SettingsStyle.text(Tokens.textCaption))
          .fontWeight(option === this.mode ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(option === this.mode ? SettingsStyle.primaryFg(this.dark) : SettingsStyle.fg(this.dark))
          .backgroundColor(option === this.mode ? SettingsStyle.primaryBg(this.dark) : SettingsStyle.input(this.dark))
          .borderRadius(8)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .padding({ top: 6, bottom: 6 })
          .onClick(() => {
            this.onPick?.(option);
          })
      }, (option: string) => option)
    }
    .width('100%')
    .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 8, bottom: 8 })
  }
}

/** Text Size picker: Small / Standard / Large / Extra Large. */
@Component
export struct AppearanceTextSizePicker {
  dark: boolean = false;
  onPick: ((key: string) => void) | undefined = undefined;
  @Prop selected: string = 'standard';

  build() {
    Row({ space: 4 }) {
      ForEach(Appearance.TEXT_SIZES, (choice: TextSizeChoice) => {
        Text(choice.title)
          .fontSize(SettingsStyle.text(Tokens.textCaption))
          .fontWeight(choice.key === this.selected ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(choice.key === this.selected ? SettingsStyle.primaryFg(this.dark) : SettingsStyle.fg(this.dark))
          .backgroundColor(choice.key === this.selected ? SettingsStyle.primaryBg(this.dark) : SettingsStyle.input(this.dark))
          .borderRadius(8)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .padding({ top: 6, bottom: 6 })
          .onClick(() => {
            this.onPick?.(choice.key);
          })
      }, (choice: TextSizeChoice) => choice.key)
    }
    .width('100%')
    .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 8, bottom: 8 })
  }
}
