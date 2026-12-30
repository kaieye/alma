/** The plain preview used for a Board card row, matching iOS BoardText.plain
 *  and Android BoardText.plain. The full card body remains Markdown source. */
export class BoardText {
  static plain(markdown: string): string {
    let text = markdown.substring(0, 4000);
    text = text.replace(/<!--[\s\S]*?-->/g, '');
    text = text.replace(/^[ \t]*(?:```|~~~).*$/gm, '');
    text = text.replace(/!\[([^\]]*)\]\([^)]*\)/g, '');
    text = text.replace(/\[([^\]]+)\]\([^)]*\)/g, '$1');
    text = text.replace(/<\/?(?:details|summary|img|br|p|div|span|sub|sup|kbd|b|i|em|strong|a|picture|source|video|hr)\b[^>]*>/gi, ' ');
    text = text.replace(/^[ \t]*(?:[-*_][ \t]*){3,}$/gm, '');
    text = text.replace(/^[ \t]*#{1,6}[ \t]+/gm, '');
    text = text.replace(/^[ \t]*(?:>[ \t]?)+/gm, '');
    text = text.replace(/^[ \t]*(?:[-*+]|\d+[.)])[ \t]+(?:\[[ xX]\][ \t]+)?/gm, '');
    text = text.replace(/\*\*([^*\n]+)\*\*/g, '$1');
    text = text.replace(/__([^_\n]+)__/g, '$1');
    text = text.replace(/~~([^~\n]+)~~/g, '$1');
    text = text.replace(/\*([^*\s][^*\n]*)\*/g, '$1');
    text = text.replace(/`+/g, '');
    return text.trim().replace(/\s+/g, ' ');
  }
}
