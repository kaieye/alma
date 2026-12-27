import { PairingLink } from './PairingLink';

/**
 * The host this phone is paired with, once one exists.
 *
 * Shape follows `ios-native/Alma/Pairing/PairingLink.swift`'s `Pairing` and
 * `android-native/.../PairingLink.kt`'s `Pairing`. Persistence is not wired yet:
 * the rows live in preferences and the connect code in the platform keystore
 * (`@ohos.security.asset`), which is its own reviewable step.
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
}
