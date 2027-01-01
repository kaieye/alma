import { describe, it, expect } from '@ohos/hypium';
import { TerminalScreen } from '../../main/ets/core/herdr/TerminalScreen';
import { TerminalScheme } from '../../main/ets/design/TerminalScheme';
import { TerminalSchemeStore } from '../../main/ets/design/TerminalPrefs';

/**
 * The terminal pane's screen model: ANSI stripped, controls applied, rows
 * reflowed and capped. Ported from Android's TerminalView/TerminalReflow.
 */
export default function terminalScreenTest() {
  describe('TerminalScreen.stripAnsi', () => {
    it('strips CSI colour and cursor sequences', 0, () => {
      const s = TerminalScreen.stripAnsi('\u001b[31mred\u001b[0m \u001b[1;32mgreen\u001b[0m');
      expect(s).assertEqual('red green');
    });

    it('strips OSC title sequences terminated by BEL or ST', 0, () => {
      expect(TerminalScreen.stripAnsi('\u001b]0;title\u0007hello')).assertEqual('hello');
      expect(TerminalScreen.stripAnsi('\u001b]8;;https://x\u001b\\link')).assertEqual('link');
    });

    it('drops two-byte escapes and charset designators', 0, () => {
      expect(TerminalScreen.stripAnsi('a\u001b=b\u001b(Bc')).assertEqual('abc');
    });
  });

  describe('TerminalScreen.applyControls', () => {
    it('expands tabs to 8-column stops', 0, () => {
      expect(TerminalScreen.applyControls('a\tb')).assertEqual('a       b');
      expect(TerminalScreen.applyControls('12345678\tb')).assertEqual('12345678        b');
    });

    it('applies backspace', 0, () => {
      expect(TerminalScreen.applyControls('abc\bd')).assertEqual('abd');
    });
  });

  describe('TerminalScreen.applyCarriageReturns', () => {
    it('overwrites from column 0 and keeps the tail', 0, () => {
      expect(TerminalScreen.applyCarriageReturns('downloading 50%\rdone')).assertEqual('doneloading 50%');
      expect(TerminalScreen.applyCarriageReturns('aaaa\rbb')).assertEqual('bbaa');
    });
  });

  describe('TerminalScreen.reflow', () => {
    it('wraps long lines to the column width', 0, () => {
      const rows = TerminalScreen.reflow('abcdefghij', 4);
      expect(rows.length).assertEqual(3);
      expect(rows[0]).assertEqual('abcd');
      expect(rows[1]).assertEqual('efgh');
      expect(rows[2]).assertEqual('ij');
    });

    it('keeps short lines whole', 0, () => {
      expect(TerminalScreen.reflow('hi', 80)[0]).assertEqual('hi');
    });
  });

  describe('TerminalScreen.from', () => {
    it('builds rows from a coloured screen and drops the trailing empty row', 0, () => {
      const screen = TerminalScreen.from('\u001b[32m$ ls\u001b[0m\nfile1  file2\n', 80, 100);
      expect(screen.rows.length).assertEqual(2);
      expect(screen.rows[0]).assertEqual('$ ls');
      expect(screen.rows[1]).assertEqual('file1  file2');
      expect(screen.text()).assertEqual('$ ls\nfile1  file2');
    });

    it('keeps the last maxRows rows', 0, () => {
      const lines: string[] = [];
      for (let i = 0; i < 10; i++) {
        lines.push(`line ${i}`);
      }
      const screen = TerminalScreen.from(lines.join('\n'), 80, 3);
      expect(screen.rows.length).assertEqual(3);
      expect(screen.rows[0]).assertEqual('line 7');
      expect(screen.rows[2]).assertEqual('line 9');
    });

    it('applies CR progress lines in the screen', 0, () => {
      const screen = TerminalScreen.from('50%\r100%', 80, 10);
      expect(screen.rows[0]).assertEqual('100%');
    });
  });

  // A scheme with known colours so a painted run's hex can be asserted.
  const scheme = new TerminalScheme('test', 'Test', true, 0x101010, 0xd0d0d0, 0x303030, [
    0x000000, 0xaa0000, 0x00aa00, 0xaaaa00, 0x0000aa, 0xaa00aa, 0x00aaaa, 0xaaaaaa,
    0x555555, 0xff5555, 0x55ff55, 0xffff55, 0x5555ff, 0xff55ff, 0x55ffff, 0xffffff
  ]);

  describe('TerminalScreen.paint (SGR colours, Android ANSIText.parse / iOS ANSIText.parse)', () => {
    it('paints a 16-colour foreground from the scheme', 0, () => {
      const screen = TerminalScreen.from('\u001b[31mred\u001b[0m plain', 80, 100);
      const runs = screen.paint(scheme)[0].runs;
      expect(runs.length).assertEqual(2);
      expect(runs[0].text).assertEqual('red');
      expect(runs[0].fg).assertEqual('#aa0000');
      expect(runs[1].text).assertEqual(' plain');
      expect(runs[1].fg).assertEqual('#d0d0d0');
    });

    it('paints bright colours (90-97) from the scheme\u2019s high half', 0, () => {
      const screen = TerminalScreen.from('\u001b[92mgo\u001b[0m', 80, 100);
      expect(screen.paint(scheme)[0].runs[0].fg).assertEqual('#55ff55');
    });

    it('paints an explicit background and leaves an unset one transparent', 0, () => {
      const screen = TerminalScreen.from('\u001b[41mred bg\u001b[0m plain', 80, 100);
      const runs = screen.paint(scheme)[0].runs;
      expect(runs[0].bg).assertEqual('#aa0000');
      expect(runs[1].bg).assertEqual('#00000000');
    });

    it('paints a 256-colour and a true-colour ink', 0, () => {
      const cube = TerminalScreen.from('\u001b[38;5;196mx\u001b[0m', 80, 100);
      expect(cube.paint(scheme)[0].runs[0].fg).assertEqual('#ff0000');
      const truecolour = TerminalScreen.from('\u001b[38;2;18;52;86my\u001b[0m', 80, 100);
      expect(truecolour.paint(scheme)[0].runs[0].fg).assertEqual('#123456');
    });

    it('bold, italic and underline ride on the painted run', 0, () => {
      const screen = TerminalScreen.from('\u001b[1;3;4mstyled\u001b[0m', 80, 100);
      const run = screen.paint(scheme)[0].runs[0];
      expect(run.bold).assertTrue();
      expect(run.italic).assertTrue();
      expect(run.underline).assertTrue();
    });

    it('inverse swaps ink and paper', 0, () => {
      const screen = TerminalScreen.from('\u001b[7;31minv\u001b[0m', 80, 100);
      const run = screen.paint(scheme)[0].runs[0];
      // fg becomes the page colour and the paper becomes the red ink.
      expect(run.fg).assertEqual('#101010');
      expect(run.bg).assertEqual('#aa0000');
    });

    it('merges adjacent runs that paint the same way', 0, () => {
      const screen = TerminalScreen.from('\u001b[32ma\u001b[32mbc', 80, 100);
      const runs = screen.paint(scheme)[0].runs;
      expect(runs.length).assertEqual(1);
      expect(runs[0].text).assertEqual('abc');
    });

    it('keeps plain rows one neutral run and a blank row paintable', 0, () => {
      const screen = TerminalScreen.from('plain line', 80, 100);
      expect(screen.paint(scheme)[0].runs.length).assertEqual(1);
      expect(screen.paint(scheme)[0].runs[0].fg).assertEqual('#d0d0d0');
    });

    it('resolves the Alma stock scheme\u2019s ink for a default cell', 0, () => {
      const light = TerminalSchemeStore.alma(false);
      const screen = TerminalScreen.from('hi', 80, 100);
      expect(screen.paint(light)[0].runs[0].fg).assertEqual(light.foregroundHex());
    });
  });
}
