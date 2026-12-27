/**
 * Splits message text into top-level blocks: prose, fenced code, and the
 * other block kinds the renderers draw.
 *
 * Port of the block-splitting half of `ios-native/Alma/Markdown/MarkdownBlocks.swift`
 * and `android-native/.../markdown/MarkdownBlocks.kt`: prose, fenced code,
 * lists, GFM tables, display math (`$$…$$` / `\[…\]`), `<details>` blocks and
 * the footnotes list. Math and `<details>` stay intact while streaming (their
 * closing marker may be the next delta), like a fence.
 *
 * The rule that matters: a fence stays intact even while its closing ``` has
 * not streamed in yet, so a streaming reply does not flicker from code to
 * prose and back.
 */
import { TableParser } from './TableParser';
import { Footnotes, MarkdownExtras, TeXProse, FootnoteExtract, DetailsParts } from './MarkdownExtras';

export enum BlockKind {
  Prose,
  Code,
  /** A run of bullet or numbered list items. */
  List,
  /** A GFM table. */
  Table,
  /** `$$…$$` or `\[…\]`; the text is the LaTeX source. */
  Math,
  /** `<details>`; the text is what it folds and `summary` its label. */
  Details,
  /** The footnotes, as a markdown ordered list. */
  Footnotes
}

export class MarkdownBlock {
  /** Position in the message, stable as blocks are appended while streaming. */
  readonly id: number;
  readonly kind: BlockKind;
  readonly text: string;
  /** The fence's language (```ts -> "ts"), empty for prose. */
  readonly language: string;
  /** The `<details>` summary, else empty. */
  readonly summary: string;

  constructor(id: number, kind: BlockKind, text: string, language: string, summary: string = '') {
    this.id = id;
    this.kind = kind;
    this.text = text;
    this.language = language;
    this.summary = summary;
  }
}

function isListItem(line: string): boolean {
  return MarkdownSplitter.isListItem(line);
}

/** The block-splitting mode: plain prose, a fence, display math, or details. */
enum SplitMode {
  Prose,
  Fence,
  Math,
  Details
}

