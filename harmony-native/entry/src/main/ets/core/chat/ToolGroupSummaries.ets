import { i18n } from '@kit.LocalizationKit';
import { Sha256 } from '../relay/Sha256';

/** A one-line summary saved on the paired computer and shared by Alma/Herdr. */
export class ToolGroupSummaryText {
  en: string = '';
  zh: string = '';
  ja: string = '';
  ru: string = '';
  ko: string = '';

  constructor(en: string = '', zh: string = '', ja: string = '', ru: string = '', ko: string = '') {
    this.en = en;
    this.zh = zh;
    this.ja = ja;
    this.ru = ru;
    this.ko = ko;
  }

  static from(value: Object | undefined): ToolGroupSummaryText | undefined {
    if (value === undefined || value === null || typeof value !== 'object' || Array.isArray(value)) {
      return undefined;
    }
    const raw = value as Record<string, Object>;
    const text = new ToolGroupSummaryText(
      ToolGroupSummaryText.read(raw, 'en'),
      ToolGroupSummaryText.read(raw, 'zh'),
      ToolGroupSummaryText.read(raw, 'ja'),
      ToolGroupSummaryText.read(raw, 'ru'),
      ToolGroupSummaryText.read(raw, 'ko')
    );
    return text.en.length > 0 || text.zh.length > 0 || text.ja.length > 0 || text.ru.length > 0 || text.ko.length > 0
      ? text : undefined;
  }

  /** Uses the configured language first, then Harmony's current system locale. */
  localized(language?: string): string {
    const preferred: string[] = [];
    const selected = language === undefined ? '' : language.trim();
    if (selected.length > 0 && selected.toLowerCase() !== 'system') {
      preferred.push(selected);
    }
    try {
      const system = i18n.System.getSystemLanguage();
      if (system.length > 0) preferred.push(system);
    } catch (e) {
      // The English fallback below is used when locale services are unavailable.
    }
    for (const raw of preferred) {
      const lang = raw.toLowerCase();
      if (lang.startsWith('zh') && this.zh.length > 0) return this.zh;
      if (lang.startsWith('ja') && this.ja.length > 0) return this.ja;
      if (lang.startsWith('ru') && this.ru.length > 0) return this.ru;
      if (lang.startsWith('ko') && this.ko.length > 0) return this.ko;
      if (lang.startsWith('en') && this.en.length > 0) return this.en;
    }
    if (this.en.length > 0) return this.en;
    if (this.zh.length > 0) return this.zh;
    if (this.ja.length > 0) return this.ja;
    return this.ru.length > 0 ? this.ru : this.ko;
  }

  private static read(raw: Record<string, Object>, key: string): string {
    const value = raw[key];
    return typeof value === 'string' ? (value as string).trim() : '';
  }
}

/** One reasoning or tool part in an Alma activity segment. */
export class ToolGroupAlmaPart {
  kind: string;
  state: string;
  toolCallId: string;

  constructor(kind: string, state: string = '', toolCallId: string = '') {
    this.kind = kind;
    this.state = state;
    this.toolCallId = toolCallId;
  }
}

/** A contiguous thinking/tool run in one assistant message. */
export class ToolGroupAlmaSegment {
  parts: ToolGroupAlmaPart[];

  constructor(parts: ToolGroupAlmaPart[] = []) {
    this.parts = parts;
  }
}

/** The resolved activity runs for one message. */
export class ToolGroupAlmaMessage {
  id: string;
  role: string;
  segments: ToolGroupAlmaSegment[];

  constructor(id: string, role: string, segments: ToolGroupAlmaSegment[] = []) {
    this.id = id;
    this.role = role;
    this.segments = segments;
  }
}

/** Minimal Herdr tool shape required to build the desktop summary request. */
export class ToolGroupHerdrTool {
  id: string;
  name: string;
  summary: string;
  input: Record<string, Object>;
  done: boolean;
  isError: boolean;

  constructor(id: string, name: string, summary: string = '', input: Record<string, Object> = {},
    done: boolean = false, isError: boolean = false) {
    this.id = id;
    this.name = name;
    this.summary = summary;
    this.input = input;
    this.done = done;
    this.isError = isError;
  }
}

/** One item in a Herdr step group. */
export class ToolGroupHerdrItem {
  id: string;
  kind: string;
  text: string;
  tool: ToolGroupHerdrTool | undefined;

  constructor(id: string, kind: string, text: string = '', tool?: ToolGroupHerdrTool) {
    this.id = id;
    this.kind = kind;
    this.text = text;
    this.tool = tool;
  }
}

