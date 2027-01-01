import { AgentChatItem, AgentChatKind, HerdrToolCall } from './HerdrModels';
import { ToolGroupHerdrGroup, ToolGroupHerdrItem, ToolGroupHerdrTool } from '../chat/ToolGroupSummaries';

/** A contiguous run in a Herdr transcript. Thinking alone is still not a steps group. */
export class AgentChatStepGroup {
  items: AgentChatItem[];
  prevTime: number;
  nextTime: number;

  constructor(items: AgentChatItem[] = [], prevTime: number = 0, nextTime: number = 0) {
    this.items = items;
    this.prevTime = prevTime;
    this.nextTime = nextTime;
  }

  get id(): string {
    return this.items.length > 0 ? this.items[0].id : '';
  }

  get isSteps(): boolean {
    return this.items.some((item: AgentChatItem) => AgentChatStepGroups.isStep(item));
  }

  /** The desktop's step duration: previous item to next reply, at most 12h. */
  get spanSeconds(): number | undefined {
    const start = this.prevTime;
    const end = this.nextTime > 0 ? this.nextTime : (this.items.length > 0 ? this.items[this.items.length - 1].time : 0);
    if (start <= 0 || end <= 0) return undefined;
    const seconds = Math.round((end - start) / 1000);
    return seconds >= 1 && seconds <= 12 * 3600 ? seconds : undefined;
  }
}

enum AgentChatStepKind {
  Command = 'command',
  Edit = 'edit',
  Read = 'read',
  Search = 'search',
  Web = 'web',
  Agent = 'agent',
  Other = 'other'
}

/** The settled step runs used by both mobile clients' Herdr summaries. */
export class AgentChatStepGroups {
  /**
   * Mirrors `AgentChatGroup.grouping`: contiguous thinking and non-question
   * tool items between messages form one group. Every other item is its own
   * row, and a thinking-only group is not a steps group.
   */
  static grouping(items: AgentChatItem[], precedingTime: number = 0, hiding: Set<string> = new Set<string>()): AgentChatStepGroup[] {
    const out: AgentChatStepGroup[] = [];
    let prevTime = precedingTime;
    let openRun = -1;
    for (const item of items) {
      if (hiding.has(item.id)) continue;
      const stepOrThinking = AgentChatStepGroups.isStepOrThinking(item);
      const last = out.length > 0 ? out[out.length - 1] : undefined;
      if (stepOrThinking && last !== undefined && AgentChatStepGroups.isStepOrThinking(last.items[0])) {
        last.items.push(item);
      } else {
        if (item.kind !== AgentChatKind.Recap && openRun >= 0) {
          if (item.kind === AgentChatKind.Assistant) out[openRun].nextTime = item.time;
          openRun = -1;
        }
        out.push(new AgentChatStepGroup([item], prevTime));
        if (stepOrThinking) openRun = out.length - 1;
      }
      if (item.kind !== AgentChatKind.Recap) prevTime = item.time;
    }
    return out;
  }

  /** The last work run of the current turn stays laid out; earlier runs fold. */
  static held(items: AgentChatItem[], working: boolean): Set<string> {
    if (!working) return new Set<string>();
    let start = -1;
    for (let i = items.length - 1; i >= 0; i--) {
      if (items[i].kind === AgentChatKind.User && !items[i].queued) {
        start = i;
        break;
      }
    }
    let last = '';
    let runStart = '';
    let runHasTool = false;
    for (let i = start + 1; i < items.length; i++) {
      const item = items[i];
      if (AgentChatStepGroups.isStepOrThinking(item)) {
        if (runStart.length === 0) {
          runStart = item.id;
          runHasTool = false;
        }
        if (AgentChatStepGroups.isStep(item)) runHasTool = true;
        if (runHasTool) last = runStart;
      } else {
        runStart = '';
        runHasTool = false;
      }
    }
    return last.length > 0 ? new Set<string>([last]) : new Set<string>();
  }

  /** Group only actual steps for the paired desktop's summary endpoint. */
  static summaryGroups(items: AgentChatItem[]): ToolGroupHerdrGroup[] {
    const out: ToolGroupHerdrGroup[] = [];
    for (const group of AgentChatStepGroups.grouping(items)) {
      if (!group.isSteps) continue;
      const mapped: ToolGroupHerdrItem[] = [];
      for (const item of group.items) {
        if (item.kind === AgentChatKind.Thinking) {
          mapped.push(new ToolGroupHerdrItem(item.id, 'thinking', item.text));
        } else if (item.kind === AgentChatKind.Tool && item.tool !== undefined) {
          const tool = item.tool;
          mapped.push(new ToolGroupHerdrItem(item.id, 'tool', '', new ToolGroupHerdrTool(
            tool.id, tool.name, tool.summary, tool.input, tool.done, tool.isError
          )));
        }
      }
      out.push(new ToolGroupHerdrGroup(group.items[0].id, true, mapped));
    }
    return out;
  }

