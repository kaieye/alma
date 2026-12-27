import { util } from '@kit.ArkTS';
import { LegionSquad } from '../legion/LegionModels';
import { Wire } from '../herdr/HerdrModels';
import { HostTransport } from './HostTransport';
import { DeviceHeaders } from '../../features/pairing/DeviceIdentity';

/** REST client for squad rosters and the active operation controls. */
export class LegionClient {
  private readonly transport: HostTransport;
  private readonly device: DeviceHeaders | undefined;

  constructor(transport: HostTransport, device?: DeviceHeaders) {
    this.transport = transport;
    this.device = device;
  }

  private async request(method: string, path: string, body?: Record<string, Object>): Promise<Record<string, Object>> {
    const headers = new Map<string, string>();
    headers.set('accept', 'application/json');
    let bytes: Uint8Array | undefined = undefined;
    if (body !== undefined) {
      headers.set('content-type', 'application/json');
      bytes = new util.TextEncoder().encodeInto(JSON.stringify(body));
    }
    this.device?.apply(headers);
    const response = await this.transport.fetch(method, path, headers, bytes);
    const raw = Wire.parseObject(new util.TextDecoder().decodeToString(response.body));
    if (response.status < 200 || response.status > 299) {
      const error = raw !== undefined ? raw['error'] : undefined;
      const nested = error !== null && typeof error === 'object' && !Array.isArray(error)
        ? error as Record<string, Object> : undefined;
      const message = typeof error === 'string' ? error as string : nested !== undefined
        ? Wire.str(nested, 'message') ?? 'The legion action failed.' : `The computer answered with HTTP ${response.status}.`;
      throw new Error(message);
    }
    if (raw === undefined) {
      throw new Error('The computer returned an invalid legion response.');
    }
    return raw;
  }

  /** Returns no invented rows when the computer has no configured squads. */
  async squads(): Promise<LegionSquad[]> {
    const raw = await this.request('GET', '/api/legion/squads');
    return LegionSquad.list(raw);
  }

  async answer(op: string, ask: string, answer: string): Promise<void> {
    const body: Record<string, Object> = { 'op': op, 'ask': ask, 'answer': answer };
    await this.request('POST', '/api/legion/answer', body);
  }

  async pause(op: string, paused: boolean): Promise<void> {
    const body: Record<string, Object> = { 'op': op, 'paused': paused };
    await this.request('POST', '/api/legion/pause', body);
  }
}
