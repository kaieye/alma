import { describe, it, expect } from '@ohos/hypium';
import {
  AppSettings,
  BackgroundModelInfo,
  BackgroundModelKind,
  CodingAgent,
  DesktopUpdate,
  Feature,
  ModelLike,
  PluginCommandInfo,
  PromptInfo,
  ReferenceKindInfo,
  SettingsPatch,
  TrashedThread,
  TrashList
} from '../../main/ets/core/settings/AppSettings';

function obj(entries: Array<[string, Object]>): Record<string, Object> {
  const out: Record<string, Object> = {};
  for (const pair of entries) {
    out[pair[0]] = pair[1];
  }
  return out;
}

/**
 * The pure settings logic both clients share: AppSettings parsing, Features,
 * Background models, the update status, coding agents and Recently Deleted.
 */
export default function appSettingsTest() {
  describe('AppSettings', () => {
    it('parses the settings document with the same defaults as both clients', 0, () => {
      const empty = AppSettings.from(undefined);
      expect(empty.theme).assertEqual('system');
      expect(empty.language).assertEqual('en');
      expect(empty.favoriteModels.length).assertEqual(0);
      expect(empty.hiddenFeatures.length).assertEqual(0);
      expect(empty.autoCollapseReasoning).assertFalse();
      expect(empty.projectThreadSort).assertEqual('recent');
      expect(empty.muteLeadChildNotifications).assertTrue();
      expect(empty.notifyLeadChildNeedsYou).assertTrue();
      expect(empty.toolModel).assertEqual(undefined);
      expect(empty.translationModel).assertEqual(undefined);
      expect(empty.skillExtractionEnabled).assertTrue();
      expect(empty.skillExtractionAutoSave).assertFalse();

      const parsed = AppSettings.from(obj([
        ['chat', obj([['defaultModel', 'openai:gpt-5'], ['autoCollapseReasoning', true]])],
        ['general', obj([['theme', 'dark'], ['language', 'zh'], ['hiddenFeatures', ['bots', 'terminal', 'futureFeature']]])],
        ['themeConfig', obj([['darkTheme', 'catppuccin'], ['lightTheme', 'paper']])],
        ['favoriteModels', ['a:b', 'c:d']],
        ['ui', obj([
          ['projectThreadSort', 'manual'],
          ['showLeadChildrenInUnread', true],
          ['foldLeadThreads', true],
          ['muteLeadChildNotifications', false],
          ['notifyLeadChildNeedsYou', false]
        ])],
        ['toolModel', obj([['model', 'provider:model']])],
        ['liveTranslation', obj([['model', 'other:model']])],
        ['skillExtraction', obj([['enabled', false], ['autoSave', true]])]
      ]));
      expect(parsed.defaultModel).assertEqual('openai:gpt-5');
      expect(parsed.theme).assertEqual('dark');
      expect(parsed.language).assertEqual('zh');
      expect(parsed.darkTheme).assertEqual('catppuccin');
      expect(parsed.lightTheme).assertEqual('paper');
      expect(parsed.favoriteModels.length).assertEqual(2);
      expect(parsed.hiddenFeatures.length).assertEqual(3);
      expect(parsed.autoCollapseReasoning).assertTrue();
      expect(parsed.projectThreadSort).assertEqual('manual');
      expect(parsed.showLeadChildrenInUnread).assertTrue();
      expect(parsed.foldLeadThreads).assertTrue();
      expect(parsed.muteLeadChildNotifications).assertFalse();
      expect(parsed.notifyLeadChildNeedsYou).assertFalse();
      expect(parsed.toolModel).assertEqual('provider:model');
      expect(parsed.translationModel).assertEqual('other:model');
      expect(parsed.skillExtractionEnabled).assertFalse();
      expect(parsed.skillExtractionAutoSave).assertTrue();
    });

    it('treats an empty background model string as none and normalizes the theme', 0, () => {
      const parsed = AppSettings.from(obj([
        ['general', obj([['theme', 'soft-dark']])],
        ['toolModel', obj([['model', '']])],
        ['liveTranslation', obj([['model', '']])]
      ]));
      expect(parsed.theme).assertEqual('system');
      expect(parsed.toolModel).assertEqual(undefined);
      expect(parsed.translationModel).assertEqual(undefined);
      expect(AppSettings.themeValue('light')).assertEqual('light');
      expect(AppSettings.themeValue('dark')).assertEqual('dark');
      expect(AppSettings.themeValue('bogus')).assertEqual('system');
    });

    it('copies with hidden features, theme and background model replaced', 0, () => {
      const base = AppSettings.from(obj([['general', obj([['hiddenFeatures', ['a']]])]]));
      const next = base.withHiddenFeatures(['b', 'c']);
      expect(next.hiddenFeatures.join(',')).assertEqual('b,c');
      // The original is untouched.
      expect(base.hiddenFeatures.join(',')).assertEqual('a');
      const themed = base.withTheme('light');
      expect(themed.theme).assertEqual('light');
      expect(base.theme).assertEqual('system');
      const tool = base.withBackgroundModel(BackgroundModelKind.Tool, 'p:m');
      expect(tool.toolModel).assertEqual('p:m');
      expect(tool.translationModel).assertEqual(undefined);
      const cleared = tool.withBackgroundModel(BackgroundModelKind.Tool, undefined);
      expect(cleared.toolModel).assertEqual(undefined);
      const translation = base.withBackgroundModel(BackgroundModelKind.Translation, 'x:y');
      expect(translation.translationModel).assertEqual('x:y');
      expect(translation.toolModel).assertEqual(undefined);
    });

    it('builds the PUT /api/settings patches each page sends', 0, () => {
      const theme = SettingsPatch.generalTheme('dark');
      const general = theme['general'] as Record<string, Object>;
      expect(general['theme']).assertEqual('dark');
      expect(theme['general'] !== undefined).assertTrue();

      const hidden = SettingsPatch.hiddenFeatures(['x', 'y']);
      const g2 = hidden['general'] as Record<string, Object>;
      expect((g2['hiddenFeatures'] as string[]).join(',')).assertEqual('x,y');

      const ui = SettingsPatch.uiSwitch('foldLeadThreads', true);
      const u = ui['ui'] as Record<string, Object>;
      expect(u['foldLeadThreads']).assertTrue();

      const skill = SettingsPatch.skillExtraction('autoSave', true);
      const se = skill['skillExtraction'] as Record<string, Object>;
      expect(se['autoSave']).assertTrue();

      // Background model body keeps the group's other keys: just the one key.
      const body = BackgroundModelInfo.body(BackgroundModelKind.Translation, 'p:m');
      const group = body['liveTranslation'] as Record<string, Object>;
      expect(group['model']).assertEqual('p:m');
      expect(Object.keys(body).length).assertEqual(1);
      const clear = BackgroundModelInfo.body(BackgroundModelKind.Tool, undefined);
      const cleared = clear['toolModel'] as Record<string, Object>;
      expect(cleared['model']).assertEqual('');
    });

    it('names background models with fallback to the id without the provider', 0, () => {
      const models: ModelLike[] = [new ModelLike('openai:gpt-5', 'GPT-5'), new ModelLike('x:y', '')];
      expect(BackgroundModelInfo.modelName('openai:gpt-5', models)).assertEqual('GPT-5');
      expect(BackgroundModelInfo.modelName('other:model', models)).assertEqual('model');
      expect(BackgroundModelInfo.modelName('nocolon', models)).assertEqual('nocolon');
      expect(BackgroundModelInfo.modelName('x:y', models)).assertEqual('x:y');
      expect(BackgroundModelInfo.of(BackgroundModelKind.Tool).title).assertEqual('Tool Model');
      expect(BackgroundModelInfo.of(BackgroundModelKind.Tool).none).assertEqual('Automatic');
      expect(BackgroundModelInfo.of(BackgroundModelKind.Translation).title).assertEqual('Model');
      expect(BackgroundModelInfo.of(BackgroundModelKind.Translation).none).assertEqual('Tool Model');
      expect(BackgroundModelInfo.of(BackgroundModelKind.Translation).pageTitle).assertEqual('Live translation');
      expect(BackgroundModelInfo.all().length).assertEqual(2);
    });

    it('computes the background model value in the settings list', 0, () => {
      const models: ModelLike[] = [new ModelLike('openai:gpt-5', 'GPT-5')];
      const none = new AppSettings();
      expect(BackgroundModelInfo.value(BackgroundModelKind.Tool, none, models)).assertEqual('Automatic');
      expect(BackgroundModelInfo.value(BackgroundModelKind.Translation, none, models)).assertEqual('Tool Model');
      const set = none.withBackgroundModel(BackgroundModelKind.Tool, 'openai:gpt-5');
      expect(BackgroundModelInfo.value(BackgroundModelKind.Tool, set, models)).assertEqual('GPT-5');
      const unknown = none.withBackgroundModel(BackgroundModelKind.Translation, 'foo:bar');
      expect(BackgroundModelInfo.value(BackgroundModelKind.Translation, unknown, models)).assertEqual('bar');
    });
  });

  describe('Features', () => {
    it('lists the phone features including GTD and Voice input in the three groups', 0, () => {
      expect(Feature.all().length).assertEqual(16);
      const groups = Feature.groups();
      expect(groups.length).assertEqual(3);
      expect(groups[0].title).assertEqual('Lists');
      expect(groups[0].items.length).assertEqual(5);
      expect(groups[1].title).assertEqual('Chat');
      expect(groups[1].items.length).assertEqual(6);
      expect(groups[2].title).assertEqual('Tools');
      expect(groups[2].items.length).assertEqual(5);
      expect(Feature.SideChat.id).assertEqual('sideChat');
      expect(Feature.Ship.id).assertEqual('ship');
      expect(Feature.Legion.label).assertEqual('Legion');
      expect(Feature.ScheduledSend.id).assertEqual('scheduledSend');
      expect(Feature.ScheduledSend.label).assertEqual('Schedule a Send');
      expect(Feature.Gtd.id).assertEqual('gtd');
      expect(Feature.VoiceInput.id).assertEqual('voiceInput');
    });

    it('sets one feature shown or hidden without touching other ids', 0, () => {
      const hidden = ['bots', 'futureFeature'];
      const shown = Feature.setting(Feature.Bots, true, hidden);
      expect(shown.join(',')).assertEqual('futureFeature');
      const restored = Feature.setting(Feature.Bots, false, shown);
      expect(restored.length).assertEqual(2);
      expect(restored.indexOf('bots') >= 0).assertTrue();
      expect(restored.indexOf('futureFeature') >= 0).assertTrue();
      // Setting again does not duplicate.
      const again = Feature.setting(Feature.Bots, false, restored);
      expect(again.length).assertEqual(2);
    });

    it('counts and summarizes hidden features from the phone\'s own list only', 0, () => {
      expect(Feature.hiddenCount([])).assertEqual(0);
      expect(Feature.summary([])).assertEqual('All');
      expect(Feature.hiddenCount(['bots', 'terminal', 'futureFeature'])).assertEqual(2);
      expect(Feature.summary(['bots', 'terminal', 'futureFeature'])).assertEqual('2 hidden');
      expect(Feature.shows(['bots'], 'bots')).assertFalse();
      expect(Feature.shows(['bots'], 'terminal')).assertTrue();
    });
  });

  describe('DesktopUpdate', () => {
    it('parses the status document', 0, () => {
      const idle = DesktopUpdate.from(undefined);
      expect(idle.status).assertEqual('idle');
      expect(idle.supported).assertFalse();
      expect(idle.canCheck()).assertFalse();
      const update = DesktopUpdate.from(obj([
        ['version', '0.4.500'],
        ['autoUpdateSupported', true],
        ['autoUpdateStatus', obj([['status', 'update-available'], ['version', '0.4.510'], ['percent', 42]])]
      ]));
      expect(update.current).assertEqual('0.4.500');
      expect(update.status).assertEqual('update-available');
      expect(update.version).assertEqual('0.4.510');
      expect(update.percent).assertEqual(42);
      expect(update.supported).assertTrue();
      expect(update.available()).assertTrue();
      expect(update.ready()).assertFalse();
      expect(update.downloading()).assertFalse();
      expect(update.checking()).assertFalse();
      expect(update.canCheck()).assertFalse();
      expect(update.needsAttention()).assertTrue();
      expect(update.rowTitle()).assertEqual('Download Update');
    });

    it('decides each status word and what the row says', 0, () => {
      const base = new DesktopUpdate();
      base.supported = true;
      base.current = '1.0';
      expect(base.canCheck()).assertTrue();
      expect(base.rowTitle()).assertEqual('Check for Updates');
      expect(base.needsAttention()).assertFalse();

      const ready = new DesktopUpdate();
      ready.supported = true;
      ready.status = 'update-downloaded';
      ready.version = '2.0';
      expect(ready.ready()).assertTrue();
      expect(ready.rowTitle()).assertEqual('Restart to Update');
      expect(ready.needsAttention()).assertTrue();
      expect(ready.canCheck()).assertFalse();

      const downloading = new DesktopUpdate();
      downloading.supported = true;
      downloading.status = 'downloading';
      downloading.percent = 50;
      expect(downloading.downloading()).assertTrue();
      expect(downloading.rowTitle()).assertEqual('Downloading Update');

      const checking = new DesktopUpdate();
      checking.supported = true;
      checking.status = 'checking';
      expect(checking.checking()).assertTrue();
      expect(checking.canCheck()).assertTrue(); // checking is still checkable per `canCheck` (not ready/available/downloading)
      expect(checking.rowTitle()).assertEqual('Checking…');

      const upToDate = new DesktopUpdate();
      upToDate.supported = true;
      upToDate.status = 'update-not-available';
      expect(upToDate.upToDate()).assertTrue();
      expect(upToDate.rowTitle()).assertEqual('Up to date');

      const unsupported = new DesktopUpdate();
      expect(unsupported.canCheck()).assertFalse();
      expect(unsupported.rowTitle()).assertEqual('');
    });
  });

  describe('CodingAgent', () => {
    it('parses an agent row and maps the known kinds to their titles', 0, () => {
      const raw = obj([
        ['kind', 'claude'], ['installed', true], ['installable', true],
        ['version', '1.0.0'], ['latest', '1.1.0'], ['update', true], ['phase', '']
      ]);
      const agent = CodingAgent.from(raw);
      expect(agent !== undefined).assertTrue();
      if (agent !== undefined) {
        expect(agent.kind).assertEqual('claude');
        expect(agent.name).assertEqual('Claude Code');
        expect(agent.versionText()).assertEqual('1.0.0 → 1.1.0');
        expect(agent.actionLabel()).assertEqual('Update');
        expect(agent.busy()).assertFalse();
        expect(agent.failed()).assertFalse();
      }
      expect(CodingAgent.from(obj([['installed', true]]))).assertEqual(undefined);
      const unknown = CodingAgent.from(obj([['kind', 'mycli'], ['name', 'My CLI'], ['installable', true]]));
      if (unknown !== undefined) {
        expect(unknown.name).assertEqual('My CLI');
        expect(unknown.actionLabel()).assertEqual('Install');
      }
      expect(CodingAgent.titleOf('codex')).assertEqual('Codex');
      expect(CodingAgent.titleOf('agy')).assertEqual('Antigravity');
      expect(CodingAgent.titleOf('unknown')).assertEqual(undefined);
    });

    it('words each failure code as the desktop does', 0, () => {
      const network = CodingAgent.from(obj([['kind', 'claude'], ['phase', 'failed'], ['code', 'network']]));
      if (network !== undefined) {
        expect(network.failed()).assertTrue();
        expect(network.failure().title).assertEqual("Couldn't reach the download server");
        expect(network.actionLabel()).assertEqual('Try Again');
      }
      const region = CodingAgent.from(obj([['kind', 'claude'], ['phase', 'failed'], ['code', 'region']]));
      if (region !== undefined) {
        expect(region.failure().title).assertEqual("Claude Code isn't available in your region");
      }
      const needs = CodingAgent.from(obj([['kind', 'claude'], ['phase', 'failed'], ['code', 'needs'], ['error', 'missing node']]));
      if (needs !== undefined) {
        expect(needs.failure().hint).assertEqual('missing node');
      }
      const other = CodingAgent.from(obj([['kind', 'claude'], ['phase', 'failed'], ['code', 'weird'], ['error', 'boom']]));
      if (other !== undefined) {
        expect(other.failure().title).assertEqual('Something went wrong');
        expect(other.failure().hint).assertEqual('boom');
      }
      expect(CodingAgent.kindOrder().length).assertEqual(10);
    });

    it('labels a busy agent phase', 0, () => {
      const queued = CodingAgent.from(obj([['kind', 'claude'], ['phase', 'queued']]));
      if (queued !== undefined) {
        expect(queued.busy()).assertTrue();
        expect(queued.phaseLabel()).assertEqual('Waiting');
        expect(queued.actionLabel()).assertEqual('');
      }
      const installing = CodingAgent.from(obj([['kind', 'codex'], ['phase', 'installing'], ['progress', 0.42]]));
      if (installing !== undefined) {
        expect(installing.phaseLabel()).assertEqual('42%');
        expect(installing.actionLabel()).assertEqual('');
      }
      const heading = CodingAgent.from(obj([['kind', 'codex'], ['phase', 'installing']]));
      if (heading !== undefined) {
        expect(heading.phaseLabel()).assertEqual('Installing');
      }
      const updating = CodingAgent.from(obj([['kind', 'codex'], ['phase', 'updating']]));
      if (updating !== undefined) {
        expect(updating.phaseLabel()).assertEqual('Updating');
      }
    });

    it('sorts installed first, then known order, and hides rows with nothing to do', 0, () => {
      const a = CodingAgent.from(obj([['kind', 'codex'], ['installed', true], ['installable', false]]));
      const b = CodingAgent.from(obj([['kind', 'claude'], ['installed', true]]));
      const c = CodingAgent.from(obj([['kind', 'amp'], ['installable', true]]));
      const hidden = CodingAgent.from(obj([['kind', 'pi'], ['installed', false], ['installable', false]]));
      const sorted = CodingAgent.sorted([a!, b!, c!, hidden!]);
      expect(sorted.length).assertEqual(3);
      // claude before codex (kind order), both before amp (not installed)
      expect(sorted[0].kind).assertEqual('claude');
      expect(sorted[1].kind).assertEqual('codex');
      expect(sorted[2].kind).assertEqual('amp');
    });
  });

  describe('Recently Deleted', () => {
    it('parses trashed threads, newest deleted first', 0, () => {
      const json = obj([
        ['threads', [
          obj([['id', 't1'], ['title', 'Older'], ['deletedAt', '2026-12-01T10:00:00.000Z'], ['expiresAt', '2026-12-31T10:00:00.000Z'], ['messageCount', 3]]),
          obj([['id', 't2'], ['title', ''], ['deletedAt', '2026-12-10T10:00:00.000Z']]),
          obj([['title', 'No id']])
        ]]
      ]);
      const list = TrashedThread.list(json);
      expect(list.length).assertEqual(2);
      expect(list[0].id).assertEqual('t2');
      expect(list[0].displayTitle()).assertEqual('Untitled');
      expect(list[1].id).assertEqual('t1');
      expect(list[1].messageCount).assertEqual(3);
      expect(TrashedThread.list(undefined).length).assertEqual(0);
      const list2 = new TrashList();
      expect(list2.supported).assertTrue();
      expect(list2.threads.length).assertEqual(0);
    });

    it('counts days left, rounded up, never under one, defaulting to 30 days', 0, () => {
      const t = TrashedThread.from(obj([['id', 't1'], ['deletedAt', '2026-12-01T00:00:00.000Z'], ['expiresAt', '2026-12-31T00:00:00.000Z']]));
      expect(t !== undefined).assertTrue();
      if (t !== undefined) {
        const end = Date.parse('2026-12-31T00:00:00.000Z');
        expect(t.daysLeft(end)).assertEqual(1); // exactly at expiry, still "1 day left"
        expect(t.daysLeft(end - 24 * 60 * 60 * 1000)).assertEqual(1);
        expect(t.daysLeft(end - 24 * 60 * 60 * 1000 - 1)).assertEqual(2);
        expect(t.daysLeft(end - 30 * 24 * 60 * 60 * 1000)).assertEqual(30);
        expect(t.daysLeft(end + 5 * 24 * 60 * 60 * 1000)).assertEqual(1);
      }
      // No expiresAt: derived from deletedAt + 30 days.
      const derived = TrashedThread.from(obj([['id', 't2'], ['deletedAt', '2026-12-01T00:00:00.000Z']]));
      if (derived !== undefined) {
        const deleted = Date.parse('2026-12-01T00:00:00.000Z');
        expect(derived.daysLeft(deleted)).assertEqual(30);
      }
      expect(TrashedThread.daysLeftLabel(1)).assertEqual('1 day left');
      expect(TrashedThread.daysLeftLabel(12)).assertEqual('12 days left');
      expect(TrashedThread.parseIso('not-a-date')).assertEqual(undefined);
      expect(TrashedThread.parseIso(undefined)).assertEqual(undefined);
    });
  });

  describe('Prompts / commands / refs', () => {
    it('parses prompts and skips rows without an id or name', 0, () => {
      const prompt = PromptInfo.from(obj([['id', 'p1'], ['name', 'Fix bugs'], ['content', 'Find bugs']]));
      expect(prompt !== undefined).assertTrue();
      if (prompt !== undefined) {
        expect(prompt.id).assertEqual('p1');
        expect(prompt.name).assertEqual('Fix bugs');
        expect(prompt.content).assertEqual('Find bugs');
      }
      expect(PromptInfo.from(obj([['name', 'No id']]))).assertEqual(undefined);
      expect(PromptInfo.from(obj([['id', 'p2']]))).assertEqual(undefined);
    });

    it('parses plugin commands and picks the name/subtitle fallbacks', 0, () => {
      const command = PluginCommandInfo.from(obj([['id', 'c1'], ['title', 'Deploy'], ['description', 'Ship it']]));
      if (command !== undefined) {
        expect(command.name()).assertEqual('Deploy');
        expect(command.subtitle()).assertEqual('Ship it');
      }
      const bare = PluginCommandInfo.from(obj([['id', 'c2']]));
      if (bare !== undefined) {
        expect(bare.name()).assertEqual('c2');
        expect(bare.subtitle()).assertEqual(undefined);
      }
      expect(PluginCommandInfo.from(obj([['title', 'No id']]))).assertEqual(undefined);
    });

    it('parses reference kinds and their scope labels', 0, () => {
      const kind = ReferenceKindInfo.from(obj([
        ['kind', 'file'], ['label', 'Files'], ['prefixes', ['@', '#']], ['order', 2], ['scope', 'project'], ['available', false]
      ]));
      if (kind !== undefined) {
        expect(kind.kind).assertEqual('file');
        expect(kind.label).assertEqual('Files');
        expect(kind.prefixes.length).assertEqual(2);
        expect(kind.order).assertEqual(2);
        expect(kind.scopeLabel()).assertEqual('project');
        expect(kind.available).assertFalse();
      }
      expect(ReferenceKindInfo.from(obj([['kind', 'x'], ['scope', 'thread']]))!.scopeLabel()).assertEqual('this chat');
      expect(ReferenceKindInfo.from(obj([['kind', 'x']]))!.scopeLabel()).assertEqual('everywhere');
      expect(ReferenceKindInfo.from(obj([['label', 'no kind']]))).assertEqual(undefined);
    });
  });
}
