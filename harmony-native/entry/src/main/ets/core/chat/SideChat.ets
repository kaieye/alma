/** `metadata.side`: what a side chat is beside, how many copied messages it
 *  begins with, and whether it may run commands. Port of mobile SideChat. */
export class SideRecord {
  parent: string;
  base: number;
  run: boolean;

  constructor(parent: string, base: number = 0, run: boolean = false) {
    this.parent = parent;
    this.base = Math.max(0, base);
    this.run = run;
  }

  json(): Record<string, Object> {
    return { 'parent': this.parent, 'base': this.base, 'run': this.run };
  }

  static from(raw: Object | undefined): SideRecord | undefined {
    if (raw === undefined || raw === null || typeof raw !== 'object' || Array.isArray(raw)) return undefined;
    const row = raw as Record<string, Object>;
    const parent = SideChat.stringField(row, 'parent');
    if (parent === undefined || parent.length === 0) return undefined;
    return new SideRecord(parent, SideChat.numberField(row, 'base') ?? 0, SideChat.boolField(row, 'run') ?? false);
  }
}

/** `metadata.sideChat`: the coding agent session beside which this chat lives. */
export class SideAgent {
  static readonly LOCAL_HOST: string = 'local';
  static readonly PREFIX: string = 'agent:';
  host: string;
  pane: string;
  session: string;
  agent: string;
  cwd: string;
  title: string;
  away: boolean;

  constructor(host: string, pane: string, session: string, agent: string = '', cwd: string = '', title: string = '', away: boolean = false) {
    this.host = host;
    this.pane = pane;
    this.session = session;
    this.agent = agent;
    this.cwd = cwd;
    this.title = title;
    this.away = away;
  }

  parent(): string {
    return `${SideAgent.PREFIX}${this.host}:${this.session}`;
  }

  json(): Record<string, Object> {
    const row: Record<string, Object> = { 'host': this.host, 'pane': this.pane, 'session': this.session };
    if (this.agent.length > 0) row['agent'] = this.agent;
    if (this.cwd.length > 0) row['cwd'] = this.cwd;
    if (this.title.length > 0) row['title'] = this.title;
    if (this.away) row['away'] = true;
    return row;
  }

  static from(raw: Object | undefined): SideAgent | undefined {
    if (raw === undefined || raw === null || typeof raw !== 'object' || Array.isArray(raw)) return undefined;
    const row = raw as Record<string, Object>;
    const host = SideChat.stringField(row, 'host');
    const session = SideChat.stringField(row, 'session');
    if (host === undefined || host.length === 0 || session === undefined || session.length === 0) return undefined;
    return new SideAgent(host, SideChat.stringField(row, 'pane') ?? '', session,
      SideChat.stringField(row, 'agent') ?? '', SideChat.stringField(row, 'cwd') ?? '',
      SideChat.stringField(row, 'title') ?? '', SideChat.boolField(row, 'away') ?? false);
  }
}

export class SideTurn {
  readonly limits: string;
  readonly context: string | undefined;

  constructor(limits: string = 'open', context?: string) {
    this.limits = limits;
    this.context = context;
  }

  /** Apply the exact send fields used by ThreadSocket on the two phones. */
  apply(data: Record<string, Object>): void {
    if (this.limits === 'readOnly') {
      data['readOnly'] = true;
      data['tools'] = ['Read', 'Grep', 'Glob'];
      data['enabledMCPServerIds'] = [];
    } else if (this.limits === 'noTools') {
      data['noTools'] = true;
      data['tools'] = [];
      data['enabledMCPServerIds'] = [];
    }
    if (this.context !== undefined && this.context.length > 0) data['ephemeralContext'] = this.context;
  }
}

export class SideChat {
  static readonly NAME_MAX: number = 60;
  static readonly BACK_MAX: number = 20000;
  readonly record: SideRecord;
  readonly agent: SideAgent | undefined;

  constructor(record: SideRecord, agent?: SideAgent) {
    this.record = record;
    this.agent = agent;
  }

  static fromMetadata(metadata: Object | undefined): SideChat | undefined {
    if (metadata === undefined || metadata === null || typeof metadata !== 'object' || Array.isArray(metadata)) return undefined;
    const row = metadata as Record<string, Object>;
    const agent = SideAgent.from(row['sideChat']);
    const record = SideRecord.from(row['side']) ?? (agent === undefined ? undefined : new SideRecord(agent.parent()));
    return record === undefined ? undefined : new SideChat(record, agent);
  }

