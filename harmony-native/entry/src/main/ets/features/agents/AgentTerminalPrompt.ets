import { HerdrClient } from '../../core/networking/HerdrClient';
import { HerdrToolCall } from '../../core/herdr/HerdrModels';
import { AgentTerminalPromptGate, PendingPrompt } from '../../core/herdr/AgentTerminalPromptModel';
import { TerminalScreen } from '../../core/herdr/TerminalScreen';
import { Haptics } from '../../platform/Haptics';
import { AgentTerminalPromptBanner } from './AgentTerminalPromptBanner';

/**
 * Reads and confirms the terminal's live question before sending an answer.
 * The parent owns visibility and queue recovery through the three callbacks.
 */
@Component
export struct AgentTerminalPrompt {
  @Prop @Watch('onPaneChanged') paneID: string = '';
  @Prop @Watch('syncPrompt') screenText: string = '';
  @Prop @Watch('syncPrompt') pendingCalls: HerdrToolCall[] = [];
  @Prop @Watch('syncPrompt') gate: AgentTerminalPromptGate = new AgentTerminalPromptGate();
  @Prop failure: string = '';
  @Prop dark: boolean = false;
  herdr: HerdrClient | undefined = undefined;
  onAnswer: ((prompt: PendingPrompt) => void) | undefined = undefined;
  onNotSent: ((reason: string | undefined) => void) | undefined = undefined;
  onChat: (() => void) | undefined = undefined;

  @State private prompt: PendingPrompt | undefined = undefined;
  @State private answered: PendingPrompt | undefined = undefined;
  @State private localFailure: string = '';
  @State private busy: boolean = false;
  private active: boolean = false;
  private epoch: number = 0;

  aboutToAppear(): void {
    this.active = true;
    this.syncPrompt();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.epoch += 1;
  }

  private onPaneChanged(): void {
    this.epoch += 1;
    this.answered = undefined;
    this.localFailure = '';
    this.busy = false;
    this.syncPrompt();
  }

  private current(epoch: number, client: HerdrClient, paneID: string): boolean {
    return this.active && epoch === this.epoch && client === this.herdr && paneID === this.paneID && !client.isClosed();
  }

  private syncPrompt(): void {
    const screen = this.screenText;
    const parsed = PendingPrompt.parse(screen);
    const next = parsed !== undefined ? parsed.aligned(this.pendingCalls) : PendingPrompt.fromCalls(this.pendingCalls, screen);
    const previous = this.prompt;
    if (this.gate.shows(parsed !== undefined) && next !== undefined && (previous === undefined || !previous.isSameQuestion(next))) {
      Haptics.light();
    }
    this.prompt = next;
    if (next !== undefined && this.answered !== undefined && !this.answered.isSameQuestion(next)) {
      this.answered = undefined;
    }
  }

  private visiblePrompt(): PendingPrompt | undefined {
    if (this.prompt === undefined || !this.gate.shows(PendingPrompt.parse(this.screenText) !== undefined)) {
      return undefined;
    }
    if (this.answered !== undefined && this.answered.isSameQuestion(this.prompt)) {
      return undefined;
    }
    return this.prompt;
  }

  build() {
    const shown = this.visiblePrompt();
    if (shown !== undefined) {
      AgentTerminalPromptBanner({
        prompt: shown,
        failure: this.localFailure.length > 0 ? this.localFailure : this.failure,
        disabled: this.busy,
        dark: this.dark,
        onChoose: (index: number) => { this.choose(index); },
        onSubmit: () => { this.submit(); },
        onType: (text: string, index: number) => { this.type(text, index); },
        onCancel: () => { this.dismiss(); }
      });
    }
  }

  private async latest(client: HerdrClient, paneID: string, epoch: number): Promise<PendingPrompt | undefined> {
    if (!this.current(epoch, client, paneID) || paneID.length === 0) {
      return undefined;
    }
    const raw = await client.screen(paneID, true);
    if (!this.current(epoch, client, paneID)) {
      return undefined;
    }
    const plain = TerminalScreen.from(raw, 160, 400).text();
    const parsed = PendingPrompt.parse(plain);
    let current: PendingPrompt | undefined = undefined;
    if (parsed !== undefined) {
      current = parsed.aligned(this.pendingCalls);
    } else {
      const built = PendingPrompt.fromCalls(this.pendingCalls, plain);
      if (built !== undefined && built.shownOn(plain)) {
        current = built;
      }
    }
    this.prompt = current;
    return current;
  }

