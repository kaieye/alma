import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { Wire } from './HerdrModels';

/** One login the host can start an agent on (`GET /api/herdr/agents`). */
export class HerdrAccount {
  id: string = '';
  name: string = '';
  agent: string = '';

  static from(raw: Record<string, Object>): HerdrAccount | undefined {
    const id = Wire.str(raw, 'id');
    const name = Wire.str(raw, 'name');
    const agent = Wire.str(raw, 'agent');
    if (id === undefined || id.length === 0 || name === undefined || agent === undefined) return undefined;
    const out = new HerdrAccount();
    out.id = id;
    out.name = name;
    out.agent = agent;
    return out;
  }
}

export class HerdrInstalledAgents {
  installed: string[] = [];
  accounts: HerdrAccount[] = [];

  accountsFor(agent: string): HerdrAccount[] {
    return this.accounts.filter((account: HerdrAccount) => account.agent === agent);
  }
}

export class HerdrLaunchResult {
  paneID: string = '';
  promptError: string = '';
  typed: boolean = false;

  constructor(paneID: string, promptError: string = '', typed: boolean = false) {
    this.paneID = paneID;
    this.promptError = promptError;
    this.typed = typed;
  }
}

/** A fallback paste completed, but Enter did not confirm delivery. */
export class HerdrPromptDeliveryUnknown extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'HerdrPromptDeliveryUnknown';
  }
}

/** One uploaded file handed from the lazy launch composer to its pane. */
export class AgentLaunchAttachmentHandoff {
  id: string = '';
  name: string = '';
  mediaType: string = '';
  path: string = '';
  failed: boolean = false;

  constructor(name: string, mediaType: string, path: string, id: string = '', failed: boolean = false) {
    this.id = id;
    this.name = name;
    this.mediaType = mediaType;
    this.path = path;
    this.failed = failed;
  }
}

/** A single-use draft crossing from the launch page into its created pane. */
export class AgentLaunchHandoff {
  readonly token: string;
  readonly paneID: string;
  readonly text: string;
  readonly attachments: AgentLaunchAttachmentHandoff[];
  readonly notice: string;
  readonly typed: boolean;

  constructor(paneID: string, text: string, attachments: AgentLaunchAttachmentHandoff[], notice: string = '', typed: boolean = false) {
    this.token = `launch-${Date.now()}-${Math.floor(Math.random() * 1000000)}`;
    this.paneID = paneID;
    this.text = text;
    this.attachments = attachments.slice();
    this.notice = notice;
    this.typed = typed;
  }
}

/** The unsent composer content for one pane, like both mobile AgentComposerDrafts. */
export class AgentComposerDraft {
  readonly text: string;
  readonly attachments: AgentLaunchAttachmentHandoff[];

  constructor(text: string, attachments: AgentLaunchAttachmentHandoff[]) {
    this.text = text;
    this.attachments = attachments.slice();
  }
}

/** Keeps each herdr pane's text across app launches and its uploaded files while the app runs. */
export class AgentComposerDrafts {
  private static readonly PREFS_NAME: string = 'alma.herdr.composer';
  private static readonly TEXT_PREFIX: string = 'agent.composer.drafts.';
  private static readonly kept: Map<string, AgentComposerDraft> = new Map<string, AgentComposerDraft>();
  private static readonly textCache: Map<string, Map<string, string>> = new Map<string, Map<string, string>>();

  private static host(hostID: string): string {
    return hostID.trim().length > 0 ? hostID.trim() : 'active';
  }

  private static keptKey(hostID: string, paneID: string): string {
    return `${encodeURIComponent(AgentComposerDrafts.host(hostID))}/${encodeURIComponent(paneID)}`;
  }

  private static prefKey(hostID: string): string {
    return `${AgentComposerDrafts.TEXT_PREFIX}${encodeURIComponent(AgentComposerDrafts.host(hostID))}`;
  }

