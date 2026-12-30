import { HerdrToolCall, Wire } from '../../core/herdr/HerdrModels';
import { TerminalScreen } from '../../core/herdr/TerminalScreen';

/** One row the mobile prompt banner can answer from the terminal. */
export class AgentTerminalPromptOption {
  number: string = '';
  label: string = '';
  checked: boolean | undefined = undefined;
  keys: string[][] | undefined = undefined;
  detail: string | undefined = undefined;

  constructor(number: string, label: string, keys?: string[][], checked?: boolean, detail?: string) {
    this.number = number;
    this.label = label;
    this.keys = keys;
    this.checked = checked;
    this.detail = detail;
  }
}

export class AgentTerminalPromptTab {
  label: string = '';
  done: boolean = false;

  constructor(label: string, done: boolean) {
    this.label = label;
    this.done = done;
  }
}

export class AgentPendingPrompt {
  question: string = '';
  options: AgentTerminalPromptOption[] = [];
  cursor: number | undefined = undefined;
  submit: string = '';
  submitRow: number = -1;
  submitSelected: boolean = false;
  command: string = '';
  clipped: boolean = false;
  firstChoice: number = -1;
  lastChoiceRow: number = -1;
  header: string = '';
  tabs: AgentTerminalPromptTab[] = [];
  tab: number = -1;
  hints: string = '';
  cancel: boolean = false;
  spaceToggles: boolean = false;
  bare: boolean = false;
  fromCall: boolean = false;
  contextRaw: string = '';
  contextDetail: string = '';
  commandFromCall: boolean = false;

  constructor(question: string, options: AgentTerminalPromptOption[], firstChoice: number, lastChoiceRow?: number) {
    this.question = question;
    this.options = options;
    this.firstChoice = firstChoice;
    this.lastChoiceRow = lastChoiceRow ?? firstChoice;
  }

  get toggleKey(): string { return this.spaceToggles ? 'space' : 'enter'; }
  get submitsByEnter(): boolean { return this.submit.length === 0 && this.spaceToggles; }

  row(ofOption: number): number {
    return this.submitRow >= 0 && ofOption >= this.submitRow ? ofOption + 1 : ofOption;
  }

  steps(row: number): number | undefined { return this.cursor === undefined ? undefined : row - this.cursor; }

  isFreeText(index: number): boolean {
    const option = this.options[index];
    if (option === undefined) return false;
    if (option.label.startsWith('Type something')) return true;
    return this.submit.length > 0 && option.checked !== undefined &&
      index === this.options.map((item: AgentTerminalPromptOption) => item.checked !== undefined ? 1 : 0).lastIndexOf(1);
  }

  isSameQuestion(other: AgentPendingPrompt): boolean {
    if (this.question !== other.question || this.submit !== other.submit || this.submitRow !== other.submitRow ||
      this.options.length !== other.options.length) return false;
    for (let i = 0; i < this.options.length; i++) {
      const a = this.options[i];
      const b = other.options[i];
      if (a.number !== b.number || a.label !== b.label || a.checked !== b.checked) return false;
    }
    return true;
  }

  isSameSubject(other: AgentPendingPrompt): boolean {
    const aCommand = AgentTerminalPrompt.flat(this.command);
    const bCommand = AgentTerminalPrompt.flat(other.command);
    if (aCommand.length > 0 && bCommand.length > 0) {
      const endOnly = (prompt: AgentPendingPrompt): boolean => prompt.clipped && !prompt.commandFromCall;
      if (endOnly(this) || endOnly(other) || this.commandFromCall !== other.commandFromCall) {
        const trimEllipsis = (value: string): string => value.endsWith('…') ? value.substring(0, value.length - 1)
          : (value.endsWith('...') ? value.substring(0, value.length - 3) : value);
        const a = trimEllipsis(aCommand);
        const b = trimEllipsis(bCommand);
        return a.length > 0 && b.length > 0 && (a.includes(b) || b.includes(a));
      }
      return aCommand === bCommand;
    }
    if (this.contextRaw.length > 0 && other.contextRaw.length > 0) {
      return AgentTerminalPrompt.flat(this.contextRaw) === AgentTerminalPrompt.flat(other.contextRaw);
    }
    if (this.contextDetail.length > 0 && other.contextDetail.length > 0) {
      return AgentTerminalPrompt.flat(this.contextDetail) === AgentTerminalPrompt.flat(other.contextDetail);
    }
    return true;
  }

  isSameAsk(other: AgentPendingPrompt): boolean {
    return this.isSameQuestion(other) && this.isSameSubject(other);
  }

  indexIn(now: AgentPendingPrompt, index: number): number {
    if (!this.fromCall || now.fromCall) return index;
    const label = this.options[index]?.label ?? '';
    const exact = now.options.findIndex((option: AgentTerminalPromptOption) => option.label === label);
    if (exact >= 0) return exact;
    // Android trims only trailing periods here; iOS trims all punctuation.
    // Keep Android's narrower fallback so commas and other punctuation remain significant.
    const prefix = label.replace(/\.+$/, '');
    const starts = now.options.findIndex((option: AgentTerminalPromptOption) => option.label.startsWith(prefix));
    return starts >= 0 ? starts : index;
  }

  shownOn(screen: string): boolean {
    const first = this.options[0];
    if (first === undefined) return false;
    const seen = AgentTerminalPrompt.flat(TerminalScreen.stripAnsi(screen));
    return seen.includes(AgentTerminalPrompt.flat(this.question).slice(0, 24)) &&
      seen.includes(AgentTerminalPrompt.flat(`1. ${first.label}`).slice(0, 16));
  }