  private async confirm(seen: PendingPrompt, client: HerdrClient, paneID: string, epoch: number): Promise<PendingPrompt | undefined> {
    const current = await this.latest(client, paneID, epoch);
    return current !== undefined && seen.isSameQuestion(current) ? current : undefined;
  }

  private async choose(index: number): Promise<void> {
    const seen = this.visiblePrompt();
    if (seen === undefined || index < 0 || index >= seen.options.length || this.busy) {
      return;
    }
    const client = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (client === undefined || !this.current(epoch, client, paneID)) {
      return;
    }
    const option = seen.options[index];
    if (seen.isFreeText(index)) {
      return;
    }
    this.busy = true;
    Haptics.selection();
    if (option.checked !== undefined) {
      try {
        const now = await this.confirm(seen, client, paneID, epoch);
        if (!this.current(epoch, client, paneID)) return;
        if (now === undefined) {
          Haptics.light();
          return;
        }
        const targetIndex = seen.indexIn(now, index);
        await this.toggle(now, targetIndex, client, paneID);
        await this.refreshAfter(300, client, paneID, epoch);
      } catch (e) {
        if (this.current(epoch, client, paneID)) this.fail(e as Error);
      } finally {
        if (this.current(epoch, client, paneID)) this.busy = false;
      }
      return;
    }
    this.answer(seen);
    try {
      const now = await this.confirm(seen, client, paneID, epoch);
      if (!this.current(epoch, client, paneID)) return;
      if (now === undefined) {
        this.restore(undefined);
        Haptics.light();
        return;
      }
      const targetIndex = seen.indexIn(now, index);
      await this.press(now, targetIndex, client, paneID);
      if (option.label.startsWith('Chat about this')) {
        this.onChat?.();
        return;
      }
      await this.waitForAdvance(seen, client, paneID, epoch);
    } catch (e) {
      if (this.current(epoch, client, paneID)) this.fail(e as Error);
    } finally {
      if (this.current(epoch, client, paneID)) this.busy = false;
    }
  }

  private async type(text: string, index: number): Promise<void> {
    const seen = this.visiblePrompt();
    if (seen === undefined || this.busy || text.trim().length === 0) {
      return;
    }
    const client = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (client === undefined || !this.current(epoch, client, paneID)) return;
    this.busy = true;
    this.answer(seen);
    Haptics.selection();
    try {
      const now = await this.confirm(seen, client, paneID, epoch);
      if (!this.current(epoch, client, paneID)) return;
      if (now === undefined) {
        this.restore(undefined);
        Haptics.light();
        return;
      }
      const targetIndex = seen.indexIn(now, index);
      await this.focusOption(now, targetIndex, client, paneID);
      await client.sendText(paneID, text.trim());
      if (now.submitRow >= 0) {
        await this.moveTo(now.submitRow, now.optionRow(targetIndex), client, paneID);
        await client.sendKeys(paneID, ['enter']);
      } else {
        await client.sendKeys(paneID, ['enter']);
      }
      await this.waitForAdvance(seen, client, paneID, epoch);
    } catch (e) {
      if (this.current(epoch, client, paneID)) this.fail(e as Error);
    } finally {
      if (this.current(epoch, client, paneID)) this.busy = false;
    }
  }

  private async submit(): Promise<void> {
    const seen = this.visiblePrompt();
    if (seen === undefined || this.busy || seen.submitRow < 0) {
      return;
    }
    const client = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (client === undefined || !this.current(epoch, client, paneID)) return;
    this.busy = true;
    this.answer(seen);
    Haptics.selection();
    try {
      const now = await this.confirm(seen, client, paneID, epoch);
      if (!this.current(epoch, client, paneID)) return;
      if (now === undefined) {
        this.restore(undefined);
        Haptics.light();
        return;
      }
      await this.moveTo(now.submitRow, now.cursorRow, client, paneID);
      await client.sendKeys(paneID, ['enter']);
      await this.waitForAdvance(seen, client, paneID, epoch);
    } catch (e) {
      if (this.current(epoch, client, paneID)) this.fail(e as Error);
    } finally {
      if (this.current(epoch, client, paneID)) this.busy = false;
    }
  }

