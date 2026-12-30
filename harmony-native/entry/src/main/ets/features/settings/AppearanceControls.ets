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
  @Prop dark: boolean = false;
  onPick: ((mode: string) => void) | undefined = undefined;
  @Prop mode: string = 'system';
  @Prop zh: boolean = false;

  build() {
    Column() {
      Row({ space: 2 }) {
        ForEach(Appearance.ALL_MODES, (option: string) => {
          Button() {
            Text(this.zh ? (option === 'system' ? '跟随系统' : option === 'light' ? '浅色' : '深色') : Appearance.modeTitle(option))
              .fontSize(SettingsStyle.text(Tokens.textCaption))
              .fontWeight(option === this.mode ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(option === this.mode ? SettingsStyle.primaryFg(this.dark) : SettingsStyle.fg(this.dark))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .textAlign(TextAlign.Center)
              .width('100%')
          }
            .constraintSize({ minHeight: 44 })
            .padding({ left: 4, right: 4 })
            .backgroundColor(option === this.mode ? SettingsStyle.primaryBg(this.dark) : Color.Transparent)
            .borderRadius(9)
            .layoutWeight(1)
            .onClick(() => {
              this.onPick?.(option);
            })
        }, (option: string) => option)
      }
      .width('100%')
      .padding({ left: 3, right: 3, top: 3, bottom: 3 })
      .borderRadius(12)
      .backgroundColor(SettingsStyle.input(this.dark))
    }
    .width('100%')
    .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 8, bottom: 8 })
  }
}

/** Text Size picker: Small / Standard / Large / Extra Large. */
@Component
export struct AppearanceTextSizePicker {
  @Prop dark: boolean = false;
  @Prop zh: boolean = false;
  onPick: ((key: string) => void) | undefined = undefined;
  @Prop selected: string = 'standard';

  build() {
    Column() {
      Row({ space: 2 }) {
        ForEach(Appearance.TEXT_SIZES, (choice: TextSizeChoice) => {
          Button() {
            Text(this.zh ? (choice.key === 'small' ? '小' : choice.key === 'standard' ? '标准' : choice.key === 'large' ? '大' : '特大') : choice.title)
              .fontSize(SettingsStyle.text(Tokens.textCaption))
              .fontWeight(choice.key === this.selected ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(choice.key === this.selected ? SettingsStyle.primaryFg(this.dark) : SettingsStyle.fg(this.dark))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .textAlign(TextAlign.Center)
              .width('100%')
          }
            .constraintSize({ minHeight: 44 })
            .padding({ left: 3, right: 3 })
            .backgroundColor(choice.key === this.selected ? SettingsStyle.primaryBg(this.dark) : Color.Transparent)
            .borderRadius(9)
            .layoutWeight(1)
            .onClick(() => {
              this.onPick?.(choice.key);
            })
        }, (choice: TextSizeChoice) => choice.key)
      }
      .width('100%')
      .padding({ left: 3, right: 3, top: 3, bottom: 3 })
      .borderRadius(12)
      .backgroundColor(SettingsStyle.input(this.dark))
    }
    .width('100%')
    .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 8, bottom: 8 })
  }
}
