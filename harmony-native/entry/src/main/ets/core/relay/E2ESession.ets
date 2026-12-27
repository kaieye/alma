import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { AeadStream } from './AeadStream';
import { InnerFrame } from './InnerFrame';
import { Frame } from './Frame';
import { RelayCrypto, EphemeralKey, SessionKeys } from './RelayCrypto';
import { PairingReplaced } from './PairingReplaced';
import { Logger } from '../../platform/Logger';

/**
 * The relay E2E handshake and frame pump, initiator side.
 *
 * Port of `shared/lib/relayE2E/session.ts`, phone role only. The desktop
 * responder is `electron/relay-e2e-responder.ts` and speaks the same protocol:
 *
 *   ── hi {epk, n, bin} ─────────────▶
 *   ◀────────────── hi {epk, n, cr} ──
 *   verify cr (proves the peer knew the code)
 *   ── ok {ci} ──────────────────────▶
 *   ═══════════ AEAD data frames ═══════
 *
 * A wrong confirm tag means a wrong code or a man-in-the-middle relay, so the
 * session fails instead of continuing with keys the peer did not prove.
 */
export enum SessionState {
  Idle,
  AwaitHi,
  Ready,
  Failed
}

export class E2ESessionOptions {
  code: string = '';
  send: (data: Uint8Array | string) => void = () => {};
  onReady: () => void = () => {};
  onFrame: (frame: Frame) => void = () => {};
  onError: (message: string) => void = () => {};
  /** Offer binary inner frames; the peer accepts or ignores it. */
  binaryFrames: boolean = true;
  /** Offer streamed request bodies (not implemented yet; do not offer). */
  streamedBodies: boolean = false;
  /** Offer the response window (not implemented yet; do not offer). */
  responseWindow: boolean = false;
  /** Offer raw-deflate on binary wmsg text (not implemented; do not offer). */
  compressFrames: boolean = false;
}

export class E2ESession {
  private readonly opts: E2ESessionOptions;
  private state: SessionState = SessionState.Idle;
  private eph: EphemeralKey | undefined = undefined;
  private myNonce: Uint8Array = new Uint8Array(16);
  private keys: SessionKeys | undefined = undefined;
  private sendStream: AeadStream | undefined = undefined;
  private recvStream: AeadStream | undefined = undefined;
  private binary: boolean = false;
  private outbox: Frame[] = [];
  /** Serialises outgoing encryption so frames leave in counter order. */
  private outgoing: Promise<void> = Promise.resolve();
  /** Serialises incoming processing so frames decrypt in arrival order. */
  private incoming: Promise<void> = Promise.resolve();

  constructor(opts: E2ESessionOptions) {
    this.opts = opts;
  }

  /** Initiator: kick off the handshake once the socket is open. */
  async start(): Promise<void> {
    this.eph = await RelayCrypto.generateEphemeralKey();
    if (this.eph === undefined) {
      this.fail('No ephemeral key: the device crypto is unavailable');
      return;
    }
    this.myNonce = RelayCrypto.randomNonce16();
    this.state = SessionState.AwaitHi;
    const hi = new Frame();
    hi.t = 'hi';
    hi.epk = RelayCrypto.base64UrlEncode(this.eph.publicKeyRaw);
    hi.n = RelayCrypto.base64UrlEncode(this.myNonce);
    if (this.opts.binaryFrames) {
      hi.bin = 1;
    }
    if (this.opts.streamedBodies) {
      hi.sb = 1;
    }
    if (this.opts.responseWindow) {
      hi.rw = 1;
    }
    if (this.opts.binaryFrames && this.opts.compressFrames) {
      hi.gz = 1;
    }
    this.opts.send(JSON.stringify(hi.toJson()));
  }

  isReady(): boolean {
    return this.state === SessionState.Ready;
  }

  usesBinaryFrames(): boolean {
    return this.binary;
  }

  /** Queue (pre-handshake) or send (post-handshake) an inner frame. */
  async sendFrame(frame: Frame): Promise<void> {
    if (this.state === SessionState.Failed) {
      return;
    }
    if (this.state !== SessionState.Ready || this.sendStream === undefined) {
      this.outbox.push(frame);
      return;
    }
    const work = this.outgoing.then(async () => {
      if (this.state === SessionState.Failed || this.sendStream === undefined) {
        return;
      }
      const sealed = await this.sendStream.seal(InnerFrame.encode(frame, this.binary));
      if (sealed === undefined) {
        this.fail('Could not seal a frame');
        return;
      }
      this.opts.send(sealed);
    });
    this.outgoing = work.catch((e: Error) => {
      this.fail(e.message);
    });
    return work;
  }

