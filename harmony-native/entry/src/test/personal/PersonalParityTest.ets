import { describe, it, expect } from '@ohos/hypium';
import { BotsBase64, BotsClient, BotsError } from '../../main/ets/core/networking/BotsClient';
import { HostTransport, SocketLike } from '../../main/ets/core/networking/HostTransport';
import { TunnelHttpResponse } from '../../main/ets/core/relay/RelayClient';
import { Wire } from '../../main/ets/core/herdr/HerdrModels';
import { Utf8 } from '../../main/ets/core/markdown/Utf8';
import { BotRoutineDraft, BotRoutineMode, BotRoutineProblem } from '../../main/ets/core/personal/BotRoutineDraft';
import {
  AvatarStyle,
  BotAvatarColors,
  BotAvatarExprs,
  BotAvatarShapes,
  BotAvatarSpec,
  BotPastChat,
  BotGroupTargets,
  BotProfileDraft,
  BotRoomSelection,
  FollowedHerdrChat,
  MemoryLook,
  MemorySleep,
  PersonalActivity,
  PersonalApproval,
  PersonalBot,
  PersonalMemory,
  PersonalMemoryPage,
  PersonalMoney,
  PersonalBudget,
  PersonalOverview,
  PersonalRules,
  PersonalRuleMode,
  PersonalRoutine,
  PersonalRun,
  PersonalTodayRow,
  RunLookup
} from '../../main/ets/core/personal/PersonalModels';

function obj(text: string): Record<string, Object> {
  return Wire.parseObject(text) as Record<string, Object>;
}

/** A request-recording transport: answers each fetch with one scripted response. */
class ScriptedTransport implements HostTransport {
  calls: string[] = [];
  bodies: string[] = [];
  responses: TunnelHttpResponse[] = [];

  getState(): string { return 'ready'; }
  connect(): Promise<void> { return Promise.resolve(); }
  ready(): Promise<void> { return Promise.resolve(); }
  resumeAfterForeground(awayMs: number): Promise<boolean> { return Promise.resolve(true); }
  close(): void {}

  queue(status: number, body: string): void {
    const response = new TunnelHttpResponse();
    response.status = status;
    response.body = Utf8.encode(body);
    this.responses.push(response);
  }

  queueBytes(status: number, bytes: Uint8Array): void {
    const response = new TunnelHttpResponse();
    response.status = status;
    response.body = bytes;
    this.responses.push(response);
  }

  fetch(method: string, path: string, headers: Map<string, string>, body?: Uint8Array): Promise<TunnelHttpResponse> {
    this.calls.push(`${method} ${path}`);
    this.bodies.push(body === undefined ? '' : Utf8.decode(body));
    const next = this.responses.shift();
    return Promise.resolve(next ?? new TunnelHttpResponse());
  }

  openWebSocket(path: string): SocketLike {
    throw new Error('personal REST tests use HTTP.');
  }
}

