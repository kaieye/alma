import { PairingLink } from './PairingLink';

/**
 * The host this phone is paired with, once one exists.
 *
 * Shape follows `ios-native/Alma/Pairing/PairingLink.swift`'s `Pairing` and
 * `android-native/.../PairingLink.kt`'s `Pairing`. The rows live in
 * preferences (`PairingStore`) and the connect code in the platform keystore
 * (`SecretStore`).
 */
export class Pairing {
  readonly id: string;
  readonly link: PairingLink;
  readonly pairedAt: number;
  name: string | undefined = undefined;
  deviceId: string | undefined = undefined;

  constructor(id: string, link: PairingLink, pairedAt: number) {
    this.id = id;
    this.link = link;
    this.pairedAt = pairedAt;
  }

  /** What the phone calls this host: its own name, else the host it dials. */
  title(): string {
    return this.name ?? this.link.host();
  }

  /**
   * Whether this pairing is a re-pair of the computer `older` was paired with:
   * the same relay, the same computer name (learned from `/api/health`), but a
   * new code.
   *
   * Port of Android's `Pairing.supersedes` (`PairingLink.kt:97`): pairing the
   * same computer again after the Mac regenerated its code used to leave the
   * old pairing beside the new one (old code, dead tunnel, stuck at
   * "Reconnecting"). A name match alone never retires anything — the Mac must
   * also prove the old code was replaced (`PairingReplaced`); this is only
   * the candidate test.
   */
  supersedes(older: Pairing): boolean {
    return this.id !== older.id
      && this.link.e2e && older.link.e2e
      && this.link.target === older.link.target
      && this.link.code !== older.link.code
      && this.name !== undefined && this.name.length > 0
      && this.name === older.name;
  }
}