  aligned(calls: HerdrToolCall[]): AgentPendingPrompt {
    const out = AgentTerminalPrompt.copy(this);
    for (let i = calls.length - 1; i >= 0; i--) {
      const call = calls[i];
      if (call.name !== 'AskUserQuestion' && call.name !== 'ask_user_question') continue;
      const questions = Wire.list(call.input, 'questions');
      let best: Record<string, Object> | undefined = undefined;
      let bestScore = 0;
      for (const question of questions) {
        const labels = AgentTerminalPrompt.questionOptions(question).map((choice: Object) =>
          AgentTerminalPrompt.choiceLabel(choice));
        if (labels.length === 0 || labels.length > out.options.length) continue;
        let score = 0;
        for (let j = 0; j < labels.length; j++) {
          if (AgentTerminalPrompt.sameStart(labels[j], out.options[j].label)) score++;
        }
        if (score >= Math.max(1, Math.ceil(labels.length / 2)) && score > bestScore) {
          best = question;
          bestScore = score;
        }
      }
      if (best !== undefined) {
        const choices = AgentTerminalPrompt.questionOptions(best);
        out.options = out.options.map((option: AgentTerminalPromptOption, index: number) => {
          const choice = choices[index];
          if (choice === undefined) return new AgentTerminalPromptOption(option.number,
            AgentTerminalPrompt.ownColumn(option.label), option.keys, option.checked, option.detail);
          return new AgentTerminalPromptOption(option.number,
            AgentTerminalPrompt.choiceLabel(choice) || option.label, option.keys, option.checked,
            AgentTerminalPrompt.choiceDescription(choice));
        });
        out.question = Wire.str(best, 'question') ?? out.question;
        out.header = Wire.str(best, 'header') ?? '';
        out.tab = out.header.length > 0 ? out.tabs.findIndex((tab: AgentTerminalPromptTab) => tab.label === out.header) : -1;
        out.contextRaw = '';
        out.contextDetail = '';
        out.command = '';
        return out;
      }
    }

    for (let i = 0; i < out.options.length; i++) {
      const option = out.options[i];
      out.options[i] = new AgentTerminalPromptOption(option.number,
        AgentTerminalPrompt.ownColumn(option.label), option.keys, option.checked, option.detail);
    }
    out.question = AgentTerminalPrompt.ownColumn(out.question);
    // Match the screen's command to the pending Bash call using the same
    // prefix/visible-tail rules as both mobile clients. Searching all screen
    // history could otherwise attach an older, identical command to this ask.
    const rawCommand = out.command;
    if (rawCommand.length === 0) return out;
    const commandWithoutEllipsis = rawCommand.endsWith('…') ? rawCommand.substring(0, rawCommand.length - 1)
      : (rawCommand.endsWith('...') ? rawCommand.substring(0, rawCommand.length - 3) : rawCommand);
    const visible = AgentTerminalPrompt.flat(commandWithoutEllipsis);
    if (visible.length === 0) return out;
    for (let i = calls.length - 1; i >= 0; i--) {
      const call = calls[i];
      if (call.name !== 'Bash') continue;
      const command = Wire.str(call.input, 'command');
      if (command === undefined) continue;
      const whole = AgentTerminalPrompt.flat(command);
      if (out.clipped) {
        const n = Math.min(32, visible.length);
        if (n < 8 || !whole.includes(visible.slice(0, n))) continue;
      } else {
        const n = Math.min(24, visible.length, whole.length);
        if (n < 4 || visible.slice(0, n) !== whole.slice(0, n)) continue;
      }
      out.command = command;
      out.commandFromCall = true;
      const description = Wire.str(call.input, 'description');
      if (description !== undefined && description.length > 0) out.contextDetail = description;
      break;
    }
    return out;
  }
}

class TerminalBareRow {
  index: number = 0;
  label: string = '';
  marked: boolean = false;

  constructor(index: number, label: string, marked: boolean) {
    this.index = index;
    this.label = label;
    this.marked = marked;
  }
}

class TerminalOmpChoice {
  kind: string = '';
  label: string = '';
  selected: boolean = false;
  checked: boolean | undefined = undefined;

  constructor(kind: string, label: string, selected: boolean, checked?: boolean) {
    this.kind = kind;
    this.label = label;
    this.selected = selected;
    this.checked = checked;
  }
}

class TerminalGrokRow {
  readonly index: number;
  readonly label: string;
  readonly key: string;
  readonly selected: boolean;

  constructor(index: number, label: string, key: string, selected: boolean) {
    this.index = index;
    this.label = label;
    this.key = key;
    this.selected = selected;
  }
}