  /** Feed one WebSocket message: a handshake string or a binary AEAD frame. */
  onMessage(data: Uint8Array | string): Promise<void> {
    this.incoming = this.incoming.then(() => this.consume(data));
    return this.incoming;
  }

  private async consume(data: Uint8Array | string): Promise<void> {
    if (this.state === SessionState.Failed) {
      return;
    }
    try {
      if (typeof data === 'string') {
        await this.onHandshake(data);
        return;
      }
      if (this.recvStream === undefined) {
        return; // stray data before ready
      }
      const plaintext = await this.recvStream.open(data);
      if (plaintext === undefined) {
        // A replay, or a frame too old for the window: drop it and keep going.
        return;
      }
      const frame = InnerFrame.decode(plaintext);
      if (frame !== undefined) {
        this.opts.onFrame(frame);
      }
    } catch (e) {
      this.fail(e instanceof Error ? e.message : String(e));
    }
  }

  private async onHandshake(text: string): Promise<void> {
    let raw: Record<string, Object>;
    try {
      raw = JSON.parse(text) as Record<string, Object>;
    } catch (e) {
      this.fail('Malformed handshake message');
      return;
    }
    const msg = Frame.fromJson(raw);

    if (msg.t === 'err') {
      // The Mac retired this code: it signs "alma-pairing-replaced" with the
      // old code over our nonce. Only the code's holder can make the proof,
      // so the relay cannot talk the phone into giving up a pairing. The
      // error text is the one the other clients show (`PAIRING_REPLACED_ERROR`).
      if (PairingReplaced.isPairingReplaced(msg.message, msg.proof.length > 0 ? msg.proof : undefined,
        this.opts.code, this.myNonce)) {
        this.fail(PairingReplaced.ERROR_TEXT);
        return;
      }
      this.fail(`Peer rejected handshake: ${msg.message.length > 0 ? msg.message : 'unknown'}`);
      return;
    }

    if (this.state !== SessionState.AwaitHi || msg.t !== 'hi') {
      return;
    }

    const peerEpkText = msg.epk;
    const peerNonceText = msg.n;
    const confirmText = msg.cr;
    if (peerEpkText.length === 0 || peerNonceText.length === 0 || confirmText.length === 0) {
      this.fail('Malformed handshake hi');
      return;
    }
    const peerPoint = RelayCrypto.base64UrlDecode(peerEpkText);
    const peerNonce = RelayCrypto.base64UrlDecode(peerNonceText);
    const peerConfirm = RelayCrypto.base64UrlDecode(confirmText);
    if (peerPoint === undefined || peerNonce === undefined || peerConfirm === undefined || this.eph === undefined) {
      this.fail('Malformed handshake hi');
      return;
    }

    // Both sides use the same negotiated features.
    this.binary = this.opts.binaryFrames && msg.bin === 1;

    const secret = await RelayCrypto.sharedSecret(this.eph, peerPoint);
    if (secret === undefined) {
      this.fail('Could not derive the shared secret');
      return;
    }
    const transcript = await RelayCrypto.transcriptHash(this.eph.publicKeyRaw, peerPoint, this.myNonce, peerNonce);
    if (transcript === undefined) {
      this.fail('Could not hash the handshake transcript');
      return;
    }
    const keys = await RelayCrypto.deriveSessionKeys(secret, this.opts.code, transcript);
    if (keys === undefined) {
      this.fail('Could not derive the session keys');
      return;
    }

    // The responder's confirm tag proves it knew the code: a MITM relay
    // cannot produce it because it never sees the code.
    if (!RelayCrypto.timingSafeEqual(peerConfirm, keys.confirmResponder)) {
      this.fail('Handshake authentication failed (wrong code or man-in-the-middle)');
      this.opts.send(JSON.stringify({ t: 'err', message: 'auth-failed' }));
      return;
    }

    this.keys = keys;
    const ok = new Frame();
    ok.t = 'ok';
    ok.ci = RelayCrypto.base64UrlEncode(keys.confirmInitiator);
    this.opts.send(JSON.stringify(ok.toJson()));

    // initiator: sends with c2s, receives with s2c
    this.sendStream = new AeadStream(keys.c2s);
    this.recvStream = new AeadStream(keys.s2c);
    this.state = SessionState.Ready;
    this.opts.onReady();
    const queued = this.outbox;
    this.outbox = [];
    for (const frame of queued) {
      await this.sendFrame(frame);
    }
  }

  private fail(message: string): void {
    if (this.state === SessionState.Failed) {
      return;
    }
    this.state = SessionState.Failed;
    Logger.warn(`e2e session failed: ${message}`);
    this.opts.onError(message);
  }
}
