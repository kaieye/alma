import { describe, it, expect } from '@ohos/hypium';
import { TerminalEmulator, TerminalWidth } from '../../main/ets/core/workspace/TerminalEmulator';
import { TerminalKey, TerminalKeys } from '../../main/ets/core/workspace/TerminalKeys';
import { TerminalFrame, TerminalFrameKind, TerminalSessionInfo } from '../../main/ets/core/workspace/TerminalClient';
import { SchemeChoice, TerminalSchemeStore } from '../../main/ets/design/TerminalPrefs';
import { Wire } from '../../main/ets/core/herdr/HerdrModels';

/**
 * The Terminal tab's pure parts: the screen rebuilt from a PTY's bytes, the
 * keys that go back, and the socket frames. Ported from the behaviour iOS
 * (SwiftTerm) and Android (Termux) get from their emulators, so these cases
 * pin what the Harmony emulator must do instead.
 */
export default function terminalEmulatorTest() {
  const rows = (screen: TerminalEmulator): string[] => {
    const out: string[] = [];
    for (const row of screen.render(TerminalSchemeStore.alma(false), false)) {
      out.push(row.text());
    }
    return out;
  };

  describe('TerminalEmulator text', () => {
    it('writes text and advances the cursor', 0, () => {
      const screen = new TerminalEmulator(20, 4);
      screen.feed('hello');
      expect(rows(screen)[0]).assertEqual('hello               ');
      expect(screen.cursorColumn()).assertEqual(5);
    });

    it('treats CR and LF the way a shell does', 0, () => {
      const screen = new TerminalEmulator(10, 4);
      screen.feed('abc\rdef');
      expect(rows(screen)[0]).assertEqual('def       ');
      screen.feed('\r\nxy');
      expect(rows(screen)[1]).assertEqual('xy        ');
    });

    it('wraps at the column edge with a pending wrap, not mid-character', 0, () => {
      const screen = new TerminalEmulator(5, 3);
      screen.feed('abcde');
      expect(rows(screen)[0]).assertEqual('abcde');
      // The cursor sits on the last cell; the next glyph opens the next line.
      screen.feed('f');
      expect(rows(screen)[0]).assertEqual('abcde');
      expect(rows(screen)[1]).assertEqual('f    ');
    });

    it('counts a CJK glyph as two cells', 0, () => {
      const screen = new TerminalEmulator(10, 2);
      screen.feed('中文');
      expect(rows(screen)[0]).assertEqual('中文      ');
      expect(screen.cursorColumn()).assertEqual(4);
      expect(TerminalWidth.of('中')).assertEqual(2);
      expect(TerminalWidth.of('a')).assertEqual(1);
      expect(TerminalWidth.of('\u0301')).assertEqual(0);
    });

    it('applies tabs at 8-column stops and backspace', 0, () => {
      const screen = new TerminalEmulator(20, 2);
      screen.feed('a\tb');
      expect(rows(screen)[0]).assertEqual('a       b           ');
      // Backspace steps one cell left, so the X replaces the b at column 8.
      screen.feed('\bX');
      expect(rows(screen)[0]).assertEqual('a       X           ');
    });
  });

  describe('TerminalEmulator escape sequences', () => {
    it('erases to the end of the line and the screen', 0, () => {
      const screen = new TerminalEmulator(10, 3);
      screen.feed('abcdef');
      screen.feed('\u001b[3D');
      screen.feed('\u001b[K');
      expect(rows(screen)[0]).assertEqual('abc       ');
      screen.feed('\u001b[2J');
      expect(rows(screen)[0]).assertEqual('          ');
      expect(rows(screen)[1]).assertEqual('          ');
    });

    it('places the cursor with CUP and erases below it', 0, () => {
      const screen = new TerminalEmulator(10, 4);
      screen.feed('1111111\r\n2222222\r\n3333333');
      screen.feed('\u001b[2;3H');
      screen.feed('\u001b[J');
      expect(rows(screen)[0]).assertEqual('1111111   ');
      expect(rows(screen)[1]).assertEqual('22        ');
      expect(rows(screen)[2]).assertEqual('          ');
    });

    it('strips colours and keeps the text (the screen model only plots glyphs)', 0, () => {
      const screen = new TerminalEmulator(30, 2);
      screen.feed('\u001b[31mred\u001b[0m \u001b[1;32mgreen\u001b[0m');
      expect(rows(screen)[0]).assertEqual('red green                     ');
    });

    it('keeps a title sequence out of the grid', 0, () => {
      const screen = new TerminalEmulator(20, 2);
      screen.feed('\u001b]0;~/alma\u0007$ ls');
      expect(rows(screen)[0]).assertEqual('$ ls                ');
    });

    it('holds a CSI split across two chunks and applies it once', 0, () => {
      const screen = new TerminalEmulator(10, 3);
      screen.feed('abc\u001b[2');
      expect(rows(screen)[0]).assertEqual('abc       ');
      screen.feed('D');
      screen.feed('X');
      // "abc" leaves the cursor at column 3; ESC[2D steps back to column 1.
      expect(rows(screen)[0]).assertEqual('aXc       ');
    });
  });

  describe('TerminalEmulator scrolling', () => {
    it('scrolls the scroll region and keeps history above the screen', 0, () => {
      const screen = new TerminalEmulator(6, 3);
      for (let i = 0; i < 5; i++) {
        screen.feed(`line${i}\r\n`);
      }
      const lines = rows(screen);
      expect(lines.length).assertEqual(screen.visibleLines());
      expect(lines[0]).assertEqual('line0 ');
      expect(screen.cursorLine()).assertEqual(5);
    });

    it('respects a scroll region from DECSTBM', 0, () => {
      const screen = new TerminalEmulator(8, 5);
      screen.feed('a\r\nb\r\nc\r\nd\r\ne');
      screen.feed('\u001b[2;4r');
      screen.feed('\u001b[4;1H\nX');
      // The region's top line (b) scrolled into the history above it; the
      // row outside the region (a) stayed where it was.
      const lines = rows(screen);
      expect(lines[0]).assertEqual('b       ');
      expect(lines[1]).assertEqual('a       ');
      expect(lines[2]).assertEqual('c       ');
      expect(lines[3]).assertEqual('d       ');
      expect(lines[4]).assertEqual('X       ');
      expect(lines[5]).assertEqual('e       ');
    });

    it('uses the alternate screen and gives the main one back', 0, () => {
      const screen = new TerminalEmulator(8, 3);
      screen.feed('one\r\ntwo');
      screen.feed('\u001b[?1049h');
      expect(screen.onAlternateScreen()).assertTrue();
      screen.feed('\u001b[2J\u001b[HTUI');
      expect(rows(screen)[0]).assertEqual('TUI     ');
      screen.feed('\u001b[?1049l');
      expect(screen.onAlternateScreen()).assertFalse();
      expect(rows(screen)[0]).assertEqual('one     ');
      expect(rows(screen)[1]).assertEqual('two     ');
    });
  });

  describe('TerminalEmulator resize and modes', () => {
    it('reflows to the server grid without resetting the text', 0, () => {
      const screen = new TerminalEmulator(10, 3);
      screen.feed('abcdefg');
      screen.resize(4, 2);
      expect(rows(screen).length).assertEqual(2);
      expect(rows(screen)[0]).assertEqual('abcd');
    });

    it('reports the application-cursor mode the arrows follow', 0, () => {
      const screen = new TerminalEmulator(10, 2);
      expect(screen.applicationCursor()).assertFalse();
      screen.feed('\u001b[?1h');
      expect(screen.applicationCursor()).assertTrue();
      screen.feed('\u001b[?1l');
      expect(screen.applicationCursor()).assertFalse();
    });

    it('routes alternate-screen swipes through application cursor keys', 0, () => {
      const screen = new TerminalEmulator(10, 2);
      expect(screen.swipeIsWheel()).assertFalse();
      screen.feed('\u001b[?1h\u001b[?1049h');
      expect(screen.swipeIsWheel()).assertTrue();
      expect(screen.wheelInput(true, 2, 1)).assertEqual('\u001bOA');
      expect(screen.wheelInput(false, 2, 1)).assertEqual('\u001bOB');
      screen.feed('\u001b[?1049l');
      expect(screen.swipeIsWheel()).assertFalse();
    });

    it('routes mouse-enabled wheel steps as SGR or legacy xterm reports', 0, () => {
      const sgr = new TerminalEmulator(80, 24);
      sgr.feed('\u001b[?1000;1006h');
      expect(sgr.swipeIsWheel()).assertTrue();
      expect(sgr.wheelInput(true, 3, 4)).assertEqual('\u001b[<64;4;5M');
      expect(sgr.wheelInput(false, 3, 4)).assertEqual('\u001b[<65;4;5M');
      sgr.feed('\u001b[?1000l');
      expect(sgr.swipeIsWheel()).assertFalse();

      const legacy = new TerminalEmulator(80, 24);
      legacy.feed('\u001b[?1002h');
      const up = legacy.wheelInput(true, 0, 0);
      expect(up.length).assertEqual(6);
      expect(up.substring(0, 3)).assertEqual('\u001b[M');
      expect(up.charCodeAt(3)).assertEqual(96);
      expect(up.charCodeAt(4)).assertEqual(33);
      expect(up.charCodeAt(5)).assertEqual(33);
    });

    it('hides the cursor when the program asks', 0, () => {
      const screen = new TerminalEmulator(10, 2);
      expect(screen.isCursorVisible()).assertTrue();
      screen.feed('\u001b[?25l');
      expect(screen.isCursorVisible()).assertFalse();
      screen.feed('\u001b[?25h');
      expect(screen.isCursorVisible()).assertTrue();
    });
  });

  describe('TerminalKeys', () => {
    it('sends the arrow keys in the form the program asked for', 0, () => {
      expect(TerminalKeys.sequence(TerminalKey.Up, false)).assertEqual('\u001b[A');
      expect(TerminalKeys.sequence(TerminalKey.Up, true)).assertEqual('\u001bOA');
      expect(TerminalKeys.sequence(TerminalKey.Left, true)).assertEqual('\u001bOD');
      expect(TerminalKeys.sequence(TerminalKey.Escape, false)).assertEqual('\u001b');
      expect(TerminalKeys.sequence(TerminalKey.Interrupt, false)).assertEqual('\u0003');
      expect(TerminalKeys.sequence(TerminalKey.Tab, false)).assertEqual('\t');
    });

    it("maps Ctrl chords to xterm's control bytes", 0, () => {
      expect(TerminalKeys.control('b')).assertEqual('\u0002');
      expect(TerminalKeys.control('B')).assertEqual('\u0002');
      expect(TerminalKeys.control('[')).assertEqual('\u001b');
      expect(TerminalKeys.control('?')).assertEqual('\u007f');
      expect(TerminalKeys.control(' ')).assertEqual('\u0000');
      // No control form: the character goes over as typed.
      expect(TerminalKeys.control('é')).assertEqual('é');
    });

    it('takes only a one-character insert as the chord letter', 0, () => {
      expect(TerminalKeys.typedCharacter('ls', 'lsx') ?? '').assertEqual('x');
      expect(TerminalKeys.typedCharacter('', 'b') ?? '').assertEqual('b');
      // A paste of two characters is not a keystroke.
      expect(TerminalKeys.typedCharacter('', 'bb') === undefined).assertTrue();
      // A deletion is not one either.
      expect(TerminalKeys.typedCharacter('ab', 'a') === undefined).assertTrue();
      expect(TerminalKeys.typedCharacter('ab', 'axb') ?? '').assertEqual('x');
    });
  });

  describe('Terminal frames and sessions', () => {
    it('reads output, resize and the two endings', 0, () => {
      const output = TerminalFrame.parse('{"type":"terminal_output","data":"hi"}');
      expect(output?.kind).assertEqual(TerminalFrameKind.Output);
      expect(output?.data).assertEqual('hi');
      const resize = TerminalFrame.parse('{"type":"terminal_resize","cols":100,"rows":30}');
      expect(resize?.kind).assertEqual(TerminalFrameKind.Resize);
      expect(resize?.cols).assertEqual(100);
      expect(TerminalFrame.parse('{"type":"terminal_resize","cols":1,"rows":10}') === undefined).assertTrue();
      const exit = TerminalFrame.parse('{"type":"terminal_exit","exitCode":3}');
      expect(exit?.kind).assertEqual(TerminalFrameKind.Ended);
      expect(exit?.note).assertEqual('Session ended (exit 3)');
      expect(TerminalFrame.parse('{"type":"terminal_killed"}')?.note).assertEqual('Session ended');
      const error = TerminalFrame.parse('{"type":"error","error":"Terminal session not found"}');
      expect(error?.kind).assertEqual(TerminalFrameKind.Error);
      expect(error?.note).assertEqual('Terminal session not found');
    });

    it('reads the grid the listing carries', 0, () => {
      const raw = Wire.parseObject('{"id":"term_1","name":"Terminal 1","createdAt":"now","cols":100,"rows":30,"busy":true,"process":"vim"}');
      const session = TerminalSessionInfo.from(raw);
      expect(session?.id).assertEqual('term_1');
      expect(session?.cols).assertEqual(100);
      expect(session?.rows).assertEqual(30);
      expect(session?.busy).assertTrue();
      const bare = TerminalSessionInfo.from(Wire.parseObject('{"id":"t"}'));
      expect(bare?.name).assertEqual('Terminal');
      expect(bare?.cols).assertEqual(80);
      expect(TerminalSessionInfo.from(Wire.parseObject('{}')) === undefined).assertTrue();
    });
  });

  describe('Private-use glyphs', () => {
    // A shell's Powerline prompt draws these from a Nerd Font; without that
    // font the system monospace has no glyph and the phone shows empty boxes
    // (three per prompt line on the emulator).
    it('replaces a Nerd Font icon the system face cannot draw', 0, () => {
      // Powerline separators: the chevrons they stand for.
      // U+E0B6 is the thin LEFT arrow, U+E0B0 the solid right one.
      expect(TerminalEmulator.substitutePrivateUse('\ue0b6')).assertEqual('<');
      expect(TerminalEmulator.substitutePrivateUse('\ue0b4')).assertEqual('>');
      expect(TerminalEmulator.substitutePrivateUse('\ue0b0')).assertEqual('>');
      expect(TerminalEmulator.substitutePrivateUse('\ue0b2')).assertEqual('<');
      // BMP Nerd Font devicons: a folder and a branch, and an unmapped icon.
      expect(TerminalEmulator.substitutePrivateUse('\uf07b')).assertEqual('▸');
      expect(TerminalEmulator.substitutePrivateUse('\uf126')).assertEqual('⎇');
      expect(TerminalEmulator.substitutePrivateUse('\uf418')).assertEqual('⎇');
      expect(TerminalEmulator.substitutePrivateUse('\uf439')).assertEqual('•');
      // An unmapped BMP private-use character is a bullet, never an empty box.
      expect(TerminalEmulator.substitutePrivateUse('\ue000')).assertEqual('•');
    });

    it('leaves an ordinary character untouched', 0, () => {
      expect(TerminalEmulator.substitutePrivateUse('a')).assertEqual('a');
      expect(TerminalEmulator.substitutePrivateUse('中')).assertEqual('中');
      expect(TerminalEmulator.substitutePrivateUse('❯')).assertEqual('❯');
      expect(TerminalEmulator.substitutePrivateUse('~')).assertEqual('~');
    });

    it('keeps the rendering run readable through a substituted glyph', 0, () => {
      const emu = new TerminalEmulator(20, 3);
      emu.feed('\ue0b6 chos1nz~\ue0b0 /Alma');
      const scheme = TerminalSchemeStore.resolved(SchemeChoice.mac(), false, undefined, undefined);
      const rows = emu.render(scheme, false);
      const shown = rows.map((r) => r.runs.map((run) => run.text).join('')).join('\n');
      expect(shown.includes('>')).assertTrue();
      expect(shown.includes('\ue0b6')).assertFalse();
      expect(shown.includes('chos1nz~')).assertTrue();
    });

    it('keeps private-use glyphs intact when a Nerd Font is selected', 0, () => {
      const emu = new TerminalEmulator(20, 2);
      emu.feed('\uf126');
      const rows = emu.render(TerminalSchemeStore.alma(false), false, true);
      expect(rows[0].text().charAt(0)).assertEqual('\uf126');
    });
  });
}
