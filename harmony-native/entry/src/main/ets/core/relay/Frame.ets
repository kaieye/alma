/**
 * One inner-protocol frame (the JSON object that travels inside the AEAD
 * envelope).
 *
 * ArkTS forbids untyped object literals and index signatures on them, so the
 * frame is a class with the fields the protocol uses plus a typed escape hatch
 * for the open-ended parts (headers, arbitrary keys). `toJson` / `fromJson`
 * convert to and from the wire JSON.
 *
 * The protocol's own frame types (`hreq`, `hres`, `hchunk`, `hend`, `herr`,
 * `hcancel`, `wopen`, `wopened`, `wmsg`, `wclose`, `werr`) only ever carry
 * these fields.
 */
export class Frame {
  /** Frame type: hreq, hres, hchunk, hend, herr, hcancel, wopen, wopened, wmsg, wclose, werr. */
  t: string = '';
  id: string = '';
  /** Handshake / error text. */
  message: string = '';
  method: string = '';
  path: string = '';
  status: number = 0;
  /** `wmsg` text payload. */
  s: string | undefined = undefined;
  /** Raw bytes: request/response bodies, binary `wmsg`. */
  b: Uint8Array | undefined = undefined;
  /** HTTP headers, lower-cased names. */
  headers: Map<string, string> = new Map<string, string>();
  /** Handshake `hi` fields. */
  epk: string = '';
  /** The Mac's proof that a pairing code was replaced (`err`, pairing-replaced). */
  proof: string = '';
  n: string = '';
  cr: string = '';
  ci: string = '';
  code: number = 0;
  reason: string = '';
  /** Handshake feature flags (bin / sb / rw / gz). */
  bin: number = 0;
  sb: number = 0;
  rw: number = 0;
  gz: number = 0;

  toJson(): Record<string, Object> {
    const out: Record<string, Object> = {};
    out['t'] = this.t;
    if (this.id.length > 0) {
      out['id'] = this.id;
    }
    if (this.message.length > 0) {
      out['message'] = this.message;
    }
    if (this.method.length > 0) {
      out['method'] = this.method;
    }
    if (this.path.length > 0) {
      out['path'] = this.path;
    }
    if (this.status > 0) {
      out['status'] = this.status;
    }
    if (this.s !== undefined) {
      out['s'] = this.s;
    }
    if (this.b !== undefined) {
      out['b'] = this.b;
    }
    if (this.headers.size > 0) {
      const headers: Record<string, Object> = {};
      this.headers.forEach((value: string, key: string) => {
        headers[key] = value;
      });
      out['headers'] = headers;
    }
    if (this.epk.length > 0) {
      out['epk'] = this.epk;
    }
    if (this.n.length > 0) {
      out['n'] = this.n;
    }
    if (this.cr.length > 0) {
      out['cr'] = this.cr;
    }
    if (this.proof.length > 0) {
      out['proof'] = this.proof;
    }
    if (this.ci.length > 0) {
      out['ci'] = this.ci;
    }
    if (this.code > 0) {
      out['code'] = this.code;
    }
    if (this.reason.length > 0) {
      out['reason'] = this.reason;
    }
    if (this.bin !== 0) {
      out['bin'] = this.bin;
    }
    if (this.sb !== 0) {
      out['sb'] = this.sb;
    }
    if (this.rw !== 0) {
      out['rw'] = this.rw;
    }
    if (this.gz !== 0) {
      out['gz'] = this.gz;
    }
    return out;
  }

  /** Reads a frame from a parsed JSON object (unknown keys ignored). */
  static fromJson(raw: Record<string, Object>): Frame {
    const frame = new Frame();
    frame.t = Frame.str(raw, 't');
    frame.id = Frame.str(raw, 'id');
    frame.message = Frame.str(raw, 'message');
    frame.method = Frame.str(raw, 'method');
    frame.path = Frame.str(raw, 'path');
    frame.status = Frame.num(raw, 'status');
    const s = raw['s'];
    if (typeof s === 'string') {
      frame.s = s as string;
    }
    const b = raw['b'];
    if (b instanceof Uint8Array) {
      frame.b = b as Uint8Array;
    }
    const headers = raw['headers'];
    if (headers !== undefined && typeof headers === 'object') {
      const obj = headers as Record<string, Object>;
      for (const key of Object.keys(obj)) {
        const value = obj[key];
        if (typeof value === 'string') {
          frame.headers.set(key, value as string);
        }
      }
    }
    frame.epk = Frame.str(raw, 'epk');
    frame.n = Frame.str(raw, 'n');
    frame.cr = Frame.str(raw, 'cr');
    frame.proof = Frame.str(raw, 'proof');
    frame.ci = Frame.str(raw, 'ci');
    frame.code = Frame.num(raw, 'code');
    frame.reason = Frame.str(raw, 'reason');
    frame.bin = Frame.num(raw, 'bin');
    frame.sb = Frame.num(raw, 'sb');
    frame.rw = Frame.num(raw, 'rw');
    frame.gz = Frame.num(raw, 'gz');
    return frame;
  }

  private static str(raw: Record<string, Object>, key: string): string {
    const v = raw[key];
    return typeof v === 'string' ? v as string : '';
  }

  private static num(raw: Record<string, Object>, key: string): number {
    const v = raw[key];
    return typeof v === 'number' ? v as number : 0;
  }
}
