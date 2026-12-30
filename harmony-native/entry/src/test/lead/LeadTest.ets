import { describe, it, expect } from '@ohos/hypium';
import {
  LeadAgentOption,
  LeadAnswer,
  LeadChild,
  LeadHandoffTarget,
  LeadInfo,
  LeadLinks,
  LeadAsk,
  LeadTargets,
  LeadThreadSort,
  leadAgo,
  leadAgentLabel,
  leadMeta,
  leadSortChildren,
  leadSortOf,
  leadStateLabel,
  leadTakesFolder
} from '../../main/ets/core/lead/LeadModels';
import { LeadClient } from '../../main/ets/core/networking/LeadClient';
import { HostTransport, SocketLike } from '../../main/ets/core/networking/HostTransport';
import { TunnelHttpResponse } from '../../main/ets/core/relay/RelayClient';
import { Wire } from '../../main/ets/core/herdr/HerdrModels';
import { Utf8 } from '../../main/ets/core/markdown/Utf8';

function obj(text: string): Record<string, Object> {
  return Wire.parseObject(text) as Record<string, Object>;
}

class LeadTestTransport implements HostTransport {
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
    throw new Error('Lead uses HTTP.');
  }

  answer(status: number, text: string): void {
    this.response.status = status;
    this.response.body = Utf8.encode(text);
  }
}