  /** A question card is a row of its own only when its payload is a real ask. */
  static isStep(item: AgentChatItem): boolean {
    if (item.kind !== AgentChatKind.Tool || item.tool === undefined) return false;
    return !AgentChatStepGroups.isQuestionCard(item.tool);
  }

  /** Deterministic fallback summary, matching the iOS and Android classifier. */
  static summary(tools: HerdrToolCall[], translate?: (kind: string, count: number) => string): string {
    const counts: Record<string, number> = {};
    const files: Set<string> = new Set<string>();
    const others: HerdrToolCall[] = [];
    for (const tool of tools) {
      const kind = AgentChatStepGroups.kind(tool.name);
      if (kind === AgentChatStepKind.Edit) {
        const path = AgentChatStepGroups.editPath(tool);
        if (path !== undefined) {
          if (files.has(path)) continue;
          files.add(path);
        }
      }
      if (kind === AgentChatStepKind.Other) others.push(tool);
      counts[kind] = (counts[kind] ?? 0) + 1;
    }

    const parts: string[] = [];
    for (const kind of [AgentChatStepKind.Command, AgentChatStepKind.Edit, AgentChatStepKind.Read,
      AgentChatStepKind.Search, AgentChatStepKind.Web, AgentChatStepKind.Agent, AgentChatStepKind.Other]) {
      const count = counts[kind] ?? 0;
      if (count === 0) continue;
      if (kind === AgentChatStepKind.Other) {
        parts.push(AgentChatStepGroups.otherLabel(others) ??
          (translate === undefined ? AgentChatStepGroups.phrase(kind, count) : translate(kind, count)));
      } else {
        parts.push(translate === undefined ? AgentChatStepGroups.phrase(kind, count) : translate(kind, count));
      }
    }
    const line = parts.join(', ');
    return line.length === 0 ? '' : line[0].toUpperCase() + line.substring(1);
  }

  static isStepOrThinking(item: AgentChatItem): boolean {
    return AgentChatStepGroups.isStep(item) || item.kind === AgentChatKind.Thinking;
  }

  /** Tool display name with transport wrappers removed, as in mobile fallback summaries. */
  static prettyName(raw: string): string {
    let name = AgentChatStepGroups.normalizeName(raw);
    if (name.startsWith('mcp__')) {
      const parts = name.split('__');
      if (parts.length >= 3 && parts[parts.length - 1].length > 0) name = parts[parts.length - 1];
    }
    const words = name.replace(/_/g, ' ').replace(/-/g, ' ').trim().split(/\s+/).filter((word: string) => word.length > 0);
    if (words.length === 0) return '';
    return words[0][0].toUpperCase() + words[0].substring(1) + (words.length > 1 ? ` ${words.slice(1).join(' ')}` : '');
  }

  /** Claude Code's quoted question/answer pairs read back from a tool result. */
  static askAnswers(result: string, questions: string[]): Map<string, string> {
    const answers: Map<string, string> = new Map<string, string>();
    let at = 0;
    for (let i = 0; i < questions.length; i++) {
      const question = questions[i];
      const key = `"${question}"="`;
      const found = result.indexOf(key, at);
      if (found < 0) continue;
      const start = found + key.length;
      let end = -1;
      const take = (separator: string): void => {
        const index = result.indexOf(separator, start);
        if (index >= 0 && (end < 0 || index < end)) end = index;
      };
      take('" selected preview:');
      take('" notes: ');
      for (let next = i + 1; next < questions.length; next++) take(`", "${questions[next]}"=`);
      for (const tail of ['". You can now continue', '". Read the answers', '". They also wrote', '". Call ']) take(tail);
      if (end < 0) end = result.lastIndexOf('"');
      if (end < start) continue;
      answers.set(question, result.substring(start, end));
      at = end;
    }
    return answers;
  }

