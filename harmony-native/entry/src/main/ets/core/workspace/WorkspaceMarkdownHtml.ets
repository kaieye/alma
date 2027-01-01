import { BlockKind, MarkdownBlock, MarkdownSplitter } from '../markdown/MarkdownSplitter';
import { InlineMarkdown, InlineSpan, InlineStyle } from '../markdown/InlineMarkdown';
import { TableParser } from '../markdown/TableParser';

/** A small, self-contained Markdown page for files opened from Workspace. */
export class WorkspaceMarkdownHtml {
  static render(source: string, dark: boolean): string {
    const blocks = MarkdownSplitter.split(source);
    let body = '';
    for (const block of blocks) {
      body += WorkspaceMarkdownHtml.block(block);
    }
    const background = dark ? '#17181b' : '#ffffff';
    const foreground = dark ? '#e6e7eb' : '#24262a';
    const muted = dark ? '#a9abb3' : '#62666e';
    const border = dark ? '#34363d' : '#dedfe3';
    return '<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=3">'
      + '<style>html,body{margin:0;min-height:100%;background:' + background + ';color:' + foreground + ';}'
      + 'body{font:16px/1.55 system-ui,-apple-system,sans-serif;padding:16px;overflow-wrap:anywhere;}'
      + 'p{margin:0 0 14px}h1,h2,h3,h4,h5,h6{line-height:1.25;margin:22px 0 10px}'
      + 'h1{font-size:1.65em}h2{font-size:1.4em}h3{font-size:1.2em}'
      + 'a{color:#4b8cf5;text-decoration:underline}code,pre{font-family:ui-monospace,monospace}'
      + 'code{font-size:.92em;background:' + (dark ? '#292b30' : '#f0f1f3') + ';padding:1px 4px;border-radius:4px}'
      + 'pre{white-space:pre-wrap;overflow-wrap:anywhere;background:' + (dark ? '#22242a' : '#f4f5f7')
      + ';border:1px solid ' + border + ';border-radius:9px;padding:12px;color:' + foreground + '}'
      + 'blockquote{margin:0 0 14px;padding:2px 0 2px 12px;border-left:3px solid #8a8f99;color:' + muted + '}'
      + 'ul,ol{padding-left:24px;margin:0 0 14px}li{padding:2px 0}table{border-collapse:collapse;display:block;overflow:auto;margin:0 0 14px}'
      + 'th,td{border:1px solid ' + border + ';padding:7px 9px;text-align:left}summary{cursor:pointer;font-weight:600}'
      + 'details{border:1px solid ' + border + ';border-radius:9px;padding:10px 12px;margin:0 0 14px}'
      + '</style></head><body>' + body + '</body></html>';
  }

  static escapeHtml(value: string): string {
    return value.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;').replace(/'/g, '&#39;');
  }

  private static block(block: MarkdownBlock): string {
    switch (block.kind) {
      case BlockKind.Code:
        return '<pre><code>' + WorkspaceMarkdownHtml.escapeHtml(block.text) + '</code></pre>';
      case BlockKind.List:
        return WorkspaceMarkdownHtml.list(block.text);
      case BlockKind.Table:
        return WorkspaceMarkdownHtml.table(block.text);
      case BlockKind.Math:
        return '<pre>' + WorkspaceMarkdownHtml.escapeHtml(block.text) + '</pre>';
      case BlockKind.Details:
        return '<details><summary>' + WorkspaceMarkdownHtml.inline(block.summary) + '</summary>'
          + WorkspaceMarkdownHtml.prose(block.text) + '</details>';
      case BlockKind.Footnotes:
        return WorkspaceMarkdownHtml.prose(block.text);
      case BlockKind.Prose:
      default:
        return WorkspaceMarkdownHtml.prose(block.text);
    }
  }

  private static prose(raw: string): string {
    const paragraphs: string[] = [];
    for (const line of raw.split('\n')) {
      const heading = /^(#{1,6})\s+(.+)$/.exec(line.trim());
      if (heading !== null) {
        const level = heading[1].length;
        paragraphs.push(`<h${level}>${WorkspaceMarkdownHtml.inline(heading[2])}</h${level}>`);
      } else if (line.trim().startsWith('>')) {
        paragraphs.push('<blockquote>' + WorkspaceMarkdownHtml.inline(line.trim().replace(/^>\s?/, '')) + '</blockquote>');
      } else {
        paragraphs.push('<p>' + WorkspaceMarkdownHtml.inline(line) + '</p>');
      }
    }
    return paragraphs.join('');
  }

  private static list(raw: string): string {
    const lines = raw.split('\n');
    const numbered = /^\s*\d+[.)]\s+/.test(lines[0] ?? '');
    const tag = numbered ? 'ol' : 'ul';
    let html = `<${tag}>`;
    for (const line of lines) {
      const item = line.replace(/^\s*(?:[-*+]\s+|\d+[.)]\s+)/, '');
      html += '<li>' + WorkspaceMarkdownHtml.inline(item) + '</li>';
    }
    return html + `</${tag}>`;
  }

  private static table(raw: string): string {
    const lines = raw.split('\n');
    const consumed = TableParser.parse(lines, 0);
    const rows = consumed.table.rows;
    let html = '<table><thead><tr>';
    for (const cell of consumed.table.header) {
      html += '<th>' + WorkspaceMarkdownHtml.inline(cell) + '</th>';
    }
    html += '</tr></thead><tbody>';
    for (const row of rows) {
      html += '<tr>';
      for (const cell of row) {
        html += '<td>' + WorkspaceMarkdownHtml.inline(cell) + '</td>';
      }
      html += '</tr>';
    }
    return html + '</tbody></table>';
  }

  private static inline(raw: string): string {
    let result = '';
    for (const span of InlineMarkdown.parse(raw)) {
      result += WorkspaceMarkdownHtml.span(span);
    }
    return result;
  }

  private static span(span: InlineSpan): string {
    const text = WorkspaceMarkdownHtml.escapeHtml(span.text);
    switch (span.style) {
      case InlineStyle.Bold:
        return '<strong>' + text + '</strong>';
      case InlineStyle.Italic:
        return '<em>' + text + '</em>';
      case InlineStyle.Code:
        return '<code>' + text + '</code>';
      case InlineStyle.Math:
        return '<code>' + WorkspaceMarkdownHtml.escapeHtml(`${span.mathOpen}${span.text}${span.mathClose}`) + '</code>';
      case InlineStyle.Link:
        return /^https?:\/\//i.test(span.href)
          ? `<a href="${WorkspaceMarkdownHtml.escapeHtml(span.href)}">${text}</a>` : text;
      case InlineStyle.Plain:
      default:
        return text;
    }
  }
}
