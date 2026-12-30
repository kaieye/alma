/**
 * Activity folding for an assistant turn.
 *
 * Port of iOS ActivityFolding.swift, ActivitySegment.swift and TurnFold.swift
 * plus Android ToolExpand.kt, ActivitySegment.kt and TurnFold.kt. The API
 * boundary is intentionally small: message parts keep their wire index, and
 * a non-activity part closes the current run.
 */
export class ActivityItem {
  readonly index: number;
  /** reasoning | tool | tool-break | text | completion-text | attachment | break */
  readonly kind: string;
  readonly text: string;
  readonly toolName: string;
  readonly state: string;
  readonly reasoningDuration: number | undefined;
  /** Stable call identity used by the host's generated activity summaries. */
  readonly toolCallId: string;

  constructor(index: number, kind: string, text: string = '', toolName: string = '', state: string = '',
    reasoningDuration?: number, toolCallId: string = '') {
    this.index = index;
    this.kind = kind;
    this.text = text;
    this.toolName = toolName;
    this.state = state;
    this.reasoningDuration = reasoningDuration;
    this.toolCallId = toolCallId;
  }
}

export class ActivityPhase {
  /** thinking | exploring | making | running | generic */
  readonly kind: string;
  readonly items: ActivityItem[];

  constructor(kind: string, items: ActivityItem[]) {
    this.kind = kind;
    this.items = items;
  }

  get id(): number {
    return this.items.length > 0 ? this.items[0].index : 0;
  }

  get settled(): boolean {
    if (this.items.length === 0) return false;
    return this.items.every((item: ActivityItem) => item.kind === 'reasoning'
      ? item.state !== 'streaming'
      : item.state === 'output-available' || item.state === 'output-error' || item.state === 'output-denied');
  }

  get thinkingSeconds(): number | undefined {
    let sum = 0;
    let found = false;
    for (const item of this.items) {
      if (item.reasoningDuration !== undefined) {
        sum += item.reasoningDuration;
        found = true;
      }
    }
    return found ? sum : undefined;
  }

  static kindOf(item: ActivityItem): string {
    if (item.kind === 'reasoning') return 'thinking';
    if (ActivityPhase.exploring.includes(item.toolName)) return 'exploring';
    if (ActivityPhase.making.includes(item.toolName)) return 'making';
    if (ActivityPhase.running.includes(item.toolName)) return 'running';
    return 'generic';
  }

  static build(items: ActivityItem[]): ActivityPhase[] {
    const out: ActivityPhase[] = [];
    for (const item of items) {
      const kind = ActivityPhase.kindOf(item);
      const last = out.length > 0 ? out[out.length - 1] : undefined;
      if (last !== undefined && last.kind === kind) {
        out[out.length - 1] = new ActivityPhase(kind, last.items.concat([item]));
      } else {
        out.push(new ActivityPhase(kind, [item]));
      }
    }
    return out;
  }

  private static readonly exploring: string[] = [
    'Read', 'Glob', 'Grep', 'LS', 'ToolSearch', 'WebSearch', 'WebFetch', 'SearchThread', 'ReadThread', 'TaskList', 'TaskGet'
  ];
  private static readonly making: string[] = ['Edit', 'Write', 'MultiEdit', 'NotebookEdit'];
  private static readonly running: string[] = ['Bash', 'BashOutput', 'KillShell', 'run_script'];
}

export class ActivitySegment {
  readonly index: number;
  readonly phases: ActivityPhase[];
  readonly units: number;
  readonly thinkingOnly: boolean;
  readonly waitsOnApproval: boolean;

  constructor(items: ActivityItem[]) {
    this.index = items.length > 0 ? items[0].index : 0;
    this.phases = ActivityPhase.build(items);
    this.units = this.phases.reduce((count: number, phase: ActivityPhase) =>
      count + (phase.kind === 'thinking' ? 1 : phase.items.length), 0);
    this.thinkingOnly = this.phases.length > 0 && this.phases.every((phase: ActivityPhase) => phase.kind === 'thinking');
    this.waitsOnApproval = items.some((item: ActivityItem) => item.state === 'approval-requested');
  }

  static build(items: ActivityItem[]): ActivitySegment[] {
    const ordered = items.slice().sort((a: ActivityItem, b: ActivityItem) => a.index - b.index);
    const out: ActivitySegment[] = [];
    let run: ActivityItem[] = [];
    for (const item of ordered) {
      if (item.kind === 'break' || item.kind === 'text' || item.kind === 'tool-break') {
        if (run.length > 0) {
          out.push(new ActivitySegment(run));
          run = [];
        }
        continue;
      }
      if (item.kind === 'reasoning' || item.kind === 'tool') run.push(item);
    }
    if (run.length > 0) out.push(new ActivitySegment(run));
    return out;
  }
}

export class ActivityFoldSettings {
  /** auto | always | never, same values as ui.toolCardDefaultExpand. */
  readonly tools: string;
  readonly foldsThinking: boolean;

  constructor(tools: string = 'auto', foldsThinking: boolean = false) {
    this.tools = tools === 'always' || tools === 'never' ? tools : 'auto';
    this.foldsThinking = foldsThinking;
  }

