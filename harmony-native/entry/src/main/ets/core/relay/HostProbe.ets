import { http } from '@kit.NetworkKit';
import { PairingLink } from '../../features/pairing/PairingLink';
import { RelayCrypto } from './RelayCrypto';
import { Logger } from '../../platform/Logger';

/** What the probe learned, which is all the pairing screen needs to show. */
export enum HostPresence {
  /** The host answered. */
  Online,
  /** The relay answered and said the desktop is not dialled in. */
  Offline,
  /** No answer: no network, or the relay could not be reached. Nothing is known. */
  Unknown
}

/** What `/api/health` says about the host itself. */
export class HostIdentity {
  name: string | undefined = undefined;
  deviceId: string | undefined = undefined;
  noDisplay: boolean = false;
}

/**
 * Whether the host in a pairing link can be reached — without opening the
 * encrypted tunnel.
 *
 * Two different questions, exactly as the other clients ask them
 * (`android-native/.../pairing/PairingPresence.kt:48-63`,
 * `ios-native/Alma/Pairing/PairingPresence.swift:60-69`):
 *
 *   plaintext link: GET <target>/api/health, 2xx means online
 *   E2E link:       GET <relay>/c/<routingToken>/__alma_presence__ and read
 *                   the `x-alma-tunnel-offline` header
 *
 * The E2E probe needs no session keys — only the routing token — so it works
 * before the tunnel exists. That makes "can I see my computer?" answerable now,
 * while sending and streaming wait for the tunnel.
 */
export class HostProbe {
  private static readonly OFFLINE_HEADER: string = 'x-alma-tunnel-offline';
  private static readonly TIMEOUT_MS: number = 8000;

  /**
   * Resolves rather than rejects: a probe failing is information ("unknown"),
   * not an exception the pairing screen has to catch.
   */
  static async probe(link: PairingLink): Promise<HostProbeResult> {
    const url = await HostProbe.url(link);
    if (url === undefined) {
      return new HostProbeResult(HostPresence.Unknown, undefined);
    }

    const request = http.createHttp();
    try {
      const response = await request.request(url, {
        method: http.RequestMethod.GET,
        connectTimeout: HostProbe.TIMEOUT_MS,
        readTimeout: HostProbe.TIMEOUT_MS,
        expectDataType: http.HttpDataType.STRING
      });

      if (link.e2e) {
        // The relay answers whether or not the desktop is dialled in; the
        // header is the answer.
        const offline = response.header[HostProbe.OFFLINE_HEADER] !== undefined;
        return new HostProbeResult(offline ? HostPresence.Offline : HostPresence.Online, undefined);
      }

      if (response.responseCode >= 200 && response.responseCode <= 299) {
        return new HostProbeResult(HostPresence.Online, HostProbe.readIdentity(response.result));
      }
      return new HostProbeResult(HostPresence.Offline, undefined);
    } catch (e) {
      Logger.warn(`probe failed: ${JSON.stringify(e)}`);
      // For a plaintext link a failed request means unreachable; for a relay
      // link nothing is known (the relay itself may be down).
      return new HostProbeResult(link.e2e ? HostPresence.Unknown : HostPresence.Offline, undefined);
    } finally {
      request.destroy();
    }
  }

  /**
   * The URL to ask, or undefined when the link cannot address anything.
   * The relay's path prefix is kept, so a self-hosted relay behind a reverse
   * proxy is dialled where it actually answers.
   */
  private static async url(link: PairingLink): Promise<string | undefined> {
    if (!link.e2e) {
      return `${link.target.replace(/\/+$/, '')}/api/health`;
    }
    if (link.code.length === 0) {
      return undefined;
    }
    const token = await RelayCrypto.routingToken(link.code);
    if (token === undefined || token.length === 0) {
      // Without the token the relay cannot be addressed; report "no URL" so the
      // caller says "cannot tell" rather than dialing a wrong door.
      return undefined;
    }
    const target = link.target;
    const secure = target.startsWith('http://') || target.startsWith('ws://') ? 'http' : 'https';
    const origin = target.replace(/^https?:\/\//, '').replace(/^wss?:\/\//, '').replace(/\/+$/, '');
    return `${secure}://${origin}/c/${token}/__alma_presence__`;
  }

  private static readIdentity(result: string | Object | ArrayBuffer): HostIdentity | undefined {
    if (typeof result !== 'string') {
      return undefined;
    }
    // A typed view of the health payload; ArkTS forbids `any`/`unknown`, so the
    // fields it reads are named rather than indexed dynamically.
    const parsed = JSON.parse(result) as HealthPayload;
    const identity = new HostIdentity();
    identity.name = parsed.name;
    identity.deviceId = parsed.deviceId;
    identity.noDisplay = parsed.display === false;
    return identity;
  }
}

/**
 * The fields of `GET /api/health` this client reads
 * (`android-native/.../pairing/PairingPresence.kt` `MacIdentity`).
 */
interface HealthPayload {
  name?: string;
  deviceId?: string;
  display?: boolean;
}

export class HostProbeResult {
  readonly presence: HostPresence;
  readonly identity: HostIdentity | undefined;

  constructor(presence: HostPresence, identity: HostIdentity | undefined) {
    this.presence = presence;
    this.identity = identity;
  }
}
