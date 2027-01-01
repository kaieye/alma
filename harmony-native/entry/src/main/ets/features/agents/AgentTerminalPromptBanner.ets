import { common } from '@kit.AbilityKit';
import { HerdrClient } from '../../core/networking/HerdrClient';
import { AgentChatItem, AgentChatKind, AgentStatus, HerdrToolCall, Wire } from '../../core/herdr/HerdrModels';
import { TerminalPaintRow, TerminalPaintRun, TerminalScreen } from '../../core/herdr/TerminalScreen';
import { resourceText } from '../../design/SafeText';
import { Palette, Tokens } from '../../design/Tokens';
import { Haptics } from '../../platform/Haptics';
import { SettingsStore } from '../settings/SettingsStore';
import { systemDark } from '../settings/SettingsTheme';
import { AgentPendingPrompt, AgentTerminalPrompt, AgentTerminalPromptOption, AgentTerminalPromptTab } from './AgentTerminalPrompt';

class AgentTerminalApprovalLayout {
  allow: number = 0;
  always: number = 1;
  deny: number = 2;
  scope: string = '';

  constructor(allow: number, always: number, deny: number, scope: string) {
    this.allow = allow;
    this.always = always;
    this.deny = deny;
    this.scope = scope;
  }
}

/** The terminal-only counterpart of the mobile AgentPromptBanner. */
@Component
export struct AgentTerminalPromptBanner {
  @Prop @Watch('onPaneChanged') paneID: string = '';
  @Prop @Watch('onClientChanged') herdr: HerdrClient | undefined = undefined;
  @Prop @Watch('onScreenTextChanged') screenText: string = '';
  @Prop screenRows: TerminalPaintRow[] = [];
  @Prop screenFontFamily: string = 'monospace';
  @Prop screenFontSize: number = 14;
  @Prop screenContentWidth: number = 0;
  @Prop screenBackground: string = Palette.background;
  @Prop onChatAboutThis: (() => void) | undefined = undefined;
  @Prop onPromptKeyActionChange: ((action: ((key: string) => boolean) | undefined) => void) | undefined = undefined;

  @State private activeScreen: string = '';
  @State private parsed: AgentPendingPrompt | undefined = undefined;
  @State private pendingCalls: HerdrToolCall[] = [];
  @State private editing: string = '';
  @State private draft: string = '';
  @State private draftFor: string = '';
  @State private chosen: string = '';
  @State private submitting: boolean = false;
  @State private answered: boolean = false;
  @State private chatMode: boolean = false;
  @State private chatDraft: string = '';
  @State private question: string = '';
  @State private pendingChecks: Record<string, boolean> = {};
  @State private failure: string = '';
  @State private misses: number = 0;
  @State private showScreen: boolean = false;
  @State private paneStatus: AgentStatus = AgentStatus.Unknown;
  @State private commandExpanded: boolean = false;