/** A grouped Herdr transcript row; `isSteps` matches the mobile group model. */
export class ToolGroupHerdrGroup {
  id: string;
  isSteps: boolean;
  items: ToolGroupHerdrItem[];

  constructor(id: string, isSteps: boolean, items: ToolGroupHerdrItem[] = []) {
    this.id = id;
    this.isSteps = isSteps;
    this.items = items;
  }
}

/** Request delegate keeps this model independent of a particular Harmony client. */
export interface ToolGroupSummaryBackend {
  post(path: string, body: Record<string, Object>): Promise<ToolGroupSummaryResponse>;
}

export class ToolGroupSummaryResponse {
  status: number;
  text: string;

  constructor(status: number, text: string) {
    this.status = status;
    this.text = text;
  }
}

/** Canonical cache keys shared byte-for-byte by Go, TypeScript, Swift and Kotlin. */
export class ToolGroupSummaries {
  static segmentKey(scope: string, ids: string[]): string {
    const clean: string[] = [];
    for (const id of ids) {
      const trimmed = id.trim();
      if (trimmed.length > 0) clean.push(trimmed);
    }
    if (clean.length === 0) return '';
    return `${scope}:${Sha256.hexOf(`${scope}:${clean.join('|')}`).substring(0, 16)}`;
  }

  static almaKey(segment: ToolGroupAlmaSegment): string {
    const ids: string[] = [];
    for (const part of segment.parts) {
      if (part.kind === 'tool' && part.toolCallId.length > 0) ids.push(part.toolCallId);
    }
    return ToolGroupSummaries.segmentKey('alma', ids);
  }

  static herdrKey(items: ToolGroupHerdrItem[]): string {
    const ids: string[] = [];
    for (const item of items) {
      if (item.kind !== 'tool' || item.tool === undefined) continue;
      const id = item.tool.id.length > 0 ? item.tool.id : item.id;
      if (id.length > 0) ids.push(id);
    }
    return ToolGroupSummaries.segmentKey('herdr', ids);
  }
}

/** Process-wide cache and batched resolver for collapsed activity summaries. */
export class ToolGroupSummaryStore {
  static readonly shared: ToolGroupSummaryStore = new ToolGroupSummaryStore();
  private readonly cache: Map<string, ToolGroupSummaryText> = new Map<string, ToolGroupSummaryText>();
  private readonly asked: Map<string, boolean> = new Map<string, boolean>();
  private readonly listeners: Array<(key: string) => void> = [];
  private almaOff: boolean = false;
  private herdrOff: boolean = false;

  /** Subscribes to a newly cached summary; returns an unsubscribe function. */
  onChange(listener: (key: string) => void): () => void {
    this.listeners.push(listener);
    return (): void => {
      const at = this.listeners.indexOf(listener);
      if (at >= 0) this.listeners.splice(at, 1);
    };
  }

  summary(key: string, language?: string): string | undefined {
    if (key.length === 0) return undefined;
    const entry = this.cache.get(key);
    if (entry === undefined) return undefined;
    const text = entry.localized(language);
    return text.length > 0 ? text : undefined;
  }

  apply(key: string, text: ToolGroupSummaryText): void {
    if (key.length === 0) return;
    const old = this.cache.get(key);
    if (old !== undefined && old.en === text.en && old.zh === text.zh && old.ja === text.ja
      && old.ru === text.ru && old.ko === text.ko) return;
    this.cache.set(key, text);
    for (const listener of this.listeners.slice()) listener(key);
  }

  applyJSON(key: string | undefined, json: Object | undefined): void {
    if (key === undefined || key.length === 0) return;
    const text = ToolGroupSummaryText.from(json);
    if (text !== undefined) this.apply(key, text);
  }

  /** Applies the Alma `/ws/threads` `tool_group_summary` event payload. */
  applyThreadEvent(type: string, data: Record<string, Object>): void {
    if (type !== 'tool_group_summary') return;
    this.applyJSON(ToolGroupSummaryStore.stringAt(data, 'segmentKey'), data['summaries']);
  }

  /** Applies a Herdr chat stream's `step_summary` event. */
  applyHerdrChatEvent(data: Record<string, Object>): void {
    if (ToolGroupSummaryStore.stringAt(data, 'type') !== 'step_summary') return;
    this.applyJSON(ToolGroupSummaryStore.stringAt(data, 'segment_key'), data['summaries']);
  }

  resetForTests(): void {
    this.cache.clear();
    this.asked.clear();
    this.almaOff = false;
    this.herdrOff = false;
  }