export class MarkdownSplitter {
  /**
   * Splits on blank lines outside fenced code. A fence that has not closed yet
   * keeps the rest of the text: the block is still code, not prose that will
   * become code on the next delta. `$$` math and `<details>` behave the same
   * way, and may hold blank lines.
   */
  static split(raw: string): MarkdownBlock[] {
    // Windows line ends first, or "\r\n" leaves stray \r inside lines.
    const normalised = raw.replace(/\r\n/g, '\n').replace(/\r/g, '\n');
    const extracted: FootnoteExtract = Footnotes.extract(normalised);
    const lines = extracted.text.split('\n');
    const blocks: MarkdownBlock[] = [];
    let id = 0;

    let prose: string[] = [];
    let list: string[] = [];
    let buffer: string[] = [];
    let language = '';
    let mode: SplitMode = SplitMode.Prose;
    /** The closing marker for Math mode. */
    let mathClose = '$$';
    /** The open `<details>` depth for Details mode. */
    let detailsDepth = 0;

    const pushProse = (): void => {
      let start = 0;
      let end = prose.length;
      while (start < end && prose[start].trim().length === 0) {
        start += 1;
      }
      while (end > start && prose[end - 1].trim().length === 0) {
        end -= 1;
      }
      if (end > start) {
        blocks.push(new MarkdownBlock(id, BlockKind.Prose, prose.slice(start, end).join('\n'), ''));
        id += 1;
      }
      prose = [];
    };

    const pushList = (): void => {
      if (list.length > 0) {
        blocks.push(new MarkdownBlock(id, BlockKind.List, list.join('\n'), ''));
        id += 1;
      }
      list = [];
    };

    const pushFence = (): void => {
      blocks.push(new MarkdownBlock(id, BlockKind.Code, buffer.join('\n'), language));
      id += 1;
      buffer = [];
      language = '';
      mode = SplitMode.Prose;
    };

    const pushMath = (): void => {
      let latex = buffer.join('\n').trim();
      buffer = [];
      if (latex.startsWith('$$')) {
        latex = latex.substring(2);
        if (latex.endsWith('$$')) {
          latex = latex.substring(0, latex.length - 2);
        }
      } else if (latex.startsWith('\\[')) {
        latex = latex.substring(2);
        if (latex.endsWith('\\]')) {
          latex = latex.substring(0, latex.length - 2);
        }
      }
      blocks.push(new MarkdownBlock(id, BlockKind.Math, latex.trim(), ''));
      id += 1;
      mode = SplitMode.Prose;
    };

    const pushDetails = (): void => {
      const parts: DetailsParts = MarkdownExtras.parseDetails(buffer.join('\n'));
      buffer = [];
      blocks.push(new MarkdownBlock(id, BlockKind.Details, parts.body, '', parts.summary));
      id += 1;
      mode = SplitMode.Prose;
    };

    for (let lineIndex = 0; lineIndex < lines.length; lineIndex++) {
      const line = lines[lineIndex];
      const trimmed = line.replace(/^\s+/, '');

      if (mode === SplitMode.Fence) {
        // A closing fence is a fence line with only marker characters after
        // the first three.
        if (MarkdownSplitter.isFenceClose(trimmed)) {
          pushFence();
          continue;
        }
        buffer.push(line);
        continue;
      }

      if (mode === SplitMode.Math) {
        buffer.push(line);
        if (trimmed.trim().endsWith(mathClose)) {
          pushMath();
        }
        continue;
      }

      if (mode === SplitMode.Details) {
        buffer.push(line);
        const depth = detailsDepth + MarkdownExtras.detailsDepth(line);
        if (depth <= 0) {
          pushDetails();
        } else {
          detailsDepth = depth;
        }
        continue;
      }

      // Prose mode. A fence starts a code block.
      if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
        pushProse();
        pushList();
        mode = SplitMode.Fence;
        language = trimmed.substring(3).trim();
        buffer = [];
        continue;
      }

      // Display math: `$$…$$` or `\[…\]` (only when the bracket body is TeX).
      const bare = trimmed.trim();
      if (bare.startsWith('$$') || TeXProse.opensBracketMath(bare)) {
        const close = bare.startsWith('$$') ? '$$' : '\\]';
        pushProse();
        pushList();
        buffer = [];
        buffer.push(line);
        if (bare.length >= 4 && bare.substring(2).endsWith(close)) {
          pushMath();
        } else {
          mathClose = close;
          mode = SplitMode.Math;
        }
        continue;
      }

      // `<details>…</details>`: a collapsible block that may hold blank lines.
      if (trimmed.toLowerCase().startsWith('<details')) {
        pushProse();
        pushList();
        buffer = [];
        buffer.push(line);
        const depth = MarkdownExtras.detailsDepth(line);
        if (depth <= 0) {
          pushDetails();
        } else {
          detailsDepth = depth;
          mode = SplitMode.Details;
        }
        continue;
      }

      // A GFM table starts at a header row followed by a delimiter row.
      if (TableParser.startsAt(lines, lineIndex)) {
        pushProse();
        pushList();
        const parsed = TableParser.parse(lines, lineIndex);
        // The block's `text` carries the raw table; the renderer reads it with
        // TableParser again. Keeping the raw lines makes the block reusable.
        const rawLines: string[] = [];
        for (let k = 0; k < parsed.lines; k++) {
          rawLines.push(lines[lineIndex + k]);
        }
        blocks.push(new MarkdownBlock(id, BlockKind.Table, rawLines.join('\n'), ''));
        id += 1;
        lineIndex += parsed.lines - 1;
        continue;
      }

      if (isListItem(line)) {
        // A list item ends a paragraph and continues (or starts) a list.
        pushProse();
        list.push(line);
        continue;
      }

      if (line.trim().length === 0) {
        // A blank line ends both a paragraph and a list.
        pushProse();
        pushList();
        continue;
      }

      if (list.length > 0) {
        // A non-item, non-blank line is prose again: close the list first.
        pushList();
      }
      prose.push(line);
    }

    // An unclosed block at the end keeps its kind: the closing marker may be
    // the next delta.
    if (mode === SplitMode.Fence) {
      pushFence();
    } else if (mode === SplitMode.Math) {
      pushMath();
    } else if (mode === SplitMode.Details) {
      pushDetails();
    }
    pushList();
    pushProse();

    if (extracted.notes.length > 0) {
      blocks.push(new MarkdownBlock(id, BlockKind.Footnotes, extracted.notes, ''));
      id += 1;
    }
    return blocks;
  }

  /** Whether a trimmed line closes a fence: markers with only spaces/ticks/tildes after. */
  private static isFenceClose(trimmed: string): boolean {
    if (!trimmed.startsWith('```') && !trimmed.startsWith('~~~')) {
      return false;
    }
    const rest = trimmed.substring(3);
    for (let i = 0; i < rest.length; i++) {
      const ch = rest.charAt(i);
      if (ch !== ' ' && ch !== '`' && ch !== '~') {
        return false;
      }
    }
    return true;
  }

  /** Whether a line looks like a markdown list item. */
  static isListItem(line: string): boolean {
    const trimmed = line.replace(/^\s+/, '');
    if (trimmed.startsWith('- ') || trimmed.startsWith('* ') || trimmed.startsWith('+ ')) {
      return true;
    }
    // Ordered: `1. ` or `1) `
    let i = 0;
    while (i < trimmed.length && trimmed.charAt(i) >= '0' && trimmed.charAt(i) <= '9') {
      i += 1;
    }
    if (i > 0 && i < trimmed.length) {
      const next = trimmed.charAt(i);
      if ((next === '.' || next === ')') && trimmed.charAt(i + 1) === ' ') {
        return true;
      }
    }
    return false;
  }

  /** Plain text of a message, without the fence markers. */
  static plainText(raw: string): string {
    const blocks = MarkdownSplitter.split(raw);
    const parts: string[] = [];
    for (const block of blocks) {
      parts.push(block.text);
    }
    return parts.join('\n\n');
  }
}