  private active: boolean = false;
  private epoch: number = 0;
  private pollTimer: number = -1;
  private screenPollTimer: number = -1;
  private secondReadTimer: number = -1;
  private callsLoading: boolean = false;
  private periodicRead: boolean = false;
  private signature: string = '';
  private parsedScreen: string = '';
  private paneBlockedKind: string = '';
  private asksPerson: boolean = false;
  private screenAsks: boolean = false;
  private boxShows: boolean = false;
  private chatBusy: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.activeScreen = TerminalScreen.stripAnsi(this.screenText).replace(/\r/g, '');
    this.updatePrompt();
    this.refreshPaneStatus();
    this.pollCalls();
    this.pollTimer = setInterval(() => this.pollCalls(), 2000);
    this.scheduleScreenRead(0);
    this.onPromptKeyActionChange?.((key: string): boolean => this.promptKeyAction(key));
  }

  aboutToDisappear(): void {
    this.active = false;
    this.epoch += 1;
    clearInterval(this.pollTimer);
    this.pollTimer = -1;
    clearTimeout(this.screenPollTimer);
    clearTimeout(this.secondReadTimer);
    this.screenPollTimer = -1;
    this.secondReadTimer = -1;
    this.onPromptKeyActionChange?.(undefined);
  }

  private onPaneChanged(): void {
    if (!this.active) return;
    this.epoch += 1;
    this.pendingCalls = [];
    this.parsed = undefined;
    this.parsedScreen = '';
    this.editing = '';
    this.draft = '';
    this.draftFor = '';
    this.chosen = '';
    this.submitting = false;
    this.answered = false;
    this.chatMode = false;
    this.chatDraft = '';
    this.pendingChecks = {};
    this.failure = '';
    this.signature = '';
    this.misses = 0;
    this.showScreen = false;
    this.commandExpanded = false;
    this.asksPerson = false;
    this.screenAsks = false;
    this.boxShows = false;
    this.chatBusy = false;
    this.periodicRead = false;
    this.activeScreen = TerminalScreen.stripAnsi(this.screenText).replace(/\r/g, '');
    this.updatePrompt();
    this.refreshPaneStatus();
    clearTimeout(this.secondReadTimer);
    this.secondReadTimer = -1;
    this.scheduleScreenRead(0);
    void this.pollCalls();
  }

  private onClientChanged(): void {
    this.onPaneChanged();
  }

  private onScreenTextChanged(): void {
    this.activeScreen = TerminalScreen.stripAnsi(this.screenText).replace(/\r/g, '');
    this.updatePrompt();
  }

  private current(epoch: number, client: HerdrClient, paneID: string): boolean {
    return this.active && epoch === this.epoch && client === this.herdr && !client.isClosed() && paneID === this.paneID;
  }

  private refreshPaneStatus(): boolean {
    const pane = this.herdr?.snapshot.pane(this.paneID);
    const status = pane?.agentStatus ?? AgentStatus.Unknown;
    this.paneBlockedKind = pane?.blockedKind ?? '';
    const changed = status !== this.paneStatus;
    this.paneStatus = status;
    return changed && status === AgentStatus.Blocked;
  }

  private shouldShowPromptBanner(): boolean {
    if (this.paneBlockedKind === 'usage_limit' || this.paneBlockedKind === 'disconnected') return false;
    const blocked = this.paneStatus === AgentStatus.Blocked;
    return (blocked && this.screenAsks) || ((blocked && !this.boxShows) || this.asksPerson || this.screenAsks) && !this.chatBusy;
  }

  private promptKeyAction(key: string): boolean {
    if (!this.shouldShowPromptBanner() || this.answered || this.submitting) return false;
    const prompt = this.currentPrompt();
    if (prompt === undefined) return false;
    if (key === 'escape') {
      if (!prompt.cancel) return false;
      this.dismiss(prompt);
      return true;
    }
    const index = prompt.options.findIndex((option: AgentTerminalPromptOption) => option.number === key);
    if (index < 0) return false;
    Haptics.selection();
    this.choose(prompt, index);
    return true;
  }

  private scheduleScreenRead(delayMs: number): void {
    clearTimeout(this.screenPollTimer);
    if (!this.active) return;
    this.screenPollTimer = setTimeout(() => {
      this.screenPollTimer = -1;
      void this.pollScreen();
    }, delayMs);
  }

  private async pollScreen(): Promise<void> {
    if (!this.active) return;
    const becameBlocked = this.refreshPaneStatus();
    await this.reread();
    if (becameBlocked && this.active) {
      clearTimeout(this.secondReadTimer);
      this.secondReadTimer = setTimeout(() => {
        this.secondReadTimer = -1;
        void this.reread();
      }, 700);
    }
    this.scheduleScreenRead(this.currentPrompt() === undefined ? 800 : 2000);
  }

  private async readScreen(client: HerdrClient, paneID: string): Promise<Record<string, Object> | undefined> {
    let timer: number = -1;
    try {
      return await Promise.race([
        client.screenRead(paneID, true),
        new Promise<Record<string, Object> | undefined>((_resolve: (value: Record<string, Object> | undefined) => void,
          reject: (reason?: Object) => void) => {
          timer = setTimeout(() => reject(new Error('Timed out')), 4000);
        })
      ]);
    } finally {
      clearTimeout(timer);
    }
  }

  private currentPrompt(): AgentPendingPrompt | undefined {
    if (this.parsed !== undefined) return this.parsed.aligned(this.pendingCalls);
    return AgentTerminalPrompt.fromCall(this.pendingCalls, this.activeScreen);
  }

  private promptSignature(prompt: AgentPendingPrompt | undefined): string {
    if (prompt === undefined) return '';
    return JSON.stringify([
      prompt.question, prompt.header, prompt.command, prompt.commandFromCall, prompt.contextRaw, prompt.clipped,
      prompt.submit, prompt.submitRow, prompt.submitSelected, prompt.cursor, prompt.tab,
      prompt.tabs.map((tab: AgentTerminalPromptTab) => [tab.label, tab.done]),
      prompt.hints, prompt.cancel, prompt.spaceToggles, prompt.bare, prompt.fromCall,
      prompt.options.map((option: AgentTerminalPromptOption) => [
        option.number, option.label, option.checked, option.detail, option.keys
      ])
    ]);
  }

  private updatePrompt(): void {
    const previousScreen = this.parsedScreen;
    const previous = this.parsed?.aligned(this.pendingCalls) ?? AgentTerminalPrompt.fromCall(this.pendingCalls, previousScreen);
    this.parsed = AgentTerminalPrompt.parse(this.activeScreen);
    const prompt = this.currentPrompt();
    this.parsedScreen = this.activeScreen;
    const next = this.promptSignature(prompt);
    if (next !== this.signature) {
      this.signature = next;
      if (prompt !== undefined) {
        if (!this.chatMode) this.question = prompt.question;
        const sameRows = previous !== undefined && prompt.question === previous.question &&
          prompt.submit === previous.submit && prompt.submitRow === previous.submitRow &&
          prompt.options.length === previous.options.length &&
          prompt.options.every((option: AgentTerminalPromptOption, index: number) => {
            const old = previous.options[index];
            return old !== undefined && old.number === option.number && old.label === option.label;
          });
        const sameAsk = previous !== undefined && (previous.fromCall
          ? previous.question === prompt.question
          : AgentTerminalPrompt.sameAsk(previous, previousScreen, prompt, this.activeScreen));
        if (!sameRows) {
          this.editing = '';
          this.draft = '';
          this.draftFor = '';
        }
        if (!sameAsk) {
          this.chosen = '';
          this.answered = false;
          this.pendingChecks = {};
        }
      } else {
        if (!this.chatMode) this.question = '';
        this.editing = '';
        this.draft = '';
        this.draftFor = '';
        this.chosen = '';
        this.answered = false;
        this.pendingChecks = {};
      }
    }
  }

  /** Mirrors the mobile banner's last 40 unfinished calls and its eight
   *  running Agent / Task transcripts while the pane is blocked. */
  private async pollCalls(): Promise<void> {
    const client = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (this.callsLoading || client === undefined || paneID.length === 0 || !this.current(epoch, client, paneID)) return;
    this.callsLoading = true;
    try {
      const answer = await client.chat(paneID, 60);
      if (!this.current(epoch, client, paneID)) return;
      const items = (answer.page?.items ?? []).slice(-40);
      const calls: HerdrToolCall[] = [];
      const runningSubagents: HerdrToolCall[] = [];
      for (const item of items) {
        const tool = item.tool;
        if (item.kind !== AgentChatKind.Tool || tool === undefined || tool.done) continue;
        calls.push(tool);
        if (tool.name === 'Agent' || tool.name === 'Task') runningSubagents.push(tool);
      }
      const nested: HerdrToolCall[] = [];
      if (client.snapshot.pane(paneID)?.agentStatus === AgentStatus.Blocked) {
        const watched = runningSubagents.slice(-8);
        const answers = await Promise.all(watched.map((tool: HerdrToolCall) => client.subagent(paneID, tool.id, 60)));
        if (!this.current(epoch, client, paneID)) return;
        for (const subanswer of answers) {
          const subitems = (subanswer.page?.items ?? []).slice(-40);
          for (const item of subitems) {
            if (item.kind === AgentChatKind.Tool && item.tool !== undefined && !item.tool.done) nested.push(item.tool);
          }
        }
      }
      this.pendingCalls = calls.concat(nested);
      this.updatePrompt();
    } catch (_) {
      // The live screen can still provide choices when chat history is unavailable.
    } finally {
      this.callsLoading = false;
    }
  }

  private async confirm(seen: AgentPendingPrompt, seenScreen: string): Promise<AgentPendingPrompt | undefined> {
    const client = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (client === undefined || !this.current(epoch, client, paneID)) return undefined;
    try {
      const read = await this.readScreen(client, paneID);
      if (!this.current(epoch, client, paneID)) return undefined;
      const rawText = read === undefined ? '' : (Wire.str(read, 'text') ?? '');
      const text = TerminalScreen.stripAnsi(rawText).replace(/\r/g, '');
      this.misses = 0;
      this.failure = '';
      this.activeScreen = text;
      const parsed = AgentTerminalPrompt.parse(text);
      if (parsed === undefined && seen.fromCall) {
        const built = AgentTerminalPrompt.fromCall(this.pendingCalls, text);
        if (built !== undefined && built.isSameQuestion(seen) && built.shownOn(text)) {
          this.updatePrompt();
          return built;
        }
      }
      const now = parsed?.aligned(this.pendingCalls);
      if (now === undefined || (seen.fromCall ? now.question !== seen.question :
        !AgentTerminalPrompt.sameAsk(seen, seenScreen, now, text))) {
        this.updatePrompt();
        return undefined;
      }
      this.updatePrompt();
      return now;
    } catch (e) {
      if (!this.current(epoch, client, paneID)) return undefined;
      this.misses += 1;
      this.failure = e instanceof Error ? e.message : String(e);
      this.chosen = '';
      return undefined;
    }
  }

  private move(steps: number): string[] {
    const keys: string[] = [];
    for (let i = 0; i < Math.abs(steps); i++) keys.push(steps < 0 ? 'up' : 'down');
    return keys;
  }

  private async press(prompt: AgentPendingPrompt, index: number): Promise<void> {
    const option = prompt.options[index];
    if (option === undefined) return;
    const client = this.herdr;
    if (client === undefined) return;
    if (option.keys !== undefined && option.keys.length > 0) {
      for (let i = 0; i < option.keys.length; i++) {
        if (i > 0) await new Promise<void>((resolve: () => void) => setTimeout(resolve, 700));
        await client.sendKeys(this.paneID, option.keys[i]);
      }
      return;
    }
    const steps = prompt.steps(prompt.row(index));
    if (steps !== undefined) await client.sendKeys(this.paneID, this.move(steps).concat(['enter']));
    else await client.sendText(this.paneID, option.number);
  }

  private async tick(prompt: AgentPendingPrompt, index: number): Promise<void> {
    const client = this.herdr;
    if (client === undefined) return;
    const steps = prompt.steps(prompt.row(index));
    if (prompt.spaceToggles && steps !== undefined) {
      await client.sendKeys(this.paneID, this.move(steps).concat([prompt.toggleKey]));
    } else {
      await this.press(prompt, index);
    }
  }

  private choose(prompt: AgentPendingPrompt, index: number): void {
    const option = prompt.options[index];
    if (option === undefined || this.answered || (this.submitting && option.checked === undefined)) return;
    if (prompt.isFreeText(index)) {
      if (this.draftFor !== option.number) this.draft = option.label.startsWith('Type something') ? '' : option.label;
      this.draftFor = option.number;
      this.editing = option.number;
      const id = this.promptFieldID();
      setTimeout(() => this.getUIContext().getFocusController().requestFocus(id), 50);
      return;
    }
    void this.answer(prompt, index);
  }

  private async answer(seen: AgentPendingPrompt, index: number): Promise<void> {
    const option = seen.options[index];
    if (option === undefined) return;
    const seenScreen = this.activeScreen;
    if (option.checked !== undefined) {
      const previous = this.pendingChecks[option.number];
      const current = previous ?? option.checked;
      const optimistic: Record<string, boolean> = {};
      for (const key of Object.keys(this.pendingChecks)) optimistic[key] = this.pendingChecks[key];
      optimistic[option.number] = !current;
      this.pendingChecks = optimistic;
      Haptics.light();
      try {
        const now = await this.confirm(seen, seenScreen);
        if (now === undefined) {
          this.restoreCheck(option.number, previous);
          return;
        }
        const mapped = seen.indexIn(now, index);
        if (now.options[mapped] === undefined) {
          this.restoreCheck(option.number, previous);
          return;
        }
        await this.tick(now, mapped);
        await new Promise<void>((resolve: () => void) => setTimeout(resolve, 300));
        await this.reread();
        this.clearCheck(option.number);
      } catch (e) {
        this.restoreCheck(option.number, previous);
        this.failure = e instanceof Error ? e.message : String(e);
      }
      return;
    }
    this.submitting = true;
    this.chosen = option.number;
    Haptics.light();
    try {
      const now = await this.confirm(seen, seenScreen);
      if (now === undefined) {
        this.chosen = '';
        return;
      }
      const mapped = seen.indexIn(now, index);
      const current = now.options[mapped];
      if (current === undefined) {
        this.chosen = '';
        return;
      }
      this.answered = true;
      this.chosen = current.number;
      await this.press(now, mapped);
      if (option.label.startsWith('Chat about this') || option.label.startsWith('No, and tell')) {
        this.answered = false;
        this.chatMode = true;
        this.chatDraft = '';
        const id = this.chatFieldID();
        setTimeout(() => this.getUIContext().getFocusController().requestFocus(id), 50);
        return;
      }
      for (const delay of [300, 700, 1500]) {
        await new Promise<void>((resolve: () => void) => setTimeout(resolve, delay));
        await this.reread();
      }
      const still = this.currentPrompt();
      if (still !== undefined && (seen.fromCall ? still.question === seen.question :
        AgentTerminalPrompt.sameAsk(seen, seenScreen, still, this.activeScreen))) {
        this.answered = false;
        this.chosen = '';
      }
    } catch (e) {
      this.failure = e instanceof Error ? e.message : String(e);
      this.answered = false;
      this.chosen = '';
    } finally {
      this.submitting = false;
    }
  }

  private ready(prompt: AgentPendingPrompt): boolean {
    for (const option of prompt.options) {
      if (option.checked === undefined) continue;
      const value = this.pendingChecks[option.number] ?? option.checked;
      if (value) return true;
    }
    return false;
  }

  private restoreCheck(number: string, previous: boolean | undefined): void {
    const checks: Record<string, boolean> = {};
    for (const key of Object.keys(this.pendingChecks)) {
      if (key !== number) checks[key] = this.pendingChecks[key];
    }
    if (previous !== undefined) checks[number] = previous;
    this.pendingChecks = checks;
  }

  private clearCheck(number: string): void {
    this.restoreCheck(number, undefined);
  }

  private submit(prompt: AgentPendingPrompt): void {
    if (this.submitting || !this.ready(prompt)) return;
    void this.submitValue(prompt);
  }

  private async submitValue(seen: AgentPendingPrompt): Promise<void> {
    const seenScreen = this.activeScreen;
    const client = this.herdr;
    this.submitting = true;
    try {
      const now = await this.confirm(seen, seenScreen);
      if (now === undefined || client === undefined) return;
      if (now.submitsByEnter) {
        await client.sendKeys(this.paneID, ['enter']);
      } else if (now.submit.length > 0 && now.submitRow >= 0) {
        const steps = now.steps(now.submitRow);
        if (steps !== undefined) await client.sendKeys(this.paneID, this.move(steps).concat(['enter']));
      }
      await new Promise<void>((resolve: () => void) => setTimeout(resolve, 400));
      await this.reread();
    } catch (e) {
      this.failure = e instanceof Error ? e.message : String(e);
    } finally {
      this.submitting = false;
    }
  }

  private submitText(prompt: AgentPendingPrompt, index: number): void {
    void this.submitTextValue(prompt, index);
  }

  private async submitTextValue(seen: AgentPendingPrompt, index: number): Promise<void> {
    const words = this.draft.trim();
    this.editing = '';
    this.draftFor = '';
    if (words.length === 0 || this.submitting) return;
    const seenScreen = this.activeScreen;
    const client = this.herdr;
    this.submitting = true;
    try {
      const now = await this.confirm(seen, seenScreen);
      if (now === undefined || client === undefined) return;
      const mapped = seen.indexIn(now, index);
      const option = now.options[mapped];
      if (option === undefined) return;
      const steps = now.steps(now.row(mapped));
      if (steps !== undefined) {
        const keys = this.move(steps);
        const erase = option.label.startsWith('Type something') ? 0 : TerminalScreen.graphemes(option.label).length;
        for (let i = 0; i < erase; i++) keys.push('backspace');
        if (keys.length > 0) await client.sendKeys(this.paneID, keys);
      } else if (now.fromCall) {
        await client.sendText(this.paneID, option.number);
      } else {
        return;
      }
      await client.sendText(this.paneID, words);
      if (now.submit.length === 0) {
        this.chosen = option.number;
        await client.sendKeys(this.paneID, ['enter']);
      }
      await new Promise<void>((resolve: () => void) => setTimeout(resolve, 300));
      await this.reread();
    } catch (e) {
      this.failure = e instanceof Error ? e.message : String(e);
    } finally {
      this.submitting = false;
    }
  }

  private moveTab(prompt: AgentPendingPrompt, target: number): void {
    const from = prompt.tab;
    if (from < 0 || target === from || this.submitting) return;
    Haptics.selection();
    void this.moveTabValue(prompt, from, target);
  }

  private async moveTabValue(seen: AgentPendingPrompt, from: number, target: number): Promise<void> {
    const seenScreen = this.activeScreen;
    const client = this.herdr;
    this.submitting = true;
    try {
      if (await this.confirm(seen, seenScreen) === undefined || client === undefined) return;
      const keys: string[] = [];
      for (let i = 0; i < Math.abs(target - from); i++) keys.push(target < from ? 'left' : 'right');
      if (keys.length > 0) await client.sendKeys(this.paneID, keys);
      await new Promise<void>((resolve: () => void) => setTimeout(resolve, 200));
      await this.reread();
      await new Promise<void>((resolve: () => void) => setTimeout(resolve, 500));
      await this.reread();
    } catch (e) {
      this.failure = e instanceof Error ? e.message : String(e);
    } finally {
      this.submitting = false;
    }
  }

  private dismiss(prompt: AgentPendingPrompt): void {
    if (this.submitting || !prompt.cancel) return;
    Haptics.selection();
    void this.dismissValue(prompt);
  }

  private async dismissValue(seen: AgentPendingPrompt): Promise<void> {
    const seenScreen = this.activeScreen;
    const client = this.herdr;
    this.submitting = true;
    this.answered = true;
    try {
      if (await this.confirm(seen, seenScreen) === undefined || client === undefined) {
        this.answered = false;
        return;
      }
      await client.sendKeys(this.paneID, ['esc']);
      await this.reread();
      if (this.currentPrompt()?.question === seen.question) this.answered = false;
    } catch (e) {
      this.failure = e instanceof Error ? e.message : String(e);
      this.answered = false;
    } finally {
      this.submitting = false;
    }
  }

  private sendChat(): void {
    void this.sendChatValue();
  }

  private async sendChatValue(): Promise<void> {
    const words = this.chatDraft.trim();
    const client = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (words.length === 0 || client === undefined || !this.current(epoch, client, paneID) || this.submitting) return;
    this.submitting = true;
    try {
      await client.prompt(paneID, words);
      if (!this.current(epoch, client, paneID)) return;
      this.failure = '';
      this.chatDraft = '';
      this.answered = true;
      void this.pollCalls();
    } catch (e) {
      this.failure = e instanceof Error ? e.message : String(e);
    } finally {
      this.submitting = false;
    }
  }

  private async reread(): Promise<void> {
    const client = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (client === undefined || !this.current(epoch, client, paneID)) return;
    if (this.periodicRead) return;
    this.periodicRead = true;
    try {
      const read = await this.readScreen(client, paneID);
      if (!this.current(epoch, client, paneID)) return;
      const rawText = read === undefined ? '' : (Wire.str(read, 'text') ?? '');
      this.misses = 0;
      this.activeScreen = TerminalScreen.stripAnsi(rawText).replace(/\r/g, '');
      this.updatePrompt();
    } catch (_) {
      if (this.current(epoch, client, paneID)) this.misses += 1;
    } finally {
      this.periodicRead = false;
    }
  }

  private approval(prompt: AgentPendingPrompt): AgentTerminalApprovalLayout | undefined {
    if ((prompt.command.length === 0 && prompt.contextRaw.length === 0) || prompt.submit.length > 0 ||
      prompt.options.length !== 3 || prompt.options[0].label !== 'Yes' || !prompt.options[2].label.startsWith('No')) {
      return undefined;
    }
    const middle = prompt.options[1].label;
    if (middle.startsWith('Yes, and ')) {
      return new AgentTerminalApprovalLayout(0, 1, 2, middle.substring('Yes, and '.length));
    }
    if (!middle.startsWith('Yes, allow ')) return undefined;
    const scope = middle.substring('Yes, '.length).replace(/\s*\(shift\+tab\)$/, '');
    return new AgentTerminalApprovalLayout(0, 1, 2, scope);
  }

  private approvalOption(prompt: AgentPendingPrompt, index: number): AgentTerminalPromptOption | undefined {
    return prompt.options[index];
  }

  @Builder
  private approvalButton(title: string, index: number, prompt: AgentPendingPrompt, filled: boolean) {
    Button() {
      Row({ space: 5 }) {
        if (this.chosen === this.approvalOption(prompt, index)?.number) {
          Text('✓').fontWeight(FontWeight.Bold)
            .fontSize(Tokens.textCaption)
            .fontColor(filled ? (this.dark() ? Palette.backgroundDark : Palette.background) : this.fg())
        }
        Text(title).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontSize(Tokens.textCaption)
          .fontWeight(FontWeight.Medium)
          .fontColor(filled ? (this.dark() ? Palette.backgroundDark : Palette.background) : this.fg())
      }
      .width('100%')
      .height(40)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(filled ? this.fg() : this.inputColor())
      .borderRadius(20)
    }
    .layoutWeight(1)
    .height(40)
    .backgroundColor(Color.Transparent)
    .onClick(() => {
      Haptics.selection();
      this.choose(prompt, index);
    })
  }

  @Builder
  private approvalRow(prompt: AgentPendingPrompt, layout: AgentTerminalApprovalLayout) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        this.approvalButton('Deny', layout.deny, prompt, false)
        this.approvalButton('Always Allow', layout.always, prompt, false)
        this.approvalButton('Allow', layout.allow, prompt, true)
      }.width('100%')
      Text(`Always Allow: ${layout.scope}`)
        .fontSize(Tokens.textCaption)
        .fontColor(this.secondary())
        .maxLines(2)
        .width('100%')
        .padding({ left: Tokens.spaceSm, right: Tokens.spaceSm })
    }.width('100%')
  }

  private openScreen(): void {
    Haptics.selection();
    this.showScreen = true;
  }

  @Builder
  private screenSheet() {
    Column({ space: Tokens.spaceSm }) {
      Text('Screen')
        .fontSize(Tokens.textHeadline)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.fg())
        .width('100%')
      Scroll() {
        Text(this.activeScreen)
          .width('100%')
          .fontSize(Tokens.textBody)
          .fontFamily('monospace')
          .fontColor(this.fg())
          .copyOption(CopyOptions.InApp)
          .textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
    }
    .width('100%')
    .height('100%')
    .padding(Tokens.spaceMd)
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  private promptFieldID(): string { return `agent-terminal-prompt-${this.paneID}`; }
  private chatFieldID(): string { return `agent-terminal-chat-${this.paneID}`; }
  private promptNow(): AgentPendingPrompt {
    return this.currentPrompt() ?? new AgentPendingPrompt('', [], -1);
  }
  private approvalNow(): AgentTerminalApprovalLayout | undefined {
    return this.approval(this.promptNow());
  }

  private promptTabActive(): boolean {
    return this.promptNow().tab >= 0;
  }

  private promptChecked(option: AgentTerminalPromptOption): boolean {
    return this.pendingChecks[option.number] ?? option.checked === true;
  }

  private promptOptionActive(option: AgentTerminalPromptOption, index: number): boolean {
    return this.chosen === option.number || this.promptNow().cursor === index;
  }

  private promptOptionForeground(option: AgentTerminalPromptOption, index: number): string {
    return this.promptOptionActive(option, index)
      ? (this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground) : this.fg();
  }

  private promptOptionBackground(option: AgentTerminalPromptOption, index: number): string {
    return this.promptOptionActive(option, index)
      ? (this.dark() ? Palette.primaryDark : Palette.primary) : this.inputColor();
  }

  private promptSubmitLabel(): string {
    return this.promptNow().submit.length > 0 ? this.promptNow().submit : 'Submit';
  }

  private promptSubmitEnabled(): boolean {
    return (this.promptNow().submit.length > 0 && this.promptNow().cursor !== undefined) ||
      this.promptNow().submitsByEnter;
  }

  @Builder
  private promptBanner() {
    if (this.chatMode) {
      Column({ space: 8 }) {
        if (this.question.length > 0) {
          Text(this.question).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg())
        }
        Row({ space: 8 }) {
          TextInput({ placeholder: '', text: this.chatDraft })
            .id(this.chatFieldID())
            .layoutWeight(1)
            .height(40)
            .borderRadius(10)
            .backgroundColor(this.inputColor())
            .fontColor(this.fg())
            .enterKeyType(EnterKeyType.Send)
            .onChange((value: string) => { this.chatDraft = value; })
            .onSubmit(() => { this.sendChat(); })
          Button('×').onClick(() => { this.chatMode = false; this.answered = false; })
          Button(resourceText(this.getUIContext().getHostContext()?.resourceManager,
            $r('app.string.agent_launch_send'), 'Send'))
            .enabled(this.chatDraft.trim().length > 0 && !this.submitting)
            .onClick(() => { this.sendChat(); })
        }
        if (this.failure.length > 0) {
          Text(`Not sent: ${this.failure}`).fontSize(Tokens.textCaption)
            .fontColor(this.dark() ? '#f28b82' : '#d64545').width('100%')
        }
      }
      .width('100%')
      .padding(Tokens.spaceMd)
      .backgroundColor(this.inputColor())
      .borderRadius(12)
    } else if (this.currentPrompt() !== undefined && !this.answered) {
      Scroll() {
        Column({ space: 8 }) {
          Row({ space: 8 }) {
            Blank().layoutWeight(1)
            Button('Screen')
              .fontSize(Tokens.textCaption)
              .fontColor(this.secondary())
              .backgroundColor(this.inputColor())
              .onClick(() => { this.openScreen(); })
              .accessibilityText('Show screen')
          }.width('100%')
          if (this.promptNow().command.length > 0) {
            Text(this.promptNow().command).fontSize(Tokens.textCaption).fontColor(this.secondary()).fontFamily('monospace')
          }
          if (this.promptNow().contextRaw.length > 0) {
            Text(this.promptNow().contextRaw).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(4)
          }
          if (this.promptNow().header.length > 0) {
            Text(this.promptNow().header).fontSize(Tokens.textCaption).fontColor(this.secondary())
          }
          Text(this.promptNow().question)
            .fontSize(Tokens.textBody)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.fg())
            .width('100%')
          if (this.promptNow().tabs.length > 1) {
            Row({ space: 6 }) {
              ForEach(this.promptNow().tabs, (tab: AgentTerminalPromptTab, index: number) => {
                Button(`${tab.done ? '✓' : '○'} ${tab.label}`)
                  .fontSize(Tokens.textCaption)
                  .enabled(!this.submitting && this.promptTabActive())
                  .onClick(() => { this.moveTab(this.promptNow(), index); })
              }, (tab: AgentTerminalPromptTab, index: number) => `${index}:${tab.label}`)
            }
          }
          if (this.approvalNow() !== undefined && this.editing.length === 0) {
            this.approvalRow(this.promptNow(), this.approvalNow()!)
          } else {
            ForEach(this.promptNow().options, (option: AgentTerminalPromptOption, index: number) => {
              if (this.editing.length === 0 || this.editing === option.number) {
                Row({ space: 8 }) {
                  if (!this.promptNow().bare) Text(option.number).fontColor(this.secondary()).fontFamily('monospace')
                  if (option.checked !== undefined) {
                    Text(this.promptChecked(option) ? '☑' : '☐').fontSize(Tokens.textBody).fontColor(this.fg())
                  }
                  if (this.editing === option.number) {
                    TextInput({ placeholder: option.label.startsWith('Type something') ? 'Type something' : option.label, text: this.draft })
                      .id(this.promptFieldID())
                      .layoutWeight(1)
                      .height(40)
                      .fontColor(this.fg())
                      .backgroundColor(this.inputColor())
                      .enterKeyType(this.promptNow().submit.length === 0 ? EnterKeyType.Send : EnterKeyType.Done)
                      .onChange((value: string) => { this.draft = value; })
                      .onSubmit(() => { this.submitText(this.promptNow(), index); })
                      .onBlur(() => { if (this.editing === option.number) this.editing = ''; })
                    Button('×').onClick(() => { this.editing = ''; })
                  } else {
                    Column({ space: 2 }) {
                      Text(option.label).fontColor(this.promptOptionForeground(option, index)).width('100%')
                      if (option.detail !== undefined && option.detail.length > 0) {
                        Text(option.detail).fontSize(Tokens.textCaption)
                          .fontColor(this.promptOptionForeground(option, index)).maxLines(4).width('100%')
                      }
                    }.layoutWeight(1)
                  }
                  if (this.chosen === option.number) Text('✓').fontColor(this.fg())
                }
                .width('100%')
                .padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
                .backgroundColor(this.promptOptionBackground(option, index))
                .borderRadius(10)
                .onClick(() => {
                  if (this.editing.length === 0) {
                    Haptics.selection();
                    this.choose(this.promptNow(), index);
                  }
                })
              }
            }, (option: AgentTerminalPromptOption) => option.number)
          }
          if (this.promptSubmitEnabled()) {
            Button(this.promptSubmitLabel())
              .enabled(this.ready(this.currentPrompt()) && !this.submitting)
              .width('100%')
              .onClick(() => {
                Haptics.selection();
                this.submit(this.promptNow());
              })
          }
          if (this.promptNow().hints.length > 0) {
            Text(this.promptNow().hints).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
          }
          if (this.promptNow().cancel) {
            Button(resourceText(this.getUIContext().getHostContext()?.resourceManager,
              $r('app.string.screen_hint_dismiss'), 'Dismiss'))
              .enabled(!this.submitting)
              .onClick(() => { this.dismiss(this.promptNow()); })
          }
          if (this.failure.length > 0) {
            Text(`Not sent: ${this.failure}`).fontSize(Tokens.textCaption)
              .fontColor(this.dark() ? '#f28b82' : '#d64545').width('100%')
          }
        }
        .width('100%')
      }
      .width('100%')
      .constraintSize({ maxHeight: 320 })
      .scrollBar(BarState.Auto)
      .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
      .border({ width: 1, color: this.dark() ? Palette.borderDark : Palette.border })
      .borderRadius(12)
      .padding(Tokens.spaceMd)
    } else if (this.paneStatus === AgentStatus.Blocked) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text('Waiting for you').fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg())
          if (this.misses >= 2) Text('Reconnecting…').fontSize(Tokens.textCaption).fontColor(this.secondary())
        }.layoutWeight(1)
        Button('Screen')
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
          .backgroundColor(this.inputColor())
          .onClick(() => { this.openScreen(); })
          .accessibilityText('Show screen')
      }
      .width('100%')
      .padding(Tokens.spaceMd)
      .backgroundColor(this.inputColor())
      .borderRadius(12)
    } else {
      Blank().width(0).height(0)
    }
  }

  private approvalRowNow(layout: AgentTerminalApprovalLayout): void {
    this.approvalRow(this.promptNow(), layout);
  }

  private fg(): string { return this.dark() ? Palette.foregroundDark : Palette.foreground; }

  private secondary(): string { return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground; }

  private inputColor(): string { return this.dark() ? Palette.pillDark : Palette.pill; }

  private dark(): boolean {
    const context = this.getUIContext().getHostContext() as common.Context | undefined;
    return SettingsStore.isDark(systemDark(context));
  }

  build() {
    Column() {
      this.promptBanner()
    }
    .width('100%')
    .bindSheet(this.showScreen, this.screenSheet(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      showClose: true,
      backgroundColor: this.dark() ? Palette.backgroundDark : Palette.background,
      onDisappear: () => { this.showScreen = false; }
    })
  }
}
