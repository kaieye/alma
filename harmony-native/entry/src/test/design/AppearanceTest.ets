import { describe, it, expect } from '@ohos/hypium';
import { Appearance, TextSizeStep, AppearanceMode } from '../../main/ets/design/Appearance';

/** Theme resolution and text-size step logic, from both clients' Appearance. */
export default function appearanceTest() {
  describe('Appearance', () => {
    it('parses the three theme values and falls back to System', 0, () => {
      expect(Appearance.parseMode('system')).assertEqual('system');
      expect(Appearance.parseMode('light')).assertEqual('light');
      expect(Appearance.parseMode('dark')).assertEqual('dark');
      expect(Appearance.parseMode(undefined)).assertEqual('system');
      expect(Appearance.parseMode('sepia')).assertEqual('system');
      expect(Appearance.parseMode('')).assertEqual('system');
    });

    it('titles the theme picker', 0, () => {
      expect(Appearance.modeTitle('system')).assertEqual('System');
      expect(Appearance.modeTitle('light')).assertEqual('Light');
      expect(Appearance.modeTitle('dark')).assertEqual('Dark');
      expect(Appearance.modeTitle('bogus')).assertEqual('System');
    });

    it('cycles System -> Light -> Dark -> System', 0, () => {
      expect(Appearance.nextMode('system')).assertEqual('light');
      expect(Appearance.nextMode('light')).assertEqual('dark');
      expect(Appearance.nextMode('dark')).assertEqual('system');
      expect(Appearance.nextMode('bogus')).assertEqual('light');
    });

    it('resolves dark: explicit choices override the device, system follows it', 0, () => {
      // System follows whatever the device says.
      expect(Appearance.isDark('system', true)).assertTrue();
      expect(Appearance.isDark('system', false)).assertFalse();
      // Light overrides a dark device.
      expect(Appearance.isDark('light', true)).assertFalse();
      expect(Appearance.isDark('light', false)).assertFalse();
      // Dark overrides a light device.
      expect(Appearance.isDark('dark', false)).assertTrue();
      expect(Appearance.isDark('dark', true)).assertTrue();
      // Unknown raw value behaves as system.
      expect(Appearance.isDark('weird', true)).assertTrue();
    });

    it('offers the four text size steps with both clients\' scales', 0, () => {
      expect(Appearance.TEXT_SIZES.length).assertEqual(4);
      expect(Appearance.TEXT_SIZES[0].key).assertEqual('small');
      expect(Appearance.TEXT_SIZES[0].scale).assertEqual(15 / 17);
      expect(Appearance.TEXT_SIZES[1].key).assertEqual('standard');
      expect(Appearance.TEXT_SIZES[1].scale).assertEqual(1);
      expect(Appearance.TEXT_SIZES[2].key).assertEqual('large');
      expect(Appearance.TEXT_SIZES[2].scale).assertEqual(19 / 17);
      expect(Appearance.TEXT_SIZES[3].key).assertEqual('xlarge');
      expect(Appearance.TEXT_SIZES[3].scale).assertEqual(21 / 17);
    });

    it('titles the text size choices', 0, () => {
      expect(Appearance.textSizeTitle('small')).assertEqual('Small');
      expect(Appearance.textSizeTitle('standard')).assertEqual('Standard');
      expect(Appearance.textSizeTitle('large')).assertEqual('Large');
      expect(Appearance.textSizeTitle('xlarge')).assertEqual('Extra Large');
      expect(Appearance.textSizeTitle('unknown')).assertEqual('Standard');
      expect(Appearance.textSizeTitle(undefined)).assertEqual('Standard');
    });

    it('falls back to Standard for an unknown stored text size', 0, () => {
      expect(Appearance.parseTextSize('huge')).assertEqual('standard');
      expect(Appearance.parseTextSize(undefined)).assertEqual('standard');
      expect(Appearance.parseTextSize('xlarge')).assertEqual('xlarge');
      expect(Appearance.textSizeScale('huge')).assertEqual(1);
      expect(Appearance.textSizeScale('large')).assertEqual(19 / 17);
    });

    it('scales a font size by the chosen step', 0, () => {
      expect(Appearance.scaled(17, 'standard')).assertEqual(17);
      expect(Appearance.scaled(17, 'small')).assertEqual(15);
      expect(Appearance.scaled(17, 'large')).assertEqual(19);
      expect(Appearance.scaled(17, 'xlarge')).assertEqual(21);
      // A non-integer result is rounded to 2 decimals (ArkUI fontSize number):
      // 15 * 21/17 = 18.529… -> 18.53.
      expect(Appearance.scaled(15, 'xlarge')).assertEqual(18.53);
      expect(Appearance.scaled(15, 'large')).assertEqual(16.76);
    });

    it('cycles the text size steps in order', 0, () => {
      expect(Appearance.nextTextSize('small')).assertEqual('standard');
      expect(Appearance.nextTextSize('standard')).assertEqual('large');
      expect(Appearance.nextTextSize('large')).assertEqual('xlarge');
      expect(Appearance.nextTextSize('xlarge')).assertEqual('small');
      expect(Appearance.nextTextSize('bogus')).assertEqual('large');
    });

    it('knows the valid theme raw values and the defaults', 0, () => {
      expect(Appearance.ALL_MODES.length).assertEqual(3);
      expect(Appearance.isKnownMode('system')).assertTrue();
      expect(Appearance.isKnownMode('light')).assertTrue();
      expect(Appearance.isKnownMode('dark')).assertTrue();
      expect(Appearance.isKnownMode('soft-dark')).assertFalse();
      expect(Appearance.defaultMode()).assertEqual('system');
      expect(Appearance.THEME_KEY).assertEqual('appearance');
      expect(Appearance.TEXT_SIZE_KEY).assertEqual('textSize');
      expect(AppearanceMode.System).assertEqual('system');
      expect(AppearanceMode.Light).assertEqual('light');
      expect(AppearanceMode.Dark).assertEqual('dark');
      expect(TextSizeStep.Small).assertEqual('small');
      expect(TextSizeStep.ExtraLarge).assertEqual('xlarge');
    });
  });
}