  async resolveAlma(backend: ToolGroupSummaryBackend, threadId: string, messages: ToolGroupAlmaMessage[]): Promise<void> {
    if (this.almaOff) return;
    const segments: Array<Record<string, Object>> = [];
    const reqKeys: string[] = [];
    for (const message of messages) {
      if (message.role !== 'assistant') continue;
      for (const segment of message.segments) {
        if (!ToolGroupSummaryStore.settled(segment)) continue;
        const ids: string[] = [];
        for (const part of segment.parts) {
          if (part.kind === 'tool' && part.toolCallId.length > 0) ids.push(part.toolCallId);
        }
        if (ids.length === 0) continue;
        const key = ToolGroupSummaries.segmentKey('alma', ids);
        if (key.length === 0 || this.cache.has(key) || this.asked.has(key)) continue;
        this.asked.set(key, true);
        reqKeys.push(key);
        segments.push({
          'segmentKey': key,
          'messageId': message.id,
          'toolCallIds': ids
        });
        if (segments.length >= 100) break;
      }
      if (segments.length >= 100) break;
    }
    if (segments.length === 0) return;
    const body: Record<string, Object> = { 'threadId': threadId, 'generate': true, 'segments': segments };
    await this.runAlmaBatch(backend, threadId, body, reqKeys, true, 0);
  }

  private async runAlmaBatch(backend: ToolGroupSummaryBackend, threadId: string, body: Record<string, Object>,
    reqKeys: string[], generate: boolean, pollAttempt: number): Promise<void> {
    let response: ToolGroupSummaryResponse;
    try {
      response = await backend.post('/api/tool-group-summary/batch', body);
    } catch (e) {
      if (generate) for (const key of reqKeys) this.asked.delete(key);
      return;
    }
    if (response.status === 404) {
      this.almaOff = true;
      return;
    }
    if (response.status < 200 || response.status > 299) return;
    const obj = ToolGroupSummaryStore.parse(response.text);
    if (obj === undefined) return;
    this.applySummaries(obj);
    const pending = ToolGroupSummaryStore.stringArrayAt(obj, 'pending');
    if (pollAttempt >= 2 || pending.length === 0) return;
    setTimeout((): void => {
      const still = pending.filter((key: string) => !this.cache.has(key));
      if (still.length === 0) return;
      const next: Array<Record<string, Object>> = still.map((key: string): Record<string, Object> => {
        const segment: Record<string, Object> = {};
        segment['segmentKey'] = key;
        return segment;
      });
      const pollBody: Record<string, Object> = { 'threadId': threadId, 'generate': false, 'segments': next };
      void this.runAlmaBatch(backend, threadId, pollBody, [], false, pollAttempt + 1);
    }, pollAttempt === 0 ? 3500 : 6000);
  }

  async resolveHerdr(backend: ToolGroupSummaryBackend, paneId: string, sessionId: string | undefined,
    groups: ToolGroupHerdrGroup[], working: boolean): Promise<void> {
    if (this.herdrOff) return;
    const trailingID = working && groups.length > 0 ? groups[groups.length - 1].id : '';
    const payload: Array<Record<string, Object>> = [];
    const reqKeys: string[] = [];
    for (const group of groups) {
      if (!group.isSteps || group.id === trailingID) continue;
      const tools: ToolGroupHerdrTool[] = [];
      for (const item of group.items) {
        if (item.kind === 'tool' && item.tool !== undefined) tools.push(item.tool);
      }
      if (tools.length === 0 || !tools.every((tool: ToolGroupHerdrTool) => tool.done)) continue;
      const key = ToolGroupSummaries.herdrKey(group.items);
      if (key.length === 0 || this.cache.has(key) || this.asked.has(key)) continue;
      this.asked.set(key, true);
      reqKeys.push(key);

      const toolPayload: Array<Record<string, Object>> = [];
      for (const item of group.items.slice(0, 40)) {
        if (item.kind !== 'tool' || item.tool === undefined) continue;
        const tool = item.tool;
        const toolId = tool.id.length > 0 ? tool.id : item.id;
        const row: Record<string, Object> = { 'id': toolId, 'name': tool.name };
        if (tool.summary.length > 0) row['summary'] = tool.summary.substring(0, 120);
        const arg = ToolGroupSummaryStore.herdrToolArg(tool);
        if (arg.length > 0) row['arg'] = arg;
        if (tool.isError) row['is_error'] = true;
        toolPayload.push(row);
      }
      const thinking: string[] = [];
      for (const item of group.items) {
        if (item.kind !== 'thinking') continue;
        const value = item.text.trim();
        if (value.length > 0) thinking.push(value.substring(0, 240));
        if (thinking.length >= 3) break;
      }
      const groupPayload: Record<string, Object> = {
        'segment_key': key,
        'first_item_id': group.id,
        'tools': toolPayload.slice(0, 24)
      };
      if (thinking.length > 0) groupPayload['thinking'] = thinking;
      payload.push(groupPayload);
      if (payload.length >= 100) break;
    }
    if (payload.length === 0) return;
    const body: Record<string, Object> = { 'pane_id': paneId, 'generate': true, 'groups': payload };
    if (sessionId !== undefined && sessionId.length > 0) body['session_id'] = sessionId;
    await this.runHerdrBatch(backend, paneId, sessionId, body, reqKeys, true, 0);
  }

