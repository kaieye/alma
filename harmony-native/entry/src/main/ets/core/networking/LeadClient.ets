import { LeadAnswer, LeadChild, LeadDetail, LeadHandoffResult, LeadHandoffTarget, LeadIndex, LeadInfo, LeadLinks, LeadTargets } from '../lead/LeadModels';
import { Wire } from '../herdr/HerdrModels';
import { Utf8 } from '../markdown/Utf8';
import { HostTransport } from './HostTransport';
import { DeviceHeaders } from '../../features/pairing/DeviceIdentity';

/** A failed Lead request, retaining its HTTP status for links 404 handling. */
export class LeadRequestError extends Error {
  readonly status: number;

  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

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
        ? Wire.str(nested, 'message') ?? 'The lead action failed.' : `The computer answered with HTTP ${response.status}.`;
      throw new LeadRequestError(response.status, message);
    }
    if (raw === undefined) {
      throw new Error('The computer returned an invalid lead response.');
    }
    return raw;
  }

  async all(): Promise<LeadIndex> {
    return LeadIndex.from(await this.request('GET', '/api/lead/all'));
  }

  async links(ref: string): Promise<LeadLinks> {
    return LeadLinks.from(await this.request('GET', `/api/lead/links?ref=${encodeURIComponent(ref)}`));
  }

  /** Polls a chat's Lead state, keeping the host's ETag short path. */
  async linksSince(ref: string, etag: string): Promise<LeadLinks | undefined> {
    const query = `ref=${encodeURIComponent(ref)}` + (etag.length > 0 ? `&etag=${encodeURIComponent(etag)}` : '');
    const raw = await this.request('GET', `/api/lead/links?${query}`);
    return Wire.bool(raw, 'unchanged') === true ? undefined : LeadLinks.from(raw);
  }

  /** Starts Lead mode; a goal and title may be given for a lead with none yet. */
  async start(ref: string, goal?: string, title?: string): Promise<LeadInfo | undefined> {
    const body: Record<string, Object> = { 'ref': ref };
    if (goal !== undefined && goal.trim().length > 0) {
      body['goal'] = goal.trim();
    }
    if (title !== undefined && title.trim().length > 0) {
      body['title'] = title.trim();
    }
    const raw = await this.request('POST', '/api/lead/start', body);
    const info = LeadInfo.from(Wire.obj(raw, 'lead') ?? raw);
    return info.ref.length > 0 ? info : undefined;
  }

  async stop(ref: string): Promise<void> {
    const body: Record<string, Object> = { 'ref': ref };
    await this.request('POST', '/api/lead/stop', body);
  }

  /** Starts a child conversation under this lead (`POST /api/lead/spawn`). */
  async spawn(lead: string, title: string, brief: string, agent?: string, computer?: string,
    cwd?: string, workspace?: string, projectId?: string, model?: string): Promise<LeadChild> {
    const body: Record<string, Object> = { 'lead': lead, 'title': title, 'brief': brief };
    if (agent !== undefined) {
      body['agent'] = agent;
    }
    if (computer !== undefined) {
      body['computer'] = computer;
    }
    if (cwd !== undefined) {
      body['cwd'] = cwd;
    }
    if (workspace !== undefined) {
      body['workspace'] = workspace;
    }
    if (projectId !== undefined) {
      body['projectId'] = projectId;
    }
    if (model !== undefined) {
      body['model'] = model;
    }
    return this.childOf(await this.request('POST', '/api/lead/spawn', body));
  }

  /** Sends a follow-up to a child and reports whether it steered a live turn. */
  async send(child: string, text: string, lead?: string): Promise<boolean> {
    const body: Record<string, Object> = { 'child': child, 'text': text };
    if (lead !== undefined) {
      body['lead'] = lead;
    }
    const raw = await this.request('POST', '/api/lead/send', body);
    return Wire.bool(raw, 'steered') ?? false;
  }

  /** Rewrites the lead's goal (`POST /api/lead/goal`). */
  async setGoal(ref: string, goal: string): Promise<LeadInfo | undefined> {
    const body: Record<string, Object> = { 'ref': ref, 'goal': goal };
    const raw = await this.request('POST', '/api/lead/goal', body);
    const info = LeadInfo.from(Wire.obj(raw, 'lead') ?? raw);
    return info.ref.length > 0 ? info : undefined;
  }

  /** Hides a thread from the cards (nothing is stopped). */
  async archive(lead: string, child: string, archived: boolean = true): Promise<LeadChild> {
    const body: Record<string, Object> = { 'lead': lead, 'child': child, 'archived': archived };
    const raw = await this.request('POST', '/api/lead/archive', body);
    return this.childOf(raw);
  }

  /** Just the child in a `{child}` or bare `Child` answer. */
  private childOf(raw: Record<string, Object>): LeadChild {
    const childRaw = Wire.obj(raw, 'child') ?? raw;
    const parsed = LeadChild.from(childRaw);
    if (!parsed.ref) {
      throw new Error('The computer returned no thread.');
    }
    return parsed;
  }

  async answer(lead: string, child: string, ask: string, answers: LeadAnswer[]): Promise<LeadChild> {
    const body: Record<string, Object> = {
      'lead': lead,
      'child': child,
      'ask': ask,
      'answers': answers.map((answer: LeadAnswer) => answer.body())
    };
    const result = await this.request('POST', '/api/lead/answer', body);
    return this.childOf(result);
  }

  /** A thread as the sheet shows it opened: its row, what it last said, PR. */
  async detail(lead: string, child: string): Promise<LeadDetail> {
    const raw = await this.request('GET',
      `/api/lead/detail?lead=${encodeURIComponent(lead)}&child=${encodeURIComponent(child)}`);
    const detail = LeadDetail.from(raw);
    if (detail === undefined) {
      throw new Error('The computer returned no thread detail.');
    }
    return detail;
  }

  /** What the Hand off dialog offers (`GET /api/lead/targets`). */
  async targets(ref?: string, computer?: string): Promise<LeadTargets> {
    const params: string[] = [];
    if (ref !== undefined && ref.length > 0) {
      params.push(`ref=${encodeURIComponent(ref)}`);
    }
    if (computer !== undefined && computer.length > 0) {
      params.push(`computer=${encodeURIComponent(computer)}`);
    }
    const query = params.length > 0 ? `?${params.join('&')}` : '';
    return LeadTargets.from(await this.request('GET', `/api/lead/targets${query}`));
  }

  /** Hands a conversation off to another agent or computer. */
  async handoff(from: string, to: LeadHandoffTarget, note?: string): Promise<LeadHandoffResult> {
    const body: Record<string, Object> = { 'from': from, 'to': to.body() };
    if (note !== undefined && note.trim().length > 0) {
      body['note'] = note.trim();
    }
    const raw = await this.request('POST', '/api/lead/handoff', body);
    const result = LeadHandoffResult.from(raw);
    if (result === undefined) {
      throw new Error("The computer didn't say where the conversation went.");
    }
    return result;
  }
}
