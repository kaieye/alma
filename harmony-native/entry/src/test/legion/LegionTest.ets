import { describe, it, expect } from '@ohos/hypium';
import {
  LegionAsk,
  LegionCell,
  LegionMember,
  LegionOp,
  LegionRegion,
  LegionSquad,
  LegionStage,
  LegionSummary,
  LegionView,
  legionAsker,
  legionCallsign,
  legionMoney,
  legionOpenOf,
  legionOptionLabel,
  legionSpend,
  legionStageLabel,
  legionStateLabel,
  legionSummary
} from '../../main/ets/core/legion/LegionModels';
import { LegionClient } from '../../main/ets/core/networking/LegionClient';
import { HostTransport, SocketLike } from '../../main/ets/core/networking/HostTransport';
import { TunnelHttpResponse } from '../../main/ets/core/relay/RelayClient';
import { Wire } from '../../main/ets/core/herdr/HerdrModels';
import { Utf8 } from '../../main/ets/core/markdown/Utf8';

function obj(text: string): Record<string, Object> {
  return Wire.parseObject(text) as Record<string, Object>;
}

class LegionTestTransport implements HostTransport {
  path: string = '';
  method: string = '';
  body: string = '';
  response: TunnelHttpResponse = new TunnelHttpResponse();

  getState(): string { return 'ready'; }
  connect(): Promise<void> { return Promise.resolve(); }
  ready(): Promise<void> { return Promise.resolve(); }
  resumeAfterForeground(awayMs: number): Promise<boolean> { return Promise.resolve(true); }
  close(): void {}

  fetch(method: string, path: string, headers: Map<string, string>, body?: Uint8Array): Promise<TunnelHttpResponse> {
    this.path = path;
    this.method = method;
    this.body = body === undefined ? '' : Utf8.decode(body);
    return Promise.resolve(this.response);
  }

  openWebSocket(path: string): SocketLike {
    throw new Error('Legion uses HTTP.');
  }

  answer(status: number, text: string): void {
    this.response.status = status;
    this.response.body = Utf8.encode(text);
  }
}

const OP_VIEW = '{"op":{"id":"op-9","task":"Ship the export","lead":"alma:cmd","state":"active","phase":"briefing","paused":false,"round":0,"rounds":[{"title":"Foundation","tasks":[{"callsign":"bravo","what":"Move the ledger","area":"core","est":25}]}],"members":[{"callsign":"alpha","unitId":"u1","role":"cmd","agent":"alma","ref":"alma:cmd","state":"working","cost":1.25},{"callsign":"bravo","unitId":"u2","role":"eng","agent":"codex","model":"gpt-5","state":"needs_you","cost":0.5}],"asks":[{"id":"ask-1","from":"bravo","text":"Pick a path","options":["keep","rework"],"at":100,"auto":true,"kind":""}],"board":{"regions":[{"dir":"core","kind":"go","cells":[{"q":0,"r":0},{"q":1,"r":0}],"scouted":true,"owner":"bravo","state":"active","progress":0.5}]},"cost":1.75},"squad":{"id":"sq-1","name":"Platform","formation":"pincer","orders":{"budget":5}},"progress":{"bravo":0.5,"alpha":1.4}}';

