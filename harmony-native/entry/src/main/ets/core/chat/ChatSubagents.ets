import { AgentTaskDetail, ToolCallPart } from '../networking/AlmaApi';

/** The Task / Agent call as it appears in an ordinary chat message. */
export class ChatSubagentCall {
  readonly tool: ToolCallPart;

  constructor(tool: ToolCallPart) {
    this.tool = tool;
  }

  static isSubagent(tool: ToolCallPart): boolean {
    return tool.toolName === 'Task' || tool.toolName === 'Agent';
  }

  get toolCallId(): string { return this.tool.toolCallId; }

  private input(): Record<string, Object> | undefined {
    const raw = this.record(this.tool.inputData);
    if (raw === undefined) return undefined;
    const args = this.record(raw['args']);
    return args ?? raw;
  }

  private output(): Record<string, Object> | undefined { return this.record(this.tool.outputData); }

  private record(raw: Object | undefined): Record<string, Object> | undefined {
    return raw !== undefined && raw !== null && typeof raw === 'object' && !Array.isArray(raw)
      ? raw as Record<string, Object> : undefined;
  }

  private string(raw: Record<string, Object> | undefined, key: string): string | undefined {
    const value = raw?.[key];
    return typeof value === 'string' ? value as string : undefined;
  }

  get description(): string {
    const value = this.string(this.input(), 'description')?.trim() ?? '';
    return value;
  }

  get prompt(): string | undefined { return this.string(this.input(), 'prompt'); }
  get agentType(): string | undefined {
    return this.string(this.input(), 'subagent_type') ?? this.string(this.input(), 'agent_id');
  }
  get model(): string | undefined { return this.string(this.input(), 'model'); }
  get taskId(): string | undefined {
    return this.string(this.output(), 'taskId') ?? this.string(this.output(), 'task_id');
  }
  get snapshotStatus(): string | undefined { return this.string(this.output(), 'status'); }
  get finished(): boolean { return this.tool.state === 'output-available' || this.tool.state === 'output-error'; }
  get failed(): boolean { return this.tool.state === 'output-error' || this.snapshotStatus === 'failed'; }

  get result(): string | undefined {
    const raw = this.tool.outputData;
    let value = '';
    if (typeof raw === 'string') {
      value = raw as string;
    } else if (Array.isArray(raw)) {
      value = this.blockText(raw as Object[]).join('\n');
    } else {
      const output = this.output();
      value = this.string(output, 'result') ?? this.string(output, 'output') ?? '';
      if (value.length === 0) {
        const content = output?.['content'];
        if (Array.isArray(content)) value = this.blockText(content as Object[]).join('\n');
      }
    }
    const trimmed = value.trim();
    if (trimmed.length === 0 || trimmed === 'Task is still running...' ||
      trimmed === 'Agent started in background. Use TaskOutput to check results.') return undefined;
    return value;
  }

  private blockText(blocks: Object[]): string[] {
    const out: string[] = [];
    for (const blockValue of blocks) {
      const block = this.record(blockValue);
      const content = this.record(block?.['content']);
      const value = this.string(block, 'text') ?? this.string(content, 'text');
      if (value !== undefined) out.push(value);
    }
    return out;
  }

  get error(): string | undefined { return this.string(this.output(), 'error') ?? (this.tool.errorText.length > 0 ? this.tool.errorText : undefined); }
  get interrupted(): boolean {
    return (this.tool.state === 'output-error' && this.tool.errorText === 'Interrupted (app restarted)') ||
      this.error === 'Process terminated on app restart';
  }
  get stopped(): boolean {
    return (this.tool.state === 'output-error' && this.tool.errorText === 'Generation stopped') ||
      this.error === 'Generation stopped';
  }
  get canResume(): boolean { return this.interrupted || this.stopped; }
  get isBackground(): boolean {
    const status = this.snapshotStatus;
    return status !== undefined && ChatSubagentCall.RUNNING.has(status);
  }

