import { describe, it, expect } from '@ohos/hypium';
import { ScheduledSend } from '../../main/ets/core/chat/ScheduledSend';
import { HerdrClient } from '../../main/ets/core/networking/HerdrClient';
import { HostTransport, SocketLike } from '../../main/ets/core/networking/HostTransport';
import { TunnelHttpResponse } from '../../main/ets/core/relay/RelayClient';
import { HerdrSnapshot, Wire } from '../../main/ets/core/herdr/HerdrModels';
import { Utf8 } from '../../main/ets/core/markdown/Utf8';

function object(text: string): Record<string, Object> {
  return Wire.parseObject(text) as Record<string, Object>;
}

class ScheduledSendTransport implements HostTransport {
  path: string = '';
  method: string = '';
  body: string = '';
  response: TunnelHttpResponse = new TunnelHttpResponse();

  getState(): string { return 'ready'; }
  connect(): Promise<void> { return Promise.resolve(); }
  ready(): Promise<void> { return Promise.resolve(); }
  resumeAfterForeground(awayMs: number): Promise<boolean> { return Promise.resolve(true); }
  close(): void {}

  fetch(method: string, path: string, headers: Map<string, string>, body?: Uint8Array): Promise<TunnelHttpResponse> {
    this.method = method;
    this.path = path;
    this.body = body === undefined ? '' : Utf8.decode(body);
    return Promise.resolve(this.response);
  }

  openWebSocket(path: string): SocketLike {
    throw new Error('scheduled send uses HTTP');
  }

  answer(status: number, text: string): void {
    this.response = new TunnelHttpResponse();
    this.response.status = status;
    this.response.body = Utf8.encode(text);
  }
}

function snapshot(): HerdrSnapshot {
  return HerdrSnapshot.from(object(`{
    "workspaces":[{"workspace_id":"w1","label":"repo","folder":"/repo"}],
    "tabs":[{"tab_id":"t1","workspace_id":"w1"}],
    "panes":[{"pane_id":"p1","workspace_id":"w1","tab_id":"t1","agent":"codex"}]
  }`));
}

export default function herdrScheduledSendTest() {
  describe('Herdr scheduled send', () => {
    it('reads the pane scheduled_send field from a host snapshot', 0, () => {
      const parsed = HerdrSnapshot.from(object(`{
        "workspaces":[{"workspace_id":"w1","label":"repo","folder":"/repo"}],
        "tabs":[{"tab_id":"t1","workspace_id":"w1"}],
        "panes":[{"pane_id":"p1","workspace_id":"w1","tab_id":"t1","agent":"codex",
          "scheduled_send":{"text":"Continue","at":1800000000000,"created_at":1799999999000}}]
      }`));
      expect(parsed.pane('p1')?.scheduledSend?.text).assertEqual('Continue');
      expect(parsed.pane('p1')?.scheduledSend?.at).assertEqual(1800000000000);
    });

    it('puts the pane id and millisecond time and publishes the host value', 0, async () => {
      const transport = new ScheduledSendTransport();
      transport.answer(200, '{"result":{"text":"Continue","at":1800000000000,"created_at":1799999999000}}');
      const client = new HerdrClient(transport);
      client.snapshot = snapshot();
      const send = await client.setScheduledSend('p1', ' Continue ', 1800000000000);
      const body = object(transport.body);
      expect(transport.method).assertEqual('PUT');
      expect(transport.path).assertEqual('/api/herdr/scheduled-send');
      expect(body['pane_id']).assertEqual('p1');
      expect(body['text']).assertEqual('Continue');
      expect(body['at']).assertEqual(1800000000000);
      expect(send.text).assertEqual('Continue');
      expect(client.snapshot.pane('p1')?.scheduledSend?.at).assertEqual(1800000000000);
    });

    it('deletes the pane send and restores it if the host refuses', 0, async () => {
      const transport = new ScheduledSendTransport();
      const client = new HerdrClient(transport);
      client.snapshot = snapshot();
      const prior = new ScheduledSend('Continue', 1800000000000);
      const pane = client.snapshot.pane('p1');
      if (pane !== undefined) pane.scheduledSend = prior;

      transport.answer(503, '{"error":{"message":"herdr is offline"}}');
      let failed = false;
      try {
        await client.cancelScheduledSend('p1');
      } catch (error) {
        failed = true;
      }
      expect(failed).assertTrue();
      expect(transport.method).assertEqual('DELETE');
      expect(transport.path).assertEqual('/api/herdr/scheduled-send?pane_id=p1');
      expect(client.snapshot.pane('p1')?.scheduledSend?.text).assertEqual('Continue');
    });
  });
}
