/**
 * GFM table detection and parsing for the message renderer.
 *
 * A table is a header row, a delimiter row (`|---|:--:|--:|`), then body rows:
 *
 *   | a | b |
 *   |---|---|
 *   | 1 | 2 |
 *
 * The renderer draws it as a grid; this module only decides whether a run of
 * lines is a table and splits the cells. Pure logic, so it is tested.
 *
 * Reference: `android-native/.../markdown/MarkdownParse.kt` (GFM tables via
 * commonmark-java) and `ios-native/Alma/Markdown/MarkdownBlocks.swift`.
 */

/** One alignment the delimiter row can ask for. */
export enum TableAlign {
  Left,
  Center,
  Right
}

/** One parsed table. */
export class MarkdownTable {
  readonly header: string[];
  readonly aligns: TableAlign[];
  readonly rows: string[][];

  constructor(header: string[], aligns: TableAlign[], rows: string[][]) {
    this.header = header;
    this.aligns = aligns;
    this.rows = rows;
  }
}

export class TableParser {
  /**
   * Whether the lines starting at `index` form a table: a header row of at
   * least one cell, then a delimiter row whose cell count matches.
   */
  static startsAt(lines: string[], index: number): boolean {
    if (index + 1 >= lines.length) {
      return false;
    }
    const header = TableParser.cells(lines[index]);
    const delimiter = TableParser.cells(lines[index + 1]);
    if (header.length === 0 || delimiter.length !== header.length) {
      return false;
    }
    // Every delimiter cell must be `---`, `:---`, `---:` or `:---:`.
    for (const cell of delimiter) {
      const t = cell.trim();
      if (!/^(:)?-{3,}(:)?$/.test(t) && !/^(:)?-{1,2}(:)?$/.test(t)) {
        return false;
      }
      if (t.length === 0) {
        return false;
      }
    }
    return true;
  }

  /** Parses a table starting at `index`, returning it and the line count used. */
  static parse(lines: string[], index: number): TableConsumed {
    const header = TableParser.cells(lines[index]);
    const delimiter = TableParser.cells(lines[index + 1]);

    const aligns: TableAlign[] = [];
    for (const cell of delimiter) {
      const t = cell.trim();
      const left = t.startsWith(':');
      const right = t.endsWith(':') && t.length > 1;
      if (left && right) {
        aligns.push(TableAlign.Center);
      } else if (right) {
        aligns.push(TableAlign.Right);
      } else {
        aligns.push(TableAlign.Left);
      }
    }

    const rows: string[][] = [];
    let i = index + 2;
    while (i < lines.length && lines[i].indexOf('|') >= 0 && lines[i].trim().length > 0) {
      const cells = TableParser.cells(lines[i]);
      if (cells.length === 0) {
        break;
      }
      // Pad/truncate to the header's width so the grid stays rectangular.
      while (cells.length < header.length) {
        cells.push('');
      }
      rows.push(cells.slice(0, header.length));
      i += 1;
    }
    return new TableConsumed(new MarkdownTable(header, aligns, rows), i - index);
  }

  /** The cells of one row, with the outer pipes trimmed. */
  static cells(line: string): string[] {
    let t = line.trim();
    if (!t.startsWith('|')) {
      return [];
    }
    // Drop the outer pipes first, then split on the rest.
    t = t.substring(1);
    if (t.endsWith('|')) {
      t = t.substring(0, t.length - 1);
    }
    // A row of one empty cell (`||`) is still one cell.
    if (t.length === 0) {
      return [];
    }
    const out: string[] = [];
    for (const cell of t.split('|')) {
      out.push(cell.trim());
    }
    return out;
  }
}

/** A parsed table and how many source lines it consumed. */
export class TableConsumed {
  readonly table: MarkdownTable;
  readonly lines: number;

  constructor(table: MarkdownTable, lines: number) {
    this.table = table;
    this.lines = lines;
  }
}
