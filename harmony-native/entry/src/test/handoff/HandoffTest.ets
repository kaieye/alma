import { describe, it, expect } from '@ohos/hypium';
import { UserQuestion, UserQuestionOption, PendingQuestion, QuestionAnswer, QuestionDraft } from '../../main/ets/core/networking/HandoffQuestions';
import { PendingApproval } from '../../main/ets/core/networking/HandoffApprovals';
import { HandoffFrame, HandoffEvent, HandoffEventKind, HandoffSocket } from '../../main/ets/core/networking/HandoffSocket';
import { HostTransport, SocketLike } from '../../main/ets/core/networking/HostTransport';
import { TunnelHttpResponse } from '../../main/ets/core/relay/RelayClient';

/**
 * AskUserQuestion / tool approval handoff: the wire parsing (`PendingQuestion`,
 * `PendingApproval`), the answer shape and the socket's frame handling.
 *
 * References: `ios-native/Alma/Networking/HandoffQuestions.swift`,
 * `HandoffApprovals.swift`; `android-native/.../networking/HandoffQuestions.kt`,
 * `HandoffApprovals.kt`.
 */

function parseQuestion(text: string): PendingQuestion | undefined {
  const obj = JSON.parse(text) as Record<string, Object>;
  return PendingQuestion.from(obj);
}

function parseApproval(text: string): PendingApproval | undefined {
  const obj = JSON.parse(text) as Record<string, Object>;
  return PendingApproval.from(obj);
}

/** A fake transport whose socket can be driven by the test. */
class FakeSocket implements SocketLike {
  readonly id: string = 'fake';
  closed: boolean = false;
  onopen: (() => void) | undefined = undefined;
  onmessage: ((data: string | ArrayBuffer) => void) | undefined = undefined;
  onclose: ((code: number, reason: string) => void) | undefined = undefined;
  onerror: ((message: string) => void) | undefined = undefined;

  state(): number {
    return this.closed ? 3 : 1;
  }

  send(data: string | ArrayBuffer): void {
  }

  close(code: number, reason: string): void {
    this.closed = true;
  }

  open(): void {
    this.onopen?.();
  }

  receive(text: string): void {
    this.onmessage?.(text);
  }

  drop(): void {
    this.onclose?.(1006, 'dropped');
  }
}

class FakeTransport implements HostTransport {
  sockets: FakeSocket[] = [];
  paths: string[] = [];

  getState(): string {
    return 'ready';
  }

  connect(): Promise<void> {
    return Promise.resolve();
  }

  ready(): Promise<void> {
    return Promise.resolve();
  }

  resumeAfterForeground(awayMs: number): Promise<boolean> {
    return Promise.resolve(true);
  }

  close(): void {
  }

  fetch(method: string, path: string, headers: Map<string, string>, body?: Uint8Array): Promise<TunnelHttpResponse> {
    return Promise.resolve(new TunnelHttpResponse());
  }

  openWebSocket(path: string): SocketLike {
    this.paths.push(path);
    const socket = new FakeSocket();
    this.sockets.push(socket);
    return socket;
  }
}