export default function legionTest() {
  describe('Legion models', () => {
    it('parses squads, slots, callsigns, ranks and the active battle', 0, () => {
      const squads = LegionSquad.list(obj('{"squads":[{"id":"sq-1","name":"Platform","cwd":"/work/alma","formation":"pincer","slots":[{"role":"eng","unit":{"id":"u1","callsign":"Bravo","role":"eng","agent":"codex","rank":2,"rankName":"Sergeant"}},{"unit":{"id":"u2","callsign":"Alpha","role":"rev","agent":"claude","rank":5,"rankName":"Captain"}}],"activeOp":{"id":"op-9","state":"active","lead":"alma:cmd","paused":true,"members":[{"callsign":"Bravo","state":"needs_you"},{"callsign":"Alpha","state":"working"}],"asks":[{"id":"ask-1","from":"Bravo","text":"Pick a path","options":["keep","rework"]}]},"lastOp":{"task":"Old task"}}]}'));
      expect(squads.length).assertEqual(1);
      const squad = squads[0];
      expect(squad.folder()).assertEqual('alma');
      expect(squad.opId).assertEqual('op-9');
      expect(squad.activeLead).assertEqual('alma:cmd');
      expect(squad.lastTask).assertEqual('Old task');
      expect(squad.paused).assertTrue();
      expect(squad.members.length).assertEqual(2);
      expect(squad.members[0].callsign).assertEqual('Alpha');
      expect(squad.members[0].rankName).assertEqual('Captain');
      expect(squad.members[0].state).assertEqual('working');
      expect(squad.members[1].state).assertEqual('needs_you');
      expect(squad.asks[0].open()).assertTrue();
    });

    it('orders members by rank, then callsign for ties', 0, () => {
      const senior = LegionMember.from(obj('{"unit":{"id":"u2","callsign":"Zulu","rank":3,"rankName":"Second Lieutenant"}}'));
      const junior = LegionMember.from(obj('{"unit":{"id":"u1","callsign":"Alpha","rank":1,"rankName":"Corporal"}}'));
      const sameRank = LegionMember.from(obj('{"unit":{"id":"u3","callsign":"Bravo","rank":3,"rankName":"Second Lieutenant"}}'));
      expect(senior !== undefined && junior !== undefined && sameRank !== undefined).assertTrue();
      if (senior !== undefined && junior !== undefined && sameRank !== undefined) {
        const sorted = [junior, senior, sameRank].sort(LegionMember.compare);
        expect(sorted[0].callsign).assertEqual('Bravo');
        expect(sorted[1].callsign).assertEqual('Zulu');
        expect(sorted[2].callsign).assertEqual('Alpha');
      }
    });

    it('treats answeredAt as the only closed-ask marker', 0, () => {
      const open = LegionAsk.from(obj('{"id":"a1","from":"Alpha","text":"Proceed?","options":["yes","no"]}'));
      const closed = LegionAsk.from(obj('{"id":"a2","answer":"yes","answeredAt":1730000000000}'));
      expect(open?.open()).assertTrue();
      expect(closed?.open()).assertFalse();
      expect(open?.options.length).assertEqual(2);
      expect(open?.inWords()).assertTrue();
      const auto = LegionAsk.from(obj('{"id":"a3","auto":true}'));
      expect(auto?.inWords()).assertFalse();
      const stall = LegionAsk.from(obj('{"id":"a4","kind":"stall","auto":true}'));
      expect(stall?.inWords()).assertFalse();
    });

    it('shows an explicit empty state rather than inventing squads', 0, () => {
      expect(LegionSquad.list(obj('{"squads":[]}')).length).assertEqual(0);
      expect(LegionSquad.list(obj('{"squads":[{"name":"missing id"},7]}')).length).assertEqual(0);
    });

    it('drops malformed slots and defaults idle member state', 0, () => {
      const squad = LegionSquad.from(obj('{"id":"sq-2","slots":[7,{"unit":{"callsign":"  ","id":"u0"}},{"unit":{"id":"u1","callsign":"Scout","role":"sco","rankName":"Recruit"}}]}'));
      expect(squad?.members.length).assertEqual(1);
      expect(squad?.members[0].state).assertEqual('idle');
      expect(squad?.members[0].role).assertEqual('sco');
    });

    it('labels battle states without changing the wire values', 0, () => {
      expect(legionStateLabel('needs_you')).assertEqual('Needs you');
      expect(legionStateLabel('pending')).assertEqual('Pending');
      expect(legionStateLabel('working')).assertEqual('Working');
    });

    it('parses an operation view, board regions, progress and summary', 0, () => {
      const view = LegionView.from(obj(OP_VIEW));
      expect(view !== undefined).assertTrue();
      if (view === undefined) {
        return;
      }
      expect(view.op.id).assertEqual('op-9');
      expect(view.op.lead).assertEqual('alma:cmd');
      expect(view.op.phase).assertEqual('briefing');
      expect(view.briefing()).assertTrue();
      expect(view.awaitsGo()).assertTrue();
      expect(view.op.rounds[0].title).assertEqual('Foundation');
      expect(view.op.rounds[0].tasks[0].callsign).assertEqual('bravo');
      expect(view.op.rounds[0].tasks[0].what).assertEqual('Move the ledger');
      expect(view.op.members.length).assertEqual(2);
      expect(view.op.members[0].ref).assertEqual('alma:cmd');
      expect(view.op.members[1].cost).assertEqual(0.5);
      expect(view.op.regions.length).assertEqual(1);
      const region = view.op.regions[0];
      expect(region.dir).assertEqual('core');
      expect(region.cells.length).assertEqual(2);
      expect(region.progress).assertEqual(0.5);
      expect(view.progressOf('bravo')).assertEqual(0.5);
      // Clamped to 0..1 and 0 when unknown.
      expect(view.progressOf('alpha')).assertEqual(1);
      expect(view.progressOf('nobody')).assertEqual(0);
      expect(view.squad.id).assertEqual('sq-1');
      expect(view.squad.budget).assertEqual(5);
      expect(view.needsYou()).assertEqual(1);
      expect(view.working()).assertEqual(1);
      expect(view.openAsks().length).assertEqual(1);

      const summary = legionSummary(view);
      expect(summary.stage).assertEqual(LegionStage.ToConfirm);
      expect(legionStageLabel(summary)).assertEqual('To confirm');
      expect(summary.name).assertEqual('Platform');
      expect(summary.round).assertEqual(1);
      expect(summary.cost).assertEqual(1.75);
      expect(summary.budget).assertEqual(5);
      expect(legionSpend(summary)).assertEqual('$1.75 / $5');
    });

    it('stages a briefing, a paused squad and a running round', 0, () => {
      const base = obj(OP_VIEW);
      const op = Wire.obj(base, 'op') as Record<string, Object>;
      op['rounds'] = [];
      const briefing = LegionView.from(base);
      const s1: LegionSummary | undefined = briefing !== undefined ? legionSummary(briefing) : undefined;
      expect(s1?.stage).assertEqual(LegionStage.Briefing);
      expect(s1 !== undefined ? legionStageLabel(s1) : '').assertEqual('Briefing');

      op['paused'] = true;
      const paused = LegionView.from(base);
      const s2 = paused !== undefined ? legionSummary(paused) : undefined;
      expect(s2?.stage).assertEqual(LegionStage.Paused);
      expect(s2 !== undefined ? legionStageLabel(s2) : '').assertEqual('Paused');

      op['paused'] = false;
      op['phase'] = 'battle';
      op['round'] = 2;
      const round = LegionView.from(base);
      const s3 = round !== undefined ? legionSummary(round) : undefined;
      expect(s3?.stage).assertEqual(LegionStage.Round);
      expect(s3?.round).assertEqual(2);
      expect(s3 !== undefined ? legionStageLabel(s3) : '').assertEqual('Round 2');

      expect(LegionView.from(undefined) === undefined).assertTrue();
      expect(LegionView.from(obj('{"squad":{"name":"no op"}}')) === undefined).assertTrue();
    });

    it('formats money, callsigns, options and opens Lead refs', 0, () => {
      expect(legionMoney(1.75)).assertEqual('$1.75');
      expect(legionMoney(4.2, true)).assertEqual('$4.20');
      expect(legionMoney(5, true)).assertEqual('$5');
      expect(legionMoney(100.5, true)).assertEqual('$100.50');
      expect(legionCallsign('iron-wolf')).assertEqual('Iron-Wolf');
      expect(legionCallsign('alpha')).assertEqual('Alpha');

      const budgetAsk = LegionAsk.from(obj('{"id":"a1","kind":"budget"}'));
      expect(budgetAsk !== undefined && legionOptionLabel(budgetAsk, 'raise') === 'Raise budget').assertTrue();
      const reworkAsk = LegionAsk.from(obj('{"id":"a2","kind":"rework"}'));
      expect(reworkAsk !== undefined && legionOptionLabel(reworkAsk, 'withdraw') === 'Withdraw').assertTrue();
      expect(reworkAsk !== undefined && legionOptionLabel(reworkAsk, 'other') === 'other').assertTrue();

      const alma = legionOpenOf('alma:t1');
      expect(alma?.threadId).assertEqual('t1');
      const herdr = legionOpenOf('herdr:p1');
      expect(herdr?.pane).assertEqual('p1');
      const remote = legionOpenOf('herdr:ab12cd34ef56/p7');
      expect(remote?.computerId).assertEqual('ab12cd34ef56');
      expect(remote?.pane).assertEqual('p7');
      expect(legionOpenOf('nonsense') === undefined).assertTrue();
      expect(legionOpenOf('alma:') === undefined).assertTrue();

      const council = LegionOp.from(obj('{"id":"op-1","members":[{"callsign":"alpha","state":"working"}]}'));
      const ask = LegionAsk.from(obj('{"id":"a1","from":"alpha"}'));
      if (council !== undefined && ask !== undefined) {
        const view = new LegionView();
        view.op = council;
        expect(legionAsker(view, ask)).assertEqual('Alpha');
        const fromCmd = LegionAsk.from(obj('{"id":"a2","from":"command"}'));
        expect(fromCmd !== undefined && legionAsker(view, fromCmd) === 'Commander').assertTrue();
      }
    });

    it('keeps only valid board cells and regions', 0, () => {
      expect(LegionCell.from(obj('{"q":1,"r":-2}'))?.q).assertEqual(1);
      expect(LegionCell.from(obj('{"q":1}')) === undefined).assertTrue();
      expect(LegionRegion.from(obj('{"kind":"go"}')) === undefined).assertTrue();
      const region = LegionRegion.from(obj('{"dir":"core","cells":[{"q":0,"r":0},{"q":"bad","r":1}],"progress":2.5,"state":"bogus"}'));
      expect(region?.cells.length).assertEqual(1);
      expect(region?.progress).assertEqual(1);
      expect(region?.state).assertEqual('bogus');
    });
  });

  describe('Legion client routes', () => {
    it('reads an operation and treats a 404 as no operation', 0, async () => {
      const transport = new LegionTestTransport();
      const client = new LegionClient(transport);
      transport.answer(200, OP_VIEW);
      const view = await client.op('alma:cmd');
      expect(transport.method).assertEqual('GET');
      expect(transport.path).assertEqual('/api/legion/op?ref=alma%3Acmd');
      expect(view?.op.id).assertEqual('op-9');

      transport.answer(404, '{"error":"no operation here"}');
      expect((await client.op('alma:none')) === undefined).assertTrue();

      transport.answer(200, OP_VIEW);
      await client.opById('op-9');
      expect(transport.path).assertEqual('/api/legion/op?op=op-9');
    });

    it('lists active operations and squads', 0, async () => {
      const transport = new LegionTestTransport();
      const client = new LegionClient(transport);
      transport.answer(200, `{"ops":[${OP_VIEW}]}`);
      const active = await client.active();
      expect(transport.path).assertEqual('/api/legion/active');
      expect(active.length).assertEqual(1);
      expect(active[0].op.id).assertEqual('op-9');

      transport.answer(200, '{"squads":[{"id":"sq-1","name":"Platform","slots":[]}]}');
      const squads = await client.squads();
      expect(transport.path).assertEqual('/api/legion/squads');
      expect(squads.length).assertEqual(1);
    });

    it('posts answer, dismiss, pause and confirm with their documented bodies', 0, async () => {
      const transport = new LegionTestTransport();
      const client = new LegionClient(transport);
      transport.answer(200, OP_VIEW);
      const answered = await client.answer('op-9', 'ask-1', 'keep');
      expect(transport.method).assertEqual('POST');
      expect(transport.path).assertEqual('/api/legion/answer');
      expect(transport.body).assertEqual('{"op":"op-9","ask":"ask-1","answer":"keep"}');
      expect(answered?.op.id).assertEqual('op-9');

      await client.closeAsk('op-9', 'ask-1');
      expect(transport.body).assertEqual('{"op":"op-9","ask":"ask-1","dismiss":true}');

      await client.pause('op-9', true);
      expect(transport.path).assertEqual('/api/legion/pause');
      expect(transport.body).assertEqual('{"op":"op-9","paused":true}');

      await client.confirm('op-9');
      expect(transport.path).assertEqual('/api/legion/confirm');
      expect(transport.body).assertEqual('{"op":"op-9"}');
    });

    it('deploys a squad and reports the commander and operation id', 0, async () => {
      const transport = new LegionTestTransport();
      const client = new LegionClient(transport);
      transport.answer(201, '{"op":{"id":"op-10","state":"active"},"lead":"alma:cmd","threadId":"cmd"}');
      const result = await client.deploy('sq-1', 'Ship the export');
      expect(transport.method).assertEqual('POST');
      expect(transport.path).assertEqual('/api/legion/deploy');
      expect(transport.body).assertEqual('{"squad":"sq-1","task":"Ship the export"}');
      expect(result.opId).assertEqual('op-10');
      expect(result.lead).assertEqual('alma:cmd');
    });

    it('surfaces host errors with their message', 0, async () => {
      const transport = new LegionTestTransport();
      const client = new LegionClient(transport);
      transport.answer(409, '{"error":"Platform is already in operation op-9; debrief or end it first"}');
      let message = '';
      try {
        await client.deploy('sq-1', 'again');
      } catch (error) {
        message = (error as Error).message;
      }
      expect(message).assertEqual('Platform is already in operation op-9; debrief or end it first');
      transport.answer(500, '');
      let fallback = '';
      try {
        await client.confirm('op-9');
      } catch (error) {
        fallback = (error as Error).message;
      }
      expect(fallback).assertEqual('The computer answered with HTTP 500.');
    });
  });
}