  /**
   * A subagent transcript is read as a timeline. The iOS client changes its
   * `always` default to `auto` there so a long completed transcript starts
   * folded, while an active group can still show its recent steps. Keep the
   * reader's explicit per-group choice and Fold thinking setting intact.
   */
  readOnly(): ActivityFoldSettings {
    return new ActivityFoldSettings(this.tools === 'always' ? 'auto' : this.tools, this.foldsThinking);
  }

  opensRun(live: boolean, thinkingOnly: boolean): boolean {
    if (this.tools === 'always') return !(this.foldsThinking && thinkingOnly);
    if (this.tools === 'auto') return live && !this.foldsThinking;
    return false;
  }

  /** What an agent's run of steps shows, matching iOS ActivityFolding.Steps. */
  steps(choice: boolean | undefined, live: boolean): string {
    if (choice !== undefined) return choice ? 'all' : 'line';
    if (this.tools === 'always') return 'all';
    if (this.tools === 'auto') return live ? 'tail' : 'line';
    return 'line';
  }

  foldsThinkingPhases(thinkingOnly: boolean): boolean {
    return this.foldsThinking && this.tools === 'always' && !thinkingOnly;
  }
}

export class ActivityFoldChoice {
  readonly id: string;
  readonly open: boolean;

  constructor(id: string, open: boolean) {
    this.id = id;
    this.open = open;
  }
}

export class TurnFoldSegment {
  readonly id: string;
  readonly waitsOnApproval: boolean;
  readonly units: number;
  readonly openByDefault: boolean;
  readonly thinkingOnly: boolean;
  readonly botAuthored: boolean;

  constructor(id: string, activity: ActivitySegment, live: boolean, botAuthored: boolean = false) {
    this.id = id;
    this.waitsOnApproval = activity.waitsOnApproval;
    this.units = activity.units;
    this.openByDefault = live;
    this.thinkingOnly = activity.thinkingOnly;
    this.botAuthored = botAuthored;
  }
}

/** Pure fold-all behavior from both phone clients' TurnFold implementations. */
export class TurnFold {
  static shows(segments: TurnFoldSegment[]): boolean {
    return segments.some((segment: TurnFoldSegment) => segment.units > 0);
  }

  static isOpen(segment: TurnFoldSegment, choices: ActivityFoldChoice[], settings: ActivityFoldSettings): boolean {
    if (segment.waitsOnApproval) return true;
    const choice = choices.find((row: ActivityFoldChoice) => row.id === segment.id);
    const effectiveSettings = segment.botAuthored
      ? new ActivityFoldSettings(settings.tools, true) : settings;
    return choice !== undefined ? choice.open : effectiveSettings.opensRun(segment.openByDefault, segment.thinkingOnly);
  }

  static anyOpen(segments: TurnFoldSegment[], choices: ActivityFoldChoice[], settings: ActivityFoldSettings): boolean {
    return segments.some((segment: TurnFoldSegment) => !segment.waitsOnApproval && TurnFold.isOpen(segment, choices, settings));
  }

  static toggled(segments: TurnFoldSegment[], choices: ActivityFoldChoice[], settings: ActivityFoldSettings): ActivityFoldChoice[] {
    const nextOpen = !TurnFold.anyOpen(segments, choices, settings);
    const next = choices.filter((choice: ActivityFoldChoice) => !segments.some((segment: TurnFoldSegment) => segment.id === choice.id));
    for (const segment of segments) next.push(new ActivityFoldChoice(segment.id, nextOpen));
    return next;
  }
}

export class ActivityTimelineEntry {
  /** text | activity | tool | attachment */
  readonly kind: string;
  readonly index: number;
  readonly text: string;
  readonly segment: ActivitySegment | undefined;

  constructor(kind: string, index: number, text: string = '', segment?: ActivitySegment) {
    this.kind = kind;
    this.index = index;
    this.text = text;
    this.segment = segment;
  }
}

/** Keeps prose, work segments and exceptional tool cards in wire order. */
export class ActivityTimeline {
  static build(items: ActivityItem[], cut?: number): ActivityTimelineEntry[] {
    const ordered = items.slice().sort((a: ActivityItem, b: ActivityItem) => a.index - b.index);
    const out: ActivityTimelineEntry[] = [];
    let run: ActivityItem[] = [];
    const flush = (): void => {
      if (run.length > 0) {
        const segment = new ActivitySegment(run);
        out.push(new ActivityTimelineEntry('activity', segment.index, '', segment));
        run = [];
      }
    };
    for (const item of ordered) {
      // A compaction seam can fall between two adjacent activity parts. Keep
      // the rendered runs on either side separate so the seam has a place.
      if (cut !== undefined && run.length > 0 && run[0].index < cut && item.index >= cut) {
        flush();
      }
      if (item.kind === 'reasoning' || item.kind === 'tool') {
        run.push(item);
      } else {
        flush();
        if (item.kind === 'text' || item.kind === 'completion-text') {
          out.push(new ActivityTimelineEntry('text', item.index, item.text));
        } else if (item.kind === 'attachment') {
          out.push(new ActivityTimelineEntry('attachment', item.index));
        } else if (item.kind === 'tool-break') {
          out.push(new ActivityTimelineEntry('tool', item.index));
        }
      }
    }
    flush();
    return out;
  }
}