  private static texts(context: common.UIAbilityContext | undefined, hostID: string): Map<string, string> {
    const host = AgentComposerDrafts.host(hostID);
    const cached = AgentComposerDrafts.textCache.get(host);
    if (cached !== undefined) return cached;
    const out = new Map<string, string>();
    if (context !== undefined) {
      try {
        const store = preferences.getPreferencesSync(context, { name: AgentComposerDrafts.PREFS_NAME });
        const raw = String(store.getSync(AgentComposerDrafts.prefKey(host), '') ?? '');
        if (raw.length > 0) {
          const parsed = JSON.parse(raw) as Record<string, Object>;
          for (const paneID of Object.keys(parsed)) {
            const text = parsed[paneID];
            if (typeof text === 'string' && text.trim().length > 0) out.set(paneID, text);
          }
        }
      } catch (_e) {
        // A missing or unreadable preference must not block opening a pane.
      }
      AgentComposerDrafts.textCache.set(host, out);
    }
    return out;
  }

  static load(context: common.UIAbilityContext | undefined, hostID: string, paneID: string): AgentComposerDraft {
    const kept = AgentComposerDrafts.kept.get(AgentComposerDrafts.keptKey(hostID, paneID));
    if (kept !== undefined) return new AgentComposerDraft(kept.text, kept.attachments);
    return new AgentComposerDraft(AgentComposerDrafts.texts(context, hostID).get(paneID) ?? '', []);
  }

  static save(context: common.UIAbilityContext | undefined, hostID: string, paneID: string,
    text: string, attachments: AgentLaunchAttachmentHandoff[]): void {
    const key = AgentComposerDrafts.keptKey(hostID, paneID);
    if (text.length === 0 && attachments.length === 0) AgentComposerDrafts.kept.delete(key);
    else AgentComposerDrafts.kept.set(key, new AgentComposerDraft(text, attachments));

    const host = AgentComposerDrafts.host(hostID);
    const texts = AgentComposerDrafts.texts(context, host);
    if (text.trim().length === 0) texts.delete(paneID);
    else texts.set(paneID, text);
    if (context === undefined) return;
    const stored: Record<string, Object> = {};
    for (const id of texts.keys()) {
      const value = texts.get(id);
      if (value !== undefined) stored[id] = value;
    }
    try {
      const store = preferences.getPreferencesSync(context, { name: AgentComposerDrafts.PREFS_NAME });
      store.putSync(AgentComposerDrafts.prefKey(host), JSON.stringify(stored));
    } catch (_e) {
      // In-memory text and attachments still survive pane switches.
    }
  }

  static patchAttachment(context: common.UIAbilityContext | undefined, hostID: string, paneID: string,
    id: string, path: string, failed: boolean): void {
    if (id.length === 0) return;
    const key = AgentComposerDrafts.keptKey(hostID, paneID);
    const draft = AgentComposerDrafts.kept.get(key);
    if (draft === undefined) return;
    let found = false;
    const attachments = draft.attachments.map((file: AgentLaunchAttachmentHandoff) => {
      if (file.id !== id) return file;
      found = true;
      return new AgentLaunchAttachmentHandoff(file.name, file.mediaType, path, file.id, failed);
    });
    if (found) AgentComposerDrafts.save(context, hostID, paneID, draft.text, attachments);
  }
}

/** A model the computer can start an agent on. */
export class AgentLaunchModel {
  id: string = '';
  label: string = '';
  group: string = '';
  description: string = '';
  efforts: string[] | undefined = undefined;
  defaultEffort: string = '';

  title(): string {
    return this.label.trim().length > 0 ? this.label.trim() : this.id;
  }

  static from(raw: Record<string, Object>): AgentLaunchModel | undefined {
    const id = Wire.str(raw, 'id')?.trim() ?? '';
    if (id.length === 0) return undefined;
    const out = new AgentLaunchModel();
    out.id = id;
    out.label = Wire.str(raw, 'label') ?? '';
    out.group = Wire.str(raw, 'group') ?? '';
    out.description = Wire.str(raw, 'description')?.trim() ?? '';
    out.efforts = Wire.strings(raw, 'efforts');
    out.defaultEffort = Wire.str(raw, 'defaultEffort') ?? '';
    return out;
  }
}

export class AgentLaunchCurrent {
  model: string = '';
  effort: string = '';