  private async runHerdrBatch(backend: ToolGroupSummaryBackend, paneId: string, sessionId: string | undefined,
    body: Record<string, Object>, reqKeys: string[], generate: boolean, pollAttempt: number): Promise<void> {
    let response: ToolGroupSummaryResponse;
    try {
      response = await backend.post('/api/herdr/step-summaries', body);
    } catch (e) {
      if (generate) for (const key of reqKeys) this.asked.delete(key);
      return;
    }
    if (response.status === 404) {
      this.herdrOff = true;
      return;
    }
    if (response.status < 200 || response.status > 299) return;
    const obj = ToolGroupSummaryStore.parse(response.text);
    if (obj === undefined) return;
    this.applySummaries(obj);
    const pending = ToolGroupSummaryStore.stringArrayAt(obj, 'pending');
    if (pollAttempt >= 2 || pending.length === 0) return;
    setTimeout((): void => {
      const still = pending.filter((key: string) => !this.cache.has(key));
      if (still.length === 0) return;
      const next: Array<Record<string, Object>> = still.map((key: string): Record<string, Object> => {
        const segment: Record<string, Object> = {};
        segment['segment_key'] = key;
        return segment;
      });
      const pollBody: Record<string, Object> = { 'pane_id': paneId, 'generate': false, 'groups': next };
      if (sessionId !== undefined && sessionId.length > 0) pollBody['session_id'] = sessionId;
      void this.runHerdrBatch(backend, paneId, sessionId, pollBody, [], false, pollAttempt + 1);
    }, pollAttempt === 0 ? 3500 : 6000);
  }

  private applySummaries(obj: Record<string, Object>): void {
    const summaries = obj['summaries'];
    if (summaries === undefined || summaries === null || typeof summaries !== 'object' || Array.isArray(summaries)) return;
    const values = summaries as Record<string, Object>;
    for (const key of Object.keys(values)) this.applyJSON(key, values[key]);
  }

  private static settled(segment: ToolGroupAlmaSegment): boolean {
    if (segment.parts.length === 0) return false;
    for (const part of segment.parts) {
      if (part.kind === 'reasoning') {
        if (part.state === 'streaming') return false;
      } else if (part.state !== 'output-available' && part.state !== 'output-error' && part.state !== 'output-denied') {
        return false;
      }
    }
    return true;
  }

  private static herdrToolArg(tool: ToolGroupHerdrTool): string {
    const keys: string[] = ['toolSummary', 'description', 'command', 'CommandLine', 'file_path', 'filePath',
      'TargetFile', 'path', 'pattern', 'query', 'url', 'prompt'];
    for (const key of keys) {
      const raw = tool.input[key];
      if (typeof raw !== 'string') continue;
      const value = (raw as string).trim();
      if (value.length === 0) continue;
      return value.split(/\s+/).join(' ').substring(0, 90);
    }
    return '';
  }

  private static parse(text: string): Record<string, Object> | undefined {
    try {
      const parsed = JSON.parse(text) as Object;
      if (parsed !== null && typeof parsed === 'object' && !Array.isArray(parsed)) {
        return parsed as Record<string, Object>;
      }
    } catch (e) {
      return undefined;
    }
    return undefined;
  }

  private static stringAt(raw: Record<string, Object>, key: string): string | undefined {
    const value = raw[key];
    return typeof value === 'string' ? value as string : undefined;
  }

  private static stringArrayAt(raw: Record<string, Object>, key: string): string[] {
    const value = raw[key];
    if (!Array.isArray(value)) return [];
    const out: string[] = [];
    for (const item of value as Object[]) {
      if (typeof item === 'string' && (item as string).length > 0) out.push(item as string);
    }
    return out;
  }
}
