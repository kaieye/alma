/**
 * REST access to one Alma host.
 *
 * Shape mirrors `ios-native/Alma/Networking/AlmaAPI.swift` and
 * `android-native/.../networking/AlmaApi.kt`; transport (HTTP on 23001,
 * WebSocket, relay tunnel) is wired in later steps, one behaviour at a time.
 */
export class AlmaClient {
  private baseUrl: string;

  constructor(baseUrl: string) {
    this.baseUrl = baseUrl;
  }

  base(): string {
    return this.baseUrl;
  }
}
