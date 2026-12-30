import { HerdrToolCall, Wire } from './HerdrModels';
import { TerminalScreen } from './TerminalScreen';

/** One selectable row in an agent's terminal question. */
export class AgentTerminalPromptOption {
  number: string = '';
  label: string = '';
  detail: string = '';
  /** The row's logical position in the terminal menu, independent of wrapping. */
  row: number = -1;
  selected: boolean = false;
  checked: boolean | undefined = undefined;

  constructor(number: string, label: string, row: number) {
    this.number = number;
    this.label = label;
    this.row = row;
  }
}

/** Gate inputs supplied by the chat parent around a terminal's parsed ask. */
export class AgentTerminalPromptGate {
  blocked: boolean = false;
  chatBusy: boolean = false;
  asksPerson: boolean = false;
  refused: boolean = false;
  boxShows: boolean = false;
  excluded: boolean = false;
  answered: boolean = false;

  shows(screenAsks: boolean): boolean {
    if (this.excluded || this.answered) {
      return false;
    }
    return this.blocked && (this.refused || screenAsks) ||
      (this.blocked && !this.boxShows || this.asksPerson || screenAsks) && !this.chatBusy;
  }
}

/** A pending question aligned to the live terminal menu and chat transcript. */
export class PendingPrompt {
  question: string = '';
  header: string = '';
  options: AgentTerminalPromptOption[] = [];
  cursorRow: number = -1;
  submitRow: number = -1;
  submitLabel: string = '';
  submitSelected: boolean = false;
  cancel: boolean = false;
  spaceToggles: boolean = false;
  fromCall: boolean = false;