export default function personalParityTest() {
  describe('New bot rooms', () => {
    it('keeps selection order, ignores disabled and duplicate bots, and localizes suggested names', 0, () => {
      const bots = PersonalBot.list(obj('{"bots":[{"id":"ada","name":"Ada"},{"id":"bo","name":"Bo"},{"id":"cy","name":"Cy"},{"id":"dd","name":"D"},{"id":"off","enabled":false}]}'));
      const members = BotRoomSelection.members(bots, ['cy', 'off', 'ada', 'cy', 'bo', 'dd', 'missing']);
      expect(members.map((bot: PersonalBot) => bot.id).join(',')).assertEqual('cy,ada,bo,dd');
      expect(BotRoomSelection.title([], false)).assertEqual('');
      expect(BotRoomSelection.title(members.slice(0, 1), false)).assertEqual('Cy');
      expect(BotRoomSelection.title(members.slice(0, 2), false)).assertEqual('Cy & Ada');
      expect(BotRoomSelection.title(members.slice(0, 3), true)).assertEqual('Cy、Ada 和 Bo');
      expect(BotRoomSelection.title(members, false)).assertEqual('Cy, Ada & 2 more');
    });

    it('posts the room name and member ids and uses the host-provided thread', 0, async () => {
      const transport = new ScriptedTransport();
      const client = new BotsClient(transport);
      transport.queue(200, '{"threadId":"room/1","title":"Design review","members":[{"name":"Designer"}]}');
      const room = await client.createRoom('Design review', ['designer']);
      expect(transport.calls[0]).assertEqual('POST /api/rooms');
      expect(transport.bodies[0]).assertEqual('{"title":"Design review","memberBotIds":["designer"]}');
      expect(room.threadId).assertEqual('room/1');
      expect(room.memberNames[0]).assertEqual('Designer');
    });
  });

  describe('Past bot chats', () => {
    it('uses the personal and custom history routes without changing the current chat', 0, async () => {
      const transport = new ScriptedTransport();
      const client = new BotsClient(transport);
      const alma = PersonalBot.companion([]);
      transport.queue(200, '{"threads":[{"threadId":"current","title":"Current"},{"threadId":"previous","title":"Old Alma chat"},{"threadId":"previous"},{}]}');
      const history = await client.pastChats(alma, 'current');
      expect(transport.calls[0]).assertEqual('GET /api/personal/past');
      expect(history.length).assertEqual(1);
      expect(history[0].displayTitle(alma, 'New Chat')).assertEqual('Old Alma chat');
      const bot = PersonalBot.from(obj('{"id":"bot/42","name":"Writer","dmThreadId":"active"}')) as PersonalBot;
      transport.queue(200, '{"threads":[{"threadId":"active"},{"threadId":"past","title":"Writer · Draft"}]}');
      const past = await client.pastChats(bot);
      expect(transport.calls[1]).assertEqual('GET /api/bots/bot%2F42/dm/past');
      expect(past.length).assertEqual(1);
      expect(past[0].displayTitle(bot, 'New Chat')).assertEqual('Draft');
      expect(bot.threadId).assertEqual('active');
    });

    it('falls back on older hosts and filters the thread list to the requested bot', 0, async () => {
      const transport = new ScriptedTransport();
      const client = new BotsClient(transport);
      const bot = PersonalBot.from(obj('{"id":"writer","dmThreadId":"active"}')) as PersonalBot;
      transport.queue(404, '{}');
      transport.queue(200, '[{"id":"older","updatedAt":"2026-12-10","metadata":{"botDm":{"botId":"writer"}}},{"id":"active","metadata":{"botDm":{"botId":"writer"}}},{"id":"other","metadata":{"botDm":{"botId":"other"}}},{"id":"newer","updatedAt":"2026-12-12","metadata":{"botDm":{"botId":"writer"}}}]');
      const history = await client.pastChats(bot);
      expect(transport.calls[1]).assertEqual('GET /api/threads?fields=list');
      expect(history.map((chat: BotPastChat) => chat.id).join(',')).assertEqual('newer,older');
      transport.queue(503, '{"error":"Busy"}');
      let failure = '';
      try { await client.pastChats(bot); } catch (error) { failure = (error as Error).message; }
      expect(failure).assertEqual('Busy');
      expect(transport.calls.length).assertEqual(3);
      transport.queue(404, '{}');
      expect((await client.pastChats(PersonalBot.companion([]))).length).assertEqual(0);
      expect(transport.calls.length).assertEqual(4);
    });

    it('caps the display to the most recent twenty distinct past chats', 0, () => {
      const rows: Record<string, Object>[] = [];
      for (let index = 0; index <= BotPastChat.LIMIT; index++) {
        const row: Record<string, Object> = { 'threadId': index.toString() };
        rows.push(row);
      }
      const history = BotPastChat.list(rows, '0');
      expect(history.length).assertEqual(20);
      expect(history[0].id).assertEqual('1');
      expect(history[19].id).assertEqual('20');
    });
  });

  describe('Bot group and prompt file routes', () => {
    it('reads bot SOUL, optional USER, group memberships and channel ownership', 0, async () => {
      const transport = new ScriptedTransport();
      const client = new BotsClient(transport);
      transport.queue(200, '{"bot":{"id":"writer","channels":[{"platform":"telegram","chatId":"chat/1","name":"Studio","botId":"writer"}]},"soul":"You are Writer.","user":"Ada.","groups":[{"id":"g-1","targetId":"room-1","targetName":"Studio","mode":"silent"}]}');
      const detail = await client.botDetail('writer/one');
      expect(transport.calls[0]).assertEqual('GET /api/bots/writer%2Fone');
      expect(detail.bot.id).assertEqual('writer');
      expect(detail.soul).assertEqual('You are Writer.');
      expect(detail.user).assertEqual('Ada.');
      expect(detail.groups[0].modeLabel).assertEqual('Silent');
      expect(detail.bot.channels[0].botId).assertEqual('writer');
    });

    it('saves SOUL and USER, then binds, unbinds, joins and leaves by host routes', 0, async () => {
      const transport = new ScriptedTransport();
      const client = new BotsClient(transport);
      transport.queue(204, '');
      await client.updateBotSoul('writer/one', 'You are Writer.');
      transport.queue(204, '');
      await client.updateBotUser('writer/one', 'Ada.');
      transport.queue(200, '{"bot":{"id":"writer","channels":[{"platform":"telegram","chatId":"group/one","name":"Studio","botId":"writer"}]}}');
      const updated = await client.bindBotChannel('writer/one', 'telegram', 'group/one', 'Studio');
      expect(updated.channels[0].chatId).assertEqual('group/one');
      transport.queue(204, '');
      await client.unbindBotChannel('writer/one', 'telegram', 'group/one');
      transport.queue(200, '{"id":"membership-1","targetKind":"external_group","platform":"discord","targetId":"room-1","targetName":"Design","mode":"active"}');
      const membership = await client.joinBotGroup('writer/one', 'external_group', 'discord', 'room-1', 'Design', 'active');
      expect(membership.id).assertEqual('membership-1');
      transport.queue(204, '');
      await client.leaveBotGroup('writer/one', membership.id);

      expect(transport.calls[0]).assertEqual('PUT /api/bots/writer%2Fone/soul');
      expect(transport.bodies[0]).assertEqual('{"content":"You are Writer."}');
      expect(transport.calls[1]).assertEqual('PUT /api/bots/writer%2Fone/user');
      expect(transport.bodies[1]).assertEqual('{"content":"Ada."}');
      expect(transport.calls[2]).assertEqual('POST /api/bots/writer%2Fone/channels');
      expect(transport.bodies[2]).assertEqual('{"platform":"telegram","chatId":"group/one","name":"Studio"}');
      expect(transport.calls[3]).assertEqual('DELETE /api/bots/writer%2Fone/channels?platform=telegram&chatId=group%2Fone');
      expect(transport.calls[4]).assertEqual('POST /api/bots/writer%2Fone/groups');
      expect(transport.bodies[4]).assertEqual('{"targetKind":"external_group","platform":"discord","targetId":"room-1","targetName":"Design","mode":"active"}');
      expect(transport.calls[5]).assertEqual('DELETE /api/bots/writer%2Fone/groups/membership-1');
    });

    it('returns an empty known-group list on a host without group targets', 0, async () => {
      const transport = new ScriptedTransport();
      const client = new BotsClient(transport);
      transport.queue(404, '{"error":"not found"}');
      const targets: BotGroupTargets = await client.groupTargets();
      expect(transport.calls[0]).assertEqual('GET /api/groups/targets');
      expect(targets.targets.length).assertEqual(0);
      expect(targets.bindings.length).assertEqual(0);
    });
  });

  describe('Bot routines', () => {
    it('creates a daily routine in the selected bot chat and local time zone', 0, () => {
      const draft = BotRoutineDraft.from(undefined, 'Asia/Shanghai', 0);
      draft.prompt = '  Write a summary\nInclude the links. ';
      const body = draft.body('writer', undefined, undefined);
      const payload = Wire.obj(body, 'payload');
      expect(draft.problem()).assertUndefined();
      expect(body['name']).assertEqual('Write a summary');
      expect(body['schedule']).assertEqual('0 9 * * *');
      expect(body['enabled']).assertTrue();
      expect(body['executionMode']).assertEqual('main');
      expect(payload?.['botId']).assertEqual('writer');
      expect(payload?.['timezone']).assertEqual('Asia/Shanghai');
      expect(payload?.['deliverTo']).assertUndefined();
    });

    it('validates intervals, cron fields and future timestamps', 0, () => {
      const draft = BotRoutineDraft.from(undefined, 'UTC', 0);
      draft.prompt = 'Send an update';
      draft.mode = BotRoutineMode.Every;
      draft.unit = 'd';
      draft.count = '25';
      expect(draft.problem()).assertEqual(BotRoutineProblem.Interval);
      draft.count = '24';
      expect(draft.problem()).assertUndefined();
      draft.mode = BotRoutineMode.Cron;
      draft.cron = '  */15  9-18 * * 1,3,5 ';
      expect(draft.problem()).assertUndefined();
      expect(draft.schedule).assertEqual('*/15 9-18 * * 1,3,5');
      draft.cron = '61 9 * * *';
      expect(draft.problem()).assertEqual(BotRoutineProblem.Cron);
      draft.cron = '*/0 9 * * *';
      expect(draft.problem()).assertEqual(BotRoutineProblem.Cron);
      draft.mode = BotRoutineMode.Once;
      expect(draft.problem(undefined, 3600000)).assertEqual(BotRoutineProblem.FutureTime);
      expect(draft.problem(undefined, 0)).assertUndefined();
      expect(draft.schedule).assertEqual('1970-01-01T01:00:00.000Z');
    });

    it('retains the timezone and paused state and clears merged overrides safely', 0, () => {
      const original = PersonalRoutine.from(obj('{"id":"job","schedule":"30 7 * * *","enabled":false,"payload":{"agentTurn":"Summarize","timezone":"Asia/Tokyo","model":"p:m","reasoningEffort":"high","deliverTo":"team:42","deliveryPlatform":"discord"}}'));
      const draft = BotRoutineDraft.from(original, 'UTC');
      expect(draft.mode).assertEqual(BotRoutineMode.Daily);
      expect(draft.schedule).assertEqual('30 7 * * *');
      expect(draft.channelId).assertEqual('discord:team:42');
      draft.model = '';
      draft.effort = '';
      const body = draft.body('writer', original, undefined);
      const payload = Wire.obj(body, 'payload');
      expect(payload?.['timezone']).assertEqual('Asia/Tokyo');
      expect(payload?.['deliverTo']).assertEqual('');
      expect(payload?.['deliveryPlatform']).assertUndefined();
      expect(payload?.['model']).assertEqual('');
      expect(payload?.['reasoningEffort']).assertEqual('');
      expect(body['enabled']).assertUndefined();
      expect(body['executionMode']).assertEqual('main');
    });

    it('preserves a server-managed check-in prompt and an existing cron extension', 0, () => {
      const original = PersonalRoutine.from(obj('{"id":"check","schedule":"0 9 * * MON-FRI","payload":{"botCheckIn":true,"systemEvent":"Check for news"}}'));
      const draft = BotRoutineDraft.from(original, 'UTC');
      expect(draft.problem(original)).assertUndefined();
      expect(Wire.obj(draft.body('writer', original, undefined), 'payload')?.['agentTurn']).assertUndefined();
      expect(draft.schedule).assertEqual('0 9 * * MON-FRI');
      const personal = PersonalRoutine.from(obj('{"id":"personal","schedule":"30 9 * * *","payload":{"personalCheckIn":true,"systemEvent":"Check for news"}}'));
      expect(personal?.copyEnabled(false).isCheckIn()).assertTrue();
      const personalDraft = BotRoutineDraft.from(personal, 'UTC');
      expect(Wire.obj(personalDraft.body('alma', personal, undefined), 'payload')?.['agentTurn']).assertUndefined();
    });

    it('reads the scoped list, creates and updates jobs, and hides the feature on a legacy host', 0, async () => {
      const transport = new ScriptedTransport();
      const client = new BotsClient(transport);
      transport.queue(200, '{"routines":[{"id":"job/1"}]}');
      const existing = await client.botRoutines('bot/1');
      expect(transport.calls[0]).assertEqual('GET /api/bots/bot%2F1/routines');
      expect(existing?.[0].id).assertEqual('job/1');
      const bot = PersonalBot.from(obj('{"id":"bot/1","channels":[{"platform":"discord","chatId":"space:42","name":"Design"}]}'));
      const draft = BotRoutineDraft.from(undefined, 'UTC');
      draft.prompt = 'Report';
      const body = draft.body('bot/1', undefined, bot?.channels[0]);
      transport.queue(200, '{"id":"job/1"}');
      const created = await client.saveBotRoutine(body);
      expect(transport.calls[1]).assertEqual('POST /api/cron/jobs');
      expect(Wire.obj(obj(transport.bodies[1]), 'payload')?.['deliverTo']).assertEqual('space:42');
      expect(obj(transport.bodies[1])['executionMode']).assertEqual('isolated');
      transport.queue(200, '{"id":"job/1","name":"Updated"}');
      const updated = await client.saveBotRoutine(draft.body('bot/1', created, undefined), created.id);
      expect(transport.calls[2]).assertEqual('PUT /api/cron/jobs/job%2F1');
      expect(updated.name).assertEqual('Updated');
      transport.queue(404, '{"error":"not found"}');
      expect(await client.botRoutines('bot/1')).assertUndefined();
      transport.queue(503, '{"error":"Try again"}');
      let failed = '';
      try {
        await client.botRoutines('bot/1');
      } catch (error) {
        failed = (error as Error).message;
      }
      expect(failed).assertEqual('Try again');
    });
  });

  describe('Personal check-ins and budget', () => {
    it('patches only the custom bot’s proactive setting and detects a disabled bot', 0, async () => {
      const transport = new ScriptedTransport();
      const client = new BotsClient(transport);
      const bot = PersonalBot.from(obj('{"id":"writer/one","proactive":false}')) as PersonalBot;
      expect(bot.proactive).assertFalse();
      expect(PersonalBot.from(obj('{"id":"legacy"}'))?.proactive).assertUndefined();
      transport.queue(200, '{"id":"writer/one","enabled":false,"proactive":true}');
      const active = await client.updateBotProactive(bot, true);
      expect(transport.calls[0]).assertEqual('PUT /api/bots/writer%2Fone');
      expect(transport.bodies[0]).assertEqual('{"proactive":true}');
      expect(active.on).assertTrue();
      expect(active.expectsCheckIn).assertFalse();
      transport.queue(200, '{"bot":{"id":"writer/one","enabled":true,"proactive":true}}');
      expect((await client.updateBotProactive(bot, true)).expectsCheckIn).assertTrue();
    });

    it('uses personal settings for Alma and trusts the host’s returned rule', 0, async () => {
      const transport = new ScriptedTransport();
      const client = new BotsClient(transport);
      const alma = PersonalBot.from(obj('{"id":"alma","proactive":false}')) as PersonalBot;
      transport.queue(200, '{"threadId":"main","settings":{"proactive":false}}');
      const off = await client.updateBotProactive(alma, true);
      expect(transport.calls[0]).assertEqual('PUT /api/personal/settings');
      expect(transport.bodies[0]).assertEqual('{"proactive":true}');
      expect(off.on).assertFalse();
      expect(off.expectsCheckIn).assertFalse();
      transport.queue(200, '{"settings":{"proactive":true}}');
      expect((await client.updateBotProactive(alma, true)).expectsCheckIn).assertFalse();
      transport.queue(200, '{"threadId":"main","settings":{"proactive":true}}');
      expect((await client.updateBotProactive(alma, true)).expectsCheckIn).assertTrue();
    });

    it('keeps a zero budget distinct from an unlimited one and skips invalid or unchanged input', 0, async () => {
      const transport = new ScriptedTransport();
      const client = new BotsClient(transport);
      expect(PersonalBudget.patch(' 2,50 ', 5)?.['dailyBudgetUsd']).assertEqual(2.5);
      expect(PersonalBudget.patch('2.50', 2.5)).assertUndefined();
      expect(PersonalBudget.patch('', undefined)).assertUndefined();
      expect(PersonalBudget.patch('-1', 5)).assertUndefined();
      expect(PersonalBudget.patch('Infinity', 5)).assertUndefined();
      expect(PersonalBudget.patch('0x10', 5)).assertUndefined();
      const zero = PersonalBudget.patch('0', undefined) as Record<string, Object>;
      transport.queue(200, '{"settings":{"dailyBudgetUsd":0},"today":{"budgetUsd":0}}');
      expect((await client.updatePersonalRules(zero)).rules.dailyBudgetUsd).assertEqual(0);
      expect(transport.bodies[0]).assertEqual('{"dailyBudgetUsd":0}');
      const clear = PersonalBudget.patch(' ', 0) as Record<string, Object>;
      transport.queue(200, '{"settings":{"dailyBudgetUsd":null},"today":{"budgetUsd":null}}');
      expect((await client.updatePersonalRules(clear)).budgetUsd).assertUndefined();
      expect(transport.bodies[1]).assertEqual('{"dailyBudgetUsd":null}');
    });
  });

  describe('Bot avatars and profiles', () => {
    it('resolves the face+picture token f:<shape>:<expr>:<id>', 0, () => {
      const id = '0123456789abcdef0123456789abcdef';
      const spec = BotAvatarSpec.resolve(`f:cloud:happy:${id}`, 'x');
      expect(spec.isFace).assertTrue();
      expect(spec.shape).assertEqual('cloud');
      expect(spec.expr).assertEqual('happy');
      expect(spec.picture).assertEqual(id);
      expect(spec.token).assertEqual(`f:cloud:happy:${id}`);
      // A plain face keeps no picture, and a malformed id is dropped.
      expect(BotAvatarSpec.resolve('f:dome:keen', 'x').token).assertEqual('f:dome:keen');
      expect(BotAvatarSpec.resolve(`f:dome:keen:${id.toUpperCase()}`, 'x').picture).assertEqual('');
      expect(BotAvatarSpec.resolve('f:dome:keen:../soul', 'x').picture).assertEqual('');
      expect(BotAvatarSpec.resolve(`f:dome:keen:${id}:extra`, 'x').picture).assertEqual('');
    });

    it('falls back to the seed face and keeps custom emoji as a glyph', 0, () => {
      // FNV-1a("planner") % 12 = 7 (drop), FNV-1a("alma") % 12 = 10 (diamond).
      const empty = BotAvatarSpec.resolve('', 'planner');
      expect(empty.shape).assertEqual('drop');
      expect(empty.expr).assertEqual('calm');
      expect(empty.token).assertEqual('f:drop:calm');
      expect(BotAvatarSpec.resolve('  ', 'alma').shape).assertEqual('diamond');
      expect(BotAvatarSpec.resolve(undefined, '').shape).assertEqual('orb');
      const emoji = BotAvatarSpec.resolve('🛡️', 'alma');
      expect(emoji.isFace).assertFalse();
      expect(emoji.custom).assertEqual('🛡️');
      expect(emoji.token).assertEqual('🛡️');
      // An unknown shape name uses the seed's shape, an unknown expr reads calm.
      const odd = BotAvatarSpec.resolve('f:blob:grin', 'planner');
      expect(odd.shape).assertEqual('drop');
      expect(odd.expr).assertEqual('calm');
    });

    it('lists the 12 shapes, 8 expressions and 12 tints of both clients', 0, () => {
      expect(BotAvatarShapes.ALL.length).assertEqual(12);
      expect(BotAvatarExprs.ALL.length).assertEqual(8);
      expect(BotAvatarColors.ALL.length).assertEqual(12);
      expect(BotAvatarColors.DEFAULT).assertEqual('#52647a');
      expect(BotAvatarSpec.isFaceToken(' f:orb:calm')).assertTrue();
      expect(BotAvatarSpec.isFaceToken('🎨')).assertFalse();
    });

    it('resolves /api/bots/pictures/:id from f: tokens and legacy pic: tokens', 0, () => {
      const id = '0123456789abcdef0123456789abcdef';
      expect(AvatarStyle.picturePath(`f:pebble:calm:${id}`)).assertEqual(`/api/bots/pictures/${id}`);
      expect(AvatarStyle.picturePath(`pic:${id}`)).assertEqual(`/api/bots/pictures/${id}`);
      expect(AvatarStyle.pictureId(`f:pebble:calm:${id}`)).assertEqual(id);
      expect(AvatarStyle.picturePath('f:pebble:calm')).assertEqual('');
      expect(AvatarStyle.picturePath('f:pebble:calm:../other')).assertEqual('');
      expect(AvatarStyle.picturePath(`f:pebble:calm:${id.toUpperCase()}`)).assertEqual('');
      expect(AvatarStyle.isPictureId(id)).assertTrue();
      expect(AvatarStyle.isPictureId('0123')).assertFalse();
    });

    it('builds the PUT /api/bots/:id profile body with null for cleared fields', 0, () => {
      const bot = PersonalBot.from(obj('{"id":"b1","slug":"writer","name":"Writer","title":"Docs editor","avatar":"f:orb:calm","color":"#565e8a","description":"Writes","model":"p:m","dailyBudgetUsd":2.5,"enabled":true}'));
      expect(bot !== undefined).assertTrue();
      if (bot === undefined) {
        return;
      }
      const draft = BotProfileDraft.from(bot);
      expect(draft.budgetText).assertEqual('2.5');
      expect(draft.title).assertEqual('Docs editor');
      draft.name = '  Writer 2 ';
      draft.avatar = '';
      draft.color = '';
      draft.model = '';
      draft.description = ' Writes docs ';
      draft.title = '  Senior editor  ';
      draft.budgetText = '';
      const body = draft.body();
      expect(body['name']).assertEqual('Writer 2');
      expect(body['description']).assertEqual('Writes docs');
      expect(body['title']).assertEqual('Senior editor');
      expect(body['avatar'] === null).assertTrue();
      expect(body['color'] === null).assertTrue();
      expect(body['model'] === null).assertTrue();
      expect(body['dailyBudgetUsd'] === null).assertTrue();
      // JSON.stringify must write the explicit nulls the host's Clear* flags read.
      const text = JSON.stringify(body);
      expect(text.includes('"avatar":null')).assertTrue();
      expect(text.includes('"dailyBudgetUsd":null')).assertTrue();
      draft.title = '';
      expect(JSON.stringify(draft.body()).includes('"title":null')).assertTrue();
      // A negative budget is left out, a zero one sent.
      draft.avatar = 'f:orb:happy';
      draft.color = '#735f84';
      draft.model = 'p:m';
      draft.budgetText = '0';
      const kept = draft.body();
      expect(kept['avatar']).assertEqual('f:orb:happy');
      expect(kept['color']).assertEqual('#735f84');
      expect(kept['model']).assertEqual('p:m');
      expect(kept['dailyBudgetUsd']).assertEqual(0);
      draft.budgetText = '-1';
      expect(draft.body()['dailyBudgetUsd'] === undefined).assertTrue();
    });

    it('sends updateBot, saveBotPicture and deleteBot to the real host routes', 0, async () => {
      const transport = new ScriptedTransport();
      const client = new BotsClient(transport);
      transport.queue(200, '{"id":"writer","slug":"writer","name":"Writer 2","avatar":"f:orb:calm","color":"#565e8a","description":"Writes docs","enabled":true}');
      const draft = new BotProfileDraft();
      draft.name = 'Writer 2';
      draft.avatar = 'f:orb:calm';
      draft.color = '#565e8a';
      draft.description = 'Writes docs';
      const updated = await client.updateBot('writer', draft);
      expect(transport.calls[0]).assertEqual('PUT /api/bots/writer');
      expect(updated.name).assertEqual('Writer 2');
      expect(transport.bodies[0].includes('"name":"Writer 2"')).assertTrue();

      // Picture upload: base64 body, id validated as 32 lowercase hex.
      const id = '0123456789abcdef0123456789abcdef';
      transport.queue(200, `{"id":"${id}"}`);
      const saved = await client.saveBotPicture(new Uint8Array([1, 2, 3, 4]));
      expect(transport.calls[1]).assertEqual('POST /api/bots/pictures');
      expect(transport.bodies[1]).assertEqual('{"data":"AQIDBA=="}');
      expect(saved).assertEqual(id);
      transport.queue(404, '{"error":"no"}');
      let message = '';
      try {
        await client.saveBotPicture(new Uint8Array([1]));
      } catch (e) {
        message = (e as Error).message;
      }
      expect(message.includes('Update Alma')).assertTrue();
      transport.queue(200, '{"id":"short"}');
      let bad = '';
      try {
        await client.saveBotPicture(new Uint8Array([1]));
      } catch (e) {
        bad = (e as Error).message;
      }
      expect(bad.length > 0).assertTrue();

      transport.queue(200, '{"ok":true}');
      await client.deleteBot('writer');
      expect(transport.calls[4]).assertEqual('DELETE /api/bots/writer');
    });

    it('encodes the picture upload bytes as standard base64', 0, () => {
      expect(BotsBase64.encode(new Uint8Array([]))).assertEqual('');
      expect(BotsBase64.encode(new Uint8Array([102]))).assertEqual('Zg==');
      expect(BotsBase64.encode(new Uint8Array([102, 111]))).assertEqual('Zm8=');
      expect(BotsBase64.encode(new Uint8Array([102, 111, 111]))).assertEqual('Zm9v');
      expect(BotsBase64.encode(new Uint8Array([251, 255]))).assertEqual('+/8=');
    });

    it('fetches bot picture bytes through the paired transport only for safe ids', 0, async () => {
      const transport = new ScriptedTransport();
      const client = new BotsClient(transport);
      const id = '0123456789abcdef0123456789abcdef';
      transport.queueBytes(200, new Uint8Array([1, 2, 3]));
      const bytes = await client.pictureBytes(`f:cloud:happy:${id}`);
      expect(transport.calls[0]).assertEqual(`GET /api/bots/pictures/${id}`);
      expect(bytes?.length).assertEqual(3);
      // An unsafe token never asks the host.
      const none = await client.pictureBytes('f:cloud:happy:../soul');
      expect(none === undefined).assertTrue();
      expect(transport.calls.length).assertEqual(1);
      transport.queue(404, '');
      expect((await client.pictureBytes(`f:cloud:happy:${id}`)) === undefined).assertTrue();
    });
  });

  describe('Memory wire and helpers', () => {
    it('parses the paged memories response with total and metadata', 0, () => {
      const rows: Record<string, Object>[] = [
        obj('{"id":"m1","content":"Prefers short updates","createdAt":"2026-12-27T01:00:00Z","metadata":{"tags":["preferences","style"],"durability":"permanent","accessCount":4}}'),
        obj('{"id":"m2"}')
      ];
      const page = PersonalMemoryPage.fromRows(rows, 12);
      expect(page.items.length).assertEqual(1);
      expect(page.items[0].tags.length).assertEqual(2);
      expect(page.items[0].permanent).assertTrue();
      expect(page.items[0].accessCount).assertEqual(4);
      expect(page.total).assertEqual(12);
      // A total below the loaded rows cannot shrink the count.
      expect(PersonalMemoryPage.fromRows([obj('{"id":"m1","content":"x"}')], 0).total).assertEqual(1);
    });

    it('parses the sleep status incl. last run and archive count', 0, () => {
      const sleep = MemorySleep.from(obj('{"sleeping":true,"currentRunId":null,"nextRunDate":"2026-12-29","lastRun":{"startedAt":"2026-12-27T03:00:00Z","completedAt":"2026-12-27T03:00:12Z","status":"completed"},"archiveCount":7}'));
      expect(sleep.sleeping).assertTrue();
      expect(sleep.nextRunDate).assertEqual('2026-12-29');
      expect(sleep.lastRunAt).assertEqual('2026-12-27T03:00:12Z');
      expect(sleep.archiveCount).assertEqual(7);
      const empty = MemorySleep.from(undefined);
      expect(empty.nextRunDate).assertEqual('');
      expect(empty.sleeping).assertFalse();
    });

    it('matches memories locally and guesses topics, headers and sentence splits', 0, () => {
      const travel = PersonalMemory.from(obj('{"id":"m1","content":"Booked the flight to Tokyo. Hotel is in Shinjuku.","createdAt":"2026-12-27T08:00:00Z","metadata":{"tags":["travel"]}}'));
      const plain = PersonalMemory.from(obj('{"id":"m2","content":"Prefers concise answers","metadata":{"tags":["style"]}}'));
      expect(travel !== undefined && plain !== undefined).assertTrue();
      if (travel === undefined || plain === undefined) {
        return;
      }
      expect(MemoryLook.topic(travel)).assertEqual('Travel');
      expect(MemoryLook.topic(plain)).assertEqual('Preferences');
      const now = new Date(2026, 11, 27, 12, 0, 0).getTime();
      expect(MemoryLook.header(travel, now)).assertEqual('Travel · Today');
      expect(MemoryLook.header(plain, now)).assertEqual('Preferences');
      const split = MemoryLook.split(travel.content);
      expect(split[0]).assertEqual('Booked the flight to Tokyo.');
      expect(split[1]).assertEqual('Hotel is in Shinjuku.');
      expect(MemoryLook.split('No ender here')[1]).assertEqual('');
      expect(MemoryLook.matches(travel, 'tokyo')).assertTrue();
      expect(MemoryLook.matches(travel, 'travel')).assertTrue();
      expect(MemoryLook.matches(travel, 'budget')).assertFalse();
      expect(MemoryLook.matches(travel, '  ')).assertTrue();
      expect(MemoryLook.isShort('short line')).assertTrue();
      expect(MemoryLook.isShort('a\nb')).assertFalse();
    });

    it('picks recent and kept memories as the phones do', 0, () => {
      const now = new Date(2026, 11, 27, 12, 0, 0).getTime();
      const hourAgo = new Date(now - 3600000).toISOString();
      const twoHoursAgo = new Date(now - 2 * 3600000).toISOString();
      const items = [
        PersonalMemory.from(obj(`{"id":"a","content":"New habit","createdAt":"${hourAgo}","metadata":{"accessCount":1}}`)),
        PersonalMemory.from(obj('{"id":"b","content":"Code block ```x```","createdAt":"' + twoHoursAgo + '"}')),
        PersonalMemory.from(obj('{"id":"c","content":"Always uses tabs","createdAt":"2026-01-01T00:00:00Z","metadata":{"durability":"permanent","accessCount":9}}')),
        PersonalMemory.from(obj('{"id":"d","content":"Likes tea","createdAt":"2026-02-01T00:00:00Z","metadata":{"accessCount":2}}')),
        PersonalMemory.from(obj('{"id":"e","content":"Long memory that spans more than ninety characters so it is not counted among the short kept lines at all"}'))
      ];
      const clean: PersonalMemory[] = [];
      for (const item of items) {
        if (item !== undefined) {
          clean.push(item);
        }
      }
      const recent = MemoryLook.recent(clean, now);
      expect(recent.length).assertEqual(1);
      expect(recent[0].id).assertEqual('a');
      const kept = MemoryLook.kept(clean, recent);
      // Permanent memories are the kept pool when any exist (iOS `kept`).
      expect(kept.length).assertEqual(1);
      expect(kept[0].id).assertEqual('c');
      expect(MemoryLook.newToday(clean, now)).assertEqual(2);
      // With no permanent rows, short non-recent rows order by access count.
      const shortOnly: PersonalMemory[] = [];
      for (const item of clean) {
        if (item.id !== 'c') {
          shortOnly.push(item);
        }
      }
      const fallback = MemoryLook.kept(shortOnly, recent);
      expect(fallback.length).assertEqual(1);
      expect(fallback[0].id).assertEqual('d');
    });

    it('sends memory list, edit, search, sleep and delete to the host routes', 0, async () => {
      const transport = new ScriptedTransport();
      const client = new BotsClient(transport);
      transport.queue(200, '{"items":[{"id":"m1","content":"Likes tea"},{"id":"m2","content":"Ships Fridays"}],"total":40}');
      const page = await client.memoryPage(300, 0);
      expect(transport.calls[0]).assertEqual('GET /api/memories?limit=300&offset=0');
      expect(page.items.length).assertEqual(2);
      expect(page.total).assertEqual(40);
      // The legacy flat array still parses.
      transport.queue(200, '[{"id":"m1","content":"Likes tea"}]');
      const flat = await client.memoryPage(8, 0);
      expect(flat.items.length).assertEqual(1);
      expect(flat.total).assertEqual(1);

      transport.queue(200, '{"id":"m1","content":"Prefers green tea","createdAt":"2026-12-27T01:00:00Z"}');
      const updated = await client.updateMemory('m1', 'Prefers green tea');
      expect(transport.calls[2]).assertEqual('PUT /api/memories/m1');
      expect(transport.bodies[2]).assertEqual('{"content":"Prefers green tea"}');
      expect(updated.content).assertEqual('Prefers green tea');

      transport.queue(200, '{"results":[{"id":"m2","content":"Ships Fridays"}],"originalQuery":"friday"}');
      const hits = await client.searchMemories('friday');
      expect(transport.calls[3]).assertEqual('POST /api/memories/search');
      expect(transport.bodies[3]).assertEqual('{"query":"friday","limit":10}');
      expect(hits.length).assertEqual(1);
      expect(hits[0].id).assertEqual('m2');

      transport.queue(200, '{"sleeping":false,"nextRunDate":"2026-12-29","archiveCount":3}');
      const sleep = await client.memorySleep();
      expect(transport.calls[4]).assertEqual('GET /api/memories/sleep/status');
      expect(sleep.nextRunDate).assertEqual('2026-12-29');

      // DELETE answers 204 with an empty body: a success, not an invalid response.
      transport.queue(204, '');
      await client.deleteMemory('m1');
      expect(transport.calls[5]).assertEqual('DELETE /api/memories/m1');
      // A 404 surfaces the host's error message with its status.
      transport.queue(404, '{"error":"Memory not found"}');
      let status = 0;
      let message = '';
      try {
        await client.deleteMemory('gone');
      } catch (e) {
        status = (e as BotsError).status;
        message = (e as Error).message;
      }
      expect(status).assertEqual(404);
      expect(message).assertEqual('Memory not found');

      transport.queue(200, '{"success":true}');
      await client.runMemorySleep();
      expect(transport.calls[7]).assertEqual('POST /api/memories/sleep/run');
      expect(transport.bodies[7]).assertEqual('{}');
    });
  });

  describe('Personal runs, approvals and rules', () => {
    it('parses runs with live milestone, summary, error and cost fallbacks', 0, () => {
      const running = PersonalRun.from(obj('{"id":"r1","kind":"dispatch","title":"Fix build","status":"running","threadId":"t1","startedAt":"2026-12-27T01:00:00Z","milestone":"Tests green","lastStep":"Running tests","costUsd":0.0123}'));
      const waiting = PersonalRun.from(obj('{"id":"r2","status":"waiting","summary":"Waiting on you","lastStep":"Step"}'));
      const done = PersonalRun.from(obj('{"id":"r3","status":"done","summary":"All good"}'));
      const failed = PersonalRun.from(obj('{"id":"r4","kind":"inbound","status":"failed","error":"Boom"}'));
      const unknown = PersonalRun.from(obj('{"id":"r5","status":"weird"}'));
      expect(running !== undefined && waiting !== undefined && done !== undefined && failed !== undefined && unknown !== undefined).assertTrue();
      if (running === undefined || waiting === undefined || done === undefined || failed === undefined || unknown === undefined) {
        return;
      }
      expect(running.isActive()).assertTrue();
      expect(running.progress).assertEqual('Tests green');
      expect(running.detail()).assertEqual('Tests green');
      expect(running.kindLabel()).assertEqual('Dispatched');
      expect(running.statusLabel()).assertEqual('Running');
      expect(waiting.isActive()).assertTrue();
      expect(waiting.detail()).assertEqual('Waiting on you');
      expect(waiting.statusLabel()).assertEqual('Waiting for you');
      expect(done.isActive()).assertFalse();
      expect(done.statusLabel()).assertEqual('Done');
      expect(failed.detail()).assertEqual('Boom');
      expect(failed.kindLabel()).assertEqual('Message');
      expect(failed.statusLabel()).assertEqual('Failed');
      expect(unknown.status).assertEqual('done');
      expect(PersonalRun.from(obj('{"title":"no id"}')) === undefined).assertTrue();
    });

    it('maps followed herdr chats into run terms and ages unknown agents', 0, () => {
      const now = Date.now();
      const minuteAgo = new Date(now - 60000).toISOString();
      const threeHoursAgo = new Date(now - 3 * 3600000).toISOString();
      const working = FollowedHerdrChat.from(obj('{"paneId":"p1","workspace":"hunch","agent":"claude","title":"","task":"Re-record clips","status":"working","startedAt":"2026-12-27T11:00:00Z"}'));
      const blocked = FollowedHerdrChat.from(obj('{"paneId":"p2","status":"blocked"}'));
      const unknownFresh = FollowedHerdrChat.from(obj(`{"paneId":"p3","status":"weird","activeAt":"${minuteAgo}"}`));
      const unknownOld = FollowedHerdrChat.from(obj(`{"paneId":"p4","status":"weird","startedAt":"${threeHoursAgo}"}`));
      const done = FollowedHerdrChat.from(obj('{"paneId":"p5","status":"idle"}'));
      expect(FollowedHerdrChat.from(obj('{"task":"no pane"}')) === undefined).assertTrue();
      expect(working !== undefined && blocked !== undefined && unknownFresh !== undefined && unknownOld !== undefined && done !== undefined).assertTrue();
      if (working === undefined || blocked === undefined || unknownFresh === undefined || unknownOld === undefined || done === undefined) {
        return;
      }
      expect(working.runStatus(now)).assertEqual('running');
      expect(blocked.runStatus(now)).assertEqual('waiting');
      expect(unknownFresh.runStatus(now)).assertEqual('running');
      expect(unknownOld.runStatus(now)).assertEqual('done');
      expect(done.runStatus(now)).assertEqual('done');
      expect(working.isActive(now)).assertTrue();
      expect(done.isActive(now)).assertFalse();
      expect(working.detail('Re-record clips', '12:00')).assertEqual('Herdr chat · hunch · 12:00');
      expect(working.detail('Other', '12:00')).assertEqual('Herdr chat · hunch · 12:00 — Re-record clips');
    });

    it('parses approvals, the activity payload and the extended overview', 0, () => {
      const activity = PersonalActivity.from(obj('{"runs":[{"id":"r1","status":"running"}],"approvals":[{"id":"a1","threadId":"t1","category":"send","action":"send mail to Sam","createdAt":"2026-12-27T01:00:00Z"},{"category":"no id"}],"herdrChats":[{"paneId":"p1","status":"working"}]}'));
      expect(activity.runs.length).assertEqual(1);
      expect(activity.approvals.length).assertEqual(1);
      expect(activity.approvals[0].categoryLabel()).assertEqual('Send messages as you');
      expect(activity.herdrChats.length).assertEqual(1);
      const bare = PersonalApproval.from(obj('{"id":"a2"}'));
      expect(bare?.categoryLabel()).assertEqual('Action');

      const overview = PersonalOverview.from(obj('{"threadId":"main","running":2,"pendingApprovals":1,"today":{"spentUsd":0.42,"budgetUsd":5,"over":false},"settings":{"reportResults":false,"proactive":true,"permissions":{"web":"ask"},"dailyBudgetUsd":5,"routing":{"email":true,"telegram":false,"notifications":true,"autoHandle":false}},"notifications":{"status":"needs_access","platform":"darwin"}}'));
      expect(overview.spentUsd).assertEqual(0.42);
      expect(overview.budgetUsd).assertEqual(5);
      expect(overview.overBudget).assertFalse();
      expect(overview.rules.web).assertEqual('ask');
      // Unspecified permissions keep the defaults: send/spend ask, the rest allow.
      expect(overview.rules.files).assertEqual('allow');
      expect(overview.rules.send).assertEqual('ask');
      expect(overview.rules.spend).assertEqual('ask');
      expect(overview.rules.routeEmail).assertTrue();
      expect(overview.rules.routeTelegram).assertFalse();
      expect(overview.rules.routeNotifications).assertTrue();
      expect(overview.rules.autoHandle).assertFalse();
      expect(overview.rules.reportResults).assertFalse();
      expect(overview.notificationStatus).assertEqual('needs_access');
      expect(overview.notificationPlatform).assertEqual('darwin');
      expect(PersonalRules.label('spend')).assertEqual('Buy, pay or book');
      expect(PersonalRuleMode.label('ask')).assertEqual('Ask first');
      expect(PersonalRuleMode.label('never')).assertEqual('Never');
      expect(PersonalRuleMode.label('other')).assertEqual('Allow');
      expect(PersonalMoney.format(0.004)).assertEqual('$0.004');
      expect(PersonalMoney.format(0.5)).assertEqual('$0.50');
      expect(PersonalMoney.format(0)).assertEqual('$0.00');
      expect(PersonalMoney.format(12.345)).assertEqual('$12.35');
    });

    it('parses Today rows with routing ids, failure detail and files', 0, () => {
      const row = PersonalTodayRow.from(obj('{"id":"approval:1","kind":"approval","title":"Morning review","status":"pending","summary":"Approve send","at":"2026-12-27T01:00:00Z","approvalId":"a1","messageId":"m1","runThreadId":"t2","herdrPaneId":"p1","failure":"rateLimit","retries":2,"files":[{"path":"/Users/me/out/01.mp4","title":"01.mp4","description":"First clip"},{"path":"/Users/me/out/02.mp4"},{"title":"no path"}]}'));
      expect(row !== undefined).assertTrue();
      if (row === undefined) {
        return;
      }
      expect(row.kindLabel()).assertEqual('Needs your OK');
      expect(row.messageId).assertEqual('m1');
      expect(row.runThreadId).assertEqual('t2');
      expect(row.herdrPaneId).assertEqual('p1');
      expect(row.failure).assertEqual('rateLimit');
      expect(row.retries).assertEqual(2);
      expect(row.files.length).assertEqual(2);
      expect(row.files[0].name).assertEqual('01.mp4');
      expect(row.files[1].name).assertEqual('02.mp4');
      expect(PersonalTodayRow.from(obj('{"title":"no id"}')) === undefined).assertTrue();
    });

    it('reads /api/personal/runs, one run by id (404 missing) and decides approvals', 0, async () => {
      const transport = new ScriptedTransport();
      const client = new BotsClient(transport);
      transport.queue(200, '{"runs":[{"id":"r1","title":"Daily","status":"done"}],"approvals":[{"id":"a1","category":"spend","action":"buy"}],"herdrChats":[]}');
      const activity = await client.personalActivity(50);
      expect(transport.calls[0]).assertEqual('GET /api/personal/runs?limit=50');
      expect(activity.runs.length).assertEqual(1);
      expect(activity.approvals.length).assertEqual(1);

      transport.queue(200, '{"id":"r1","title":"Daily live","status":"running","threadId":"t1"}');
      const found: RunLookup = await client.personalRun('r1');
      expect(transport.calls[1]).assertEqual('GET /api/personal/runs/r1');
      expect(found.run?.title).assertEqual('Daily live');
      expect(found.run?.threadId).assertEqual('t1');
      // 404: the host no longer keeps the run.
      transport.queue(404, '{"error":"No such run"}');
      const gone = await client.personalRun('r9');
      expect(gone.missing).assertTrue();
      expect(gone.run === undefined).assertTrue();
      // A network failure is failed, not missing.
      const failed = await new BotsClient(new RejectingTransport()).personalRun('r9');
      expect(failed.failed).assertTrue();
      expect(failed.missing).assertFalse();

      transport.queue(200, '{"id":"a1","status":"approved"}');
      await client.decidePersonal('a1', true);
      expect(transport.calls[3]).assertEqual('POST /api/personal/approvals/a1');
      expect(transport.bodies[3]).assertEqual('{"decision":"approve"}');
      transport.queue(200, '{"id":"a2","status":"denied"}');
      await client.decidePersonal('a2', false);
      expect(transport.bodies[4]).assertEqual('{"decision":"deny"}');
      // A 409 (already decided) carries the host's message.
      transport.queue(409, '{"error":"Already approved"}');
      let message = '';
      try {
        await client.decidePersonal('a1', true);
      } catch (e) {
        message = (e as Error).message;
      }
      expect(message).assertEqual('Already approved');

      transport.queue(200, '{"threadId":"main","running":1,"pendingApprovals":0}');
      const patch: Record<string, Object> = {};
      patch['proactive'] = false;
      const overview = await client.updatePersonalRules(patch);
      expect(transport.calls[6]).assertEqual('PUT /api/personal/settings');
      expect(transport.bodies[6]).assertEqual('{"proactive":false}');
      expect(overview.running).assertEqual(1);
    });
  });
}

/** A transport whose every fetch rejects, like a tunnel that dropped. */
class RejectingTransport implements HostTransport {
  getState(): string { return 'closed'; }
  connect(): Promise<void> { return Promise.resolve(); }
  ready(): Promise<void> { return Promise.resolve(); }
  resumeAfterForeground(awayMs: number): Promise<boolean> { return Promise.resolve(false); }
  close(): void {}
  fetch(method: string, path: string, headers: Map<string, string>, body?: Uint8Array): Promise<TunnelHttpResponse> {
    return Promise.reject(new Error('offline'));
  }
  openWebSocket(path: string): SocketLike {
    throw new Error('offline');
  }
}
