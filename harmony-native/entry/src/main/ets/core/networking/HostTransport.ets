import { TunnelHttpResponse } from '../relay/RelayClient';

/**
 * What `AlmaApi` and `ThreadSocket` need from a transport, so they work
 * against either the encrypted relay tunnel (`RelayClient`) or a plaintext
 * direct pairing (`DirectClient`).
 *
 * A pairing link with `e2e=1` uses the tunnel; one without uses the direct
 * client. Both answer the same `fetch` / `openWebSocket` calls, which is why
 * the API and socket layers do not branch on the pairing kind.
 */
export interface HostTransport {
  getState(): string;

  connect(): Promise<void>;

  ready(): Promise<void>;

  /** Check or restore the active host link when the app returns to foreground. */
  resumeAfterForeground(awayMs: number): Promise<boolean>;

  close(): void;

  fetch(method: string, path: string, headers: Map<string, string>, body?: Uint8Array): Promise<TunnelHttpResponse>;

  openWebSocket(path: string): SocketLike;
}

/** The WebSocket bridge shape both transports produce. */
export interface SocketLike {
  readonly id?: string;

  state(): number;

  send(data: string | ArrayBuffer): void;

  close(code: number, reason: string): void;

  onopen: (() => void) | undefined;
  onmessage: ((data: string | ArrayBuffer) => void) | undefined;
  onclose: ((code: number, reason: string) => void) | undefined;
  onerror: ((message: string) => void) | undefined;
}
