import { TerminalScreen } from './TerminalScreen';

/** The part of a PendingPrompt needed by the mobile notification action. */
class NotificationChoice {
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

class NotificationPromptValue {
  question: string = '';
  options: NotificationChoice[] = [];
  cursor: number | undefined = undefined;
  submit: string = '';
  submitRow: number = -1;
  command: string = '';
  reason: string = '';
  clipped: boolean = false;
  firstChoice: number = -1;
  lastChoiceRow: number = -1;

  constructor(question: string, options: NotificationChoice[], firstChoice: number, lastChoiceRow?: number) {
    this.question = question;
    this.options = options;
    this.firstChoice = firstChoice;
    this.lastChoiceRow = lastChoiceRow ?? firstChoice;
  }
}

class NotificationBareRow {
  index: number = 0;
  label: string = '';
  marked: boolean = false;

  constructor(index: number, label: string, marked: boolean) {
    this.index = index;
    this.label = label;
    this.marked = marked;
  }
}

class NotificationOmpChoice {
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

class NotificationGrokRow {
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

/** Parses only prompt forms and key mappings used by mobile notification actions. */
export class AgentNotificationPrompt {
  private static readonly frame: RegExp = /^[\s│┃║]+|[\s│┃║]+$/g;
  private static readonly numbered: RegExp = /^(?:[❯›>]\s*)?(\d{1,2})[.)](?:\s+(.+))?$/;
  private static readonly bareCursor: RegExp = /^(\s*)([❯›→▶]|>)\s+(\S.*)$/;
  private static readonly hint: RegExp = /(\b(enter|return)\b|⏎|↵)\s*(to\s+)?(select|confirm|continue|submit|choose|toggle)\b|\besc(ape)?\b\s*(to\s+)?(cancel|go back|back|close|dismiss|exit|skip)\b/i;

  static question(screen: string): string {
    return AgentNotificationPrompt.parse(screen)?.question ?? '';
  }

  /** A short lock-screen summary with the same command and choice context as Android. */
  static notificationSummary(screen: string): string {
    const prompt = AgentNotificationPrompt.parse(screen);
    if (prompt === undefined) return '';
    const command = AgentNotificationPrompt.hideSecrets(prompt.command).trim();
    if (command.length > 0) {
      const clipped = AgentNotificationPrompt.clip(command, 90);
      const reason = AgentNotificationPrompt.clip(
        AgentNotificationPrompt.hideSecrets(prompt.reason).trim(), 60);
      return reason.length > 0 ? `Run: ${clipped} (${reason})` : `Run: ${clipped}`;
    }
    const question = AgentNotificationPrompt.hideSecrets(prompt.question).trim();
    const leave = prompt.options.some((choice: NotificationChoice): boolean => /^(?:Yes|Approve)\b/.test(choice.label));
    const refuse = prompt.options.some((choice: NotificationChoice): boolean => /^(?:No|Deny)\b/.test(choice.label));
    if (leave && refuse) return AgentNotificationPrompt.clip(question, 160);
    const choices = prompt.options
      .filter((choice: NotificationChoice): boolean => !/^(?:Chat about this|Skip|Write-in)\b/.test(choice.label))
      .map((choice: NotificationChoice): string => AgentNotificationPrompt.clip(
        choice.label.replace(/^\(Recommended\)\s*/, '').trim(), 30))
      .filter((choice: string): boolean => choice.length > 0);
    const summary = `${question.replace(/^Question 1\/1:\s*/, '')} ${choices.join(' / ')}`.trim();
    return AgentNotificationPrompt.clip(summary.length > 0 ? summary : question, 160);
  }

  static canAnswer(screen: string): boolean {
    const prompt = AgentNotificationPrompt.parse(screen);
    if (prompt === undefined) return false;
    return AgentNotificationPrompt.keys(prompt, true) !== undefined &&
      AgentNotificationPrompt.keys(prompt, false) !== undefined;
  }

  static answerKeys(seenScreen: string, currentScreen: string, allow: boolean): string[] | undefined {
    const seen = AgentNotificationPrompt.parse(seenScreen);
    const now = AgentNotificationPrompt.parse(currentScreen);
    if (seen === undefined || now === undefined || !AgentNotificationPrompt.sameAsk(seen, seenScreen, now, currentScreen)) {
      return undefined;
    }
    return AgentNotificationPrompt.keys(now, allow);
  }

