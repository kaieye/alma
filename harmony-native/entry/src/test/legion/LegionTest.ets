import { describe, it, expect } from '@ohos/hypium';
import { LegionAsk, LegionMember, LegionSquad, legionStateLabel } from '../../main/ets/core/legion/LegionModels';
import { Wire } from '../../main/ets/core/herdr/HerdrModels';

function obj(text: string): Record<string, Object> {
  return Wire.parseObject(text) as Record<string, Object>;
}

export default function legionTest() {
  describe('Legion models', () => {
    it('parses squads, slots, callsigns, ranks and the active battle', 0, () => {
      const squads = LegionSquad.list(obj('{"squads":[{"id":"sq-1","name":"Platform","cwd":"/work/alma","formation":"pincer","slots":[{"role":"eng","unit":{"id":"u1","callsign":"Bravo","role":"eng","agent":"codex","rank":2,"rankName":"Sergeant"}},{"unit":{"id":"u2","callsign":"Alpha","role":"rev","agent":"claude","rank":5,"rankName":"Captain"}}],"activeOp":{"id":"op-9","state":"active","paused":true,"members":[{"callsign":"Bravo","state":"needs_you"},{"callsign":"Alpha","state":"working"}],"asks":[{"id":"ask-1","from":"Bravo","text":"Pick a path","options":["keep","rework"]}]}}]}'));
      expect(squads.length).assertEqual(1);
      const squad = squads[0];
      expect(squad.folder()).assertEqual('alma');
      expect(squad.opId).assertEqual('op-9');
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
  });
}