export default function leadTest() {
  describe('Lead models', () => {
    it('parses all leads, counts and Alma thread references', 0, () => {
      const leads = LeadInfo.all(obj('{"leads":[{"ref":"alma:t1","title":"Harmony","goal":"Port the panel","active":true,"open":{"threadId":"t1"},"counts":{"total":4,"working":2,"needs_you":1,"done":1}},{"title":"no ref"}]}'));
      expect(leads.length).assertEqual(1);
      expect(leads[0].open.threadId).assertEqual('t1');
      expect(leads[0].goal).assertEqual('Port the panel');
      expect(leads[0].working).assertEqual(2);
      expect(leads[0].needsYou).assertEqual(1);
    });

    it('parses child thread references and sorts needs-you first', 0, () => {
      const links = LeadLinks.from(obj('{"etag":"v2","lead":{"ref":"alma:lead-1","title":"Port","active":true},"children":[{"ref":"alma:done","n":1,"title":"Done","state":"done","open":{"threadId":"done"}},{"ref":"alma:ask","n":2,"title":"Question","state":"needs_you","open":{"threadId":"ask"},"ask":{"id":"q1","source":"question","questions":[{"question":"Which?","custom":true,"options":[{"label":"A"}]}]}}]}'));
      expect(links.children.length).assertEqual(2);
      expect(links.children[0].ref).assertEqual('alma:ask');
      expect(links.children[0].open.threadId).assertEqual('ask');
      expect(links.children[1].status()).assertEqual('done');
    });

    it('parses a multi-question ask and translates approval option kinds', 0, () => {
      const ask = LeadAsk.from(obj('{"id":"ask-1","source":"approval","title":"Run command?","detail":"This changes files","code":"pnpm test","danger":true,"questions":[{"header":"Permission","question":"Allow?","multi":false,"custom":false,"options":[{"label":"Once","kind":"allow_once"},{"label":"Always","kind":"allow_always"},{"label":"No","kind":"deny"}]},{"question":"Reason?","custom":true,"options":[]}]}'));
      expect(ask !== undefined).assertTrue();
      expect(ask?.danger).assertTrue();
      expect(ask?.questions.length).assertEqual(2);
      expect(ask?.questions[0].options[0].label).assertEqual('Allow once');
      expect(ask?.questions[1].custom).assertTrue();
    });

    it('rejects malformed asks without an id or usable question', 0, () => {
      expect(LeadAsk.from(obj('{"questions":[{"question":"Pick","options":[{"label":"A"}]}]}')) === undefined).assertTrue();
      expect(LeadAsk.from(obj('{"id":"bad","questions":[{"question":"Pick","options":[{}]}]}')) === undefined).assertTrue();
      expect(LeadAsk.from(obj('{"id":"bad","questions":"not an array"}')) === undefined).assertTrue();
    });

    it('only exposes a pending ask while the child needs the user', 0, () => {
      const waiting = LeadChild.from(obj('{"ref":"alma:t2","state":"needs_you","ask":{"id":"ask","questions":[{"question":"Choose","options":[{"label":"A"}]}]}}'));
      const working = LeadChild.from(obj('{"ref":"alma:t3","state":"working","ask":{"id":"old","questions":[{"question":"Choose","options":[{"label":"A"}]}]}}'));
      expect(waiting.ask?.id).assertEqual('ask');
      expect(working.ask === undefined).assertTrue();
    });

    it('uses a pull request phase only after the thread stops', 0, () => {
      const review = LeadChild.from(obj('{"ref":"herdr:p1","state":"done","phase":"review"}'));
      const active = LeadChild.from(obj('{"ref":"herdr:p2","state":"working","phase":"settled"}'));
      const failed = LeadChild.from(obj('{"ref":"herdr:p3","state":"idle","phase":"ci_failed"}'));
      expect(review.status()).assertEqual('review');
      expect(active.status()).assertEqual('working');
      expect(failed.status()).assertEqual('ci_failed');
      expect(failed.rank()).assertEqual(0);
    });

    it('builds answer rows with 1-based options and custom text', 0, () => {
      const answer = new LeadAnswer().toggle(2, true);
      const next = answer.toggle(1, true);
      next.text = 'because';
      expect(next.selected.length).assertEqual(2);
      expect(next.body()['text']).assertEqual('because');
      const single = next.toggle(3, false);
      expect(single.selected.length).assertEqual(1);
      expect(single.selected[0]).assertEqual(3);
      expect(single.text).assertEqual('');
    });

    it('labels waiting and missing states in user-facing words', 0, () => {
      expect(leadStateLabel('needs_you')).assertEqual('Needs you');
      expect(leadStateLabel('missing')).assertEqual('Gone');
      expect(leadStateLabel('working')).assertEqual('Working');
    });

    it('reads ledBy, handoff links and replaces one child row', 0, () => {
      const links = LeadLinks.from(obj('{"etag":"v3","ref":"alma:t1","lead":{"ref":"alma:t1","title":"Port","active":true,"goal":"Ship"},"children":[{"ref":"alma:a","n":1,"title":"A","state":"done","updatedAt":1000,"archived":false},{"ref":"alma:b","n":2,"title":"B","state":"working","updatedAt":2000,"archived":true}],"ledBy":{"ref":"alma:t0","title":"Parent","active":true},"handoffFrom":{"ref":"alma:src","agent":"claude","kind":"alma","title":"Source","at":50,"open":{"threadId":"src"}},"handoffTo":[{"ref":"alma:dst","agent":"codex","kind":"alma","title":"Next","at":70,"open":{"threadId":"dst"}},{"ref":"herdr:p9","agent":"claude","kind":"herdr","title":"Pane","at":90,"open":{"pane":"p9"}}]}'));
      expect(links.ref).assertEqual('alma:t1');
      expect(links.ledBy?.ref).assertEqual('alma:t0');
      expect(links.handoffFrom?.title).assertEqual('Source');
      expect(links.handoffTo.length).assertEqual(2);
      expect(links.handoffTo[1].open.pane).assertEqual('p9');
      expect(links.latestHandoff()?.ref).assertEqual('herdr:p9');
      expect(links.shown().length).assertEqual(1);
      expect(links.archived().length).assertEqual(1);
      expect(links.needsYou()).assertEqual(0);
      expect(links.working()).assertEqual(0);

      const updated = LeadChild.from(obj('{"ref":"alma:b","n":2,"title":"B2","state":"working","archived":false,"updatedAt":3000}'));
      const next = links.with(updated);
      expect(next.children.length).assertEqual(2);
      // Children stay in rank order: working (b) first, done (a) second.
      expect(next.children[0].title).assertEqual('B2');
      expect(next.children[1].title).assertEqual('A');
      expect(next.shown().length).assertEqual(2);
      expect(next.shown().every((x: LeadChild) => x.ref !== 'alma:gone')).assertTrue();
    });

    it('counts ci_failed children as needing the person', 0, () => {
      const links = LeadLinks.from(obj('{"children":[{"ref":"alma:a","state":"idle","phase":"ci_failed","updatedAt":10},{"ref":"alma:b","state":"needs_you","updatedAt":20}]}'));
      expect(links.needsYou()).assertEqual(2);
      expect(links.children[0].needsUser()).assertTrue();
      expect(links.children[0].ciFailed()).assertTrue();
    });

    it('orders threads by running, newest, oldest and recent', 0, () => {
      const a = LeadChild.from(obj('{"ref":"alma:a","n":1,"state":"done","updatedAt":300}'));
      const b = LeadChild.from(obj('{"ref":"alma:b","n":2,"state":"working","updatedAt":100}'));
      const c = LeadChild.from(obj('{"ref":"alma:c","n":3,"state":"needs_you","updatedAt":200}'));
      const d = LeadChild.from(obj('{"ref":"alma:d","n":4,"state":"done","updatedAt":400}'));
      const list = [a, b, c, d];
      expect(leadSortChildren(list, LeadThreadSort.Running).map((x: LeadChild) => x.ref).join(','))
        .assertEqual('alma:c,alma:b,alma:d,alma:a');
      expect(leadSortChildren(list, LeadThreadSort.Newest).map((x: LeadChild) => x.ref).join(','))
        .assertEqual('alma:d,alma:c,alma:b,alma:a');
      expect(leadSortChildren(list, LeadThreadSort.Oldest).map((x: LeadChild) => x.ref).join(','))
        .assertEqual('alma:a,alma:b,alma:c,alma:d');
      expect(leadSortChildren(list, LeadThreadSort.Recent).map((x: LeadChild) => x.ref).join(','))
        .assertEqual('alma:d,alma:a,alma:c,alma:b');
      expect(leadSortOf('recent')).assertEqual(LeadThreadSort.Recent);
      expect(leadSortOf('bogus')).assertEqual(LeadThreadSort.Running);
    });

    it('parses handoff targets and reconciles agents per computer', 0, () => {
      const targets = LeadTargets.from(obj('{"agents":[{"id":"alma","label":"Alma","installed":true},{"id":"claude","label":"Claude Code","installed":true},{"id":"codex","label":"Codex","installed":false}],"computers":[{"id":"m1","label":"Mac mini","state":"ready","agents":[{"id":"codex","installed":true},{"id":"claude","installed":false}]},{"id":"m2","label":"Offline","state":"offline"}],"computer":null,"cwd":"/work/alma","projectId":"p1","defaultAgent":"claude"}'));
      expect(targets.agents.length).assertEqual(3);
      expect(targets.computers.length).assertEqual(2);
      expect(targets.computers[1].isOffline()).assertTrue();
      expect(targets.cwd).assertEqual('/work/alma');
      expect(targets.projectId).assertEqual('p1');
      expect(targets.defaultAgent).assertEqual('claude');
      expect(targets.installedAgents().map((x: LeadAgentOption) => x.id).join(','))
        .assertEqual('alma,claude');
      // Remote computer keeps Alma alongside its own coding agents; unknown ones are not listed.
      expect(targets.installedAgents('m1').map((x: LeadAgentOption) => x.id).join(',')).assertEqual('alma,codex');
      expect(targets.hasCoding()).assertTrue();
      expect(targets.hasCoding('m1')).assertTrue();
      expect(targets.defaultAgentFor()).assertEqual('claude');
      expect(targets.defaultAgentFor('m1')).assertEqual('alma');
      expect(targets.reconciledAgent('claude', '')).assertEqual('claude');
      expect(targets.reconciledAgent('alma', 'm1')).assertEqual('codex');
      expect(targets.reconciledAgent('claude', 'm1')).assertEqual('codex');
      expect(leadTakesFolder('alma')).assertFalse();
      expect(leadTakesFolder('claude')).assertTrue();
    });

    it('merges a probed computer agents into the target list', 0, () => {
      const targets = LeadTargets.from(obj('{"agents":[{"id":"alma","installed":true}],"computers":[{"id":"m1","label":"Mac mini","state":"ready"},{"id":"m2","label":"Other","state":"ready"}],"cwd":"/w","defaultAgent":"alma"}'));
      const fresh = LeadTargets.from(obj('{"agents":[{"id":"alma","installed":true}],"computers":[{"id":"m1","label":"Mac mini","state":"ready","agents":[{"id":"claude","installed":true},{"id":"codex","installed":true}]}],"cwd":"/w","defaultAgent":"alma"}'));
      const merged = targets.mergingAgents(fresh, 'm1');
      expect(merged.computers[0].agents?.length).assertEqual(2);
      expect(merged.computers[1].agents).assertEqual(undefined);
      expect(merged.installedAgents('m1').map((x: LeadAgentOption) => x.id).join(',')).assertEqual('alma,claude,codex');
      expect(targets.mergingAgents(fresh, 'unknown') === targets).assertTrue();
    });

    it('builds a handoff target body with only the fields that apply', 0, () => {
      const coding = new LeadHandoffTarget();
      coding.agent = 'claude';
      coding.computer = 'm1';
      coding.cwd = '  /work/alma  ';
      const codingBody = coding.body();
      expect(codingBody['agent']).assertEqual('claude');
      expect(codingBody['computer']).assertEqual('m1');
      expect(codingBody['cwd']).assertEqual('/work/alma');
      expect(codingBody['projectId'] === undefined).assertTrue();
      const alma = new LeadHandoffTarget();
      alma.agent = 'alma';
      alma.projectId = 'p1';
      const almaBody = alma.body();
      expect(almaBody['computer'] === undefined).assertTrue();
      expect(almaBody['cwd'] === undefined).assertTrue();
      expect(almaBody['projectId']).assertEqual('p1');
    });

    it('labels agents and renders metadata and relative ages', 0, () => {
      expect(leadAgentLabel('claude')).assertEqual('Claude Code');
      expect(leadAgentLabel('alma')).assertEqual('Alma');
      expect(leadAgo(0)).assertEqual('');
      expect(leadAgo(1000, 61_000)).assertEqual('1m');
      expect(leadAgo(1000, 7_201_000)).assertEqual('2h');
      expect(leadAgo(1000, 172_801_000)).assertEqual('2d');
      const child = LeadChild.from(obj('{"ref":"herdr:p1","agent":"claude","state":"working","updatedAt":1000,"open":{"pane":"p1","computer":{"id":"m1","label":"Mac mini"}}}'));
      expect(leadMeta(child, 61_000)).assertEqual('Claude Code · Mac mini · Working · 1m');
    });
  });

  describe('Lead client routes', () => {
    it('spawns a child with supported routing fields and sends a follow-up', 0, async () => {
      const transport = new LeadTestTransport();
      const client = new LeadClient(transport);
      transport.answer(201, '{"ref":"herdr:m1:p2","n":3,"title":"Add tests","agent":"codex","state":"starting","open":{"pane":"p2","computer":{"id":"m1","label":"Mac mini"}}}');
      const child = await client.spawn('alma:t1', 'Add tests', 'Cover the parser', 'codex', 'm1',
        '/work/alma', 'workspace-1', 'project-1', 'gpt-5');
      expect(transport.method).assertEqual('POST');
      expect(transport.path).assertEqual('/api/lead/spawn');
      expect(transport.body).assertEqual('{"lead":"alma:t1","title":"Add tests","brief":"Cover the parser","agent":"codex","computer":"m1","cwd":"/work/alma","workspace":"workspace-1","projectId":"project-1","model":"gpt-5"}');
      expect(child.ref).assertEqual('herdr:m1:p2');
      expect(child.open.pane).assertEqual('p2');
      expect(child.open.computer).assertEqual('Mac mini');

      transport.answer(202, '{"ok":true,"steered":true}');
      expect(await client.send('herdr:m1:p2', 'Continue from the review', 'alma:t1')).assertTrue();
      expect(transport.method).assertEqual('POST');
      expect(transport.path).assertEqual('/api/lead/send');
      expect(transport.body).assertEqual('{"child":"herdr:m1:p2","text":"Continue from the review","lead":"alma:t1"}');

      transport.answer(200, '{"ok":true}');
      expect(await client.send('alma:c1', 'Follow up')).assertFalse();
      expect(transport.body).assertEqual('{"child":"alma:c1","text":"Follow up"}');
    });

    it('posts the goal, start with goal and archive with their documented bodies', 0, async () => {
      const transport = new LeadTestTransport();
      const client = new LeadClient(transport);
      transport.answer(200, '{"ref":"alma:t1","title":"Port","goal":"Ship it","active":true}');
      const goal = await client.setGoal('alma:t1', 'Ship it');
      expect(transport.method).assertEqual('POST');
      expect(transport.path).assertEqual('/api/lead/goal');
      expect(transport.body).assertEqual('{"ref":"alma:t1","goal":"Ship it"}');
      expect(goal?.goal).assertEqual('Ship it');

      transport.answer(200, '{"ref":"alma:t1","active":true}');
      await client.start('alma:t1', '  Ship it  ', '');
      expect(transport.path).assertEqual('/api/lead/start');
      expect(transport.body).assertEqual('{"ref":"alma:t1","goal":"Ship it"}');
      await client.start('alma:t1');
      expect(transport.body).assertEqual('{"ref":"alma:t1"}');

      transport.answer(200, '{"ref":"alma:c1","title":"Child","state":"done","archived":true}');
      const archived = await client.archive('alma:t1', 'alma:c1', true);
      expect(transport.path).assertEqual('/api/lead/archive');
      expect(transport.body).assertEqual('{"lead":"alma:t1","child":"alma:c1","archived":true}');
      expect(archived.archived).assertTrue();
    });

    it('loads targets with the ref and optional probed computer', 0, async () => {
      const transport = new LeadTestTransport();
      const client = new LeadClient(transport);
      transport.answer(200, '{"agents":[{"id":"alma","installed":true},{"id":"claude","installed":true}],"computers":[{"id":"m1","label":"Mac mini","state":"ready"}],"cwd":"/work/alma","defaultAgent":"claude"}');
      const targets = await client.targets('herdr:w2:p7');
      expect(transport.method).assertEqual('GET');
      expect(transport.path).assertEqual('/api/lead/targets?ref=herdr%3Aw2%3Ap7');
      expect(targets.defaultAgent).assertEqual('claude');
      await client.targets('alma:t1', 'm1');
      expect(transport.path).assertEqual('/api/lead/targets?ref=alma%3At1&computer=m1');
      await client.targets();
      expect(transport.path).assertEqual('/api/lead/targets');
    });

    it('posts a handoff and reads where the conversation went', 0, async () => {
      const transport = new LeadTestTransport();
      const client = new LeadClient(transport);
      transport.answer(200, '{"target":{"ref":"alma:c2","agent":"claude","kind":"alma","title":"Next","at":10,"open":{"threadId":"c2"}},"child":{"ref":"alma:c2","title":"Next","state":"starting"}}');
      const to = new LeadHandoffTarget();
      to.agent = 'claude';
      to.cwd = '/work/alma';
      const result = await client.handoff('alma:t1', to, '  pick this up  ');
      expect(transport.method).assertEqual('POST');
      expect(transport.path).assertEqual('/api/lead/handoff');
      expect(transport.body).assertEqual('{"from":"alma:t1","to":{"agent":"claude","cwd":"/work/alma"},"note":"pick this up"}');
      expect(result.target.ref).assertEqual('alma:c2');
      expect(result.target.open.threadId).assertEqual('c2');
      expect(result.child?.title).assertEqual('Next');

      transport.answer(200, '{"target":{"ref":"herdr:p2","kind":"herdr","open":{"pane":"p2"}}}');
      await client.handoff('alma:t1', to);
      expect(transport.body).assertEqual('{"from":"alma:t1","to":{"agent":"claude","cwd":"/work/alma"}}');
      expect((await client.handoff('alma:t1', to)).target.kind).assertEqual('herdr');
    });

    it('reads a thread detail and surfaces host errors as messages', 0, async () => {
      const transport = new LeadTestTransport();
      const client = new LeadClient(transport);
      transport.answer(200, '{"child":{"ref":"alma:c1","title":"Child","state":"needs_you"},"says":"  last words  ","pr":{"number":9,"url":"https://github.com/o/r/pull/9","title":"Fix CI","state":"OPEN","checks":"failure"}}');
      const detail = await client.detail('alma:t1', 'alma:c1');
      expect(transport.path).assertEqual('/api/lead/detail?lead=alma%3At1&child=alma%3Ac1');
      expect(detail.child.ref).assertEqual('alma:c1');
      expect(detail.says).assertEqual('last words');
      expect(detail.pr?.label()).assertEqual('#9 · Fix CI');

      transport.answer(409, '{"error":"it no longer waits for this answer"}');
      let message = '';
      try {
        await client.handoff('alma:t1', new LeadHandoffTarget());
      } catch (error) {
        message = (error as Error).message;
      }
      expect(message).assertEqual('it no longer waits for this answer');

      transport.answer(404, '{"error":{"message":"Route not found"}}');
      let nested = '';
      try {
        await client.setGoal('alma:t1', 'x');
      } catch (error) {
        nested = (error as Error).message;
      }
      expect(nested).assertEqual('Route not found');

      transport.answer(200, '{"target":{}}');
      let missing = '';
      try {
        await client.handoff('alma:t1', new LeadHandoffTarget());
      } catch (error) {
        missing = (error as Error).message;
      }
      expect(missing).assertEqual("The computer didn't say where the conversation went.");
    });
  });
}
