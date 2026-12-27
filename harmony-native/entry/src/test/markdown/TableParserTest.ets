import { describe, it, expect } from '@ohos/hypium';
import { TableParser, TableAlign, MarkdownTable } from '../../main/ets/core/markdown/TableParser';

/**
 * GFM table detection: a header row, a delimiter row of the same width, then
 * body rows. Anything else is prose.
 */
export default function tableParserTest() {
  describe('TableParser', () => {
    it('detects a simple table', 0, () => {
      const lines = ['| a | b |', '|---|---|', '| 1 | 2 |'];
      expect(TableParser.startsAt(lines, 0)).assertTrue();
    });

    it('parses header, alignment and rows', 0, () => {
      const lines = ['| a | b | c |', '|:--|:-:|--:|', '| 1 | 2 | 3 |'];
      const parsed = TableParser.parse(lines, 0);
      expect(parsed.table.header.join(',')).assertEqual('a,b,c');
      expect(parsed.table.rows.length).assertEqual(1);
      expect(parsed.table.rows[0].join(',')).assertEqual('1,2,3');
      expect(parsed.table.aligns[0] === TableAlign.Left).assertTrue();
      expect(parsed.table.aligns[1] === TableAlign.Center).assertTrue();
      expect(parsed.table.aligns[2] === TableAlign.Right).assertTrue();
      expect(parsed.lines).assertEqual(3);
    });

    it('rejects a delimiter with the wrong cell count', 0, () => {
      const lines = ['| a | b |', '|---|', '| 1 | 2 |'];
      expect(TableParser.startsAt(lines, 0)).assertFalse();
    });

    it('rejects a line without a leading pipe', 0, () => {
      const lines = ['a | b', '---|---', '1 | 2'];
      expect(TableParser.startsAt(lines, 0)).assertFalse();
    });

    it('rejects a delimiter that is not dashes', 0, () => {
      const lines = ['| a | b |', '| x | y |', '| 1 | 2 |'];
      expect(TableParser.startsAt(lines, 0)).assertFalse();
    });

    it('pads short rows to the header width', 0, () => {
      const lines = ['| a | b | c |', '|---|---|---|', '| 1 |'];
      const parsed = TableParser.parse(lines, 0);
      expect(parsed.table.rows[0].length).assertEqual(3);
      expect(parsed.table.rows[0][1]).assertEqual('');
    });

    it('stops at a line without a pipe', 0, () => {
      const lines = ['| a |', '|---|', '| 1 |', 'after'];
      const parsed = TableParser.parse(lines, 0);
      expect(parsed.lines).assertEqual(3);
    });

    it('reads an empty cell as empty', 0, () => {
      const cells = TableParser.cells('| a |  | c |');
      expect(cells.length).assertEqual(3);
      expect(cells[1]).assertEqual('');
    });
  });
}
