import { util } from '@kit.ArkTS';
import { DeviceHeaders } from '../../features/pairing/DeviceIdentity';
import { HostTransport } from './HostTransport';
import { TunnelHttpResponse } from '../relay/RelayClient';
import { Wire } from '../herdr/HerdrModels';
import { BotRoom, BotTemplate, PersonalBot, PersonalMemory, PersonalOverview, PersonalToday, PersonalRoutine, PersonalRoutineRun, AvatarStyle } from '../personal/PersonalModels';

/** `/api/personal/*`, `/api/bots*` and `/api/rooms` on the paired computer. */
export class BotsClient {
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
    const serverMessage = raw !== undefined ? Wire.str(raw, 'error') : undefined;
    if (response.status < 200 || response.status > 299) {
      throw new Error(serverMessage ?? `The computer answered with HTTP ${response.status}.`);
    }
    if (raw === undefined) {
      throw new Error('The computer returned an invalid personal response.');
    }
    return raw;
  }

  async bots(): Promise<PersonalBot[]> {
    return PersonalBot.list(await this.request('GET', '/api/bots?all=1'));
  }

  async routines(): Promise<PersonalRoutine[]> {
    return PersonalRoutine.list(await this.cronRows('/api/cron/jobs'));
  }

  private async cronRows(path: string): Promise<Record<string, Object>[]> {
    const headers = new Map<string, string>();
    headers.set('accept', 'application/json');
    this.device?.apply(headers);
    const response = await this.transport.fetch('GET', path, headers);
    if (response.status < 200 || response.status > 299) {
      throw new Error(`The computer answered with HTTP ${response.status}.`);
    }
    try {
      const parsed = JSON.parse(new util.TextDecoder().decodeToString(response.body)) as Object;
      if (!Array.isArray(parsed)) {
        return [];
      }
      const rows: Record<string, Object>[] = [];
      for (const entry of parsed as Object[]) {
        if (entry !== null && entry !== undefined && typeof entry === 'object' && !Array.isArray(entry)) {
          rows.push(entry as Record<string, Object>);
        }
      }
      return rows;
    } catch (e) {
      throw new Error('The computer returned an invalid routines response.');
    }
  }

  async toggleRoutine(id: string, enabled: boolean): Promise<void> {
    const body: Record<string, Object> = {};
    body['enabled'] = enabled;
    await this.request('POST', `/api/cron/jobs/${encodeURIComponent(id)}/toggle`, body);
  }

  async routineRuns(id: string): Promise<PersonalRoutineRun[]> {
    const rows = await this.cronRows(`/api/cron/jobs/${encodeURIComponent(id)}/runs?limit=5`);
    const runs: PersonalRoutineRun[] = [];
    for (const row of rows) {
      const run = PersonalRoutineRun.from(row);
      if (run !== undefined) {
        runs.push(run);
      }
    }
    return runs;
  }

  async updateRoutineEffort(id: string, effort: string): Promise<PersonalRoutine> {
    const payload: Record<string, Object> = {};
    payload['reasoningEffort'] = effort;
    const patch: Record<string, Object> = {};
    patch['payload'] = payload;
    const raw = await this.request('PUT', `/api/cron/jobs/${encodeURIComponent(id)}`, patch);
    const routine = PersonalRoutine.from(raw);
    if (routine === undefined) {
      throw new Error('The computer returned no updated routine.');
    }
    return routine;
  }

  async runRoutine(id: string): Promise<void> {
    const body: Record<string, Object> = {};
    await this.request('POST', `/api/cron/jobs/${encodeURIComponent(id)}/run`, body);
  }

  async deleteRoutine(id: string): Promise<void> {
    await this.request('DELETE', `/api/cron/jobs/${encodeURIComponent(id)}`);
  }

  async bot(id: string): Promise<PersonalBot | undefined> {
    const raw = await this.request('GET', `/api/bots/${encodeURIComponent(id)}`);
    return PersonalBot.from(Wire.obj(raw, 'bot') ?? raw);
  }

  async templates(): Promise<BotTemplate[]> {
    return BotTemplate.list(await this.request('GET', '/api/bots/templates'));
  }

  async createFromTemplate(templateId: string): Promise<PersonalBot> {
    const body: Record<string, Object> = {};
    body['templateId'] = templateId;
    const raw = await this.request('POST', '/api/bots/from-template', body);
    const bot = PersonalBot.from(Wire.obj(raw, 'bot') ?? raw);
    if (bot === undefined) {
      throw new Error('The computer returned no bot.');
    }
    return bot;
  }

  async openBotChat(id: string): Promise<string> {
    const body: Record<string, Object> = {};
    const raw = await this.request('POST', `/api/bots/${encodeURIComponent(id)}/dm`, body);
    const threadId = Wire.str(raw, 'threadId') ?? '';
    if (threadId.length === 0) {
      throw new Error('The computer returned no bot chat.');
    }
    return threadId;
  }

  async newBotChat(id: string): Promise<string> {
    const body: Record<string, Object> = {};
    const raw = await this.request('POST', `/api/bots/${encodeURIComponent(id)}/dm/new`, body);
    const threadId = Wire.str(raw, 'threadId') ?? '';
    if (threadId.length === 0) {
      throw new Error('The computer returned no bot chat.');
    }
    return threadId;
  }

  picturePath(avatar: string): string {
    return AvatarStyle.picturePath(avatar);
  }

  async rooms(): Promise<BotRoom[]> {
    return BotRoom.list(await this.request('GET', '/api/rooms'));
  }

  async personal(): Promise<PersonalOverview> {
    return PersonalOverview.from(await this.request('GET', '/api/personal'));
  }

  async today(): Promise<PersonalToday> {
    return PersonalToday.from(await this.request('GET', '/api/personal/today'));
  }

  async memories(): Promise<PersonalMemory[]> {
    return PersonalMemory.list(await this.request('GET', '/api/memories?limit=8'));
  }

  async setMainThread(threadId: string): Promise<void> {
    const body: Record<string, Object> = {};
    body['threadId'] = threadId;
    await this.request('PUT', '/api/personal/main', body);
  }
}