  private static isQuestionCard(tool: HerdrToolCall): boolean {
    if (tool.name !== 'AskUserQuestion' && tool.name !== 'ask_user_question') return false;
    const questions = AgentChatStepGroups.questionTexts(tool);
    if (questions.length === 0) return false;
    if (tool.isError) return true;
    const result = tool.result.trim();
    if (result.length === 0) return true;
    return AgentChatStepGroups.askAnswers(result, questions).size > 0 || result.startsWith('The user did not answer');
  }

  private static questionTexts(tool: HerdrToolCall): string[] {
    const raw = tool.input['questions'];
    if (!Array.isArray(raw) || raw.length === 0) return [];
    const questions: string[] = [];
    for (const value of raw as Object[]) {
      if (typeof value === 'string') {
        questions.push(value as string);
      } else if (value !== null && typeof value === 'object' && !Array.isArray(value)) {
        const question = (value as Record<string, Object>)['question'];
        if (typeof question === 'string') questions.push(question as string);
      }
    }
    return questions;
  }

  private static normalizeName(raw: string): string {
    const name = raw.trim();
    const lower = name.toLowerCase();
    for (const prefix of ['default_api:', 'functions.', 'mcp_tools_']) {
      if (lower.startsWith(prefix)) return name.substring(prefix.length);
    }
    return name;
  }

  private static kind(raw: string): AgentChatStepKind {
    const name = AgentChatStepGroups.normalizeName(raw).toLowerCase();
    switch (name) {
      case 'bash': case 'bashoutput': case 'killshell': case 'shell': case 'exec_command': case 'local_shell':
      case 'run_command': case 'run_script': case 'command_status': case 'send_command_input': case 'read_terminal':
      case 'terminal':
        return AgentChatStepKind.Command;
      case 'edit': case 'multiedit': case 'write': case 'notebookedit': case 'apply_patch': case 'edit_file':
      case 'write_file': case 'write_to_file': case 'replace_file_content': case 'multi_replace_file_content':
        return AgentChatStepKind.Edit;
      case 'read': case 'view': case 'read_file': case 'view_file': case 'view_file_outline': case 'view_code_item':
      case 'read_thread': case 'read_resource': case 'list_dir':
        return AgentChatStepKind.Read;
      case 'grep': case 'glob': case 'ls': case 'find': case 'search': case 'grep_search': case 'find_by_name':
      case 'search_files': case 'ripgrep': case 'list_resources': case 'search_thread': case 'toolsearch':
        return AgentChatStepKind.Search;
      case 'webfetch': case 'websearch': case 'web_search': case 'search_web': case 'read_url_content': case 'fetch_url':
        return AgentChatStepKind.Web;
      case 'task': case 'agent': case 'invoke_subagent': case 'subagent':
        return AgentChatStepKind.Agent;
      default:
        return AgentChatStepKind.Other;
    }
  }

  private static editPath(tool: HerdrToolCall): string | undefined {
    for (const key of ['file_path', 'path', 'TargetFile']) {
      const value = tool.input[key];
      if (typeof value === 'string') return value as string;
    }
    return undefined;
  }

  private static otherLabel(others: HerdrToolCall[]): string | undefined {
    if (others.length === 0) return undefined;
    if (others.length === 1) {
      const summary = others[0].summary.trim();
      if (summary.length > 0) {
        const compact = summary.split(/\s+/).join(' ');
        return compact.length > 56 ? compact.substring(0, 56) + '…' : compact;
      }
      const name = AgentChatStepGroups.prettyName(others[0].name);
      return name.length > 0 ? name : undefined;
    }
    const name = AgentChatStepGroups.prettyName(others[0].name);
    if (name.length === 0) return undefined;
    for (let i = 1; i < others.length; i++) {
      if (AgentChatStepGroups.prettyName(others[i].name) !== name) return undefined;
    }
    return `${name} ×${others.length}`;
  }

  private static phrase(kind: AgentChatStepKind, count: number): string {
    const suffix = count === 1 ? '' : 's';
    switch (kind) {
      case AgentChatStepKind.Command: return `ran ${count} command${suffix}`;
      case AgentChatStepKind.Edit: return `edited ${count} file${suffix}`;
      case AgentChatStepKind.Read: return `read ${count} file${suffix}`;
      case AgentChatStepKind.Search: return count === 1 ? 'searched once' : `searched ${count} times`;
      case AgentChatStepKind.Web: return `looked up ${count} page${suffix}`;
      case AgentChatStepKind.Agent: return `ran ${count} subagent${suffix}`;
      case AgentChatStepKind.Other: return `${count} other step${suffix}`;
    }
  }
}