  get isAsyncLaunch(): boolean {
    const rawAsync = this.tool.rawPart?.['asyncAgentLaunched'];
    if (rawAsync === true) return true;
    const status = this.snapshotStatus;
    if (status !== undefined) {
      if (ChatSubagentCall.TERMINAL.has(status)) return false;
      if (status === 'async_launched') return true;
    }
    const output = this.tool.outputData;
    const text = typeof output === 'string' ? output as string : undefined;
    if (this.hasAsyncText(text) || this.hasAsyncText(this.string(this.output(), 'message')) ||
      this.hasAsyncText(this.string(this.output(), 'result')) || this.hasAsyncText(this.string(this.output(), 'output')) ||
      this.hasAsyncText(this.string(this.output(), 'content'))) return true;
    if (Array.isArray(output) && this.blocksHaveAsync(output as Object[])) return true;
    const content = this.output()?.['content'];
    if (Array.isArray(content) && this.blocksHaveAsync(content as Object[])) return true;
    return this.output()?.['isAsync'] === true;
  }

  private hasAsyncText(value: string | undefined): boolean {
    return value?.trim().startsWith('Async agent launched') === true;
  }

  private blocksHaveAsync(blocks: Object[]): boolean {
    return this.blockText(blocks).some((text: string) => this.hasAsyncText(text));
  }

  isActiveInTurn(): boolean {
    return this.tool.state.length === 0 || this.tool.state === 'input-streaming' ||
      this.tool.state === 'input-available' || this.isBackground || this.isAsyncLaunch;
  }

  initialRunning(generating: boolean): boolean {
    if (this.isBackground && this.taskId !== undefined) return true;
    if ((this.isBackground || this.isAsyncLaunch) && generating) return true;
    return !this.finished && generating;
  }

  rowState(generating: boolean, task: AgentTaskDetail | undefined, gone: boolean): ChatSubagentRowState {
    if (this.isBackground && task !== undefined) {
      if (ChatSubagentCall.RUNNING.has(task.status)) return ChatSubagentRowState.Running;
      if (task.status === 'failed' || task.status === 'error') return ChatSubagentRowState.Failed;
      if (task.status === 'cancelled' || task.status === 'killed' || task.status === 'interrupted') return ChatSubagentRowState.Stopped;
      return ChatSubagentRowState.Done;
    }
    if (!this.finished && generating) return ChatSubagentRowState.Running;
    if (this.isBackground && this.taskId !== undefined) return gone ? ChatSubagentRowState.Stopped : ChatSubagentRowState.Running;
    if ((this.isBackground || this.isAsyncLaunch) && generating) return ChatSubagentRowState.Running;
    if (this.interrupted) return ChatSubagentRowState.Interrupted;
    if (this.stopped) return ChatSubagentRowState.Stopped;
    if (this.failed) return ChatSubagentRowState.Failed;
    return this.finished ? ChatSubagentRowState.Done : ChatSubagentRowState.Stopped;
  }

  static readonly RUNNING: Set<string> = new Set<string>([
    'created', 'resumed', 'running', 'async_launched', 'queued', 'pending', 'in_progress'
  ]);
  static readonly TERMINAL: Set<string> = new Set<string>([
    'completed', 'failed', 'error', 'cancelled', 'canceled', 'killed', 'stopped', 'interrupted', 'not_found'
  ]);
}

export enum ChatSubagentRowState {
  Running,
  Interrupted,
  Failed,
  Done,
  Stopped
}

/** The background task IDs a visible list still needs to refresh. */
export function chatSubagentTasksToPoll(calls: ChatSubagentCall[], tasks: AgentTaskDetail[], gone: string[]): string[] {
  const out: string[] = [];
  for (const call of calls) {
    const id = call.taskId;
    if (!call.isBackground || id === undefined || gone.indexOf(id) >= 0 || out.indexOf(id) >= 0) continue;
    const task = tasks.find((row: AgentTaskDetail) => row.id === id);
    if (task !== undefined && !ChatSubagentCall.RUNNING.has(task.status)) continue;
    out.push(id);
  }
  return out;
}