  static parse(input: string): PendingPrompt | undefined {
    const lines = TerminalScreen.from(input, 160, 400).text().split('\n').map((line: string) => PendingPrompt.cleanLine(line));
    let options: AgentTerminalPromptOption[] = [];
    let firstRow = -1;
    let best: PendingPrompt | undefined = undefined;
    for (let row = 0; row < lines.length; row++) {
      const line = lines[row];
      const menu = /^(?:[❯›>]\s*)?(\d{1,2})[.)](?:\s+(.*))?$/.exec(line);
      if (menu !== null) {
        const number = menu[1];
        if (number === '1') {
          options = [];
          firstRow = row;
        }
        if (firstRow < 0 || number !== String(options.length + 1)) {
          if (number !== '1') {
            options = [];
            firstRow = -1;
          }
          continue;
        }
        let label = menu[2] ?? '';
        let checked: boolean | undefined = undefined;
        const box = /^\[([ xX✓✔☒])\]\s*/.exec(label);
        if (box !== null) {
          checked = box[1] !== ' ';
          label = label.substring(box[0].length);
        }
        const selected = /^[❯›>]/.test(line);
        const option = new AgentTerminalPromptOption(number, PendingPrompt.ownColumn(label), options.length);
        option.selected = selected;
        option.checked = checked;
        options.push(option);
        if (options.length >= 2) {
          const prompt = new PendingPrompt();
          prompt.options = options.slice();
          prompt.cursorRow = options.find((option: AgentTerminalPromptOption) => option.selected)?.row ?? -1;
          const above = lines.slice(0, firstRow).filter((value: string) => value.length > 0 && !PendingPrompt.isFrame(value));
          prompt.question = above.length > 0 ? above[above.length - 1] : '';
          best = prompt;
        }
        continue;
      }
      const submit = /^(?:[❯›>]\s*)?(Submit|Next)(?:\s{2,}.*)?$/.exec(line);
      if (submit !== null && best !== undefined) {
        best.submitLabel = submit[1];
        best.submitRow = best.options.length;
        best.submitSelected = /^[❯›>]/.test(line);
        if (best.submitSelected) {
          best.cursorRow = best.submitRow;
        }
      }
    }
    if (best === undefined) {
      return undefined;
    }
    const plain = lines.join('\n');
    best.cancel = /(?:esc|escape).*cancel/i.test(plain);
    best.spaceToggles = /space.*(?:toggle|select|check)/i.test(plain);
    return best;
  }

  /** Use exact question/choice copy from the pending AskUserQuestion call. */
  aligned(calls: HerdrToolCall[]): PendingPrompt {
    for (let callIndex = calls.length - 1; callIndex >= 0; callIndex--) {
      const call = calls[callIndex];
      if (!PendingPrompt.isQuestionTool(call.name)) {
        continue;
      }
      const questions = Wire.list(call.input, 'questions');
      let bestQuestion: Record<string, Object> | undefined = undefined;
      let bestScore = 0;
      for (const question of questions) {
        const choices = PendingPrompt.choices(question);
        if (choices.length === 0 || choices.length > this.options.length) {
          continue;
        }
        let score = 0;
        for (let i = 0; i < choices.length; i++) {
          const label = PendingPrompt.choiceLabel(choices[i]);
          if (PendingPrompt.sameStart(label, this.options[i].label)) {
            score += 1;
          }
        }
        if (score >= Math.max(1, Math.ceil(choices.length / 2)) && score > bestScore) {
          bestQuestion = question;
          bestScore = score;
        }
      }
      if (bestQuestion === undefined) {
        continue;
      }
      const out = new PendingPrompt();
      out.question = Wire.str(bestQuestion, 'question') ?? this.question;
      out.header = Wire.str(bestQuestion, 'header') ?? '';
      out.options = this.options.slice();
      out.cursorRow = this.cursorRow;
      out.submitRow = this.submitRow;
      out.submitLabel = this.submitLabel;
      out.submitSelected = this.submitSelected;
      out.cancel = this.cancel;
      out.spaceToggles = this.spaceToggles;
      out.fromCall = true;
      const choices = PendingPrompt.choices(bestQuestion);
      for (let i = 0; i < choices.length && i < out.options.length; i++) {
        const label = PendingPrompt.choiceLabel(choices[i]);
        if (label !== undefined && label.length > 0) {
          out.options[i].label = label;
        }
        out.options[i].detail = PendingPrompt.choiceDetail(choices[i]);
      }
      return out;
    }
    return this;
  }

  /** Transcript fallback used when a screen read is empty or between frames. */
  static fromCalls(calls: HerdrToolCall[], screen: string): PendingPrompt | undefined {
    const plain = TerminalScreen.from(screen, 160, 400).text();
    const flatScreen = PendingPrompt.flat(plain);
    for (let callIndex = calls.length - 1; callIndex >= 0; callIndex--) {
      const call = calls[callIndex];
      if (!PendingPrompt.isQuestionTool(call.name)) {
        continue;
      }
      const questions = Wire.list(call.input, 'questions');
      if (questions.length === 0) {
        continue;
      }
      let selected = questions[0];
      let latest = -1;
      for (const question of questions) {
        const words = PendingPrompt.flat(Wire.str(question, 'question') ?? '');
        if (words.length < 2) {
          continue;
        }
        const at = flatScreen.lastIndexOf(words.substring(0, Math.min(24, words.length)));
        if (at > latest) {
          latest = at;
          selected = question;
        }
      }
      const text = Wire.str(selected, 'question') ?? '';
      const choices = PendingPrompt.choices(selected);
      if (text.length === 0 || choices.length === 0) {
        continue;
      }
      const prompt = new PendingPrompt();
      prompt.question = text;
      prompt.header = Wire.str(selected, 'header') ?? '';
      prompt.fromCall = true;
      const multi = Wire.bool(selected, 'multiSelect') === true;
      for (let i = 0; i < choices.length; i++) {
        const choice = choices[i];
        const option = new AgentTerminalPromptOption(String(i + 1), PendingPrompt.choiceLabel(choice), i);
        option.detail = PendingPrompt.choiceDetail(choice);
        option.checked = multi ? false : undefined;
        prompt.options.push(option);
      }
      if (call.name === 'AskUserQuestion' && !multi) {
        const free = new AgentTerminalPromptOption(String(prompt.options.length + 1), 'Type something.', prompt.options.length);
        prompt.options.push(free);
        const chat = new AgentTerminalPromptOption(String(prompt.options.length + 1), 'Chat about this', prompt.options.length);
        prompt.options.push(chat);
      }
      return prompt;
    }
    return undefined;
  }

  isSameQuestion(other: PendingPrompt): boolean {
    if (PendingPrompt.flat(this.question) !== PendingPrompt.flat(other.question)) {
      return false;
    }
    // The mobile clients trust the structured question text when either
    // screen couldn't be parsed; terminal row count and wrapping may differ.
    if (this.fromCall || other.fromCall) {
      return true;
    }
    if (this.options.length !== other.options.length) {
      return false;
    }
    for (let i = 0; i < this.options.length; i++) {
      if (PendingPrompt.flat(this.options[i].label) !== PendingPrompt.flat(other.options[i].label)) {
        return false;
      }
    }
    return true;
  }

  /** The first numbered row must still be visible before a transcript fallback can answer. */
  shownOn(screen: string): boolean {
    if (this.options.length === 0) {
      return false;
    }
    const plain = PendingPrompt.flat(TerminalScreen.from(screen, 160, 400).text());
    const question = PendingPrompt.flat(this.question);
    const first = PendingPrompt.flat(`1. ${this.options[0].label}`);
    return question.length > 1 && plain.indexOf(question.substring(0, Math.min(24, question.length))) >= 0 &&
      plain.indexOf(first.substring(0, Math.min(16, first.length))) >= 0;
  }

  indexIn(now: PendingPrompt, index: number): number {
    if (!this.fromCall || now.fromCall || index < 0 || index >= this.options.length) {
      return index;
    }
    const label = this.options[index].label;
    for (let i = 0; i < now.options.length; i++) {
      if (now.options[i].label === label || now.options[i].label.startsWith(label.replace(/\.+$/, ''))) {
        return i;
      }
    }
    return index;
  }

  isFreeText(index: number): boolean {
    if (index < 0 || index >= this.options.length) {
      return false;
    }
    const option = this.options[index];
    return option.label.startsWith('Type something') ||
      (this.submitRow >= 0 && option.checked !== undefined && index === this.options.length - 1);
  }

  optionRow(index: number): number {
    return index >= 0 && index < this.options.length ? this.options[index].row : -1;
  }

  private static cleanLine(value: string): string {
    let line = value.replace(/^[\s│┃║]+|[\s│┃║]+$/g, '').trim();
    const panel = /\s{3,}/.exec(line);
    if (panel !== null) {
      line = line.substring(0, panel.index).trim();
    }
    return line;
  }

  private static ownColumn(value: string): string {
    const gap = /\s{3,}/.exec(value);
    return gap === null ? value.trim() : value.substring(0, gap.index).trim();
  }

  private static isFrame(value: string): boolean {
    return /^[─━═╭╮╰╯]+$/.test(value);
  }

  private static flat(value: string): string {
    return value.toLowerCase().replace(/[\s│┃║]/g, '');
  }

  private static sameStart(left: string, right: string): boolean {
    const a = left.toLowerCase().replace(/\s/g, '');
    const b = right.toLowerCase().replace(/\s/g, '');
    const length = Math.min(12, a.length, b.length);
    return length > 0 && a.substring(0, length) === b.substring(0, length);
  }

  private static choices(question: Record<string, Object>): Object[] {
    const value = question['options'];
    return Array.isArray(value) ? value as Object[] : [];
  }

  private static choiceLabel(choice: Object): string {
    if (typeof choice === 'string') {
      return choice as string;
    }
    if (choice !== null && typeof choice === 'object' && !Array.isArray(choice)) {
      const raw = choice as Record<string, Object>;
      return Wire.str(raw, 'label') ?? '';
    }
    return '';
  }

  private static choiceDetail(choice: Object): string {
    if (choice !== null && typeof choice === 'object' && !Array.isArray(choice)) {
      return Wire.str(choice as Record<string, Object>, 'description') ?? '';
    }
    return '';
  }

  private static isQuestionTool(name: string): boolean {
    return name === 'AskUserQuestion' || name === 'ask_user_question';
  }
}