  /** Keep credentials out of the notification shade, like Android AlertAsk. */
  private static hideSecrets(text: string): string {
    return text
      .replace(/:\/\/[^/\s:@]+:[^/\s@]+@/g, '://•••@')
      .replace(/\b(?:[spr]k[-_]|gh[opsu]_|github_pat_|glpat-|xox[abprs]-|AKIA|AIza)[-_A-Za-z0-9]{12,}/g, '•••')
      .replace(/(\bbearer\s+|(?:token|api[_-]?key|secret|password|passwd)["']?[=:]\s*|\s--?[\w-]*(?:token|key|secret|password|passwd)\s+)(["']?)[^\s"'$][^\s"']{7,}/gi, '$1$2•••');
  }

  private static clip(text: string, max: number): string {
    if (AgentNotificationPrompt.codePointLength(text) <= max) return text;
    const points = Array.from(text);
    return `${points.slice(0, Math.max(0, max - 1)).join('').trimEnd()}…`;
  }

  private static parse(screen: string): NotificationPromptValue | undefined {
    const text = TerminalScreen.stripAnsi(screen).replace(/\r/g, '');
    let whole = AgentNotificationPrompt.blankHcNotes(text.split('\n'));
    const agy = AgentNotificationPrompt.parseAgy(whole);
    if (agy !== undefined) return agy;
    const omp = AgentNotificationPrompt.parseOmp(whole);
    if (omp !== undefined) return omp;
    // The switch sheet is a prompt, but has model rows and no allow/deny choice.
    if (AgentNotificationPrompt.isOmpSwitch(whole)) return undefined;

    const offset = Math.max(0, whole.length - 40);
    const raw = whole.slice(offset);
    const lines = raw.map((line: string): string => AgentNotificationPrompt.trimFrame(line));
    const bare = AgentNotificationPrompt.parseBare(raw);
    const numbered = AgentNotificationPrompt.parseNumbered(raw, lines);
    if (bare !== undefined && (numbered === undefined || bare.firstChoice > numbered.lastChoiceRow)) return bare;
    if (numbered !== undefined) return numbered;
    return AgentNotificationPrompt.parseGrok(whole);
  }

  private static parseNumbered(raw: string[], lines: string[]): NotificationPromptValue | undefined {
    let best: NotificationPromptValue | undefined = undefined;
    let current: NotificationChoice[] = [];
    let start = -1;
    let selected = -1;
    let submit = '';
    let wrapAt = -1;
    for (let i = 0; i < lines.length; i++) {
      const line = lines[i];
      if (i === wrapAt + 1 && current.length > 0 && AgentNotificationPrompt.wraps(raw[i], line)) {
        const last = current[current.length - 1];
        last.label = AgentNotificationPrompt.join(last.label, line);
        wrapAt = i;
        if (current.length >= 2 && start >= 0) {
          const question = AgentNotificationPrompt.previousQuestion(lines, start);
          if (question.length > 0 && AgentNotificationPrompt.isMenu(lines, start, i, current, submit)) {
            best = new NotificationPromptValue(question, current.slice(), start, i);
            best.cursor = selected >= 0 ? selected : undefined;
            best.submit = submit;
            best.submitRow = submit.length > 0 ? current.length : -1;
          }
        }
        continue;
      }
      const close = /^(?:[❯›>]\s*)?(Submit|Next)(?:\s{3,}.*)?$/.exec(line);
      if (close !== null && current.some((choice: NotificationChoice): boolean => choice.checked !== undefined)) {
        submit = close[1];
        if (current.length >= 2 && start >= 0) {
          const question = AgentNotificationPrompt.previousQuestion(lines, start);
          if (question.length > 0 && AgentNotificationPrompt.isMenu(lines, start, i, current, submit)) {
            best = new NotificationPromptValue(question, current.slice(), start, i);
            best.cursor = selected >= 0 ? selected : undefined;
            best.submit = submit;
            best.submitRow = current.length;
          }
        }
        continue;
      }
      const match = AgentNotificationPrompt.numbered.exec(line);
      if (match === null) continue;
      const number = match[1];
      if (number === '1') {
        current = [];
        start = i;
        selected = -1;
        submit = '';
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
      current.push(new NotificationChoice(number, label, undefined, checked));
      if (line.startsWith('❯') || line.startsWith('›') || line.startsWith('>')) selected = current.length - 1;
      wrapAt = i;
      if (current.length >= 2 && start >= 0) {
        const question = AgentNotificationPrompt.previousQuestion(lines, start);
        if (question.length > 0 && AgentNotificationPrompt.isMenu(lines, start, i, current, submit)) {
          best = new NotificationPromptValue(question, current.slice(), start, i);
          best.cursor = selected >= 0 ? selected : undefined;
          best.submit = submit;
          best.submitRow = submit.length > 0 ? current.length : -1;
        }
      }
    }
    return best;
  }

  private static parseBare(raw: string[]): NotificationPromptValue | undefined {
    let hintAt = -1;
    for (let i = raw.length - 1; i >= 0 && i >= raw.length - 40; i--) {
      if (AgentNotificationPrompt.hint.test(AgentNotificationPrompt.trimFrame(raw[i]))) { hintAt = i; break; }
    }
    if (hintAt < 0 || AgentNotificationPrompt.underInputBox(raw, hintAt)) return undefined;
    let cursorAt = -1;
    let cursorColumn = 0;
    for (let i = hintAt - 1; i >= 0 && hintAt - i <= 24; i--) {
      const line = AgentNotificationPrompt.stripFrameLeft(raw[i]);
      const m = AgentNotificationPrompt.bareCursor.exec(line);
      if (m !== null) {
        cursorAt = i;
        const choice = m[3].replace(/^[✓✔]\s+/, '');
        cursorColumn = AgentNotificationPrompt.codePointLength(line) - AgentNotificationPrompt.codePointLength(choice);
        break;
      }
    }
    if (cursorAt < 0) return undefined;
    const lead = (line: string): number => AgentNotificationPrompt.codePointLength(/^[ \t]*/.exec(line)?.[0] ?? '');
    const blank = (index: number): boolean => AgentNotificationPrompt.trimFrame(raw[index]).length === 0;
    const row = (index: number): NotificationBareRow | undefined => {
      let line = AgentNotificationPrompt.stripFrameLeft(raw[index]).replace(/[ \t│┃║]+$/, '');
      let text = '';
      let marked = false;
      if (index === cursorAt) {
        const match = AgentNotificationPrompt.bareCursor.exec(line);
        if (match === null) return undefined;
        text = match[3];
      } else {
        const indent = lead(line);
        text = line.trim();
        if (text.length === 0) return undefined;
        const check = /^[✓✔]\s+/.exec(text);
        if (check !== null && indent + AgentNotificationPrompt.codePointLength(check[0]) === cursorColumn) {
          return new NotificationBareRow(index, text.substring(check[0].length).trim(), true);
        }
        if (indent !== cursorColumn) return undefined;
      }
      const check = /^[✓✔]\s+/.exec(text);
      if (check !== null) {
        text = text.substring(check[0].length);
        marked = true;
      }
      return new NotificationBareRow(index, text.trim(), marked);
    };
    const wrapped = (index: number): boolean => {
      if (cursorColumn < 2 || index <= 0 || blank(index) || blank(index - 1)) return false;
      const t = AgentNotificationPrompt.trimFrame(raw[index]);
      if (t.length === 0 || /^[─━═╭╮╰╯├┤┌┐└┘┬┴┼╌┄┈╍▔▁]+$/.test(t)) return false;
      if (/^[╭┌]─\s*.+\s*─+[╮┐]$/.test(t)) return false;
      return lead(AgentNotificationPrompt.stripFrameLeft(raw[index])) === 0 && row(index) === undefined;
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
    if (AgentNotificationPrompt.inputBoxBelow(raw, last)) return undefined;
    const rows: NotificationBareRow[] = [];
    for (let i = first; i <= last; i++) {
      const parsed = row(i);
      if (parsed !== undefined) rows.push(parsed);
      else if (wrapped(i) && rows.length > 0) rows[rows.length - 1].label += ` ${AgentNotificationPrompt.trimFrame(raw[i])}`;
    }
    if (rows.length < 2) return undefined;
    const cursorRow = rows.findIndex((candidate: NotificationBareRow): boolean => candidate.index === cursorAt);
    const hint = AgentNotificationPrompt.trimFrame(raw[hintAt]);
    const words = (value: string): number => value.split(/\s+/).filter((part: string): boolean => part.length > 0).length;
    const paired = hint.startsWith('Keyboard:') && rows.length >= 4 && rows.length % 2 === 0 && cursorRow >= 0 && cursorRow % 2 === 0 &&
      rows.every((candidate: NotificationBareRow, index: number): boolean => index % 2 === 0 ||
        (words(candidate.label) >= 4 && words(candidate.label) > words(rows[index - 1].label)));
    const options: NotificationChoice[] = [];
    let cursor: number | undefined = undefined;
    for (let i = 0; i < rows.length; i += paired ? 2 : 1) {
      const r = rows[i];
      if (r.label.length === 0) continue;
      if (r.index === cursorAt) cursor = options.length;
      const option = new NotificationChoice(String(options.length + 1), r.marked ? `${r.label} ✓` : r.label);
      if (paired) option.detail = rows[i + 1].label;
      options.push(option);
    }
    if (options.length < 2 || cursor === undefined) return undefined;
    const above: string[] = [];
    for (let i = first - 1; i >= 0 && first - i <= 14; i--) {
      const t = AgentNotificationPrompt.trimFrame(raw[i]);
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
    const prompt = new NotificationPromptValue(question, options, first, last);
    prompt.cursor = cursor;
    return prompt;
  }

  private static codePointLength(value: string): number { return Array.from(value).length; }

  private static inputBoxBelow(raw: string[], end: number): boolean {
    const lines = raw.map((line: string): string => AgentNotificationPrompt.trimFrame(line));
    for (let i = end + 1; i < lines.length; i++) {
      if (!/^[╭╰]─/.test(lines[i])) continue;
      let promptAt = i + 1;
      while (promptAt < lines.length && lines[promptAt].length === 0) promptAt++;
      if (promptAt >= lines.length || !/^[>❯›](\s.*)?$/.test(lines[promptAt]) || AgentNotificationPrompt.numbered.test(lines[promptAt])) continue;
      for (let j = promptAt + 1; j < lines.length && j - i <= 10; j++) {
        if (/^[╭╰]─/.test(lines[j])) return true;
      }
    }
    return false;
  }

  private static parseGrok(whole: string[]): NotificationPromptValue | undefined {
    const offset = Math.max(0, whole.length - 40);
    const lines = whole.slice(offset).map((line: string): string => AgentNotificationPrompt.trimFrame(line));
    const rowPattern = /^\s*(?:([❯›>])\s*)?([A-Za-z][^│┃║\r\n]{1,60}?)\s{4,}([a-z])\s*$/;
    const confirm = /\b(yes|no|allow|deny|proceed|quit|reject|cancel|approve|trust|accept|skip|always|once)\b/i;
    let rows: NotificationGrokRow[] = [];
    let active: NotificationGrokRow[] = [];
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
        active.push(new NotificationGrokRow(i, m[2].trim(), m[3], m[1] !== undefined));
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
      if (t.length === 0 || AgentNotificationPrompt.isRule(t)) {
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
    const prompt = new NotificationPromptValue(question, rows.map((row, i): NotificationChoice =>
      new NotificationChoice(String(i + 1), row.label, [[row.key]])), start);
    const cursor = rows.findIndex((row): boolean => row.selected);
    prompt.cursor = cursor >= 0 ? cursor : undefined;
    return prompt;
  }

  private static parseAgy(lines: string[]): NotificationPromptValue | undefined {
    const keys = /^ctrl\+k approve\b.*\balt\+j manage\b/i;
    for (let i = lines.length - 1; i >= Math.max(0, lines.length - 40); i--) {
      if (!lines[i].trimStart().startsWith('┃') || !keys.test(AgentNotificationPrompt.trimFrame(lines[i]))) continue;
      let next = i + 1;
      while (next < lines.length && AgentNotificationPrompt.trimFrame(lines[next]).length === 0) next++;
      if (next >= lines.length || !AgentNotificationPrompt.isRule(AgentNotificationPrompt.trimFrame(lines[next]))) return undefined;
      let top = i;
      while (top > 0 && lines[top - 1].trimStart().startsWith('┃')) top--;
      const body: string[] = [];
      let question = '';
      for (let k = top; k < i; k++) {
        const t = AgentNotificationPrompt.trimFrame(lines[k]);
        if (AgentNotificationPrompt.isRule(t)) continue;
        if (question.length === 0 && t.length > 0) question = t;
        else if (question.length > 0) body.push(t);
      }
      const prompt = new NotificationPromptValue(question || 'Approve this action?', [
        new NotificationChoice('1', 'Yes, approve', [['ctrl+k']]),
        // iOS and Android cannot answer this option from the notification: its
        // three staged key groups need a cursor the AgY panel does not expose.
        new NotificationChoice('2', 'No, deny', [['alt+j'], ['2'], ['esc']]),
      ], top);
      const command = /[●•]\s*([\w.:-]+)\((.*)\)/s.exec(body.join('\n'));
      if (command !== null) prompt.command = command[2];
      const reason = body.map((line: string): string => /^Reason:\s*(.*)$/.exec(line)?.[1] ?? '')
        .find((line: string): boolean => line.length > 0);
      if (reason !== undefined) prompt.reason = reason;
      return prompt;
    }
    return undefined;
  }

  private static parseOmp(lines: string[]): NotificationPromptValue | undefined {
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
      const choices = AgentNotificationPrompt.extractOmpChoices(content);
      if (choices === undefined) continue;
      const cursor = choices.findIndex((choice: NotificationOmpChoice): boolean => choice.selected);
      if (cursor < 0 || choices.filter((choice: NotificationOmpChoice): boolean => choice.selected).length !== 1) continue;
      const strict = !selectRe.test(hint);
      const draftingDeny = !strict && /\bdeny and send\b/i.test(hint) && choices[cursor].kind === 'deny';
      const choiceStart = content.length - choices.length;
      const details = content.slice(0, choiceStart).map((value: string): string => value.replace(/[ \t]+$/, ''));
      while (details.length > 0 && details[0].trim().length === 0) details.shift();
      while (details.length > 0 && details[details.length - 1].trim().length === 0) details.pop();
      let command = '';
      let reason = '';
      let commandCount = 0;
      let canExtract = true;
      for (const detail of details) {
        if (detail.startsWith('Command: ') && detail.substring('Command: '.length).trim().length > 0) {
          command = detail.substring('Command: '.length).trim();
          commandCount++;
        } else if (detail.startsWith('Reason: ') && detail.substring('Reason: '.length).trim().length > 0) {
          reason = detail.substring('Reason: '.length).trim();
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
        const prompt = new NotificationPromptValue(title || 'Approve this action?', [
          new NotificationChoice('1', once, [['ctrl+q']]),
          new NotificationChoice('2', choices[choices.length - 1].label, [[denyKey]]),
        ], top);
        if (canExtract && commandCount === 1) {
          prompt.command = command;
          prompt.reason = reason;
        }
        return prompt;
      }
      const options = choices.map((choice: NotificationOmpChoice, idx: number): NotificationChoice =>
        new NotificationChoice(String(idx + 1), choice.label, undefined, choice.checked));
      const prompt = new NotificationPromptValue(title || 'Approve this action?', options, top);
      prompt.cursor = cursor;
      if (canExtract && commandCount === 1) {
        prompt.command = command;
        prompt.reason = reason;
      }
      return prompt;
    }
    return undefined;
  }

  private static extractOmpChoices(rows: string[]): NotificationOmpChoice[] | undefined {
    const parse = (inner: string): NotificationOmpChoice | undefined => {
      const line = inner.replace(/[ \t]+$/, '');
      const cursor = /^([❯›→▶➤>]|\uf054)\s+(\S.*)$/.exec(line);
      const selected = cursor !== null;
      let rest = '';
      if (cursor !== null) rest = cursor[2].trim();
      else if (line.startsWith('  ') && line.length > 2 && line[2] !== ' ' && line[2] !== '\t') rest = line.substring(2).trim();
      else return undefined;
      if (/^Deny(?:\b|…|\.\.\.|$)/.test(rest)) return new NotificationOmpChoice('deny', rest, selected);
      if (/^(?:Always\s+)?Approve(?:\b|…|\.\.\.|$)/.test(rest)) return new NotificationOmpChoice('approve', rest, selected);
      const remember = /^(?:(☐|\[ \]|\uf096)|(☑|▣|\[[xX]\]|\uf14a))\s+(Rem\S*.*)$/.exec(rest);
      if (remember !== null) return new NotificationOmpChoice('remember', remember[3].trim(), selected, remember[2] !== undefined);
      return undefined;
    };
    let index = rows.length - 1;
    if (index < 1) return undefined;
    const deny = parse(rows[index]);
    if (deny === undefined || deny.kind !== 'deny') return undefined;
    const reversed: NotificationOmpChoice[] = [deny];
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
    if (!AgentNotificationPrompt.trimFrame(lines[bottom - 1]).startsWith('↑/↓ ')) return false;
    for (let i = Math.max(0, bottom - 40); i < bottom; i++) {
      if (/^\s*╭─\s*\S.*─+╮\s*$/.test(lines[i])) {
        for (let j = i + 1; j < Math.min(bottom - 1, i + 4); j++) {
          if (/^(?:\S{1,4}\s+)?>(?:\s|$)/.test(AgentNotificationPrompt.trimFrame(lines[j]))) return true;
        }
      }
    }
    return false;
  }

  private static keys(prompt: NotificationPromptValue, allow: boolean): string[] | undefined {
    const index = allow
      ? prompt.options.findIndex((option: NotificationChoice): boolean =>
        (option.number === '1' && option.label.startsWith('Yes')) || option.label === 'Approve' || option.label === 'Approve Once')
      : prompt.options.findIndex((option: NotificationChoice): boolean =>
        option.label.startsWith('No') || option.label === 'Deny' || option.label.startsWith('Deny '));
    if (index < 0) return undefined;
    const keys = prompt.options[index].keys;
    if (keys !== undefined && keys.length === 1) return keys[0];
    if (prompt.cursor === undefined) return undefined;
    const steps = prompt.cursor - index;
    const answerKeys: string[] = [];
    for (let i = 0; i < Math.abs(steps); i++) answerKeys.push(steps < 0 ? 'up' : 'down');
    answerKeys.push('enter');
    return answerKeys;
  }

  private static sameAsk(seen: NotificationPromptValue, seenScreen: string,
    now: NotificationPromptValue, nowScreen: string): boolean {
    if (now.question !== seen.question || now.submit !== seen.submit || now.submitRow !== seen.submitRow ||
      now.options.length !== seen.options.length) return false;
    for (let i = 0; i < now.options.length; i++) {
      if (now.options[i].number !== seen.options[i].number || now.options[i].label !== seen.options[i].label ||
        now.options[i].checked !== seen.options[i].checked) return false;
    }
    const aCommand = AgentNotificationPrompt.flat(seen.command);
    const bCommand = AgentNotificationPrompt.flat(now.command);
    if (aCommand.length > 0 && bCommand.length > 0) {
      if (seen.clipped || now.clipped) return aCommand.includes(bCommand) || bCommand.includes(aCommand);
      return aCommand === bCommand;
    }
    const a = AgentNotificationPrompt.aboveChoices(seen, seenScreen);
    const b = AgentNotificationPrompt.aboveChoices(now, nowScreen);
    const short = a.length <= b.length ? a : b;
    const long = a.length <= b.length ? b : a;
    return short.length > 0 && long.endsWith(short.substring(Math.max(0, short.length - 300)));
  }

  private static aboveChoices(prompt: NotificationPromptValue, screen: string): string {
    const lines = TerminalScreen.stripAnsi(screen).split(/\r?\n/);
    let at = -1;
    for (let i = lines.length - 1; i >= 0; i--) {
      if (/^[\s│┃║]*(?:[❯›>]\s*)?1[.)]\s/.test(lines[i])) { at = i; break; }
    }
    if (at < 0 && prompt.options.length > 0) {
      for (let i = lines.length - 1; i >= 0; i--) {
        if (AgentNotificationPrompt.trimFrame(lines[i]).startsWith(prompt.options[0].label)) { at = i; break; }
      }
    }
    if (at < 0) return '';
    const above = AgentNotificationPrompt.flat(lines.slice(0, at).join('')).replace(/[─━═╌╭╮╰╯]/g, '');
    const codex = above.lastIndexOf('Wouldyouliketo');
    return codex >= 0 ? above.substring(codex) : above;
  }

  private static previousQuestion(lines: string[], before: number): string {
    for (let i = before - 1; i >= 0; i--) {
      const t = AgentNotificationPrompt.trimFrame(lines[i]);
      if (t.length > 0 && !AgentNotificationPrompt.isRule(t)) return t;
    }
    return '';
  }

  /** A terminal row continues the numbered label above only under the same
   * conditions as PendingPrompt.wraps on both phones. */
  private static wraps(raw: string, line: string): boolean {
    if (line.length === 0 || raw.length === 0 || /^[\s│┃║]/.test(raw) || /[│┃║]\s*$/.test(raw)) return false;
    if (AgentNotificationPrompt.numbered.test(line) || /^(?:[❯›>]\s*)?(Submit|Next)(?:\s{3,}.*)?$/.test(line)) return false;
    if (/^[─━═╭╮╰╯]+$/.test(line)) return false;
    const keys = line.replace(/\([^()]*\)/g, '');
    return !AgentNotificationPrompt.hint.test(keys);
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

  private static isMenu(lines: string[], start: number, end: number, options: NotificationChoice[], submit: string): boolean {
    for (let i = end + 1; i < lines.length; i++) {
      if (/^[╭╰]─/.test(lines[i]) && i + 1 < lines.length && /^[>❯›](\s.*)?$/.test(lines[i + 1])) return false;
    }
    if (submit.length > 0 || options.some((choice: NotificationChoice): boolean => choice.checked !== undefined)) return true;
    if (options.length > 0 && lines.slice(start, end + 1).some((line: string): boolean => /^[❯›>]/.test(line))) return true;
    let seen = 0;
    for (let i = lines.length - 1; i > end && seen < 6; i--) {
      if (lines[i].length === 0) continue;
      seen++;
      if (AgentNotificationPrompt.hint.test(lines[i]) && !AgentNotificationPrompt.underInputBox(lines, i)) return true;
    }
    if (lines.slice(end + 1).every((line: string): boolean => line.length === 0 || AgentNotificationPrompt.isRule(line))) return true;
    return false;
  }

  private static underInputBox(lines: string[], hintAt: number): boolean {
    let bottom = -1;
    if (AgentNotificationPrompt.trimFrame(lines[hintAt]).startsWith('───')) bottom = hintAt;
    else {
      let seen = 0;
      for (let i = hintAt - 1; i >= 0 && seen < 3; i--) {
        const line = AgentNotificationPrompt.trimFrame(lines[i]);
        if (line.length === 0) continue;
        seen++;
        if (AgentNotificationPrompt.isRule(line)) { bottom = i; break; }
      }
    }
    let panels = 0;
    while (bottom >= 0 && panels < 3) {
      panels++;
      let top = -1;
      for (let i = bottom - 1; i >= 0 && bottom - i <= 16; i--) {
        if (AgentNotificationPrompt.isRule(AgentNotificationPrompt.trimFrame(lines[i]))) { top = i; break; }
      }
      if (top < 0) return false;
      let tasks = false;
      for (let i = top + 1; i < bottom; i++) {
        const line = AgentNotificationPrompt.trimFrame(lines[i]);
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
        if (AgentNotificationPrompt.isRule(AgentNotificationPrompt.trimFrame(out[i]))) inside = false;
        else { blank = true; inside = !out[i].includes('</hc>'); }
      } else if (/<hc(?:\s[^>]*)?>/.test(out[i])) {
        blank = true;
        inside = !out[i].includes('</hc>');
      }
      if (blank) out[i] = '';
    }
    return out;
  }

  private static trimFrame(line: string): string { return line.replace(AgentNotificationPrompt.frame, '').trim(); }
  private static stripFrameLeft(line: string): string {
    const left = line.replace(/^ +/, '');
    if (/^[│┃║]/.test(left)) return left.substring(1);
    return line;
  }
  private static isRule(line: string): boolean { return line.length >= 3 && /^[─━═╌┄┈╍╭╮╰╯├┤┌┐└┘]+$/.test(line); }
  private static flat(value: string): string { return value.replace(/[\s│┃║]/g, ''); }
}
