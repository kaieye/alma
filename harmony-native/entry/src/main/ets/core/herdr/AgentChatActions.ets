import { AgentChatItem, AgentChatKind, HerdrPane, HerdrQueuedMessage, Wire } from './HerdrModels';
import { DeviceIdentity } from '../../features/pairing/DeviceIdentity';

export class AgentActionError extends Error {
  readonly code: string;

  constructor(code: string, message: string) {
    super(message);
    this.code = code;
  }
}

export class AgentQueueBack {
  text: string = '';
  attachments: string[] = [];
}

/** Leading message quotes, carried separately while a queued prompt is edited. */
export class AgentChatQuoteParts {
  quotes: string[] = [];
  text: string = '';
}

/** The quote-on-top format shared by both phone composers and the desktop. */
export class AgentChatQuotes {
  private static splitOne(text: string): AgentChatQuoteParts | undefined {
    const normalized = text.replace(/\r\n/g, '\n').replace(/\r/g, '\n').replace(/^\n+|\n+$/g, '');
    const lines = normalized.split('\n');
    const quoted: string[] = [];
    let at = 0;
    while (at < lines.length && lines[at].startsWith('>')) {
      let line = lines[at].substring(1);
      if (line.startsWith(' ')) line = line.substring(1);
      quoted.push(line);
      at++;
    }
    const quote = quoted.join('\n').trim();
    if (quote.length === 0) return undefined;
    const result = new AgentChatQuoteParts();
    result.quotes = [quote];
    result.text = lines.slice(at).join('\n').trim();
    return result;
  }

  /** Reads one or more quote blocks at the start, matching HerdrQuote.splitAll. */
  static splitAll(text: string): AgentChatQuoteParts {
    const result = new AgentChatQuoteParts();
    let rest = text;
    while (true) {
      const part = AgentChatQuotes.splitOne(rest);
      if (part === undefined) break;
      result.quotes.push(part.quotes[0]);
      rest = part.text;
    }
    result.text = rest;
    return result;
  }

  /** Rebuilds the exact leading blockquotes that Herdr receives on send. */
  static compose(quotes: string[], text: string): string {
    const blocks: string[] = [];
    for (const quote of quotes) {
      const trimmed = quote.trim();
      if (trimmed.length === 0) continue;
      blocks.push(trimmed.split('\n').map((line: string) => {
        const value = line.trim();
        return value.length === 0 ? '>' : `> ${value}`;
      }).join('\n'));
    }
    const body = text.trim();
    if (body.length > 0) blocks.push(body);
    return blocks.join('\n\n');
  }

  /** Words given back to the composer go before what was typed since. */
  static inFront(words: string, typed: string): string {
    const prior = typed.trim();
    const returned = words.trim();
    if (returned.length === 0) return prior;
    return prior.length === 0 ? returned : `${returned}\n${prior}`;
  }
}

/** Paragraph boundaries used by iOS/Android LiveThinking. */
export class AgentThinkingParagraphs {
  static split(text: string): string[] {
    return text.replace(/\r\n/g, '\n').replace(/\r/g, '\n')
      .split(/\n[\t ]*\n+/).map((part: string) => part.trim())
      .filter((part: string) => part.length > 0);
  }
}

/** Stable handover between the locally drawn send and the transcript row.
 *  Mirrors AgentChatModel.normalized / herdrSendKey. The chat route has no
 *  client row id, so the phones compare what the agent wrote with what was
 *  sent, after accounting for Claude's pasted-content wrapper and image paths. */