/** Terminal prompt parsing and answering rules ported from both mobile clients. */
export class AgentTerminalPrompt {
  private static readonly frame: RegExp = /^[\s│┃║]+|[\s│┃║]+$/g;
  private static readonly numbered: RegExp = /^(?:[❯›>]\s*)?(\d{1,2})[.)](?:\s+(.+))?$/;
  private static readonly bareCursor: RegExp = /^(\s*)([❯›→▶]|>)\s+(\S.*)$/;
  private static readonly hint: RegExp = /(\b(enter|return)\b|⏎|↵)\s*(to\s+)?(select|confirm|continue|submit|choose|toggle)\b|\besc(ape)?\b\s*(to\s+)?(cancel|go back|back|close|dismiss|exit|skip)\b/i;

  static parse(screen: string): AgentPendingPrompt | undefined {
    const text = TerminalScreen.stripAnsi(screen).replace(/\r/g, '');
    let whole = AgentTerminalPrompt.blankHcNotes(text.split('\n'));
    let parsed = AgentTerminalPrompt.parseAgy(whole);
    if (parsed === undefined) parsed = AgentTerminalPrompt.parseOmp(whole);
    // The switch sheet is a prompt, but has model rows and no allow/deny choice.
    if (parsed === undefined && AgentTerminalPrompt.isOmpSwitch(whole)) return undefined;
    const offset = Math.max(0, whole.length - 40);
    const raw = whole.slice(offset);
    if (parsed === undefined) {
      const lines = raw.map((line: string): string => AgentTerminalPrompt.trimFrame(line));
      const bare = AgentTerminalPrompt.parseBare(raw);
      const numbered = AgentTerminalPrompt.parseNumbered(raw, lines);
      if (bare !== undefined && (numbered === undefined || bare.firstChoice > numbered.lastChoiceRow)) {
        parsed = bare;
        parsed.bare = true;
      } else if (numbered !== undefined) {
        parsed = numbered;
      } else {
        parsed = AgentTerminalPrompt.parseGrok(whole);
      }
    }
    if (parsed === undefined) return undefined;

    parsed.contextRaw = AgentTerminalPrompt.aboveChoices(parsed, text);
    const lines = raw.map((line: string): string => AgentTerminalPrompt.trimFrame(line));
    const hintStart = Math.max(0, parsed.lastChoiceRow + 1);
    for (let i = lines.length - 1; i >= hintStart; i--) {
      const hint = lines[i];
      if (!AgentTerminalPrompt.hint.test(hint)) continue;
      parsed.hints = hint;
      parsed.cancel = /\besc(?:ape)?\b/i.test(hint);
      parsed.spaceToggles = /\bspace\s+(?:to\s+)?toggle\b/i.test(hint);
      break;
    }
    for (let i = 0; i < Math.min(lines.length, Math.max(0, parsed.firstChoice)); i++) {
      const tabs = AgentTerminalPrompt.tabRow(lines[i]);
      if (tabs === undefined) continue;
      parsed.tabs = tabs;
      const next = tabs.findIndex((tab: AgentTerminalPromptTab) => !tab.done);
      parsed.tab = next >= 0 ? next : tabs.length - 1;
    }
    return parsed;
  }

  /** A parsed screen choice is an ask when its key hint belongs to a dialog,
   *  not the agent's own input box. AgY and OMP approvals carry their own
   *  panel structure and do not need a footer hint. */
  static screenAsks(screen: string): boolean {
    const text = TerminalScreen.stripAnsi(screen).replace(/\r/g, '');
    const lines = AgentTerminalPrompt.blankHcNotes(text.split('\n'));
    if (AgentTerminalPrompt.parse(text) === undefined) return false;
    if (AgentTerminalPrompt.parseAgy(lines) !== undefined || AgentTerminalPrompt.parseOmp(lines) !== undefined) return true;
    const hintAt = AgentTerminalPrompt.hintRow(lines);
    return hintAt !== undefined && !AgentTerminalPrompt.underInputBox(lines, hintAt) &&
      !AgentTerminalPrompt.inputBoxBelow(lines, hintAt);
  }

  /** AgY can be blocked while its own input box is still open. The phones
   *  keep the prompt banner away until that box is replaced by a dialog. */
  static inputBoxShows(screen: string): boolean {
    const text = TerminalScreen.stripAnsi(screen).replace(/\r/g, '');
    const lines = AgentTerminalPrompt.blankHcNotes(text.split('\n'));
    if (AgentTerminalPrompt.parseAgy(lines) !== undefined || AgentTerminalPrompt.parseOmp(lines) !== undefined) return false;
    let hintAt = AgentTerminalPrompt.hintRow(lines);
    if (hintAt === undefined) {
      for (let i = lines.length - 1; i >= 0; i--) {
        const value = AgentTerminalPrompt.trimFrame(lines[i]);
        if (value.length === 0) continue;
        if (/^(?:\? for shortcuts|Press up to edit queued messages)\b/i.test(value)) hintAt = i;
        break;
      }
    }
    return hintAt !== undefined && AgentTerminalPrompt.underInputBox(lines, hintAt);
  }

  static fromCall(calls: HerdrToolCall[], screen: string = ''): AgentPendingPrompt | undefined {
    let call: HerdrToolCall | undefined = undefined;
    for (let i = calls.length - 1; i >= 0; i--) {
      if (calls[i].name === 'AskUserQuestion' || calls[i].name === 'ask_user_question') {
        call = calls[i];
        break;
      }
    }
    if (call === undefined) return undefined;
    const questions = Wire.list(call.input, 'questions');
    if (questions.length === 0) return undefined;
    const seen = AgentTerminalPrompt.flat(TerminalScreen.stripAnsi(screen));
    let chosen: Record<string, Object> | undefined = undefined;
    let lowest = -1;
    for (const question of questions) {
      const words = AgentTerminalPrompt.flat(Wire.str(question, 'question') ?? '');
      if (words.length < 2) continue;
      const at = seen.lastIndexOf(words.slice(0, 24));
      if (at > lowest) {
        lowest = at;
        if (at >= 0) chosen = question;
      }
    }
    const selected = chosen ?? questions[0];
    const title = Wire.str(selected, 'question') ?? '';
    if (title.length === 0) return undefined;
    const multi = Wire.bool(selected, 'multiSelect') === true;
    const choices = AgentTerminalPrompt.questionOptions(selected);
    const options: AgentTerminalPromptOption[] = [];
    for (let i = 0; i < choices.length; i++) {
      const choice = choices[i];
      options.push(new AgentTerminalPromptOption(String(i + 1), AgentTerminalPrompt.choiceLabel(choice), undefined,
        multi ? false : undefined, AgentTerminalPrompt.choiceDescription(choice)));
    }
    if (options.length === 0) return undefined;
    if (call.name === 'AskUserQuestion' && !multi) {
      options.push(new AgentTerminalPromptOption(String(options.length + 1), 'Type something.'));
      options.push(new AgentTerminalPromptOption(String(options.length + 1), 'Chat about this'));
    }
    const result = new AgentPendingPrompt(title, options, -1);
    result.header = Wire.str(selected, 'header') ?? '';
    result.cancel = true;
    result.fromCall = true;
    return result;
  }

  static copy(source: AgentPendingPrompt): AgentPendingPrompt {
    const result = new AgentPendingPrompt(source.question, source.options.map((option: AgentTerminalPromptOption) =>
      new AgentTerminalPromptOption(option.number, option.label, option.keys, option.checked, option.detail)),
    source.firstChoice, source.lastChoiceRow);
    result.cursor = source.cursor;
    result.submit = source.submit;
    result.submitRow = source.submitRow;
    result.submitSelected = source.submitSelected;
    result.command = source.command;
    result.clipped = source.clipped;
    result.header = source.header;
    result.tabs = source.tabs.map((tab: AgentTerminalPromptTab) => new AgentTerminalPromptTab(tab.label, tab.done));
    result.tab = source.tab;
    result.hints = source.hints;
    result.cancel = source.cancel;
    result.spaceToggles = source.spaceToggles;
    result.bare = source.bare;
    result.fromCall = source.fromCall;
    result.contextRaw = source.contextRaw;
    result.contextDetail = source.contextDetail;
    result.commandFromCall = source.commandFromCall;
    return result;
  }

  static flat(value: string): string { return value.replace(/[\s│┃║]/g, ''); }

  static sameStart(word: string, seen: string): boolean {
    const a = word.trim().split(/\s+/).join(' ');
    const b = seen.trim().split(/\s+/).join(' ');
    const n = Math.min(12, a.length, b.length);
    return n > 0 && a.slice(0, n) === b.slice(0, n);
  }

  static questionOptions(question: Record<string, Object>): Object[] {
    const value = question['options'];
    return Array.isArray(value) ? value as Object[] : [];
  }

  static choiceLabel(choice: Object): string {
    if (typeof choice === 'string') return choice as string;
    if (choice === null || typeof choice !== 'object' || Array.isArray(choice)) return '';
    return Wire.str(choice as Record<string, Object>, 'label') ?? '';
  }

  static choiceDescription(choice: Object): string | undefined {
    if (choice === null || typeof choice !== 'object' || Array.isArray(choice)) return undefined;
    const value = Wire.str(choice as Record<string, Object>, 'description');
    return value !== undefined && value.length > 0 ? value : undefined;
  }

  static ownColumn(label: string): string {
    const gap = label.indexOf('   ');
    return gap < 0 ? label : label.substring(0, gap).trim();
  }

  private static tabRow(line: string): AgentTerminalPromptTab[] | undefined {
    if (!line.startsWith('←') || !line.endsWith('→')) return undefined;
    const parts = line.substring(1, line.length - 1).split(/\s{2,}/);
    const tabs: AgentTerminalPromptTab[] = [];
    for (const part of parts) {
      const value = part.trim();
      if (value.length < 2 || !'☐☒✔✓'.includes(value[0])) continue;
      tabs.push(new AgentTerminalPromptTab(value.substring(1).trim(), value[0] === '☒'));
    }
    return tabs.length >= 2 ? tabs : undefined;
  }

  private static parseNumbered(raw: string[], lines: string[]): AgentPendingPrompt | undefined {
    let best: AgentPendingPrompt | undefined = undefined;
    let current: AgentTerminalPromptOption[] = [];
    let start = -1;
    let selected = -1;
    let submit = '';
    let submitSelected = false;
    let wrapAt = -1;
    for (let i = 0; i < lines.length; i++) {
      const line = lines[i];
      if (i === wrapAt + 1 && current.length > 0 && AgentTerminalPrompt.wraps(raw[i], line)) {
        const last = current[current.length - 1];
        last.label = AgentTerminalPrompt.join(last.label, line);
        wrapAt = i;
        if (current.length >= 2 && start >= 0) {
          const question = AgentTerminalPrompt.previousQuestion(lines, start);
          if (question.length > 0 && AgentTerminalPrompt.isMenu(lines, start, i, current, submit)) {
            best = new AgentPendingPrompt(question, current.slice(), start, i);
            best.cursor = selected >= 0 ? selected : undefined;
            if (submitSelected) best.cursor = current.length;
            best.submit = submit;
            best.submitRow = submit.length > 0 ? current.length : -1;
            best.submitSelected = submitSelected;
          }
        }
        continue;
      }
      const close = /^(?:[❯›>]\s*)?(Submit|Next)(?:\s{3,}.*)?$/.exec(line);
      if (close !== null && current.some((choice: AgentTerminalPromptOption): boolean => choice.checked !== undefined)) {
        submit = close[1];
        submitSelected = /^[❯›>]/.test(line);
        if (current.length >= 2 && start >= 0) {
          const question = AgentTerminalPrompt.previousQuestion(lines, start);
          if (question.length > 0 && AgentTerminalPrompt.isMenu(lines, start, i, current, submit)) {
            best = new AgentPendingPrompt(question, current.slice(), start, i);
            best.cursor = selected >= 0 ? selected : undefined;
            if (submitSelected) best.cursor = current.length;
            best.submit = submit;
            best.submitRow = current.length;
            best.submitSelected = submitSelected;
          }
        }
        continue;
      }
      const match = AgentTerminalPrompt.numbered.exec(line);
      if (match === null) continue;
      const number = match[1];
      if (number === '1') {
        current = [];
        start = i;
        selected = -1;
        submit = '';
        submitSelected = false;
        wrapAt = i;
      } else if (number !== String(current.length + 1)) {
        current = [];
        start = -1;
        selected = -1;
        continue;
      }
      let label = match[2] ?? '';
      let checked: boolean | undefined = undefined;
      const box = /^\[([ xX✓✔☒])\]\s+/.exec(label);
      if (box !== null) {
        checked = box[1] !== ' ';
        label = label.substring(box[0].length);
      }
      current.push(new AgentTerminalPromptOption(number, label, undefined, checked));
      if (line.startsWith('❯') || line.startsWith('›') || line.startsWith('>')) selected = current.length - 1;
      wrapAt = i;
      if (current.length >= 2 && start >= 0) {
        const question = AgentTerminalPrompt.previousQuestion(lines, start);
        if (question.length > 0 && AgentTerminalPrompt.isMenu(lines, start, i, current, submit)) {
          best = new AgentPendingPrompt(question, current.slice(), start, i);
          best.cursor = selected >= 0 ? selected : undefined;
          best.submit = submit;
          best.submitRow = submit.length > 0 ? current.length : -1;
          best.submitSelected = submitSelected;
        }
      }
    }
    return best;
  }

  private static parseBare(raw: string[]): AgentPendingPrompt | undefined {
    let hintAt = -1;
    for (let i = raw.length - 1; i >= 0 && i >= raw.length - 40; i--) {
      if (AgentTerminalPrompt.hint.test(AgentTerminalPrompt.trimFrame(raw[i]))) { hintAt = i; break; }
    }
    if (hintAt < 0 || AgentTerminalPrompt.underInputBox(raw, hintAt)) return undefined;
    let cursorAt = -1;
    let cursorColumn = 0;
    for (let i = hintAt - 1; i >= 0 && hintAt - i <= 24; i--) {
      const line = AgentTerminalPrompt.stripFrameLeft(raw[i]);
      const m = AgentTerminalPrompt.bareCursor.exec(line);
      if (m !== null) {
        cursorAt = i;
        const choice = m[3].replace(/^[✓✔]\s+/, '');
        cursorColumn = AgentTerminalPrompt.codePointLength(line) - AgentTerminalPrompt.codePointLength(choice);
        break;
      }
    }
    if (cursorAt < 0) return undefined;
    const lead = (line: string): number => AgentTerminalPrompt.codePointLength(/^[ \t]*/.exec(line)?.[0] ?? '');
    const blank = (index: number): boolean => AgentTerminalPrompt.trimFrame(raw[index]).length === 0;
    const row = (index: number): TerminalBareRow | undefined => {
      let line = AgentTerminalPrompt.stripFrameLeft(raw[index]).replace(/[ \t│┃║]+$/, '');
      let text = '';
      let marked = false;
      if (index === cursorAt) {
        const match = AgentTerminalPrompt.bareCursor.exec(line);
        if (match === null) return undefined;
        text = match[3];
      } else {
        const indent = lead(line);
        text = line.trim();
        if (text.length === 0) return undefined;
        const check = /^[✓✔]\s+/.exec(text);
        if (check !== null && indent + AgentTerminalPrompt.codePointLength(check[0]) === cursorColumn) {
          return new TerminalBareRow(index, text.substring(check[0].length).trim(), true);
        }
        if (indent !== cursorColumn) return undefined;
      }
      const check = /^[✓✔]\s+/.exec(text);
      if (check !== null) {
        text = text.substring(check[0].length);
        marked = true;
      }
      return new TerminalBareRow(index, text.trim(), marked);
    };
    const wrapped = (index: number): boolean => {
      if (cursorColumn < 2 || index <= 0 || blank(index) || blank(index - 1)) return false;
      const t = AgentTerminalPrompt.trimFrame(raw[index]);
      if (t.length === 0 || /^[─━═╭╮╰╯├┤┌┐└┘┬┴┼╌┄┈╍▔▁]+$/.test(t)) return false;
      if (/^[╭┌]─\s*.+\s*─+[╮┐]$/.test(t)) return false;
      return lead(AgentTerminalPrompt.stripFrameLeft(raw[index])) === 0 && row(index) === undefined;
    };
    let first = cursorAt;
    let last = cursorAt;
    for (let i = cursorAt - 1; i >= 0; i--) {
      if (!blank(i)) {
        if (wrapped(i)) {
          let rowAt = i - 1;
          while (rowAt > 0 && wrapped(rowAt)) rowAt--;
          if (row(rowAt) === undefined) break;
          i = rowAt;
        } else if (row(i) === undefined) {
          break;
        }
        first = i;
      }
    }
    for (let i = cursorAt + 1; i < hintAt; i++) {
      if (!blank(i)) {
        if (row(i) === undefined && !wrapped(i)) break;
        last = i;
      }
    }
    if (AgentTerminalPrompt.inputBoxBelow(raw, last)) return undefined;
    const rows: TerminalBareRow[] = [];
    for (let i = first; i <= last; i++) {
      const parsed = row(i);
      if (parsed !== undefined) rows.push(parsed);
      else if (wrapped(i) && rows.length > 0) rows[rows.length - 1].label += ` ${AgentTerminalPrompt.trimFrame(raw[i])}`;
    }
    if (rows.length < 2) return undefined;
    const cursorRow = rows.findIndex((candidate: TerminalBareRow): boolean => candidate.index === cursorAt);
    const hint = AgentTerminalPrompt.trimFrame(raw[hintAt]);
    const words = (value: string): number => value.split(/\s+/).filter((part: string): boolean => part.length > 0).length;
    const paired = hint.startsWith('Keyboard:') && rows.length >= 4 && rows.length % 2 === 0 && cursorRow >= 0 && cursorRow % 2 === 0 &&
      rows.every((candidate: TerminalBareRow, index: number): boolean => index % 2 === 0 ||
        (words(candidate.label) >= 4 && words(candidate.label) > words(rows[index - 1].label)));
    const options: AgentTerminalPromptOption[] = [];
    let cursor: number | undefined = undefined;
    for (let i = 0; i < rows.length; i += paired ? 2 : 1) {
      const r = rows[i];
      if (r.label.length === 0) continue;
      if (r.index === cursorAt) cursor = options.length;
      const option = new AgentTerminalPromptOption(String(options.length + 1), r.marked ? `${r.label} ✓` : r.label);
      if (paired) option.detail = rows[i + 1].label;
      options.push(option);
    }
    if (options.length < 2 || cursor === undefined) return undefined;
    const above: string[] = [];
    for (let i = first - 1; i >= 0 && first - i <= 14; i--) {
      const t = AgentTerminalPrompt.trimFrame(raw[i]);
      if (t.length > 0 && /^[─━═╭╮╰╯├┤┌┐└┘▔▁]+$/.test(t)) break;
      const title = /^[╭┌]─\s*(.*?)\s*─+[╮┐]$/.exec(t);
      if (title !== null) {
        if (title[1].length > 0) above.unshift(title[1]);
        break;
      }
      above.unshift(t);
    }
    while (above[0] === '') above.shift();
    if (above.length > 1 && /^Antigravity CLI\s{2,}\S/.test(above[0])) above.shift();
    while (above[0] === '') above.shift();
    while (above.length > 0 && above[above.length - 1] === '') above.pop();
    if (above.length > 0 && /^[>❯›](\s.*)?$/.test(above[above.length - 1])) {
      above.pop();
      while (above.length > 0 && above[above.length - 1] === '') above.pop();
    }
    let question = above[0] ?? '';
    let questionEnd = question.length > 0 && /[.?!:;。？！：；…)）]$/.test(question);
    let questionRow = 1;
    while (questionRow < above.length && above[questionRow].length > 0 && !questionEnd) {
      question += question.length === 0 ? above[questionRow] : ` ${above[questionRow]}`;
      questionEnd = /[.?!:;。？！：；…)）]$/.test(question);
      questionRow++;
    }
    if (question.length === 0) return undefined;
    const prompt = new AgentPendingPrompt(question, options, first, last);
    prompt.cursor = cursor;
    return prompt;
  }

  private static codePointLength(value: string): number { return Array.from(value).length; }

  private static hintRow(lines: string[]): number | undefined {
    let seen = 0;
    for (let i = lines.length - 1; i >= 0 && seen < 6; i--) {
      const value = AgentTerminalPrompt.trimFrame(lines[i]);
      if (value.length === 0) continue;
      seen++;
      // A hint in parentheses belongs to a status row such as "Thinking
      // (Enter/Esc to cancel)", not to an open dialog.
      if (AgentTerminalPrompt.hint.test(value.replace(/\([^()]*\)/g, ''))) return i;
    }
    return undefined;
  }

  private static inputBoxBelow(raw: string[], end: number): boolean {
    const lines = raw.map((line: string): string => AgentTerminalPrompt.trimFrame(line));
    for (let i = end + 1; i < lines.length; i++) {
      if (!/^[╭╰]─/.test(lines[i])) continue;
      let promptAt = i + 1;
      while (promptAt < lines.length && lines[promptAt].length === 0) promptAt++;
      if (promptAt >= lines.length || !/^[>❯›](\s.*)?$/.test(lines[promptAt]) || AgentTerminalPrompt.numbered.test(lines[promptAt])) continue;
      for (let j = promptAt + 1; j < lines.length && j - i <= 10; j++) {
        if (/^[╭╰]─/.test(lines[j])) return true;
      }
    }
    return false;
  }

  private static parseGrok(whole: string[]): AgentPendingPrompt | undefined {
    const offset = Math.max(0, whole.length - 40);
    const lines = whole.slice(offset).map((line: string): string => AgentTerminalPrompt.trimFrame(line));
    const rowPattern = /^\s*(?:([❯›>])\s*)?([A-Za-z][^│┃║\r\n]{1,60}?)\s{4,}([a-z])\s*$/;
    const confirm = /\b(yes|no|allow|deny|proceed|quit|reject|cancel|approve|trust|accept|skip|always|once)\b/i;
    let rows: TerminalGrokRow[] = [];
    let active: TerminalGrokRow[] = [];
    let seen = new Set<string>();
    const flush = (): void => {
      if (active.length >= 2 && active.some((row): boolean => row.key === 'y') && active.some((row): boolean => row.key === 'n')) rows = active.slice();
      active = [];
      seen = new Set<string>();
    };
    let blanks = 0;
    for (let i = 0; i < lines.length; i++) {
      const line = lines[i];
      if (line.length === 0) {
        if (active.length > 0 && ++blanks > 1) flush();
        continue;
      }
      const m = rowPattern.exec(line);
      if (m !== null && !seen.has(m[3])) {
        seen.add(m[3]);
        active.push(new TerminalGrokRow(i, m[2].trim(), m[3], m[1] !== undefined));
        blanks = 0;
      } else if (active.length > 0) {
        flush();
        blanks = 0;
      }
    }
    flush();
    if (rows.length < 2) return undefined;
    const start = rows[0].index;
    const above: string[] = [];
    for (let i = start - 1; i >= 0 && start - i <= 12; i--) {
      const t = lines[i];
      if (t.length === 0 || AgentTerminalPrompt.isRule(t)) {
        if (above.length > 0) break;
      } else {
        above.push(t);
      }
    }
    if (above.length === 0) return undefined;
    above.reverse();
    const q = above.findIndex((line: string): boolean => line.includes('?'));
    const confirmed = rows.filter((row): boolean => confirm.test(row.label)).length;
    if (q < 0 && confirmed < 2) return undefined;
    const question = above[q < 0 ? 0 : q];
    const prompt = new AgentPendingPrompt(question, rows.map((row, i): AgentTerminalPromptOption =>
      new AgentTerminalPromptOption(String(i + 1), row.label, [[row.key]])), start);
    const cursor = rows.findIndex((row): boolean => row.selected);
    prompt.cursor = cursor >= 0 ? cursor : undefined;
    return prompt;
  }

  private static parseAgy(lines: string[]): AgentPendingPrompt | undefined {
    const keys = /^ctrl\+k approve\b.*\balt\+j manage\b/i;
    for (let i = lines.length - 1; i >= Math.max(0, lines.length - 40); i--) {
      if (!lines[i].trimStart().startsWith('┃') || !keys.test(AgentTerminalPrompt.trimFrame(lines[i]))) continue;
      let next = i + 1;
      while (next < lines.length && AgentTerminalPrompt.trimFrame(lines[next]).length === 0) next++;
      if (next >= lines.length || !AgentTerminalPrompt.isRule(AgentTerminalPrompt.trimFrame(lines[next]))) return undefined;
      let top = i;
      while (top > 0 && lines[top - 1].trimStart().startsWith('┃')) top--;
      const body: string[] = [];
      let question = '';
      for (let k = top; k < i; k++) {
        const t = AgentTerminalPrompt.trimFrame(lines[k]);
        if (AgentTerminalPrompt.isRule(t)) continue;
        if (question.length === 0 && t.length > 0) question = t;
        else if (question.length > 0) body.push(t);
      }
      const prompt = new AgentPendingPrompt(question || 'Approve this action?', [
        new AgentTerminalPromptOption('1', 'Yes, approve', [['ctrl+k']]),
        // The mobile banner sends this option's staged key groups directly;
        // the AgY panel does not expose a cursor to move to first.
        new AgentTerminalPromptOption('2', 'No, deny', [['alt+j'], ['2'], ['esc']]),
      ], top);
      const command = /[●•]\s*([\w.:-]+)\((.*)\)/s.exec(body.join('\n'));
      if (command !== null) prompt.command = command[2];
      return prompt;
    }
    return undefined;
  }

  private static parseOmp(lines: string[]): AgentPendingPrompt | undefined {
    const hintsRe = /(?:\bchoose\b.*\bselect\b|\bdeny and send\b|\bapprove\b.*\bdeny\b|\bapprove\s*·)/i;
    const selectRe = /\b(?:choose|select|deny and send)\b/i;
    for (let bottom = lines.length - 1, nonBlank = 0; bottom >= 0 && nonBlank < 16; bottom--) {
      const edge = lines[bottom].trim();
      if (edge.length === 0) continue;
      nonBlank++;
      const ascii = edge.startsWith('+') && edge.endsWith('+') && /^\+-+\+$/.test(edge);
      const unicode = (edge.startsWith('╰') && edge.endsWith('╯') || edge.startsWith('└') && edge.endsWith('┘')) && /^.[─]+.$/.test(edge);
      if (!ascii && !unicode) continue;
      if (bottom < 5) continue;
      const vertical = ascii ? '|' : '│';
      const inner = (line: string): string | undefined => {
        const t = line.trim();
        if (t.length < 2 || t[0] !== vertical || t[t.length - 1] !== vertical) return undefined;
        return t.substring(1, t.length - 1).replace(/^ /, '').replace(/ $/, '');
      };
      const hint = inner(lines[bottom - 1]);
      if (hint === undefined || !hintsRe.test(hint)) continue;
      const rule = lines[bottom - 2].trim();
      if (ascii ? !/^\+-+\+$/.test(rule) : !/^├─+┤$/.test(rule)) continue;
      let top = -1;
      let title = '';
      for (let i = bottom - 3; i >= 0 && bottom - 2 - i <= 32; i--) {
        const t = lines[i].trim();
        let m: RegExpExecArray | null = null;
        if (ascii) m = /^\+-\s*(.*?)\s*-+\+$/.exec(t);
        else m = /^[╭┌]─\s*(.*?)\s*─+[╮┐]$/.exec(t);
        if (m !== null) { top = i; title = m[1].trim(); break; }
        if (inner(lines[i]) === undefined) break;
      }
      if (top < 0) continue;
      const content: string[] = [];
      let valid = true;
      for (let i = top + 1; i < bottom - 2; i++) {
        const value = inner(lines[i]);
        if (value === undefined) { valid = false; break; }
        content.push(value);
      }
      if (!valid || content.length < 2) continue;
      const choices = AgentTerminalPrompt.extractOmpChoices(content);
      if (choices === undefined) continue;
      const cursor = choices.findIndex((choice: TerminalOmpChoice): boolean => choice.selected);
      if (cursor < 0 || choices.filter((choice: TerminalOmpChoice): boolean => choice.selected).length !== 1) continue;
      const strict = !selectRe.test(hint);
      const draftingDeny = !strict && /\bdeny and send\b/i.test(hint) && choices[cursor].kind === 'deny';
      const choiceStart = content.length - choices.length;
      const details = content.slice(0, choiceStart).map((value: string): string => value.replace(/[ \t]+$/, ''));
      while (details.length > 0 && details[0].trim().length === 0) details.shift();
      while (details.length > 0 && details[details.length - 1].trim().length === 0) details.pop();
      let command = '';
      let commandCount = 0;
      let canExtract = true;
      for (const detail of details) {
        if (detail.startsWith('Command: ') && detail.substring('Command: '.length).trim().length > 0) {
          command = detail.substring('Command: '.length).trim();
          commandCount++;
        } else if (detail.startsWith('Reason: ') && detail.substring('Reason: '.length).trim().length > 0) {
          continue;
        } else if (detail.startsWith('Origin: ')) {
          continue;
        } else {
          canExtract = false;
          break;
        }
      }
      if (strict || draftingDeny) {
        const once = choices.find((choice): boolean => choice.label === 'Approve' || choice.label === 'Approve Once')?.label ?? 'Approve';
        const denyKey = draftingDeny ? 'enter' : 'esc';
        const prompt = new AgentPendingPrompt(title || 'Approve this action?', [
          new AgentTerminalPromptOption('1', once, [['ctrl+q']]),
          new AgentTerminalPromptOption('2', choices[choices.length - 1].label, [[denyKey]]),
        ], top);
        if (canExtract && commandCount === 1) prompt.command = command;
        return prompt;
      }
      const options = choices.map((choice: TerminalOmpChoice, idx: number): AgentTerminalPromptOption =>
        new AgentTerminalPromptOption(String(idx + 1), choice.label, undefined, choice.checked));
      const prompt = new AgentPendingPrompt(title || 'Approve this action?', options, top);
      prompt.cursor = cursor;
      if (canExtract && commandCount === 1) prompt.command = command;
      return prompt;
    }
    return undefined;
  }

  private static extractOmpChoices(rows: string[]): TerminalOmpChoice[] | undefined {
    const parse = (inner: string): TerminalOmpChoice | undefined => {
      const line = inner.replace(/[ \t]+$/, '');
      const cursor = /^([❯›→▶➤>]|\uf054)\s+(\S.*)$/.exec(line);
      const selected = cursor !== null;
      let rest = '';
      if (cursor !== null) rest = cursor[2].trim();
      else if (line.startsWith('  ') && line.length > 2 && line[2] !== ' ' && line[2] !== '\t') rest = line.substring(2).trim();
      else return undefined;
      if (/^Deny(?:\b|…|\.\.\.|$)/.test(rest)) return new TerminalOmpChoice('deny', rest, selected);
      if (/^(?:Always\s+)?Approve(?:\b|…|\.\.\.|$)/.test(rest)) return new TerminalOmpChoice('approve', rest, selected);
      const remember = /^(?:(☐|\[ \]|\uf096)|(☑|▣|\[[xX]\]|\uf14a))\s+(Rem\S*.*)$/.exec(rest);
      if (remember !== null) return new TerminalOmpChoice('remember', remember[3].trim(), selected, remember[2] !== undefined);
      return undefined;
    };
    let index = rows.length - 1;
    if (index < 1) return undefined;
    const deny = parse(rows[index]);
    if (deny === undefined || deny.kind !== 'deny') return undefined;
    const reversed: TerminalOmpChoice[] = [deny];
    index--;
    const current = parse(rows[index]);
    if (current === undefined || current.kind !== 'approve') return undefined;
    let once = current;
    if (current.label !== 'Approve' && current.label !== 'Approve Once') {
      reversed.push(current);
      index--;
      if (index < 0) return undefined;
      const previous = parse(rows[index]);
      if (previous === undefined || previous.kind !== 'approve' ||
        (previous.label !== 'Approve' && previous.label !== 'Approve Once')) return undefined;
      once = previous;
    }
    reversed.push(once);
    index--;
    if (once.label === 'Approve Once') {
      while (index >= 0) {
        const choice = parse(rows[index]);
        if (choice === undefined) break;
        if (choice.kind === 'remember') {
          reversed.push(choice);
          break;
        }
        if (choice.kind === 'approve') {
          reversed.push(choice);
          index--;
          continue;
        }
        break;
      }
    }
    return reversed.reverse();
  }

  private static isOmpSwitch(lines: string[]): boolean {
    let bottom = lines.length - 1;
    while (bottom >= 0 && lines[bottom].trim().length === 0) bottom--;
    if (bottom < 4 || !lines[bottom].trim().startsWith('╰─') || !lines[bottom].trim().endsWith('╯')) return false;
    if (!AgentTerminalPrompt.trimFrame(lines[bottom - 1]).startsWith('↑/↓ ')) return false;
    for (let i = Math.max(0, bottom - 40); i < bottom; i++) {
      if (/^\s*╭─\s*\S.*─+╮\s*$/.test(lines[i])) {
        for (let j = i + 1; j < Math.min(bottom - 1, i + 4); j++) {
          if (/^(?:\S{1,4}\s+)?>(?:\s|$)/.test(AgentTerminalPrompt.trimFrame(lines[j]))) return true;
        }
      }
    }
    return false;
  }

  static sameAsk(seen: AgentPendingPrompt, seenScreen: string,
    now: AgentPendingPrompt, nowScreen: string): boolean {
    if (now.question !== seen.question || now.submit !== seen.submit || now.submitRow !== seen.submitRow ||
      now.options.length !== seen.options.length) return false;
    for (let i = 0; i < now.options.length; i++) {
      if (now.options[i].number !== seen.options[i].number || now.options[i].label !== seen.options[i].label ||
        now.options[i].checked !== seen.options[i].checked) return false;
    }
    if (seen.command.length > 0 && now.command.length > 0) return now.isSameSubject(seen);
    const a = AgentTerminalPrompt.aboveChoices(seen, seenScreen);
    const b = AgentTerminalPrompt.aboveChoices(now, nowScreen);
    const short = a.length <= b.length ? a : b;
    const long = a.length <= b.length ? b : a;
    return short.length > 0 && long.endsWith(short.substring(Math.max(0, short.length - 300)));
  }

  private static aboveChoices(prompt: AgentPendingPrompt, screen: string): string {
    const lines = TerminalScreen.stripAnsi(screen).split(/\r?\n/);
    let at = -1;
    for (let i = lines.length - 1; i >= 0; i--) {
      if (/^[\s│┃║]*(?:[❯›>]\s*)?1[.)]\s/.test(lines[i])) { at = i; break; }
    }
    if (at < 0 && prompt.options.length > 0) {
      for (let i = lines.length - 1; i >= 0; i--) {
        if (AgentTerminalPrompt.trimFrame(lines[i]).startsWith(prompt.options[0].label)) { at = i; break; }
      }
    }
    if (at < 0) return '';
    const above = AgentTerminalPrompt.flat(lines.slice(0, at).join('')).replace(/[─━═╌╭╮╰╯]/g, '');
    const codex = above.lastIndexOf('Wouldyouliketo');
    return codex >= 0 ? above.substring(codex) : above;
  }

  private static previousQuestion(lines: string[], before: number): string {
    for (let i = before - 1; i >= 0; i--) {
      const t = AgentTerminalPrompt.trimFrame(lines[i]);
      if (t.length > 0 && !AgentTerminalPrompt.isRule(t)) return t;
    }
    return '';
  }

  /** A terminal row continues the numbered label above only under the same
   * conditions as PendingPrompt.wraps on both phones. */
  private static wraps(raw: string, line: string): boolean {
    if (line.length === 0 || raw.length === 0 || /^[\s│┃║]/.test(raw) || /[│┃║]\s*$/.test(raw)) return false;
    if (AgentTerminalPrompt.numbered.test(line) || /^(?:[❯›>]\s*)?(Submit|Next)(?:\s{3,}.*)?$/.test(line)) return false;
    if (/^[─━═╭╮╰╯]+$/.test(line)) return false;
    const keys = line.replace(/\([^()]*\)/g, '');
    return !AgentTerminalPrompt.hint.test(keys);
  }

  private static join(label: string, more: string): string {
    const left = TerminalScreen.graphemes(label);
    const right = TerminalScreen.graphemes(more);
    if (left.length === 0) return more;
    if (right.length === 0) return label;
    const a = left[left.length - 1];
    const b = right[0];
    return TerminalScreen.width(a) === 2 && TerminalScreen.width(b) === 2 ? label + more : `${label} ${more}`;
  }

  private static isMenu(lines: string[], start: number, end: number, options: AgentTerminalPromptOption[], submit: string): boolean {
    for (let i = end + 1; i < lines.length; i++) {
      if (/^[╭╰]─/.test(lines[i]) && i + 1 < lines.length && /^[>❯›](\s.*)?$/.test(lines[i + 1])) return false;
    }
    if (submit.length > 0 || options.some((choice: AgentTerminalPromptOption): boolean => choice.checked !== undefined)) return true;
    if (options.length > 0 && lines.slice(start, end + 1).some((line: string): boolean => /^[❯›>]/.test(line))) return true;
    let seen = 0;
    for (let i = lines.length - 1; i > end && seen < 6; i--) {
      if (lines[i].length === 0) continue;
      seen++;
      if (AgentTerminalPrompt.hint.test(lines[i]) && !AgentTerminalPrompt.underInputBox(lines, i)) return true;
    }
    if (lines.slice(end + 1).every((line: string): boolean => line.length === 0 || AgentTerminalPrompt.isRule(line))) return true;
    return false;
  }

  private static underInputBox(lines: string[], hintAt: number): boolean {
    let bottom = -1;
    if (AgentTerminalPrompt.trimFrame(lines[hintAt]).startsWith('───')) bottom = hintAt;
    else {
      let seen = 0;
      for (let i = hintAt - 1; i >= 0 && seen < 3; i--) {
        const line = AgentTerminalPrompt.trimFrame(lines[i]);
        if (line.length === 0) continue;
        seen++;
        if (AgentTerminalPrompt.isRule(line)) { bottom = i; break; }
      }
    }
    let panels = 0;
    while (bottom >= 0 && panels < 3) {
      panels++;
      let top = -1;
      for (let i = bottom - 1; i >= 0 && bottom - i <= 16; i--) {
        if (AgentTerminalPrompt.isRule(AgentTerminalPrompt.trimFrame(lines[i]))) { top = i; break; }
      }
      if (top < 0) return false;
      let tasks = false;
      for (let i = top + 1; i < bottom; i++) {
        const line = AgentTerminalPrompt.trimFrame(lines[i]);
        if (line.length === 0) continue;
        if (/^(?:[●○◉◌•](?:\s|\[\d{1,2}:\d{2}(?::\d{2})?\]\s)|[↑↓]\s+\d+\s+more\b)/.test(line)) {
          tasks = true;
          continue;
        }
        if (tasks) return false;
        return line.startsWith('>') || line.startsWith('❯') || line.startsWith('›');
      }
      if (!tasks) return false;
      bottom = top;
    }
    return false;
  }

  private static blankHcNotes(lines: string[]): string[] {
    const out = lines.slice();
    let inside = false;
    for (let i = 0; i < out.length; i++) {
      let blank = false;
      if (inside) {
        if (AgentTerminalPrompt.isRule(AgentTerminalPrompt.trimFrame(out[i]))) inside = false;
        else { blank = true; inside = !out[i].includes('</hc>'); }
      } else if (/<hc(?:\s[^>]*)?>/.test(out[i])) {
        blank = true;
        inside = !out[i].includes('</hc>');
      }
      if (blank) out[i] = '';
    }
    return out;
  }

  private static trimFrame(line: string): string { return line.replace(AgentTerminalPrompt.frame, '').trim(); }
  private static stripFrameLeft(line: string): string {
    const left = line.replace(/^ +/, '');
    if (/^[│┃║]/.test(left)) return left.substring(1);
    return line;
  }
  private static isRule(line: string): boolean { return line.length >= 3 && /^[─━═╌┄┈╍╭╮╰╯├┤┌┐└┘]+$/.test(line); }
}
