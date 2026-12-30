import { common } from '@kit.AbilityKit';
import { SchemeChoice, TerminalFont, TerminalFontInfo, TerminalScheme, TerminalTextSize } from '../../design/TerminalPrefs';
import { TerminalSchemeStore } from '../../design/TerminalPrefs';
import { SettingsStore } from './SettingsStore';
import { systemDark, SettingsPageHeader, SettingsSectionFooter, SettingsStyle } from './SettingsTheme';
import { Tokens } from '../../design/Tokens';

/**
 * A colour scheme at a glance: its page with a prompt line and the six
 * accents. Port of `SchemeSwatch` (iOS SettingsView.swift / Android
 * SettingsView.kt).
 */
@Component
struct SchemeSwatch {
  scheme: TerminalScheme = TerminalSchemeStore.almaLight();

  build() {
    Column({ space: 2 }) {
      Text('❯ ls')
        .fontSize(9)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.scheme.foregroundHex())
      Row({ space: 3 }) {
        ForEach(this.scheme.accents(), (colour: string) => {
          Row()
            .width(6)
            .height(6)
            .borderRadius(3)
            .backgroundColor(colour)
        }, (colour: string) => colour)
      }
    }
    .alignItems(HorizontalAlign.Start)
    .justifyContent(FlexAlign.Center)
    .width(66)
    .height(38)
    .padding({ left: 8, right: 8 })
    .borderRadius(8)
    .backgroundColor(this.scheme.backgroundHex())
    .border({ width: 0.5, color: '#88888833' })
  }
}

/**
 * Settings → Terminal → Font: the three bundled Nerd Font faces, each
 * previewed as a prompt line.
 */
@Component
export struct TerminalFontPage {
  onBack: (() => void) | undefined = undefined;
  /** Bumped to re-read the store after a tap (ArkUI notifies via @Prop). */
  @Prop revision: number = 0;
  @State private selected: string = 'jetbrains';

  aboutToAppear(): void {
    this.selected = SettingsStore.terminalFontKey();
  }

  build() {
    Column() {
      SettingsPageHeader({
        title: 'Terminal Font',
        dark: this.dark(),
        onBack: () => {
          this.onBack?.();
        }
      })
      List() {
        ForEach(TerminalFont.ALL, (face: TerminalFontInfo) => {
          ListItem() {
            Row({ space: 8 }) {
              Column({ space: 4 }) {
                Text(face.title)
                  .fontSize(SettingsStyle.text(Tokens.textBody))
                  .fontColor(SettingsStyle.fg(this.dark()))
                Text(TerminalFont.SAMPLE)
                  .fontSize(SettingsStyle.text(13))
                  .fontColor(SettingsStyle.secondary(this.dark()))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              Text(this.selected === face.rawValue ? '✓' : '')
                .fontSize(SettingsStyle.text(16))
                .fontWeight(FontWeight.Medium)
                .fontColor(SettingsStyle.accent(this.dark()))
            }
            .width('100%')
            .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 12, bottom: 12 })
            .onClick(() => {
              this.selected = face.rawValue;
              const context = this.getUIContext().getHostContext();
              if (context !== undefined) {
                SettingsStore.setTerminalFont(context as common.Context, face.rawValue);
              }
            })
          }
        }, (face: TerminalFontInfo) => face.rawValue)
      }
      .width('100%')
      .layoutWeight(1)
      .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark()) })
      SettingsSectionFooter({
        text: 'Every face has the Nerd Font symbols, so a prompt that draws icons on your computer draws them here too.',
        dark: this.dark()
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(SettingsStyle.bg(this.dark()))
  }

  private dark(): boolean {
    const context = this.getUIContext().getHostContext() as common.Context | undefined;
    return SettingsStyle.dark(systemDark(context));
  }
}

/**
 * Settings → Terminal → Color scheme: Same as Computer, Alma, then the
 * desktop's base46 themes split into Dark and Light.
 */
@Component
export struct TerminalSchemePage {
  onBack: (() => void) | undefined = undefined;
  /** Re-read after the store changed. */
  @Prop revision: number = 0;
  @State private choice: string = 'mac';

  aboutToAppear(): void {
    this.choice = SettingsStore.terminalSchemeKey();
  }

