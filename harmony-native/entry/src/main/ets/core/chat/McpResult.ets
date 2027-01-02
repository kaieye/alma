/** Formats an MCP tool result as the text the phone clients show. */
export class McpResult {
  private static readonly fields: string[] = ['content', 'structuredContent', 'isError', '_meta'];

  static text(output: Object | undefined): string | undefined {
    if (output === undefined || output === null) return undefined;
    let blocks: Object[] | undefined = undefined;
    let structured: Record<string, Object> | undefined = undefined;
    if (Array.isArray(output)) {
      if ((output as Object[]).length === 0) return undefined;
      blocks = output as Object[];
    } else {
      const record = output as Record<string, Object>;
      for (const key of Object.keys(record)) {
        if (McpResult.fields.indexOf(key) < 0) return undefined;
      }
      if (!Array.isArray(record['content'])) return undefined;
      blocks = record['content'] as Object[];
      const value = record['structuredContent'];
      if (value !== undefined && value !== null && typeof value === 'object' && !Array.isArray(value)) {
        structured = value as Record<string, Object>;
      }
    }
    const parts: string[] = [];
    for (const block of blocks) {
      const words = McpResult.words(block);
      if (words === undefined) return undefined;
      const trimmed = McpResult.trimNewlines(words);
      if (trimmed.trim().length > 0) parts.push(trimmed);
    }
    let text = parts.join('\n');
    const parsed = McpResult.parseJson(text);
    if (parsed !== undefined) text = McpResult.jsonText(parsed, 2, 0);
    const more = structured === undefined || McpResult.sameJson(parsed, structured)
      ? '' : McpResult.rest(structured, text);
    if (text.length === 0) return more;
    return more.length === 0 ? text : `${text}\n\n${more}`;
  }

  private static words(block: Object): string | undefined {
    if (block === null || typeof block !== 'object' || Array.isArray(block)) return undefined;
    const record = block as Record<string, Object>;
    const type = record['type'];
    if (typeof type !== 'string') return undefined;
    const kind = (mime: Object | undefined): string => {
      const label = typeof mime === 'string' && (mime as string).length > 0 ? mime as string : type as string;
      return `[${label}]`;
    };
    if (type === 'text') return typeof record['text'] === 'string' ? record['text'] as string : '';
    if (type === 'image' || type === 'audio') return kind(record['mimeType']);
    if (type === 'resource_link') return typeof record['uri'] === 'string' ? record['uri'] as string : undefined;
    if (type === 'resource') {
      const resource = record['resource'];
      if (resource === undefined || resource === null || typeof resource !== 'object' || Array.isArray(resource)) {
        return kind(undefined);
      }
      const value = resource as Record<string, Object>;
      for (const key of ['text', 'uri']) {
        if (typeof value[key] === 'string' && (value[key] as string).length > 0) return value[key] as string;
      }
      return kind(value['mimeType']);
    }
    return undefined;
  }

  private static parseJson(text: string): Object | undefined {
    const trimmed = text.trim();
    if (trimmed.length === 0 || (trimmed[0] !== '{' && trimmed[0] !== '[')) return undefined;
    try {
      return JSON.parse(trimmed) as Object;
    } catch (error) {
      return undefined;
    }
  }

  private static trimNewlines(text: string): string {
    let start = 0;
    let end = text.length;
    while (start < end && (text[start] === '\r' || text[start] === '\n')) start++;
    while (end > start && (text[end - 1] === '\r' || text[end - 1] === '\n')) end--;
    return text.substring(start, end);
  }

  private static sameJson(left: Object | undefined, right: Record<string, Object>): boolean {
    if (left === undefined || left === null || Array.isArray(left)) return false;
    return McpResult.jsonText(left, 0, 0) === McpResult.jsonText(right as Object, 0, 0);
  }

  private static rest(structured: Record<string, Object>, text: string): string {
    const lines: string[] = [];
    for (const key of Object.keys(structured).sort()) {
      const value = structured[key];
      if (value === undefined || value === null) continue;
      if (typeof value === 'string') {
        const words = (value as string).trim();
        if (words.length === 0 || text.indexOf(words) >= 0) continue;
        lines.push(`${key}:${words.indexOf('\n') >= 0 ? '\n' : ' '}${words}`);
        continue;
      }
      const serialized = McpResult.jsonText(value as Object, 0, 0);
      lines.push(`${key}:${serialized.indexOf('\n') >= 0 ? '\n' : ' '}${serialized}`);
    }
    return lines.join('\n');
  }

  private static jsonText(value: Object, spaces: number, depth: number): string {
    if (value === null) return 'null';
    if (Array.isArray(value)) {
      const items = value as Object[];
      if (items.length === 0) return '[]';
      const rows: string[] = [];
      for (const item of items) rows.push(McpResult.jsonText(item, spaces, depth + 1));
      if (spaces === 0) return `[${rows.join(',')}]`;
      const inner = McpResult.indent(spaces * (depth + 1));
      const outer = McpResult.indent(spaces * depth);
      return `[\n${inner}${rows.join(`,\n${inner}`)}\n${outer}]`;
    }
    if (typeof value === 'object') {
      const record = value as Record<string, Object>;
      const keys = Object.keys(record).sort();
      if (keys.length === 0) return '{}';
      const rows: string[] = [];
      for (const key of keys) {
        const prefix = `${JSON.stringify(key)}:${spaces === 0 ? '' : ' '}`;
        rows.push(`${prefix}${McpResult.jsonText(record[key], spaces, depth + 1)}`);
      }
      if (spaces === 0) return `{${rows.join(',')}}`;
      const inner = McpResult.indent(spaces * (depth + 1));
      const outer = McpResult.indent(spaces * depth);
      return `{\n${inner}${rows.join(`,\n${inner}`)}\n${outer}}`;
    }
    const encoded = JSON.stringify(value);
    return encoded === undefined ? 'null' : encoded;
  }

  private static indent(spaces: number): string {
    let value = '';
    for (let index = 0; index < spaces; index++) value += ' ';
    return value;
  }
}