  static from(raw: Record<string, Object> | undefined): AgentLaunchCurrent | undefined {
    if (raw === undefined) return undefined;
    const model = Wire.str(raw, 'model')?.trim() ?? '';
    const effort = Wire.str(raw, 'effort')?.trim().toLowerCase() ?? '';
    if (model.length === 0 && effort.length === 0) return undefined;
    const out = new AgentLaunchCurrent();
    out.model = model;
    out.effort = effort;
    return out;
  }
}

export class AgentLaunchPick {
  model: string = '';
  effort: string = '';
  custom: boolean = false;
  permissionMode: string = '';

  isDefault(): boolean {
    return this.model.length === 0 && this.effort.length === 0 && this.permissionMode.length === 0;
  }

  static from(raw: string): AgentLaunchPick | undefined {
    if (raw.length === 0) return undefined;
    try {
      const parsed = JSON.parse(raw) as Record<string, Object>;
      const pick = new AgentLaunchPick();
      pick.model = Wire.str(parsed, 'model') ?? '';
      pick.effort = Wire.str(parsed, 'effort') ?? '';
      pick.custom = Wire.bool(parsed, 'custom') === true;
      const permission = Wire.str(parsed, 'permissionMode') ?? '';
      pick.permissionMode = permission === 'ask' || permission === 'bypass' ? permission : '';
      return pick;
    } catch (_e) {
      return undefined;
    }
  }

  encode(): string {
    const out: Record<string, Object> = {};
    if (this.model.length > 0) out['model'] = this.model;
    if (this.effort.length > 0) out['effort'] = this.effort;
    if (this.custom) out['custom'] = true;
    if (this.permissionMode.length > 0) out['permissionMode'] = this.permissionMode;
    return JSON.stringify(out);
  }
}

/** `GET /api/herdr/models?agent=`: model, effort, current/default, launch
 *  flags, permission default and a possible model-listing problem. */
export class AgentLaunchCatalog {
  models: AgentLaunchModel[] = [];
  efforts: string[] = [];
  modelArgs: string[] | undefined = undefined;
  effortArgs: string[] | undefined = undefined;
  current: AgentLaunchCurrent | undefined = undefined;
  loading: boolean = false;
  defaultPermissionMode: string = '';
  canSwitch: boolean = false;
  problem: string = '';

  static from(raw: Record<string, Object> | undefined): AgentLaunchCatalog | undefined {
    if (raw === undefined || !Array.isArray(raw['models'])) return undefined;
    const out = new AgentLaunchCatalog();
    const seen = new Set<string>();
    for (const modelRaw of Wire.list(raw, 'models')) {
      const model = AgentLaunchModel.from(modelRaw);
      if (model !== undefined && !seen.has(model.id)) {
        seen.add(model.id);
        out.models.push(model);
      }
    }
    out.efforts = Wire.strings(raw, 'efforts') ?? [];
    const launch = Wire.obj(raw, 'launch');
    out.modelArgs = launch === undefined ? undefined : Wire.strings(launch, 'model');
    out.effortArgs = launch === undefined ? undefined : Wire.strings(launch, 'effort');
    out.current = AgentLaunchCurrent.from(Wire.obj(raw, 'current'));
    out.loading = Wire.bool(raw, 'loading') === true;
    const permission = Wire.str(raw, 'defaultPermissionMode') ?? '';
    out.defaultPermissionMode = permission === 'ask' || permission === 'bypass' ? permission : '';
    out.canSwitch = Wire.bool(raw, 'switch') === true;
    const problem = Wire.obj(raw, 'problem');
    if (problem !== undefined) {
      const code = Wire.str(problem, 'code') ?? '';
      const command = Wire.str(problem, 'command') ?? '';
      const detail = Wire.str(problem, 'detail') ?? '';
      if (code.length > 0 && command.length > 0) out.problem = `${command} · ${code}${detail.length > 0 ? `: ${detail}` : ''}`;
    }
    return out;
  }

  model(id: string): AgentLaunchModel | undefined {
    for (const model of this.models) if (model.id === id) return model;
    return undefined;
  }

