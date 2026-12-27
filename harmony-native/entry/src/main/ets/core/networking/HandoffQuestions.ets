import { JsonRead } from './JsonRead';

/**
 * AskUserQuestion on the phone: the question shape, the pending request, and
 * one answer.
 *
 * Port of `ios-native/Alma/Networking/HandoffQuestions.swift` and
 * `android-native/.../networking/HandoffQuestions.kt`. Same wire contract the
 * desktop handoff uses:
 *
 *   GET  /api/handoff/user-questions           pending requests (array)
 *   POST /api/handoff/user-questions           {requestId, response: {action, answers?}}
 *   WS   /ws/handoff/user-questions            {type:"show", request} / {type:"resolved", decision:{requestId}}
 *
 * Pure data + parsing, so the shape is unit-testable without a socket.
 */
export class UserQuestionOption {
  readonly label: string;
  readonly description: string | undefined;

  constructor(label: string, description: string | undefined) {
    this.label = label;
    this.description = description;
  }
}

export class UserQuestion {
  /** Position in the request's `questions` array; 0-based. */
  id: number = 0;
  header: string = '';
  question: string = '';
  multiSelect: boolean = false;
  allowCustomAnswer: boolean = true;
  isSecret: boolean = false;
  options: UserQuestionOption[] = [];

  static from(raw: Record<string, Object>, index: number): UserQuestion {
    const q = new UserQuestion();
    q.id = index;
    q.header = JsonRead.string(raw, 'header') ?? '';
    q.question = JsonRead.string(raw, 'question') ?? '';
    q.multiSelect = JsonRead.bool(raw, 'multiSelect') ?? false;
    // Both clients default allowCustomAnswer to true (only an explicit false
    // hides the free-text field).
    q.allowCustomAnswer = JsonRead.bool(raw, 'allowCustomAnswer') ?? true;
    q.isSecret = JsonRead.bool(raw, 'isSecret') ?? false;
    const options: UserQuestionOption[] = [];
    for (const o of JsonRead.objects(raw, 'options')) {
      const label = JsonRead.string(o, 'label');
      if (label === undefined || label.length === 0) {
        continue;
      }
      options.push(new UserQuestionOption(label, JsonRead.string(o, 'description')));
    }
    q.options = options;
    return q;
  }
}

export class PendingQuestion {
  requestId: string = '';
  threadId: string | undefined = undefined;
  toolCallId: string | undefined = undefined;
  source: string = '';
  questions: UserQuestion[] = [];

  /** The request id is the row's identity (`PendingQuestion.id`). */
  id(): string {
    return this.requestId;
  }

  /** Matches this thread; a request with no `threadId` shows everywhere. */
  matchesThread(threadId: string): boolean {
    if (this.threadId === undefined || this.threadId.length === 0) {
      return true;
    }
    return this.threadId === threadId;
  }

  static from(raw: Record<string, Object> | undefined): PendingQuestion | undefined {
    if (raw === undefined) {
      return undefined;
    }
    const requestId = JsonRead.string(raw, 'requestId');
    if (requestId === undefined) {
      return undefined;
    }
    const pending = new PendingQuestion();
    pending.requestId = requestId;
    pending.threadId = JsonRead.string(raw, 'threadId');
    const metadata = JsonRead.object(raw, 'metadata');
    pending.toolCallId = JsonRead.string(metadata, 'toolCallId');
    pending.source = JsonRead.string(raw, 'source') ?? '';
    const questions: UserQuestion[] = [];
    const rows = JsonRead.objects(raw, 'questions');
    for (let i = 0; i < rows.length; i++) {
      questions.push(UserQuestion.from(rows[i], i));
    }
    pending.questions = questions;
    return pending;
  }
}

/**
 * One question's answer: the option labels picked and/or the custom text.
 * `toJson()` is the wire shape the POST body's `answers` array carries
 * (`{selected: [...], custom?: "..."}` with `custom` omitted when blank).
 */
export class QuestionAnswer {
  selected: string[] = [];
  custom: string = '';

  isAnswered(): boolean {
    return this.selected.length > 0 || this.custom.trim().length > 0;
  }

  toJson(): Record<string, Object> {
    const out: Record<string, Object> = {};
    out['selected'] = this.selected.slice();
    const trimmed = this.custom.trim();
    if (trimmed.length > 0) {
      out['custom'] = trimmed;
    }
    return out;
  }

  copy(): QuestionAnswer {
    const next = new QuestionAnswer();
    next.selected = this.selected.slice();
    next.custom = this.custom;
    return next;
  }

  /**
   * Tapping an option, as both clients do it: multi-select toggles the label;
   * single-select picks it (clearing the custom text) or unpicks it when it
   * was the only pick.
   */
  toggle(label: string, multiSelect: boolean): QuestionAnswer {
    const next = this.copy();
    if (multiSelect) {
      const at = next.selected.indexOf(label);
      if (at >= 0) {
        next.selected.splice(at, 1);
      } else {
        next.selected.push(label);
      }
      return next;
    }
    if (next.selected.length === 1 && next.selected[0] === label) {
      next.selected = [];
      return next;
    }
    next.selected = [label];
    next.custom = '';
    return next;
  }

  /**
   * Typing an answer of your own: a non-empty custom answer clears a
   * single-choice pick (`QuestionCard.swift` / `QuestionCard.kt`).
   */
  withCustom(text: string, multiSelect: boolean): QuestionAnswer {
    const next = this.copy();
    next.custom = text;
    if (text.length > 0 && !multiSelect) {
      next.selected = [];
    }
    return next;
  }
}

/** The in-progress answers for one pending question card (per requestId). */
export class QuestionDraft {
  requestId: string = '';
  answers: QuestionAnswer[] = [];

  static empty(requestId: string, count: number): QuestionDraft {
    const draft = new QuestionDraft();
    draft.requestId = requestId;
    const answers: QuestionAnswer[] = [];
    for (let i = 0; i < count; i++) {
      answers.push(new QuestionAnswer());
    }
    draft.answers = answers;
    return draft;
  }
}