export default function handoffTest() {
  describe('HandoffQuestions parsing', () => {
    it('reads a pending question with its options and metadata', 0, () => {
      const q = parseQuestion('{"requestId":"req-1","threadId":"t1","source":"ask","metadata":{"toolCallId":"call-9"},'
        + '"questions":[{"header":"Language","question":"Which?","multiSelect":true,"allowCustomAnswer":false,"isSecret":true,'
        + '"options":[{"label":"Swift","description":"Apple"},{"label":""},{"label":"Kotlin"}]},{"question":"Why?"}]}');
      expect(q !== undefined).assertTrue();
      expect(q?.requestId).assertEqual('req-1');
      expect(q?.id()).assertEqual('req-1');
      expect(q?.threadId).assertEqual('t1');
      expect(q?.toolCallId).assertEqual('call-9');
      expect(q?.source).assertEqual('ask');
      expect(q?.questions.length).assertEqual(2);
      const first: UserQuestion | undefined = q?.questions[0];
      expect(first?.id).assertEqual(0);
      expect(first?.header).assertEqual('Language');
      expect(first?.question).assertEqual('Which?');
      expect(first?.multiSelect).assertTrue();
      expect(first?.allowCustomAnswer).assertFalse();
      expect(first?.isSecret).assertTrue();
      // An empty label is dropped, as both clients do.
      expect(first?.options.length).assertEqual(2);
      expect(first?.options[0].label).assertEqual('Swift');
      expect(first?.options[0].description).assertEqual('Apple');
      expect(first?.options[1].label).assertEqual('Kotlin');
      expect(first?.options[1].description === undefined).assertTrue();
      // Defaults: id is the array index, allowCustomAnswer defaults true.
      const second: UserQuestion | undefined = q?.questions[1];
      expect(second?.id).assertEqual(1);
      expect(second?.allowCustomAnswer).assertTrue();
      expect(second?.multiSelect).assertFalse();
    });

    it('rejects a request without requestId and tolerates missing fields', 0, () => {
      expect(parseQuestion('{"questions":[]}') === undefined).assertTrue();
      expect(parseQuestion('{}') === undefined).assertTrue();
      const q = parseQuestion('{"requestId":"req-2"}');
      expect(q?.threadId === undefined).assertTrue();
      expect(q?.toolCallId === undefined).assertTrue();
      expect(q?.source).assertEqual('');
      expect(q?.questions.length).assertEqual(0);
    });
  });

  describe('PendingApproval parsing', () => {
    it('reads the command, description, danger and message fields', 0, () => {
      const a = parseApproval('{"requestId":"ap-1","threadId":"t1","type":"danger","title":"Allow Bash Command?",'
        + '"metadata":{"toolCallId":"call-1","command":"rm -rf build","description":"deletes the build dir"}}');
      expect(a !== undefined).assertTrue();
      expect(a?.requestId).assertEqual('ap-1');
      expect(a?.id()).assertEqual('ap-1');
      expect(a?.threadId).assertEqual('t1');
      expect(a?.toolCallId).assertEqual('call-1');
      expect(a?.title).assertEqual('Allow Bash Command?');
      expect(a?.command).assertEqual('rm -rf build');
      expect(a?.description).assertEqual('deletes the build dir');
      expect(a?.danger).assertTrue();
      expect(a?.asked()).assertEqual('rm -rf build');
    });

    it('falls back to the server message when there is no command or description', 0, () => {
      const a = parseApproval('{"requestId":"ap-2","title":"Run script?","message":"Run ./deploy.sh?"}');
      expect(a !== undefined).assertTrue();
      expect(a?.threadId === undefined).assertTrue();
      expect(a?.danger).assertFalse();
      expect(a?.command === undefined).assertTrue();
      expect(a?.asked()).assertEqual('Run ./deploy.sh?');
      expect(a?.shownTitle()).assertEqual('Run script?');
    });

    it('rejects a request without requestId and defaults the title', 0, () => {
      expect(parseApproval('{"title":"x"}') === undefined).assertTrue();
      const a = parseApproval('{"requestId":"ap-3"}');
      expect(a?.shownTitle()).assertEqual('Allow Bash Command?');
      expect(a?.asked() === undefined).assertTrue();
    });
  });

  describe('QuestionAnswer', () => {
    it('toggles a single-select answer and clears it on a second tap', 0, () => {
      let a = new QuestionAnswer();
      a = a.toggle('Swift', false);
      expect(a.selected.join(',')).assertEqual('Swift');
      expect(a.isAnswered()).assertTrue();
      a = a.toggle('Swift', false);
      expect(a.selected.length).assertEqual(0);
      expect(a.isAnswered()).assertFalse();
    });

    it('toggles labels in multi-select and clears a pick when typing a custom answer', 0, () => {
      let a = new QuestionAnswer();
      a = a.toggle('A', true).toggle('B', true);
      expect(a.selected.join(',')).assertEqual('A,B');
      a = a.toggle('A', true);
      expect(a.selected.join(',')).assertEqual('B');
      // Single-select: typing something else clears the picked option.
      let b = new QuestionAnswer().toggle('C', false);
      b = b.withCustom('  my own  ', false);
      expect(b.selected.length).assertEqual(0);
      expect(b.custom).assertEqual('  my own  ');
      expect(b.isAnswered()).assertTrue();
    });

    it('serialises the wire shape with custom only when non-blank', 0, () => {
      const a = new QuestionAnswer();
      a.selected = ['Swift'];
      a.custom = '   ';
      const json = a.toJson();
      expect((json['selected'] as string[]).join(',')).assertEqual('Swift');
      expect(json['custom'] === undefined).assertTrue();
      a.custom = '  custom ';
      expect(a.toJson()['custom']).assertEqual('custom');
    });

    it('builds a draft with one empty answer per question', 0, () => {
      const draft = QuestionDraft.empty('req-1', 2);
      expect(draft.requestId).assertEqual('req-1');
      expect(draft.answers.length).assertEqual(2);
      expect(draft.answers[0].isAnswered()).assertFalse();
    });
  });

  describe('HandoffFrame', () => {
    it('parses show and resolved frames', 0, () => {
      const show = HandoffFrame.parse('{"type":"show","request":{"requestId":"r1"}}');
      expect(show !== undefined).assertTrue();
      expect(show?.kind === HandoffEventKind.Show).assertTrue();
      expect(show?.request?.['requestId']).assertEqual('r1');
      const resolved = HandoffFrame.parse('{"type":"resolved","decision":{"requestId":"r1","action":"allow_once"}}');
      expect(resolved !== undefined).assertTrue();
      expect(resolved?.kind === HandoffEventKind.Resolved).assertTrue();
      expect(resolved?.requestId).assertEqual('r1');
    });

    it('ignores malformed, unknown and incomplete frames', 0, () => {
      expect(HandoffFrame.parse('not json') === undefined).assertTrue();
      expect(HandoffFrame.parse('{"type":"other"}') === undefined).assertTrue();
      expect(HandoffFrame.parse('{"type":"show"}') === undefined).assertTrue();
      expect(HandoffFrame.parse('{"type":"resolved"}') === undefined).assertTrue();
      expect(HandoffFrame.parse('{"type":"resolved","decision":{"requestId":3}}') === undefined).assertTrue();
      expect(HandoffFrame.parse('[]') === undefined).assertTrue();
    });
  });

  describe('HandoffSocket', () => {
    it('dials its path, publishes Connected then Show/Resolved, and filters Resolved by id', 0, () => {
      const transport = new FakeTransport();
      const socket = new HandoffSocket(transport, '/ws/handoff/user-questions');
      const events: HandoffEvent[] = [];
      const off = socket.onEvent((e: HandoffEvent) => {
        events.push(e);
      });
      socket.start();
      expect(transport.paths.length).assertEqual(1);
      expect(transport.paths[0]).assertEqual('/ws/handoff/user-questions');
      const fake = transport.sockets[0];
      fake.open();
      fake.receive('{"type":"show","request":{"requestId":"r1","threadId":"t1"}}');
      fake.receive('{"type":"show","request":{"requestId":"r2"}}');
      fake.receive('not json');
      fake.receive('{"type":"resolved","decision":{"requestId":"r1"}}');
      expect(events.length).assertEqual(4);
      expect(events[0].kind === HandoffEventKind.Connected).assertTrue();
      expect(events[1].kind === HandoffEventKind.Show).assertTrue();
      expect(events[1].request?.['requestId']).assertEqual('r1');
      expect(events[2].request?.['requestId']).assertEqual('r2');
      expect(events[3].kind === HandoffEventKind.Resolved).assertTrue();
      expect(events[3].requestId).assertEqual('r1');
      // Unsubscribed: nothing more is delivered.
      off();
      fake.receive('{"type":"resolved","decision":{"requestId":"r2"}}');
      expect(events.length).assertEqual(4);
      socket.stop();
    });

    it('delivers frames fed via deliver and goes quiet after stop', 0, () => {
      const transport = new FakeTransport();
      const socket = new HandoffSocket(transport, '/ws/handoff/tool-approvals');
      const kinds: string[] = [];
      socket.onEvent((e: HandoffEvent) => {
        kinds.push(e.kind === HandoffEventKind.Connected ? 'connected'
          : (e.kind === HandoffEventKind.Show ? 'show' : 'resolved'));
      });
      socket.start();
      const first = transport.sockets[0];
      first.open();
      socket.deliver('{"type":"show","request":{"requestId":"a1"}}');
      expect(kinds.join(',')).assertEqual('connected,show');
      // Dropping the socket schedules a redial; stop() cancels it.
      first.drop();
      socket.stop();
      socket.deliver('{"type":"show","request":{"requestId":"a2"}}');
      expect(kinds.join(',')).assertEqual('connected,show');
    });
  });
}