  namedModel(modelID: string): AgentLaunchModel | undefined {
    const lower = modelID.toLowerCase();
    for (const model of this.models) {
      if (model.id.toLowerCase() === lower || model.title().toLowerCase() === lower) return model;
    }
    return undefined;
  }

  currentModelName(): string {
    if (this.current === undefined || this.current.model.length === 0) return '';
    return this.namedModel(this.current.model)?.title() ?? this.current.model;
  }

  effortOptions(modelID: string): string[] {
    const own = modelID.length > 0 ? this.model(modelID)?.efforts : this.namedModel(this.current?.model ?? '')?.efforts;
    return own ?? this.efforts;
  }

  currentEffort(modelID: string): string {
    const options = this.effortOptions(modelID);
    const current = this.current?.effort ?? '';
    if (current.length > 0 && options.indexOf(current) >= 0) return current;
    const model = modelID.length > 0 ? this.model(modelID) : this.namedModel(this.current?.model ?? '');
    const preferred = model?.defaultEffort ?? '';
    return preferred.length > 0 && (options.length === 0 || options.indexOf(preferred) >= 0) ? preferred : '';
  }

  canPickModel(): boolean {
    return this.modelArgs !== undefined && (this.models.length > 0 || (this.current?.model.length ?? 0) > 0);
  }

  canPickEffort(modelID: string): boolean {
    return this.effortArgs !== undefined && this.effortOptions(modelID).length > 0;
  }

  launchArgs(pick: AgentLaunchPick): string[] {
    const out: string[] = [];
    if (pick.model.length > 0 && this.modelArgs !== undefined && AgentLaunchCatalog.validModelID(pick.model)) {
      for (const arg of this.modelArgs) out.push(arg.replace('{model}', pick.model));
    }
    if (pick.effort.length > 0 && this.effortArgs !== undefined && this.effortOptions(pick.model).indexOf(pick.effort) >= 0) {
      for (const arg of this.effortArgs) out.push(arg.replace('{effort}', pick.effort));
    }
    return out;
  }

  /** Agy lists model-level pairs; a single model + effort flag is what its
   *  launch args accept. Keep the same family normalization as mobile. */
  agyNormalized(): AgentLaunchCatalog {
    if (this.models.length === 0) return this;
    const groups: AgentAgyGroup[] = [];
    for (const model of this.models) {
      const named = AgentLaunchCatalog.agyNameLevel(model);
      let group: AgentAgyGroup | undefined = undefined;
      for (const candidate of groups) if (candidate.name.toLowerCase() === named.name.toLowerCase()) group = candidate;
      if (group === undefined) {
        group = new AgentAgyGroup(named.name, AgentLaunchCatalog.agyBase(model.id), model.id);
        groups.push(group);
      }
      if (named.level.length > 0 && group.ids[named.level] === undefined) group.ids[named.level] = model.id;
    }
    const normalized = new AgentLaunchCatalog();
    normalized.efforts = this.efforts.slice();
    normalized.modelArgs = this.modelArgs;
    normalized.effortArgs = this.effortArgs;
    normalized.loading = this.loading;
    normalized.defaultPermissionMode = this.defaultPermissionMode;
    normalized.canSwitch = this.canSwitch;
    normalized.problem = this.problem;
    let currentModel = this.current?.model ?? '';
    let currentEffort = this.current?.effort ?? '';
    const splitCurrent = AgentLaunchCatalog.agySplit(currentModel);
    if (currentEffort.length === 0) currentEffort = splitCurrent.level;
    for (const group of groups) {
      const levels: string[] = [];
      for (const level of AgentLaunchCatalog.AGY_LEVELS) if (group.ids[level] !== undefined) levels.push(level);
      const row = new AgentLaunchModel();
      row.id = Object.keys(group.ids).length === 0 ? group.first : group.base;
      row.label = group.name;
      row.efforts = levels;
      row.defaultEffort = levels.indexOf('medium') >= 0 ? 'medium' : (levels[0] ?? '');
      normalized.models.push(row);
      if (currentModel.length > 0 && (group.first.toLowerCase() === currentModel.toLowerCase() ||
        group.base.toLowerCase() === currentModel.toLowerCase() || group.name.toLowerCase() === currentModel.toLowerCase() ||
        group.base.toLowerCase() === splitCurrent.name.toLowerCase() || group.name.toLowerCase() === splitCurrent.name.toLowerCase())) {
        currentModel = row.id;
      }
    }
    if (currentModel.length > 0 || currentEffort.length > 0) {
      normalized.current = new AgentLaunchCurrent();
      normalized.current.model = currentModel;
      normalized.current.effort = currentEffort;
    }
    return normalized;
  }

