import { describe, it, expect } from '@ohos/hypium';
import { AvatarStyle, BotDetail, BotGroupTargets, BotRoom, BotTemplate, PersonalBot, PersonalMemory, PersonalOverview, PersonalRoutine, PersonalRoutineRun, PersonalToday, PersonalTodayRow } from '../../main/ets/core/personal/PersonalModels';
import { Wire } from '../../main/ets/core/herdr/HerdrModels';

function obj(text: string): Record<string, Object> {
  return Wire.parseObject(text) as Record<string, Object>;
}

export default function personalTest() {
  describe('Personal models', () => {
    it('parses the host bot row shape and uses dmThreadId', 0, () => {
      const bot = PersonalBot.from(obj('{"id":"bot_420ee6a3d2","slug":"planner","name":"Planner","avatar":"f:shield:calm","color":"#565e8a","description":"Plans work","dmThreadId":"th_123","enabled":true}'));
      expect(bot !== undefined).assertTrue();
      if (bot !== undefined) {
        expect(bot.id).assertEqual('bot_420ee6a3d2');
        expect(bot.name).assertEqual('Planner');
        expect(bot.threadId).assertEqual('th_123');
        expect(bot.enabled).assertTrue();
      }
    });

    it('defaults the Alma identity and safely reads omitted fields', 0, () => {
      const bot = PersonalBot.from(obj('{"id":"alma"}'));
      expect(bot?.isDefault).assertTrue();
      expect(bot?.name).assertEqual('alma');
      expect(bot?.enabled).assertTrue();
      expect(bot?.color).assertEqual('');
    });

    it('drops malformed bot rows from the list', 0, () => {
      const bots = PersonalBot.list(obj('{"bots":[{"id":"alma","name":"Alma"},{"name":"missing id"},3]}'));
      expect(bots.length).assertEqual(1);
      expect(bots[0].id).assertEqual('alma');
    });

    it('parses template description, avatar and color', 0, () => {
      const template = BotTemplate.from(obj('{"id":"designer","name":"Designer","description":"Shapes flows","avatar":"f:cloud:happy","color":"#9a6374"}'));
      expect(template?.summary).assertEqual('Shapes flows');
      expect(template?.avatar).assertEqual('f:cloud:happy');
      expect(template?.color).assertEqual('#9a6374');
    });

    it('falls back to template summary and template id for name', 0, () => {
      const template = BotTemplate.from(obj('{"id":"writer","summary":"Writes clearly"}'));
      expect(template?.name).assertEqual('writer');
      expect(template?.summary).assertEqual('Writes clearly');
    });

    it('parses room thread and member names', 0, () => {
      const rooms = BotRoom.list(obj('{"rooms":[{"threadId":"room_7","title":"Launch room","members":[{"name":"Planner"},{"slug":"Designer"},{}]}]}'));
      expect(rooms.length).assertEqual(1);
      expect(rooms[0].threadId).assertEqual('room_7');
      expect(rooms[0].memberNames.length).assertEqual(2);
      expect(rooms[0].memberNames[1]).assertEqual('Designer');
    });

    it('drops rooms without thread ids', 0, () => {
      expect(BotRoom.list(obj('{"rooms":[{"title":"no thread"}]}')).length).assertEqual(0);
    });

    it('reads the personal overview from the desktop JSON', 0, () => {
      const overview = PersonalOverview.from(obj('{"threadId":"alma_main","running":2,"pendingApprovals":1,"today":{"spentUsd":0.42}}'));
      expect(overview.threadId).assertEqual('alma_main');
      expect(overview.running).assertEqual(2);
      expect(overview.pendingApprovals).assertEqual(1);
    });

    it('uses Alma dmThreadId if the personal overview has no main thread', 0, () => {
      const bot = PersonalBot.from(obj('{"id":"alma","dmThreadId":"alma_dm"}'));
      const overview = PersonalOverview.from(obj('{"threadId":null}'));
      expect(bot !== undefined).assertTrue();
      if (bot !== undefined) {
        expect(overview.companionThread(bot)).assertEqual('alma_dm');
      }
    });

    it('parses today attention, items, quiet and running count', 0, () => {
      const today = PersonalToday.from(obj('{"running":1,"attention":[{"id":"approval_1","kind":"approval","title":"Approve deploy","status":"pending","threadId":"main"}],"items":[{"id":"run_1","title":"Daily check","status":"done"}],"quiet":[{"id":"quiet_1","status":"skipped"}]}'));
      expect(today.running).assertEqual(1);
      expect(today.attention.length).assertEqual(1);
      expect(today.attention[0].kind).assertEqual('approval');
      expect(today.items[0].title).assertEqual('Daily check');
      expect(today.quiet[0].status).assertEqual('skipped');
    });

    it('rejects a Today row without its required id', 0, () => {
      expect(PersonalTodayRow.from(obj('{"title":"missing id"}')) === undefined).assertTrue();
    });

    it('routes Today message rows to the correct thread and keeps the message anchor', 0, () => {
      const direct = PersonalTodayRow.from(obj('{"id":"run-1","messageId":"m-1","threadId":"thread-other"}')) as PersonalTodayRow;
      const directTarget = direct.openTarget('personal-main');
      expect(directTarget?.threadId).assertEqual('thread-other');
      expect(directTarget?.messageId).assertEqual('m-1');
      const main = PersonalTodayRow.from(obj('{"id":"run-2","messageId":"m-2"}')) as PersonalTodayRow;
      const mainTarget = main.openTarget('personal-main');
      expect(mainTarget?.threadId).assertEqual('personal-main');
      expect(mainTarget?.messageId).assertEqual('m-2');
    });

    it('routes Today herdr results and run-only rows', 0, () => {
      const pane = PersonalTodayRow.from(obj('{"id":"run-3","herdrPaneId":"pane-3"}')) as PersonalTodayRow;
      expect(pane.openTarget('')?.kind).assertEqual('herdr');
      expect(pane.openTarget('')?.id).assertEqual('pane-3');
      const run = PersonalTodayRow.from(obj('{"id":"run-4","runThreadId":"run-thread"}')) as PersonalTodayRow;
      expect(run.openTarget('')?.threadId).assertEqual('run-thread');
      const empty = PersonalTodayRow.from(obj('{"id":"run-5"}')) as PersonalTodayRow;
      expect(empty.openTarget('') === undefined).assertTrue();
    });

    it('reads bot prompt files, memberships and channel ownership', 0, () => {
      const detail = BotDetail.from(obj('{"bot":{"id":"writer","channels":[{"platform":"telegram","chatId":"-1","name":"Design","botId":"writer"}]},"soul":"You are Writer.","user":"Ada prefers short answers.","groups":[{"id":"membership-1","botId":"writer","targetKind":"external_group","platform":"discord","targetId":"room-1","targetName":"Design Room","mode":"active","enabled":true}]}'));
      expect(detail !== undefined).assertTrue();
      if (detail !== undefined) {
        expect(detail.bot.channels[0].displayName).assertEqual('Design');
        expect(detail.bot.channels[0].botId).assertEqual('writer');
        expect(detail.soul).assertEqual('You are Writer.');
        expect(detail.user).assertEqual('Ada prefers short answers.');
        expect(detail.groups.length).assertEqual(1);
        expect(detail.groups[0].modeLabel).assertEqual('Active');
      }
      const older = BotDetail.from(obj('{"id":"alma","soul":"You are Alma."}'));
      expect(older?.user).assertUndefined();
    });

    it('reads known external chats, Team channels, memberships and bindings', 0, () => {
      const targets = BotGroupTargets.from(obj('{"targets":[{"targetId":"-10","platform":"telegram","targetName":"Updates"},{"targetId":"team/1","platform":"team","targetKind":"team_channel","targetName":"Design"},{}],"memberships":[{"id":"membership-2","targetId":"-10","targetName":"Updates"}],"bindings":[{"platform":"discord","chatId":"room-9","name":"Build","botId":"builder"}]}'));
      expect(targets.targets.length).assertEqual(2);
      expect(targets.targets[0].id).assertEqual('external_group:telegram:-10');
      expect(targets.targets[1].targetKind).assertEqual('team_channel');
      expect(targets.memberships.length).assertEqual(1);
      expect(targets.bindings[0].botId).assertEqual('builder');
    });

    it('parses recent memories and filters incomplete rows', 0, () => {
      const memories = PersonalMemory.list(obj('{"items":[{"id":"m1","content":"Prefers short updates"},{"id":"m2"},{"content":"no id"}]}'));
      expect(memories.length).assertEqual(1);
      expect(memories[0].content).assertEqual('Prefers short updates');
    });

    it('parses a scheduled routine and agent turn prompt', 0, () => {
      const routine = PersonalRoutine.from(obj('{"id":"cron_1","name":"Morning review","schedule":"0 9 * * 1-5","enabled":true,"payload":{"agentTurn":"Review my calendar"},"lastRunAt":"2026-12-27T01:00:00Z"}'));
      expect(routine?.name).assertEqual('Morning review');
      expect(routine?.enabled).assertTrue();
      expect(routine?.prompt).assertEqual('Review my calendar');
      expect(routine?.copyEnabled(false).enabled).assertFalse();
    });

    it('filters malformed routine rows', 0, () => {
      expect(PersonalRoutine.list([obj('{"id":"r1"}'), obj('{"name":"missing id"}')]).length).assertEqual(1);
    });

    it('keeps the routine model and reasoning effort when toggling a job', 0, () => {
      const row = PersonalRoutine.from(obj('{"id":"routine-1","scheduleType":"at","payload":{"model":"host:model","reasoningEffort":"high"}}'));
      const enabled = row?.copyEnabled(true);
      expect(enabled?.scheduleType).assertEqual('at');
      expect(enabled?.model).assertEqual('host:model');
      expect(enabled?.reasoningEffort).assertEqual('high');
    });

    it('distinguishes routine delivery receipts from genuine errors', 0, () => {
      const success = PersonalRoutineRun.from(obj('{"id":"1","result":"Summary","error":"[Delivery Success] sent"}'));
      const skipped = PersonalRoutineRun.from(obj('{"id":"2","error":"[Delivery Skipped] quiet"}'));
      const failed = PersonalRoutineRun.from(obj('{"id":"3","error":"[Delivery Failed] offline"}'));
      expect(success?.result).assertEqual('Summary');
      expect(success?.error).assertEqual('');
      expect(skipped?.skipped).assertTrue();
      expect(skipped?.error).assertEqual('');
      expect(failed?.error).assertEqual('[Delivery Failed] offline');
    });

    it('resolves only safe picture ids and falls back to a name initial', 0, () => {
      expect(AvatarStyle.picturePath('pic:0123456789abcdef0123456789abcdef')).assertEqual('/api/bots/pictures/0123456789abcdef0123456789abcdef');
      expect(AvatarStyle.picturePath('pic:../other')).assertEqual('');
      expect(AvatarStyle.label('f:pebble:calm', 'Alma')).assertEqual('A');
      expect(AvatarStyle.color('red')).assertEqual('');
    });

    it('reads a tint\'s luminance, so an avatar letter can pick its ink', 0, () => {
      // Real values, so the ink choice is pinned rather than assumed: a phone
      // draws a readable letter, not near-black on near-black (the Alma
      // companion's own `#1f1f23`).
      expect(Math.abs(AvatarStyle.luminance('#1f1f23') - 0.1234) < 0.01).assertTrue();
      expect(AvatarStyle.luminance('#ffffff') > 0.999).assertTrue();
      expect(Math.abs(AvatarStyle.luminance('#735f84') - 0.4125) < 0.01).assertTrue();
      // Not a colour: no luminance, so the caller falls back to the theme's ink.
      expect(AvatarStyle.luminance('')).assertEqual(-1);
      expect(AvatarStyle.luminance('red')).assertEqual(-1);
      expect(AvatarStyle.luminance('#abc')).assertEqual(-1);
    });
  });
}
