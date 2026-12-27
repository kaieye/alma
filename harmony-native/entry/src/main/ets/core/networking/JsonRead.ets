/**
 * Small typed accessors over a decoded JSON object, for the handoff wire
 * shapes (`HandoffQuestions.ets` / `HandoffApprovals.ets`).
 *
 * `AlmaApi` has its own copy of these; the handoff parsers live in their own
 * files so they stay pure (no `@kit` imports) and can be unit-tested on the
 * host previewer, and importing `AlmaApi` here would be a cycle.
 */
export class JsonRead {
  static string(obj: Record<string, Object> | undefined, key: string): string | undefined {
    if (obj === undefined) {
      return undefined;
    }
    const value = obj[key];
    return typeof value === 'string' ? value as string : undefined;
  }

  static bool(obj: Record<string, Object> | undefined, key: string): boolean | undefined {
    if (obj === undefined) {
      return undefined;
    }
    const value = obj[key];
    return typeof value === 'boolean' ? value as boolean : undefined;
  }

  static object(obj: Record<string, Object> | undefined, key: string): Record<string, Object> | undefined {
    if (obj === undefined) {
      return undefined;
    }
    const value = obj[key];
    if (value === undefined || value === null || typeof value !== 'object' || Array.isArray(value)) {
      return undefined;
    }
    return value as Record<string, Object>;
  }

  /** The array's entries, with non-object entries dropped. */
  static objects(obj: Record<string, Object> | undefined, key: string): Record<string, Object>[] {
    const out: Record<string, Object>[] = [];
    if (obj === undefined) {
      return out;
    }
    const value = obj[key];
    if (!Array.isArray(value)) {
      return out;
    }
    for (const entry of value as Object[]) {
      if (entry !== undefined && entry !== null && typeof entry === 'object' && !Array.isArray(entry)) {
        out.push(entry as Record<string, Object>);
      }
    }
    return out;
  }

  /** Decodes a text frame as a JSON object, or undefined when it is not one. */
  static parseObject(text: string): Record<string, Object> | undefined {
    try {
      const parsed = JSON.parse(text) as Object;
      if (parsed === undefined || parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
        return undefined;
      }
      return parsed as Record<string, Object>;
    } catch (e) {
      return undefined;
    }
  }
}