  static validModelID(id: string): boolean {
    if (id.length === 0 || id.startsWith('-') || id.length > 200) return false;
    for (let i = 0; i < id.length; i++) {
      const code = id.charCodeAt(i);
      if (code <= 32 || code === 127) return false;
    }
    return true;
  }

  static applyPermissionMode(mode: string, args: string[], agent: string): string[] {
    if (mode !== 'ask' && mode !== 'bypass') return args.slice();
    let cleaned = args.slice();
    if (agent === 'claude') {
      const out: string[] = [];
      for (let i = 0; i < cleaned.length; i++) {
        const arg = cleaned[i];
        if (arg === '--') { out.push(...cleaned.slice(i)); break; }
        if (arg === '--permission-mode' && i + 1 < cleaned.length) {
          const value = cleaned[i + 1].toLowerCase();
          if (mode === 'bypass' || value === 'bypasspermissions' || value === 'dontask' || value === 'auto') { i++; continue; }
          out.push(arg, cleaned[++i]);
          continue;
        }
        if (arg.startsWith('--permission-mode=')) {
          const value = arg.substring('--permission-mode='.length).toLowerCase();
          if (mode === 'bypass' || value === 'bypasspermissions' || value === 'dontask' || value === 'auto') continue;
        }
        if (arg === '--dangerously-skip-permissions') continue;
        out.push(arg);
      }
      cleaned = out;
    }
    if (mode === 'ask') {
      if (agent === 'omp' && !cleaned.some((arg: string) => arg === '--approval-mode' || arg.startsWith('--approval-mode='))) return ['--approval-mode', 'always-ask', ...cleaned];
      if (agent === 'devin' && !cleaned.some((arg: string) => arg === '--permission-mode' || arg.startsWith('--permission-mode='))) return ['--permission-mode', 'auto', ...cleaned];
      return cleaned;
    }
    const flags: Record<string, string[]> = {
      'claude': ['--dangerously-skip-permissions'], 'agy': ['--dangerously-skip-permissions'],
      'codex': ['--dangerously-bypass-approvals-and-sandbox'], 'omp': ['--auto-approve'],
      'pi': ['--approve'], 'opencode': ['--auto'], 'grok': ['--always-approve'],
      'devin': ['--permission-mode', 'dangerous'], 'amp': ['--dangerously-allow-all'], 'hermes': ['--yolo']
    };
    const add = flags[agent] ?? [];
    if (add.length === 0) return cleaned;
    const flag = add[0];
    if (cleaned.indexOf(flag) >= 0 || cleaned.some((arg: string) => arg.startsWith(`${flag}=`))) return cleaned;
    return cleaned.concat(add);
  }

  private static readonly AGY_LEVELS: string[] = ['none', 'low', 'medium', 'high', 'xhigh', 'max'];
  private static readonly AGY_LABEL_LEVEL: RegExp = /^(.*\S)\s*\(([A-Za-z]+)\)$/;
  private static readonly AGY_ID_LEVEL: RegExp = /^(.+)-([a-z]+)$/;

  private static agySplit(raw: string): AgentAgyNameLevel {
    const label = raw.match(AgentLaunchCatalog.AGY_LABEL_LEVEL);
    if (label !== null && label[2] !== undefined && AgentLaunchCatalog.AGY_LEVELS.indexOf(label[2].toLowerCase()) >= 0) {
      return new AgentAgyNameLevel(label[1].trim(), label[2].toLowerCase());
    }
    if (!/\s/.test(raw)) {
      const id = raw.match(AgentLaunchCatalog.AGY_ID_LEVEL);
      if (id !== null && id[2] !== undefined && AgentLaunchCatalog.AGY_LEVELS.indexOf(id[2]) >= 0) {
        return new AgentAgyNameLevel(id[1], id[2]);
      }
    }
    return new AgentAgyNameLevel(raw, '');
  }