  private async dismiss(): Promise<void> {
    const seen = this.visiblePrompt();
    if (seen === undefined || this.busy || !seen.cancel) {
      return;
    }
    const client = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (client === undefined || !this.current(epoch, client, paneID)) return;
    this.busy = true;
    this.answer(seen);
    Haptics.selection();
    try {
      const now = await this.confirm(seen, client, paneID, epoch);
      if (!this.current(epoch, client, paneID)) return;
      if (now === undefined) {
        this.restore(undefined);
        Haptics.light();
        return;
      }
      await client.sendKeys(paneID, ['esc']);
      await this.waitForAdvance(seen, client, paneID, epoch);
    } catch (e) {
      if (this.current(epoch, client, paneID)) this.fail(e as Error);
    } finally {
      if (this.current(epoch, client, paneID)) this.busy = false;
    }
  }

  private async press(prompt: PendingPrompt, index: number, client: HerdrClient, paneID: string): Promise<void> {
    if (client === undefined || index < 0 || index >= prompt.options.length) {
      return;
    }
    const option = prompt.options[index];
    if (prompt.cursorRow >= 0 && option.row >= 0) {
      await this.moveTo(option.row, prompt.cursorRow, client, paneID);
      await client.sendKeys(paneID, ['enter']);
    } else {
      await client.sendText(paneID, option.number);
    }
  }

  private async toggle(prompt: PendingPrompt, index: number, client: HerdrClient, paneID: string): Promise<void> {
    if (client === undefined || index < 0 || index >= prompt.options.length) {
      return;
    }
    const option = prompt.options[index];
    if (prompt.cursorRow >= 0 && option.row >= 0) {
      await this.moveTo(option.row, prompt.cursorRow, client, paneID);
      await client.sendKeys(paneID, [prompt.spaceToggles ? 'space' : 'enter']);
    } else {
      await client.sendText(paneID, option.number);
    }
  }

  private async focusOption(prompt: PendingPrompt, index: number, client: HerdrClient, paneID: string): Promise<void> {
    if (client === undefined || index < 0 || index >= prompt.options.length) {
      return;
    }
    const option = prompt.options[index];
    if (prompt.cursorRow >= 0 && option.row >= 0) {
      await this.moveTo(option.row, prompt.cursorRow, client, paneID);
      await client.sendKeys(paneID, ['enter']);
    } else {
      await client.sendText(paneID, option.number);
    }
  }

  private async moveTo(target: number, current: number, client: HerdrClient, paneID: string): Promise<void> {
    if (target < 0 || current < 0 || target === current) {
      return;
    }
    const key = target < current ? 'up' : 'down';
    const keys: string[] = [];
    for (let i = 0; i < Math.abs(target - current); i++) {
      keys.push(key);
    }
    await client.sendKeys(paneID, keys);
  }

  private async waitForAdvance(seen: PendingPrompt, client: HerdrClient, paneID: string, epoch: number): Promise<void> {
    const delays: number[] = [300, 700, 1500];
    for (const delay of delays) {
      await this.pause(delay);
      try {
        const now = await this.latest(client, paneID, epoch);
        if (!this.current(epoch, client, paneID)) return;
        if (now !== undefined && !seen.isSameQuestion(now)) {
          this.answered = undefined;
          this.localFailure = '';
          return;
        }
      } catch (e) {
        if (this.current(epoch, client, paneID)) this.fail(e as Error);
        return;
      }
    }
    this.restore(undefined);
  }

  private async refreshAfter(delay: number, client: HerdrClient, paneID: string, epoch: number): Promise<void> {
    await this.pause(delay);
    if (!this.current(epoch, client, paneID)) {
      return;
    }
    await this.latest(client, paneID, epoch);
  }

  private answer(prompt: PendingPrompt): void {
    this.localFailure = '';
    this.answered = prompt;
    this.onAnswer?.(prompt);
  }

  private restore(reason: string | undefined): void {
    this.answered = undefined;
    this.localFailure = reason ?? '';
    this.onNotSent?.(reason);
  }

  private fail(error: Error): void {
    const reason = error.message.length > 0 ? error.message : undefined;
    this.restore(reason);
    Haptics.medium();
  }

  private pause(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(() => resolve(), ms);
    });
  }
}