  get canRun(): boolean {
    return this.record.run && this.agent?.away !== true;
  }

  copies(earlier: number, held: number): number {
    return Math.min(held, Math.max(0, this.record.base - earlier));
  }

  turn(context?: string): SideTurn {
    if (this.agent?.away === true) return new SideTurn('noTools', context);
    return new SideTurn(this.record.run ? 'open' : 'readOnly', context);
  }

  /** The first non-empty line, with the heading, quote or list mark removed. */
  static displayName(question: string): string {
    const lines = question.split(/\r?\n/);
    for (const source of lines) {
      const clean = source.replace(/^[#>*\- \t]+/, '').trim().replace(/\s+/g, ' ');
      if (clean.length > 0) return SideChat.cut(clean, SideChat.NAME_MAX);
    }
    return '';
  }

  /** `/side` or `/btw` at the beginning of a message; nil for other text. */
  static command(text: string, names: string[] = ['/side', '/btw']): string | undefined {
    const trimmed = text.trim();
    for (const name of names) {
      if (!trimmed.startsWith(name)) continue;
      const rest = trimmed.substring(name.length);
      if (rest.length === 0 || /^\s/.test(rest)) return rest.trim();
    }
    return undefined;
  }

  static backed(text: string): string {
    return `From a side chat about this session:\n\n${SideChat.cut(text, SideChat.BACK_MAX)}`;
  }

  /** Labels may not contain characters used by the composer's reference syntax. */
  static sanitizeReferenceLabel(raw: string): string {
    const cleaned = raw.replace(/[\[\]()]/g, '').replace(/\n/g, ' ').replace(/\s{2,}/g, ' ').trim();
    const label = cleaned.length > 0 ? cleaned : 'reference';
    return Array.from(label).slice(0, 120).join('');
  }

  static transcript(messages: SideChatTranscriptMessage[]): SideChatSaid {
    const rows: string[] = [];
    let question = '';
    let lastId: string | undefined = undefined;
    for (const message of messages) {
      if ((message.role !== 'user' && message.role !== 'assistant') || message.optimisticId !== undefined ||
        message.isCompactionSummary) continue;
      const words = message.text.trim();
      if (words.length === 0) continue;
      if (message.role === 'user' && question.length === 0) question = words;
      rows.push(`${message.role === 'user' ? 'User' : 'Assistant'}: ${words}`);
      lastId = message.id;
    }
    return new SideChatSaid(rows.join('\n\n'), question, lastId);
  }

  static unread(agent: SideAgent, last: string | undefined): string {
    if (last !== undefined && last.length > 0) {
      return `(The session could not be read just now. This is how it stood when it was last read.)\n\n${last}`;
    }
    let text = `# Side chat about a coding agent's session\nThe user is asking about a session of ${agent.agent.length > 0 ? agent.agent : 'a coding agent'}`;
    if (agent.title.length > 0) text += `, "${agent.title}"`;
    if (agent.cwd.length > 0) text += `, in the folder ${agent.cwd}`;
    return `${text}. You are not that agent. The session's record could not be read just now: answer from what was said in this chat, and when the question needs the session itself, say plainly that you cannot see it right now.`;
  }

  static cut(text: string, max: number): string {
    const chars = Array.from(text);
    return chars.length <= max ? text : chars.slice(0, max).join('') + '…';
  }

  static stringField(row: Record<string, Object>, key: string): string | undefined {
    const value = row[key];
    return typeof value === 'string' ? value as string : undefined;
  }

  static boolField(row: Record<string, Object>, key: string): boolean | undefined {
    const value = row[key];
    return typeof value === 'boolean' ? value as boolean : undefined;
  }

  static numberField(row: Record<string, Object>, key: string): number | undefined {
    const value = row[key];
    return typeof value === 'number' ? value as number : undefined;
  }
}

export interface SideContextApi {
  requestResponse(method: string, path: string, jsonBody?: string): Promise<SideContextResponse>;
}

export class SideContextResponse {
  status: number = 0;
  text: string = '';
}

export class SideChatSaid {
  readonly text: string;
  readonly question: string;
  readonly lastId: string | undefined;

  constructor(text: string, question: string, lastId: string | undefined) {
    this.text = text;
    this.question = question;
    this.lastId = lastId;
  }
}

/** The message fields the phone transcript uses. */
export class SideChatTranscriptMessage {
  readonly id: string;
  readonly role: string;
  readonly optimisticId: string | undefined;
  readonly isCompactionSummary: boolean;
  readonly text: string;

  constructor(id: string, role: string, optimisticId: string | undefined, isCompactionSummary: boolean, text: string) {
    this.id = id;
    this.role = role;
    this.optimisticId = optimisticId;
    this.isCompactionSummary = isCompactionSummary;
    this.text = text;
  }
}

/** `/api/side-chats` row, latest first on the phone. */
export class SideChatRow {
  id: string;
  title: string;
  model: string | undefined;
  side: SideChat;
  isGenerating: boolean;
  updatedAt: string;

  constructor(id: string, title: string, model: string | undefined, side: SideChat, isGenerating: boolean, updatedAt: string) {
    this.id = id;
    this.title = title;
    this.model = model;
    this.side = side;
    this.isGenerating = isGenerating;
    this.updatedAt = updatedAt;
  }

  static from(raw: Object): SideChatRow | undefined {
    if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) return undefined;
    const row = raw as Record<string, Object>;
    const id = SideChat.stringField(row, 'id');
    const record = SideRecord.from(raw);
    if (id === undefined || record === undefined) return undefined;
    return new SideChatRow(id, SideChat.stringField(row, 'title') ?? '', SideChat.stringField(row, 'model'),
      new SideChat(record, SideAgent.from(row['sideChat'])), SideChat.boolField(row, 'isGenerating') ?? false,
      SideChat.stringField(row, 'updatedAt') ?? '');
  }
}

/** The last side chat shown for one parent, kept for this app session like
 *  `AppModel.lastSideChats` on iOS and Android. A draft id also gives the
 *  composer a stable local key before the first message creates a thread. */
export class SideChatRemembered {
  readonly threadId: string;
  readonly draftId: string;
  readonly side: SideChat;

