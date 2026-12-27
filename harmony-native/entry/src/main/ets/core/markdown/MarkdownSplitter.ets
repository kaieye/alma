/**
 * Splits message text into top-level blocks: prose, fenced code, and the
 * other block kinds the renderers draw.
 *
 * Port of the block-splitting half of `ios-native/Alma/Markdown/MarkdownBlocks.swift`
 * and `android-native/.../markdown/MarkdownBlocks.kt`, reduced to what the chat
 * list needs to render text with code fences and paragraphs. The full renderer
 * (highlights, math, tables, mermaid) lands later; this is the shape it will
 * consume, and it is pure logic so it can be tested.
 *
 * The rule that matters: a fence stays intact even while its closing ``` has
 * not streamed in yet, so a streaming reply does not flicker from code to
 * prose and back.
 */
import { TableParser } from './TableParser';

export enum BlockKind {
  Prose,
  Code,
  /** A run of bullet or numbered list items. */
  List,
  /** A GFM table. */
  Table
}

export class MarkdownBlock {
  /** Position in the message, stable as blocks are appended while streaming. */
  readonly id: number;
  readonly kind: BlockKind;
  readonly text: string;
  /** The fence's language (```ts -> "ts"), empty for prose. */
  readonly language: string;

  constructor(id: number, kind: BlockKind, text: string, language: string) {
    this.id = id;
    this.kind = kind;
    this.text = text;
    this.language = language;
  }
}

function isListItem(line: string): boolean {
  return MarkdownSplitter.isListItem(line);
}

export class MarkdownSplitter {
  /**
   * Splits on blank lines outside fenced code. A fence that has not closed yet
   * keeps the rest of the text: the block is still code, not prose that will
   * become code on the next delta.
   */
  static split(raw: string): MarkdownBlock[] {
    // Windows line ends first, or "\r\n" leaves stray \r inside lines.
    const text = raw.replace(/\r\n/g, '\n');
    const lines = text.split('\n');
    const blocks: MarkdownBlock[] = [];
    let id = 0;

    let prose: string[] = [];
    let list: string[] = [];
    let fence: string[] = [];
    let language = '';
    let inFence = false;
    let inList = false;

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
      inList = false;
    };

    const pushFence = (): void => {
      blocks.push(new MarkdownBlock(id, BlockKind.Code, fence.join('\n'), language));
      id += 1;
      fence = [];
      inFence = false;
      language = '';
    };

    for (let lineIndex = 0; lineIndex < lines.length; lineIndex++) {
      const line = lines[lineIndex];
      const trimmed = line.replace(/^\s+/, '');
      const fenceLine = trimmed.startsWith('```') || trimmed.startsWith('~~~');

      // A GFM table starts at a header row followed by a delimiter row.
      if (!inFence && TableParser.startsAt(lines, lineIndex)) {
        pushProse();
        pushList();
        const parsed = TableParser.parse(lines, lineIndex);
        // The block's `text` carries the raw table; the renderer reads it with
        // TableParser again. Keeping the raw lines makes the block reusable.
        const raw: string[] = [];
        for (let k = 0; k < parsed.lines; k++) {
          raw.push(lines[lineIndex + k]);
        }
        blocks.push(new MarkdownBlock(id, BlockKind.Table, raw.join('\n'), ''));
        id += 1;
        lineIndex += parsed.lines - 1;
        continue;
      }

      if (inFence) {
        // A closing fence is a fence line with nothing after the ticks.
        if (fenceLine && trimmed.substring(3).trim().length === 0) {
          pushFence();
          continue;
        }
        fence.push(line);
        continue;
      }

      if (fenceLine) {
        // An opening fence ends whatever came before.
        pushProse();
        pushList();
        inFence = true;
        language = trimmed.substring(3).trim();
        fence = [];
        continue;
      }

      if (MarkdownSplitter.isListItem(line)) {
        // A list item ends a paragraph and continues (or starts) a list.
        pushProse();
        inList = true;
        list.push(line);
        continue;
      }

      if (line.trim().length === 0) {
        // A blank line ends both a paragraph and a list.
        pushProse();
        pushList();
        continue;
      }

      if (inList) {
        // A non-item, non-blank line is prose again: close the list first.
        pushList();
      }
      prose.push(line);
    }

    if (inFence) {
      // An unclosed fence at the end is still code: the closing ``` may be
      // the next delta.
      pushFence();
    }
    pushList();
    pushProse();
    return blocks;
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
