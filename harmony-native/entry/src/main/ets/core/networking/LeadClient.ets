import { util } from '@kit.ArkTS';
import { LeadAnswer, LeadChild, LeadInfo, LeadLinks } from '../lead/LeadModels';
import { Wire } from '../herdr/HerdrModels';
import { HostTransport } from './HostTransport';
import { DeviceHeaders } from '../../features/pairing/DeviceIdentity';

/** REST client for the conversation directing threads, `/api/lead/*`. */
export class LeadClient {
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
        ? Wire.str(nested, 'message') ?? 'The lead action failed.' : `The computer answered with HTTP ${response.status}.`;
      throw new Error(message);
    }
    if (raw === undefined) {
      throw new Error('The computer returned an invalid lead response.');
    }
    return raw;
  }

  async all(): Promise<LeadInfo[]> {
    return LeadInfo.all(await this.request('GET', '/api/lead/all'));
  }

  async links(ref: string): Promise<LeadLinks> {
    return LeadLinks.from(await this.request('GET', `/api/lead/links?ref=${encodeURIComponent(ref)}`));
  }

  async start(ref: string): Promise<void> {
    const body: Record<string, Object> = { 'ref': ref };
    await this.request('POST', '/api/lead/start', body);
  }

  async stop(ref: string): Promise<void> {
    const body: Record<string, Object> = { 'ref': ref };
    await this.request('POST', '/api/lead/stop', body);
  }

  async answer(lead: string, child: string, ask: string, answers: LeadAnswer[]): Promise<LeadChild> {
    const body: Record<string, Object> = {
      'lead': lead,
      'child': child,
      'ask': ask,
      'answers': answers.map((answer: LeadAnswer) => answer.body())
    };
    const result = await this.request('POST', '/api/lead/answer', body);
    const childRaw = Wire.obj(result, 'child') ?? result;
    const parsed = LeadChild.from(childRaw);
    if (!parsed.ref) {
      throw new Error('The computer returned no answered thread.');
    }
    return parsed;
  }
}