  build() {
    Column() {
      SettingsPageHeader({
        title: 'Color Scheme',
        dark: this.dark(),
        onBack: () => {
          this.onBack?.();
        }
      })
      List() {
        ListItem() {
          this.schemeRow(SchemeChoice.mac(), 'Same as Computer',
            TerminalSchemeStore.macSubtitle(this.dark(),
              SettingsStore.macDark(), SettingsStore.macLight()),
            TerminalSchemeStore.resolved(SchemeChoice.mac(), this.dark(), SettingsStore.macDark(), SettingsStore.macLight()))
        }
        ListItem() {
          this.schemeRow(SchemeChoice.almaChoice(), 'Alma', "Follows this device's appearance",
            TerminalSchemeStore.alma(this.dark()))
        }
        ListItemGroup({ header: this.sectionHeader('Dark') }) {
          ForEach(TerminalSchemeStore.darkSchemes(), (scheme: TerminalScheme) => {
            ListItem() {
              this.schemeRow(SchemeChoice.scheme(scheme.id), scheme.title, '', scheme)
            }
          }, (scheme: TerminalScheme) => scheme.id)
        }
        ListItemGroup({ header: this.sectionHeader('Light') }) {
          ForEach(TerminalSchemeStore.lightSchemes(), (scheme: TerminalScheme) => {
            ListItem() {
              this.schemeRow(SchemeChoice.scheme(scheme.id), scheme.title, '', scheme)
            }
          }, (scheme: TerminalScheme) => scheme.id)
        }
      }
      .width('100%')
      .layoutWeight(1)
      .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark()) })
      SettingsSectionFooter({
        text: 'Same as Computer paints the theme the computer has chosen for this appearance, so both terminals look alike.',
        dark: this.dark()
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(SettingsStyle.bg(this.dark()))
  }

  @Builder
  private sectionHeader(title: string) {
    Text(title)
      .fontSize(SettingsStyle.text(Tokens.textCaption))
      .fontColor(SettingsStyle.secondary(this.dark()))
      .width('100%')
      .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: Tokens.spaceSm, bottom: 4 })
  }

  @Builder
  private schemeRow(choice: SchemeChoice, title: string, subtitle: string, preview: TerminalScheme) {
    Row({ space: 8 }) {
      SchemeSwatch({ scheme: preview })
      Column({ space: 2 }) {
        Text(title)
          .fontSize(SettingsStyle.text(Tokens.textBody))
          .fontColor(SettingsStyle.fg(this.dark()))
          .maxLines(1)
        if (subtitle.length > 0) {
          Text(subtitle)
            .fontSize(SettingsStyle.text(Tokens.textCaption))
            .fontColor(SettingsStyle.secondary(this.dark()))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Text(this.choice === choice.raw ? '✓' : '')
        .fontSize(SettingsStyle.text(16))
        .fontWeight(FontWeight.Medium)
        .fontColor(SettingsStyle.accent(this.dark()))
    }
    .width('100%')
    .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 8, bottom: 8 })
    .onClick(() => {
      this.choice = choice.raw;
      const context = this.getUIContext().getHostContext();
      if (context !== undefined) {
        SettingsStore.setTerminalScheme(context as common.Context, choice.raw);
      }
    })
  }

  private dark(): boolean {
    const context = this.getUIContext().getHostContext() as common.Context | undefined;
    return SettingsStyle.dark(systemDark(context));
  }
}

/**
 * The Settings root's Terminal → Text Size row: "13 pt" and a −/+ stepper,
 * clamped to 8..24 by `TerminalTextSize`, persisted under
 * `agents.screen.fontSize` like both clients.
 */
@Component
export struct TerminalTextSizeRow {
  @Prop dark: boolean = false;
  @Prop zh: boolean = false;
  onChanged: (() => void) | undefined = undefined;

  @State private textSize: number = SettingsStore.terminalSize();

  build() {
    Row({ space: 8 }) {
      Text(this.zh ? '文字大小' : 'Text Size')
        .fontSize(SettingsStyle.text(Tokens.textBody))
        .fontColor(SettingsStyle.fg(this.dark))
        .layoutWeight(1)
      Text(TerminalTextSize.label(this.textSize))
        .fontSize(SettingsStyle.text(Tokens.textBody))
        .fontColor(SettingsStyle.secondary(this.dark))
        .margin({ right: 8 })
      Row() {
        Button('−')
          .fontSize(SettingsStyle.text(15))
          .width(44)
          .height(32)
          .borderRadius(0)
          .fontColor(SettingsStyle.fg(this.dark))
          .backgroundColor(SettingsStyle.input(this.dark))
          .enabled(this.textSize > TerminalTextSize.MIN)
          .onClick(() => {
            this.apply(TerminalTextSize.stepped(this.textSize, -1));
          })
        Button('+')
          .fontSize(SettingsStyle.text(15))
          .width(44)
          .height(32)
          .borderRadius(0)
          .fontColor(SettingsStyle.fg(this.dark))
          .backgroundColor(SettingsStyle.input(this.dark))
          .enabled(this.textSize < TerminalTextSize.MAX)
          .onClick(() => {
            this.apply(TerminalTextSize.stepped(this.textSize, 1));
          })
      }
      .borderRadius(8)
      .clip(true)
    }
    .width('100%')
    .constraintSize({ minHeight: 44 })
    .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 8, bottom: 8 })
  }

  private apply(next: number): void {
    this.textSize = next;
    const context = this.getUIContext().getHostContext();
    if (context !== undefined) {
      SettingsStore.setTerminalSize(context as common.Context, next).then(() => {
        this.onChanged?.();
      });
    }
  }
}