  constructor(threadId: string, draftId: string, side: SideChat) {
    this.threadId = threadId;
    this.draftId = draftId;
    this.side = side;
  }
}

export class SideChatMemory {
  private static readonly parents: Map<string, SideChatRemembered> = new Map<string, SideChatRemembered>();
  private static draftSerial: number = 0;

  static get(parent: string): SideChatRemembered | undefined {
    return SideChatMemory.parents.get(parent);
  }

  /** Begins a fresh lazy side-thread draft, preserving it across sheet reopen. */
  static newDraft(parent: string, side: SideChat): SideChatRemembered {
    SideChatMemory.draftSerial++;
    const remembered = new SideChatRemembered('', `side-draft-${Date.now()}-${SideChatMemory.draftSerial}`, side);
    SideChatMemory.parents.set(parent, remembered);
    return remembered;
  }

  static rememberDraft(parent: string, draftId: string, side: SideChat): void {
    if (draftId.length > 0) SideChatMemory.parents.set(parent, new SideChatRemembered('', draftId, side));
  }

  static rememberThread(parent: string, threadId: string, side: SideChat): void {
    if (threadId.length > 0) SideChatMemory.parents.set(parent, new SideChatRemembered(threadId, '', side));
  }

  static forget(parent: string): void {
    SideChatMemory.parents.delete(parent);
  }
}

/** A newly branched or created side thread plus its copied-message base. */
export class SideChatCreated {
  readonly thread: Object;
  readonly side: SideChat;
  readonly base: number;

  constructor(thread: Object, side: SideChat, base: number) {
    this.thread = thread;
    this.side = side;
    this.base = Math.max(0, base);
  }
}

/** Reads a coding agent's session for one side-chat question. */
export class SideContext {
  static readonly WAIT_MS: number = 8000;

  static async read(api: SideContextApi,
    pane: string, files: boolean): Promise<string | undefined> {
    let timer: number = -1;
    const wait = new Promise<string | undefined>((resolve: (value: string | undefined) => void) => {
      timer = setTimeout(() => resolve(undefined), SideContext.WAIT_MS);
    });
    const query = `?pane=${encodeURIComponent(pane)}${files ? '&files=1' : ''}`;
    const read = api.requestResponse('GET', `/api/herdr/chat/context${query}`, undefined)
      .then((response: SideContextResponse): string | undefined => {
        if (response.status < 200 || response.status > 299) return undefined;
        try {
          const body = JSON.parse(response.text) as Record<string, Object>;
          if (body['error'] !== undefined) return undefined;
          const value = SideChat.stringField(body, 'text')?.trim() ?? '';
          return value.length > 0 ? value : undefined;
        } catch (_) {
          return undefined;
        }
      }).catch((): undefined => undefined);
    const result = await Promise.race([read, wait]);
    if (timer !== -1) clearTimeout(timer);
    return result;
  }
}

