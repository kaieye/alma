/**
 * The pairing link a host shows as a QR code (and the user can paste).
 *
 * Two shapes, identical to `ios-native/Alma/Pairing/PairingLink.swift` and
 * `android-native/.../pairing/PairingLink.kt`:
 *
 *   plaintext: alma://connect?u=<https relay connect URL>
 *   encrypted: alma://connect?u=<relay origin>&k=<connect code>&e2e=1
 *
 * Two rules that are easy to get wrong, and that both clients share:
 * `e2e` counts only when the value is exactly "1" *and* `k` is non-empty (a
 * link with `e2e=1` and no code is a plaintext pairing), and any failure
 * collapses into one message rather than naming what was wrong.
 */
export class PairingLink {
  /** Relay origin (E2E) or the full connect URL (plaintext). */
  readonly target: string;
  readonly e2e: boolean;
  readonly code: string;

  constructor(target: string, e2e: boolean, code: string) {
    this.target = target;
    this.e2e = e2e;
    this.code = code;
  }

  /** What the phone calls this host before it learns the host's own name. */
  host(): string {
    return PairingLink.hostOf(this.target);
  }

  /**
   * Parses a raw code or pasted link. Returns undefined for anything that is
   * not a usable Alma pairing link — the caller shows one message for all of
   * them, as both existing clients do.
   */
  static parse(raw: string): PairingLink | undefined {
    const trimmed = raw.trim();
    const route = PairingLink.routeOf(trimmed);
    if (route !== 'connect') {
      return undefined;
    }

    const query = PairingLink.queryOf(trimmed);
    const params = PairingLink.decodeParams(query);
    const u = params.get('u');
    if (u === undefined || u.length === 0) {
      return undefined;
    }

    const scheme = PairingLink.schemeOf(u);
    if (scheme !== 'https' && scheme !== 'http') {
      return undefined;
    }

    const e2e = params.get('e2e') === '1';
    const code = params.get('k') ?? '';
    // `e2e=1` without a code is a plaintext pairing, not an error.
    return new PairingLink(u, e2e && code.length > 0, code);
  }

  private static routeOf(url: string): string {
    const withoutScheme = url.replace(/^alma:/i, '');
    if (withoutScheme === url) {
      return '';
    }
    // `alma://connect` puts the route in the authority, `alma:connect` in the
    // path; both are the same link.
    const head = withoutScheme.replace(/^\/\//, '').split('?')[0].split('#')[0];
    return head.replace(/^\/+|\/+$/g, '').toLowerCase();
  }

  private static queryOf(url: string): string {
    const at = url.indexOf('?');
    if (at < 0) {
      return '';
    }
    const rest = url.substring(at + 1);
    const hash = rest.indexOf('#');
    return hash < 0 ? rest : rest.substring(0, hash);
  }

  private static decodeParams(query: string): Map<string, string> {
    const params: Map<string, string> = new Map<string, string>();
    if (query.length === 0) {
      return params;
    }
    const pairs: string[] = query.split('&');
    for (const pair of pairs) {
      if (pair.length === 0) {
        continue;
      }
      const eq = pair.indexOf('=');
      const name = eq < 0 ? pair : pair.substring(0, eq);
      const value = eq < 0 ? '' : pair.substring(eq + 1);
      // Percent-decoding can throw on malformed input; both clients settle for
      // the same single error message instead of surfacing the decoder.
      const decodedName = PairingLink.decodeComponent(name);
      if (decodedName === undefined) {
        return new Map<string, string>();
      }
      const decodedValue = PairingLink.decodeComponent(value);
      if (decodedValue === undefined) {
        return new Map<string, string>();
      }
      if (!params.has(decodedName)) {
        params.set(decodedName, decodedValue);
      }
    }
    return params;
  }

  private static decodeComponent(value: string): string | undefined {
    // `+` is not a space in a URI query for the desktop's generator, so only
    // real percent escapes are decoded (Android replaces '+' with '%2B' to the
    // same effect).
    try {
      return decodeURIComponent(value.replace(/\+/g, '%2B'));
    } catch (e) {
      return undefined;
    }
  }

  private static schemeOf(url: string): string {
    const colon = url.indexOf(':');
    if (colon <= 0) {
      return '';
    }
    return url.substring(0, colon).toLowerCase();
  }

  private static hostOf(url: string): string {
    const afterScheme = url.replace(/^[a-z][a-z0-9+.-]*:/i, '');
    if (afterScheme === url) {
      return url;
    }
    const hostPart = afterScheme.replace(/^\/\//, '').split(/[/?#]/)[0];
    if (hostPart.length === 0) {
      return url;
    }
    // Drop any userinfo before the host.
    const at = hostPart.lastIndexOf('@');
    return at < 0 ? hostPart : hostPart.substring(at + 1);
  }
}