  private static agyNameLevel(model: AgentLaunchModel): AgentAgyNameLevel {
    const label = model.label.trim();
    let name = label.length > 0 ? label : model.id;
    let level = '';
    const labelParts = label.match(AgentLaunchCatalog.AGY_LABEL_LEVEL);
    if (labelParts !== null && labelParts[2] !== undefined && AgentLaunchCatalog.AGY_LEVELS.indexOf(labelParts[2].toLowerCase()) >= 0) {
      name = labelParts[1];
      level = labelParts[2].toLowerCase();
    }
    const idParts = model.id.match(AgentLaunchCatalog.AGY_ID_LEVEL);
    if (idParts !== null && idParts[2] !== undefined && AgentLaunchCatalog.AGY_LEVELS.indexOf(idParts[2]) >= 0) {
      if (label.length === 0) name = idParts[1];
      if (level.length === 0) level = idParts[2];
    }
    return new AgentAgyNameLevel(name, level);
  }

  private static agyBase(id: string): string {
    const parts = id.match(AgentLaunchCatalog.AGY_ID_LEVEL);
    return parts !== null && parts[2] !== undefined && AgentLaunchCatalog.AGY_LEVELS.indexOf(parts[2]) >= 0 ? parts[1] : id;
  }
}

class AgentAgyGroup {
  name: string;
  base: string;
  first: string;
  ids: Record<string, string> = {};

  constructor(name: string, base: string, first: string) {
    this.name = name;
    this.base = base;
    this.first = first;
  }
}

class AgentAgyNameLevel {
  name: string;
  level: string;

  constructor(name: string, level: string) {
    this.name = name;
    this.level = level;
  }
}

/** The commands in the field are agent commands plus saved prompt templates. */
export class AgentLaunchCommand {
  name: string = '';
  description: string = '';
  hint: string = '';

  static from(raw: Record<string, Object>): AgentLaunchCommand | undefined {
    const name = Wire.str(raw, 'name');
    if (name === undefined || name.length === 0) return undefined;
    const out = new AgentLaunchCommand();
    out.name = name;
    out.description = Wire.str(raw, 'description') ?? '';
    out.hint = Wire.str(raw, 'hint') ?? '';
    return out;
  }

  static builtIn(agent: string): AgentLaunchCommand[] {
    const names: string[] = agent === 'claude' ? ['compact', 'clear', 'model', 'review', 'context', 'resume']
      : agent === 'codex' ? ['compact', 'new', 'model', 'review']
      : agent === 'pi' ? ['model', 'thinking', 'new', 'resume', 'compact', 'fork', 'clone', 'session', 'name', 'export', 'reload', 'quit']
      : agent === 'omp' ? ['model', 'switch', 'new', 'clear', 'compact', 'handoff', 'resume', 'retry', 'plan', 'goal', 'btw', 'queue', 'fast', 'context', 'usage', 'todo', 'rename', 'export', 'restart', 'effort', 'loop', 'guided-goal', 'plan-review', 'vibe', 'ultrafast', 'slow', 'skillful', 'extended-context', 'computer', 'advisor', 'force', 'schedule', 'pause', 'tan', 'cleanse', 'omfg', 'ratchet', 'commit', 'prewalk', 'modelpreset', 'sampling', 'fresh', 'shake', 'delete', 'branch', 'fork', 'tree', 'pin', 'unpin', 'move', 'wt', 'add-dir', 'remove-dir', 'dirs', 'session', 'jobs', 'tools', 'memory', 'secrets', 'mcp', 'ssh', 'skills', 'plugins', 'marketplace', 'reload-plugins', 'extensions', 'agents', 'hub', 'git', 'local', 'copy', 'open', 'dump', 'share', 'collab', 'join', 'leave', 'trace', 'stats', 'security', 'live', 'record', 'browser', 'forget-approvals', 'debug', 'settings', 'setup', 'login', 'logout', 'hotkeys', 'changelog', 'quit']
      : [];
    return names.map((name: string) => {
      const command = new AgentLaunchCommand();
      command.name = name;
      return command;
    });
  }

