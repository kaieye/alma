import { describe, it, expect } from '@ohos/hypium';
import { HerdrClient } from '../../main/ets/core/networking/HerdrClient';
import { HostTransport, SocketLike } from '../../main/ets/core/networking/HostTransport';
import { TunnelHttpResponse } from '../../main/ets/core/relay/RelayClient';
import { Utf8 } from '../../main/ets/core/markdown/Utf8';

/**
 * `POST /api/herdr/upload` as both phones use it: a named file is
 * application/octet-stream and answers `path`; an older host answers 415 for
 * named files ("Update Alma on your computer to send files."); a file over
 * 8 MiB goes up in parts, and a host that saves each part separately answers
 * without `received`. References: iOS `Agents/AgentsModel.swift`
 * (`upload`, `upload(file:)`), Android `agents/AgentsModel.kt`.
 */
class UploadTransport implements HostTransport {
  readonly calls: string[] = [];
  readonly bodies: number[] = [];
  readonly contentTypes: string[] = [];
  private replies: TunnelHttpResponse[] = [];
  private nextReply: number = 0;

  getState(): string { return 'ready'; }
  connect(): Promise<void> { return Promise.resolve(); }
  ready(): Promise<void> { return Promise.resolve(); }
  resumeAfterForeground(awayMs: number): Promise<boolean> { return Promise.resolve(true); }
  close(): void {}

  fetch(method: string, path: string, headers: Map<string, string>, body?: Uint8Array): Promise<TunnelHttpResponse> {
    this.calls.push(path);
    this.bodies.push(body === undefined ? 0 : body.byteLength);
    this.contentTypes.push(headers.get('content-type') ?? '');
    const reply = this.replies[Math.min(this.nextReply, this.replies.length - 1)];
    this.nextReply += 1;
    return Promise.resolve(reply);
  }

  openWebSocket(path: string): SocketLike {
    throw new Error('Uploads use HTTP.');
  }

  reply(status: number, text: string): void {
    const response = new TunnelHttpResponse();
    response.status = status;
    response.body = Utf8.encode(text);
    this.replies.push(response);
  }
}

function bytes(count: number): Uint8Array {
  return new Uint8Array(count);
}

export default function herdrUploadTest() {
  describe('herdr upload', () => {
    it('posts bytes as application/octet-stream and returns the host path', 0, async () => {
      const transport = new UploadTransport();
      transport.reply(200, '{"path":"/tmp/alma/report.pdf"}');
      const client = new HerdrClient(transport);
      const path = await client.uploadBytes(bytes(16), 'application/pdf', 'report.pdf');
      expect(path).assertEqual('/tmp/alma/report.pdf');
      expect(transport.calls[0]).assertEqual('/api/herdr/upload?name=report.pdf');
      expect(transport.contentTypes[0]).assertEqual('application/octet-stream');
      expect(transport.bodies[0]).assertEqual(16);
    });

    it('sends an image without a name under its own type', 0, async () => {
      const transport = new UploadTransport();
      transport.reply(200, '{"path":"/tmp/alma/photo.jpg"}');
      const client = new HerdrClient(transport);
      await client.uploadBytes(bytes(8), 'image/jpeg');
      expect(transport.calls[0]).assertEqual('/api/herdr/upload');
      expect(transport.contentTypes[0]).assertEqual('image/jpeg');
    });

    it('turns a 415 for a named file into the upgrade message', 0, async () => {
      const transport = new UploadTransport();
      transport.reply(415, '{"error":"unsupported media type"}');
      const client = new HerdrClient(transport);
      let message = '';
      await client.uploadBytes(bytes(8), 'application/pdf', 'a.pdf')
        .catch((error: Error) => { message = error.message; });
      expect(message).assertEqual('Update Alma on your computer to send files.');
    });

    it('surfaces the host error for other failures', 0, async () => {
      const transport = new UploadTransport();
      transport.reply(500, '{"error":"disk full"}');
      const client = new HerdrClient(transport);
      let message = '';
      await client.uploadBytes(bytes(8), 'application/pdf', 'a.pdf')
        .catch((error: Error) => { message = error.message; });
      expect(message).assertEqual('disk full');
    });

    it('splits a large file into 8 MiB parts and marks the last', 0, async () => {
      const transport = new UploadTransport();
      transport.reply(200, '{"received":8388608}');
      transport.reply(200, '{"path":"/tmp/alma/big.mov"}');
      const client = new HerdrClient(transport);
      const path = await client.uploadFile(bytes(8 * 1024 * 1024 + 10), 'video/quicktime', 'big.mov');
      expect(path).assertEqual('/tmp/alma/big.mov');
      expect(transport.calls.length).assertEqual(2);
      expect(transport.bodies[0]).assertEqual(8 * 1024 * 1024);
      expect(transport.bodies[1]).assertEqual(10);
      expect(transport.calls[1].includes('offset=8388608')).assertTrue();
      expect(transport.calls[1].includes('done=1')).assertTrue();
    });

    it('stops when an older host saves each part separately', 0, async () => {
      const transport = new UploadTransport();
      transport.reply(200, '{"path":"/tmp/alma/part1"}');
      const client = new HerdrClient(transport);
      let message = '';
      await client.uploadFile(bytes(8 * 1024 * 1024 + 10), 'video/quicktime', 'big.mov')
        .catch((error: Error) => { message = error.message; });
      expect(message).assertEqual('Update Alma on your computer to send videos.');
    });
  });
}
