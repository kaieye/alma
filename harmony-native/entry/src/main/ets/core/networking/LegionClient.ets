import { LegionDeployResult, LegionSquad, LegionView } from '../legion/LegionModels';
import { Wire } from '../herdr/HerdrModels';
import { Utf8 } from '../markdown/Utf8';
import { HostTransport } from './HostTransport';
import { DeviceHeaders } from '../../features/pairing/DeviceIdentity';

/** A failed Legion request, retaining its HTTP status for optional endpoints. */
export class LegionRequestError extends Error {
  readonly status: number;

  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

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
      bytes = Utf8.encode(JSON.stringify(body));
    }
    this.device?.apply(headers);
    const response = await this.transport.fetch(method, path, headers, bytes);
    const raw = Wire.parseObject(Utf8.decode(response.body));
    if (response.status < 200 || response.status > 299) {
      const error = raw !== undefined ? raw['error'] : undefined;
      const nested = error !== null && typeof error === 'object' && !Array.isArray(error)
        ? error as Record<string, Object> : undefined;
      const message = typeof error === 'string' ? error as string : nested !== undefined
        ? Wire.str(nested, 'message') ?? 'The legion action failed.' : `The computer answered with HTTP ${response.status}.`;
      throw new LegionRequestError(response.status, message);
    }
    if (raw === undefined) {
      throw new Error('The computer returned an invalid legion response.');
    }
    return raw;
  }

  /** The operation `ref` commands or serves in; undefined when there is none
   * (404, also from an Alma without legions). */
  async op(ref: string): Promise<LegionView | undefined> {
    const response = await this.fetchView(`/api/legion/op?ref=${encodeURIComponent(ref)}`);
    return response;
  }

  /** The operation by its id (`GET /api/legion/op?op=…`). */
  async opById(op: string): Promise<LegionView | undefined> {
    return this.fetchView(`/api/legion/op?op=${encodeURIComponent(op)}`);
  }

  /** Every operation in progress (`GET /api/legion/active`). */
  async active(): Promise<LegionView[]> {
    const raw = await this.request('GET', '/api/legion/active');
    return Wire.list(raw, 'ops').map(LegionView.from)
      .filter((view: LegionView | undefined) => view !== undefined)
      .map((view: LegionView | undefined) => view as LegionView);
  }

  /** Returns no invented rows when the computer has no configured squads. */
  async squads(): Promise<LegionSquad[]> {
    try {
      const raw = await this.request('GET', '/api/legion/squads');
      return LegionSquad.list(raw);
    } catch (error) {
      if (error instanceof LegionRequestError && error.status === 404) {
        return [];
      }
      throw new Error(error instanceof Error ? error.message : String(error));
    }
  }

  async answer(op: string, ask: string, answer: string): Promise<LegionView | undefined> {
    const body: Record<string, Object> = { 'op': op, 'ask': ask, 'answer': answer };
    return this.viewOf(await this.request('POST', '/api/legion/answer', body));
  }

  /** Closes a question answered in the conversation already (`dismiss: true`). */
  async closeAsk(op: string, ask: string): Promise<LegionView | undefined> {
    const body: Record<string, Object> = { 'op': op, 'ask': ask, 'dismiss': true };
    return this.viewOf(await this.request('POST', '/api/legion/answer', body));
  }

  async pause(op: string, paused: boolean): Promise<LegionView | undefined> {
    const body: Record<string, Object> = { 'op': op, 'paused': paused };
    return this.viewOf(await this.request('POST', '/api/legion/pause', body));
  }

  /** The go on the briefing (`POST /api/legion/confirm`). */
  async confirm(op: string): Promise<LegionView | undefined> {
    const body: Record<string, Object> = { 'op': op };
    return this.viewOf(await this.request('POST', '/api/legion/confirm', body));
  }

  /** Starts an operation: the commander's ref and the operation's id. */
  async deploy(squad: string, task: string): Promise<LegionDeployResult> {
    const body: Record<string, Object> = { 'squad': squad, 'task': task };
    return LegionDeployResult.from(await this.request('POST', '/api/legion/deploy', body));
  }

  private viewOf(raw: Record<string, Object>): LegionView | undefined {
    return LegionView.from(Wire.obj(raw, 'view') ?? raw);
  }

  /** A GET whose 404 is "no operation" rather than a failure. */
  private async fetchView(path: string): Promise<LegionView | undefined> {
    const headers = new Map<string, string>();
    headers.set('accept', 'application/json');
    this.device?.apply(headers);
    const response = await this.transport.fetch('GET', path, headers);
    const raw = Wire.parseObject(Utf8.decode(response.body));
    if (response.status === 404) {
      return undefined;
    }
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
    return LegionView.from(raw);
  }
}
