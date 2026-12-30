import { describe, it, expect } from '@ohos/hypium';
import { TerminalFont, TerminalFontInfo, TerminalTextSize, TerminalSchemeStore, SchemeChoice } from '../../main/ets/design/TerminalPrefs';
import { TerminalScheme } from '../../main/ets/design/TerminalScheme';

/**
 * Terminal font / colour scheme / text-size tables and selection logic,
 * ported from Android's `TerminalSchemeSelectionTest.kt` and
 * `TerminalTextSizeTest.kt` plus the table checks both clients share.
 */
export default function terminalPrefsTest() {
  describe('TerminalPrefs', () => {
    it('offers the three Nerd Font faces with their titles and defaults', 0, () => {
      expect(TerminalFont.ALL.length).assertEqual(3);
      expect(TerminalFont.ALL[0].rawValue).assertEqual('jetbrains');
      expect(TerminalFont.ALL[0].title).assertEqual('JetBrains Mono');
      expect(TerminalFont.ALL[1].rawValue).assertEqual('hack');
      expect(TerminalFont.ALL[1].title).assertEqual('Hack');
      expect(TerminalFont.ALL[2].rawValue).assertEqual('cascadia');
      expect(TerminalFont.ALL[2].title).assertEqual('Cascadia Code');
      expect(TerminalFont.DEFAULTS_KEY).assertEqual('terminal.font');
      expect(TerminalFont.title('hack')).assertEqual('Hack');
      expect(TerminalFont.title('bogus')).assertEqual('JetBrains Mono');
      expect(TerminalFont.title(undefined)).assertEqual('JetBrains Mono');
      expect(TerminalFont.family('cascadia')).assertEqual('cascadia');
      expect(TerminalFont.rawFile('jetbrains')).assertEqual('JetBrainsMonoNerdFontMono-Regular.ttf');
      expect(TerminalFont.rawFile('hack')).assertEqual('HackNerdFontMono-Regular.ttf');
      expect(TerminalFont.rawFile('cascadia')).assertEqual('CaskaydiaCoveNerdFontMono-Regular.ttf');
    });

    it('decodes the base46 table: 74 themes, no duplicate ids, a title each', 0, () => {
      const schemes = TerminalSchemeStore.base46();
      expect(schemes.length).assertEqual(74);
      const seen: string[] = [];
      for (const scheme of schemes) {
        expect(scheme.id.length > 0).assertTrue();
        expect(scheme.title.length > 0).assertTrue();
        expect(seen.indexOf(scheme.id)).assertEqual(-1);
        seen.push(scheme.id);
        expect(scheme.ansi.length).assertEqual(16);
      }
      expect(seen.indexOf('ayu_dark') >= 0).assertTrue();
      expect(seen.indexOf('everforest_light') >= 0).assertTrue();
      expect(TerminalSchemeStore.darkSchemes().length > 0).assertTrue();
      expect(TerminalSchemeStore.lightSchemes().length > 0).assertTrue();
      expect(TerminalSchemeStore.darkSchemes().length + TerminalSchemeStore.lightSchemes().length).assertEqual(74);
    });

    it('has the stock Alma schemes in both appearances', 0, () => {
      const light = TerminalSchemeStore.almaLight();
      const dark = TerminalSchemeStore.almaDark();
      expect(light.isDark).assertFalse();
      expect(dark.isDark).assertTrue();
      expect(light.backgroundHex()).assertEqual('#ffffff');
      expect(dark.backgroundHex()).assertEqual('#282c34');
      expect(TerminalSchemeStore.alma(false).id).assertEqual('alma-light');
      expect(TerminalSchemeStore.alma(true).id).assertEqual('alma-dark');
      expect(light.ansi.length).assertEqual(16);
      expect(light.accents().length).assertEqual(6);
    });

    it('selection highlight has high contrast on every scheme (Android TerminalSchemeSelectionTest)', 0, () => {
      const all: TerminalScheme[] = [TerminalSchemeStore.almaLight(), TerminalSchemeStore.almaDark()]
        .concat(TerminalSchemeStore.base46());
      for (const scheme of all) {
        const pick = scheme.selectionColors();
        expect(pick.background === scheme.background).assertFalse();
        expect(TerminalScheme.contrastRatio(pick.background, scheme.background) >= 3.0).assertTrue();
        expect(TerminalScheme.contrastRatio(pick.foreground, pick.background) >= 4.5).assertTrue();
      }
    });

    it('parses the scheme choice raw values', 0, () => {
      expect(SchemeChoice.fromRaw('mac').raw).assertEqual('mac');
      expect(SchemeChoice.fromRaw('alma').raw).assertEqual('alma');
      expect(SchemeChoice.fromRaw('scheme:ayu_dark').raw).assertEqual('scheme:ayu_dark');
      expect(SchemeChoice.fromRaw('scheme:ayu_dark').schemeId()).assertEqual('ayu_dark');
      expect(SchemeChoice.fromRaw(undefined).raw).assertEqual('mac');
      expect(SchemeChoice.fromRaw('nonsense').raw).assertEqual('mac');
      expect(SchemeChoice.fromRaw('alma').schemeId()).assertEqual(undefined);
      expect(SchemeChoice.scheme('nord').raw).assertEqual('scheme:nord');
    });

    it('titles the scheme choice: Same as Computer, Alma, base46 title', 0, () => {
      expect(TerminalSchemeStore.title(SchemeChoice.mac())).assertEqual('Same as Computer');
      expect(TerminalSchemeStore.title(SchemeChoice.almaChoice())).assertEqual('Alma');
      expect(TerminalSchemeStore.title(SchemeChoice.scheme('ayu_dark'))).assertEqual('Ayu Dark');
      expect(TerminalSchemeStore.title(SchemeChoice.scheme('not-a-theme'))).assertEqual('Alma');
    });

    it('resolves the scheme: Mac follows the computer theme, Alma follows appearance', 0, () => {
      // Mac with no computer theme -> Alma stock for this appearance.
      expect(TerminalSchemeStore.resolved(SchemeChoice.mac(), true, undefined, undefined).id).assertEqual('alma-dark');
      expect(TerminalSchemeStore.resolved(SchemeChoice.mac(), false, undefined, undefined).id).assertEqual('alma-light');
      // Mac with the computer's theme set -> that base46 theme for the appearance.
      expect(TerminalSchemeStore.resolved(SchemeChoice.mac(), true, 'catppuccin', 'paper').id).assertEqual('catppuccin');
      expect(TerminalSchemeStore.resolved(SchemeChoice.mac(), false, 'catppuccin', 'paper').id).assertEqual('paper');
      // Alma ignores the computer's theme.
      expect(TerminalSchemeStore.resolved(SchemeChoice.almaChoice(), true, 'catppuccin', 'paper').id).assertEqual('alma-dark');
      // A named scheme falls back to Alma when unknown.
      expect(TerminalSchemeStore.resolved(SchemeChoice.scheme('ayu_light'), true, undefined, undefined).id).assertEqual('ayu_light');
      expect(TerminalSchemeStore.resolved(SchemeChoice.scheme('nope'), true, undefined, undefined).id).assertEqual('alma-dark');
    });

    it('words the Same as Computer subtitle', 0, () => {
      expect(TerminalSchemeStore.macSubtitle(false, undefined, undefined)).assertEqual("The computer uses Alma's stock look");
      expect(TerminalSchemeStore.macSubtitle(true, 'catppuccin', 'paper')).assertEqual('Catppuccin');
      expect(TerminalSchemeStore.macSubtitle(false, 'catppuccin', 'paper')).assertEqual('Paper');
      expect(TerminalSchemeStore.macSubtitle(true, 'mystery', undefined)).assertEqual("The computer's theme is not here yet");
    });

    it('clamps terminal text size into 8..24 and falls back on NaN', 0, () => {
      expect(TerminalTextSize.STANDARD).assertEqual(13);
      expect(TerminalTextSize.clamped(4)).assertEqual(8);
      expect(TerminalTextSize.clamped(30)).assertEqual(24);
      expect(TerminalTextSize.clamped(13)).assertEqual(13);
      expect(TerminalTextSize.clamped(Number.NaN)).assertEqual(13);
      expect(TerminalTextSize.label(13)).assertEqual('13 pt');
      expect(TerminalTextSize.label(30)).assertEqual('24 pt');
    });

    it('pinches and steps within range (Android TerminalTextSizeTest)', 0, () => {
      expect(TerminalTextSize.pinched(12, 1.5)).assertEqual(18);
      expect(TerminalTextSize.pinched(12, 0.1)).assertEqual(8);
      expect(TerminalTextSize.pinched(12, 10)).assertEqual(24);
      expect(TerminalTextSize.stepped(12, 1)).assertEqual(13);
      expect(TerminalTextSize.stepped(12, -1)).assertEqual(11);
      expect(TerminalTextSize.stepped(12.4, 1)).assertEqual(13);
      expect(TerminalTextSize.stepped(12.4, -1)).assertEqual(12);
      expect(TerminalTextSize.stepped(12.6, -1)).assertEqual(12);
      expect(TerminalTextSize.stepped(24, 1)).assertEqual(24);
      expect(TerminalTextSize.stepped(8, -1)).assertEqual(8);
    });

    it('fits a pane width to the readable floor or the max (Android TerminalTextSizeTest)', 0, () => {
      const perPoint = 0.6;
      const fit = TerminalTextSize.fit(60, 373, perPoint);
      expect(Math.abs(fit.size - 373 / (60 * perPoint)) < 0.001).assertTrue();
      expect(fit.clamped).assertFalse();
      const wide = TerminalTextSize.fit(200, 373, perPoint);
      expect(wide.size).assertEqual(TerminalTextSize.FIT_FLOOR);
      expect(wide.clamped).assertTrue();
      expect(TerminalTextSize.FIT_FLOOR >= 9).assertTrue();
      const narrow = TerminalTextSize.fit(10, 373, perPoint);
      expect(narrow.size).assertEqual(TerminalTextSize.MAX);
      expect(narrow.clamped).assertFalse();
      expect(TerminalTextSize.fit(80, 0, perPoint).size).assertEqual(TerminalTextSize.STANDARD);
    });

    it('formats hex colours as #rrggbb with zero padding', 0, () => {
      expect(TerminalScheme.hex(0xffffff)).assertEqual('#ffffff');
      expect(TerminalScheme.hex(0x000000)).assertEqual('#000000');
      expect(TerminalScheme.hex(0x282c34)).assertEqual('#282c34');
      expect(TerminalScheme.hex(0x0000ff)).assertEqual('#0000ff');
      expect(TerminalScheme.hex(0x123456)).assertEqual('#123456');
    });
  });
}
