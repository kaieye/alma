import { describe, it, expect } from '@ohos/hypium';
import { TerminalScreen } from '../../main/ets/core/herdr/TerminalScreen';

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
}
