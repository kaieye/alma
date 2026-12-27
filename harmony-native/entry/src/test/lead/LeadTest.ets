import { describe, it, expect } from '@ohos/hypium';
import { LeadAnswer, LeadChild, LeadInfo, LeadLinks, LeadAsk, leadStateLabel } from '../../main/ets/core/lead/LeadModels';
import { Wire } from '../../main/ets/core/herdr/HerdrModels';

function obj(text: string): Record<string, Object> {
  return Wire.parseObject(text) as Record<string, Object>;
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
  });
}