  static slashQuery(text: string): string | undefined {
    if (!text.startsWith('/') || /\s/.test(text)) return undefined;
    return text.substring(1);
  }

  static mentionSigil(agent: string): string {
    return agent === 'claude' ? '@' : agent === 'codex' ? '$' : '';
  }

  static mentionQuery(text: string, sigil: string): AgentMentionQuery | undefined {
    const start = text.lastIndexOf(sigil);
    if (start < 0 || (start > 0 && !/\s/.test(text[start - 1]))) return undefined;
    const query = text.substring(start + 1);
    if (!/^[A-Za-z0-9_:.-]*$/.test(query)) return undefined;
    return new AgentMentionQuery(query, start);
  }

  static matching(query: string, all: AgentLaunchCommand[]): AgentLaunchCommand[] {
    const q = query.toLowerCase();
    return all.map((item: AgentLaunchCommand) => item).sort((a: AgentLaunchCommand, b: AgentLaunchCommand) => {
      const score = (item: AgentLaunchCommand): number => item.name.toLowerCase().startsWith(q) ? 0 : item.name.toLowerCase().includes(q) ? 1 : 2;
      return score(a) - score(b);
    }).filter((item: AgentLaunchCommand) => q.length === 0 || item.name.toLowerCase().includes(q));
  }

  static matchingMentions(query: string, all: AgentLaunchCommand[], sigil: string): AgentLaunchCommand[] {
    const q = sigil === '@' && query.toLowerCase().startsWith('agent-') ? query.substring(6).toLowerCase() : query.toLowerCase();
    const full = all.filter((item: AgentLaunchCommand) => item.name.toLowerCase().startsWith(q));
    const segment = all.filter((item: AgentLaunchCommand) => !item.name.toLowerCase().startsWith(q) && item.name.toLowerCase().split(':').some((part: string) => part.startsWith(q)));
    const contains = all.filter((item: AgentLaunchCommand) => !item.name.toLowerCase().startsWith(q) && !item.name.toLowerCase().split(':').some((part: string) => part.startsWith(q)) && item.name.toLowerCase().includes(q));
    return q.length === 0 ? all.slice() : full.concat(segment, contains);
  }

  static mentionText(name: string, sigil: string): string {
    return sigil === '@' ? `@agent-${name}` : `${sigil}${name}`;
  }
}

export class AgentMentionQuery {
  query: string;
  start: number;

  constructor(query: string, start: number) {
    this.query = query;
    this.start = start;
  }
}

/** Saved launch picks are phone-local, keyed like iOS/Android preferences. */
export class AgentLaunchPrefs {
  static key(agent: string): string { return `herdr.launch.${agent}`; }
  static accountKey(agent: string): string { return `herdr.account.${agent}`; }

  static load(store: preferences.Preferences, agent: string): AgentLaunchPick | undefined {
    try {
      return AgentLaunchPick.from(String(store.getSync(AgentLaunchPrefs.key(agent), '') ?? ''));
    } catch (_e) {
      return undefined;
    }
  }

  static loadAccount(store: preferences.Preferences, agent: string): string {
    try {
      return String(store.getSync(AgentLaunchPrefs.accountKey(agent), '') ?? '');
    } catch (_e) {
      return '';
    }
  }

  static save(store: preferences.Preferences, agent: string, pick: AgentLaunchPick): void {
    try {
      store.putSync(AgentLaunchPrefs.key(agent), pick.isDefault() ? '' : pick.encode());
    } catch (_e) {
      // The selected launch defaults remain usable when preferences are unavailable.
    }
  }

  static saveAccount(store: preferences.Preferences, agent: string, id: string): void {
    try {
      store.putSync(AgentLaunchPrefs.accountKey(agent), id);
    } catch (_e) {
      // Account selection remains in memory when preferences are unavailable.
    }
  }
}