export class AgentSendIdentity {
  static normalize(text: string): string {
    let value = AgentQueueEdit.display(text);
    if (value.indexOf('uploads') >= 0) {
      value = value.replace(/"[^"\n]*[\\\/]herdr[\\\/]uploads[\\\/][^"\n]*\.(?:png|jpe?g|gif|webp|heic)"|[^\s"]*[\\\/]herdr[\\\/]uploads[\\\/][^\s"]*\.(?:png|jpe?g|gif|webp|heic)/gi,
        ' [Image] ');
    }
    if (value.indexOf('[Image #') >= 0) value = value.replace(/\[Image #\d+\]/g, ' [Image] ');
    return value.trim().split(/\s+/).filter((part: string) => part.length > 0).join(' ');
  }

  /** The transcript's user row or input-command notice for these sent words. */
  static standsFor(item: AgentChatItem, sent: string): boolean {
    const found = AgentSendIdentity.normalize(item.text);
    const expected = AgentSendIdentity.normalize(sent);
    if (item.kind === AgentChatKind.User) return found === expected;
    if (item.kind !== AgentChatKind.Notice || item.command !== 'input' || !expected.startsWith('/')) return false;
    if (found === expected) return true;
    const colon = found.indexOf(':');
    return colon > 1 && found.startsWith('/') && !found.substring(0, colon).includes(' ') &&
      `/${found.substring(colon + 1)}` === expected;
  }
}

/** The latest live Screen/Browser tool activity in an agent turn. */
export class AgentPipActivity {
  readonly screen: boolean;
  readonly browser: boolean;

  constructor(screen: boolean = false, browser: boolean = false) {
    this.screen = screen;
    this.browser = browser;
  }

  static latest(items: AgentChatItem[], working: boolean): AgentPipActivity {
    if (!working || items.length === 0) return new AgentPipActivity();
    let turnStart = 0;
    for (let i = items.length - 1; i >= 0; i--) {
      if (items[i].kind === AgentChatKind.User && !items[i].queued) {
        turnStart = i + 1;
        break;
      }
    }
    for (let i = items.length - 1; i >= turnStart; i--) {
      const tool = items[i].tool;
      if (tool === undefined) continue;
      const commandValue = tool.input['command'];
      const command = typeof commandValue === 'string' ? commandValue as string : '';
      const screen = tool.name.startsWith('computer-use__') || (tool.name === 'Bash' &&
        (command.includes('alma cu ') || command.includes('alma computer-use ')));
      const browser = (tool.name.startsWith('Browser') && tool.name !== 'BrowserClose') ||
        (tool.name === 'Bash' && command.includes('alma iab ') && !command.includes('alma iab pip '));
      return new AgentPipActivity(screen, browser);
    }
    return new AgentPipActivity();
  }
}

export interface AgentQueueBackend {
  takeQueue(paneID: string, idempotencyKey: string): Promise<AgentQueueBack>;
}

/** Editing the agent's pending queue (`POST /api/herdr/queue/take`). */
export class AgentQueueEdit {
  static canEdit(queued: HerdrQueuedMessage[]): boolean {
    return queued.length > 0 && queued.every((item: HerdrQueuedMessage) => item.editable);
  }

  /** Claude Code returns bracketed paste wrappers around queued prompts. */
  static display(text: string): string {
    return (text.indexOf('pasted_content') >= 0
      ? text.replace(/<\/?pasted_content[^>]*>/g, '') : text).trim();
  }

  static parse(status: number, body: string): AgentQueueBack {
    const raw = Wire.parseObject(body);
    const error = Wire.obj(raw, 'error');
    if (error !== undefined) {
      const code = Wire.str(error, 'code') ?? '';
      const detail = Wire.str(error, 'message') ?? '';
      if (code === 'queue_empty') {
        throw new AgentActionError(code, "The agent already has this message, so it can't be changed any more.");
      }
      if (code === 'agent_blocked') {
        throw new AgentActionError(code, 'The agent is waiting for your answer. Answer it first.');
      }
      throw new AgentActionError(code, detail);
    }
    const text = Wire.str(raw, 'text');
    if (status < 200 || status > 299 || text === undefined) {
      throw new AgentActionError('', `The computer answered with HTTP ${status}.`);
    }
    const result = new AgentQueueBack();
    result.text = text;
    result.attachments = Wire.strings(raw, 'attachments') ?? [];
    return result;
  }

  /** The same key is retried because the host has already removed these words from its queue. */
  static async take(backend: AgentQueueBackend, paneID: string, patienceMs: number = 45000,
    backoffMs: number = 1000): Promise<AgentQueueBack> {
    const key = DeviceIdentity.freshId();
    const deadline = Date.now() + patienceMs;
    while (true) {
      try {
        return await backend.takeQueue(paneID, key);
      } catch (error) {
        if (error instanceof AgentActionError) throw error;
        if (Date.now() + backoffMs > deadline) {
          throw new AgentActionError('link_dropped', 'Lost touch with the computer while taking the queued message.');
        }
        await new Promise<void>((resolve: () => void) => setTimeout(resolve, backoffMs));
      }
    }
  }
}

export class AgentRewindPoint {
  id: string = '';
  text: string = '';
  code: boolean = false;
  modes: string[] = [];
}

export class AgentRewindInfo {
  supported: boolean = false;
  reason: string = '';
  points: AgentRewindPoint[] = [];

  static from(raw: Record<string, Object> | undefined): AgentRewindInfo {
    const info = new AgentRewindInfo();
    info.supported = Wire.bool(raw, 'supported') === true;
    info.reason = Wire.str(raw, 'reason') ?? '';
    for (const value of Wire.list(raw, 'points')) {
      const point = new AgentRewindPoint();
      point.id = Wire.str(value, 'id') ?? '';
      point.text = Wire.str(value, 'text') ?? '';
      point.code = Wire.bool(value, 'code') === true;
      point.modes = Wire.strings(value, 'modes') ?? [];
      if (point.id.length > 0) info.points.push(point);
    }
    return info;
  }
}

export class AgentRewindChanges {
  files: number = 0;
  insertions: number = 0;
  deletions: number = 0;
  paths: string[] = [];

  static from(raw: Record<string, Object> | undefined): AgentRewindChanges | undefined {
    if (raw === undefined) return undefined;
    const changes = new AgentRewindChanges();
    changes.files = Wire.num(raw, 'files') ?? 0;
    changes.insertions = Wire.num(raw, 'insertions') ?? 0;
    changes.deletions = Wire.num(raw, 'deletions') ?? 0;
    changes.paths = Wire.strings(raw, 'paths') ?? [];
    return changes;
  }
}

export class AgentRewindResult {
  text: string = '';
  files: number | undefined = undefined;
  sessionID: string = '';
}

export class AgentBranchResult {
  paneID: string = '';
  sessionID: string = '';
  text: string = '';
}

/** The rewind and branch routes shared by the two phone clients. */
export class AgentRewind {
  static readonly CONVERSATION: string = 'conversation';
  static readonly CODE: string = 'code';
  static readonly BOTH: string = 'both';
  static readonly REWINDABLE: string[] = ['claude', 'codex', 'pi', 'omp', 'agy'];
  static readonly BRANCHABLE: string[] = ['claude', 'codex', 'pi', 'omp'];

  static agentOf(pane: HerdrPane | undefined): string {
    if (pane === undefined) return '';
    if (pane.agent === 'omp') return 'omp';
    return pane.sessionAgent.length > 0 ? pane.sessionAgent : pane.agent;
  }

  static rewindable(pane: HerdrPane | undefined): boolean {
    return AgentRewind.REWINDABLE.indexOf(AgentRewind.agentOf(pane)) >= 0;
  }

  static branchable(pane: HerdrPane | undefined): boolean {
    return AgentRewind.BRANCHABLE.indexOf(AgentRewind.agentOf(pane)) >= 0;
  }

  static modes(info: AgentRewindInfo, messageID: string): string[] {
    return info.points.find((point: AgentRewindPoint) => point.id === messageID)?.modes ?? [];
  }

  static rewind(status: number, raw: Record<string, Object> | undefined): AgentRewindResult {
    const error = Wire.obj(raw, 'error');
    if (error !== undefined) {
      throw new AgentActionError(Wire.str(error, 'code') ?? '',
        Wire.str(error, 'message') ?? 'Could not rewind this chat.');
    }
    if (status < 200 || status > 299 || Wire.bool(raw, 'ok') !== true) {
      const message = status === 404 ? 'Update Alma on that computer to rewind its chats.'
        : `The computer answered with HTTP ${status}.`;
      throw new AgentActionError('', message);
    }
    const result = new AgentRewindResult();
    result.text = Wire.str(raw, 'text') ?? '';
    result.files = Wire.num(raw, 'files');
    result.sessionID = Wire.str(raw, 'session_id') ?? '';
    return result;
  }

  static branch(status: number, raw: Record<string, Object> | undefined): AgentBranchResult {
    const error = Wire.obj(raw, 'error');
    if (error !== undefined) {
      throw new AgentActionError(Wire.str(error, 'code') ?? '',
        Wire.str(error, 'message') ?? 'Could not create the branch.');
    }
    const paneID = Wire.str(raw, 'pane_id') ?? '';
    if (status < 200 || status > 299 || paneID.length === 0) {
      const message = status === 404 ? 'Update Alma on that computer to branch a chat.'
        : `The computer answered with HTTP ${status}.`;
      throw new AgentActionError('', message);
    }
    const result = new AgentBranchResult();
    result.paneID = paneID;
    result.sessionID = Wire.str(raw, 'session_id') ?? '';
    result.text = Wire.str(raw, 'text') ?? '';
    return result;
  }
}
