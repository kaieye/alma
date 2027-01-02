/**
 * The host's settings document (`GET /api/settings`), and the small settings
 * pages both clients derive from it: Features to Show, Tool Model, Coding
 * Agents, Recently Deleted and the update status.
 *
 * Port of `android-native/.../networking/AlmaApi.kt` (`AppSettings`,
 * `DesktopUpdate`), `.../settings/Features.kt`, `.../settings/CodingAgentsSettings.kt`,
 * `.../threads/RecentlyDeleted.kt` and the matching iOS files. Pure parsing
 * and tables only, so the whole file is unit-tested on the host previewer.
 */

/** Reads a nested object field. */
export function objectField(parent: Record<string, Object> | undefined, key: string): Record<string, Object> | undefined {
  if (parent === undefined) {
    return undefined;
  }
  const v = parent[key];
  if (v !== undefined && typeof v === 'object' && !Array.isArray(v)) {
    return v as Record<string, Object>;
  }
  return undefined;
}

/** Reads a string field. */
export function stringField(parent: Record<string, Object> | undefined, key: string): string | undefined {
  if (parent === undefined) {
    return undefined;
  }
  const v = parent[key];
  return typeof v === 'string' ? v as string : undefined;
}

/** Reads a boolean field. */
export function boolField(parent: Record<string, Object> | undefined, key: string): boolean | undefined {
  if (parent === undefined) {
    return undefined;
  }
  const v = parent[key];
  return typeof v === 'boolean' ? v as boolean : undefined;
}

/** Reads a number field. */
export function numberField(parent: Record<string, Object> | undefined, key: string): number | undefined {
  if (parent === undefined) {
    return undefined;
  }
  const v = parent[key];
  return typeof v === 'number' ? v as number : undefined;
}

/** Reads a string array field (items that are not strings are skipped). */
export function stringArrayField(parent: Record<string, Object> | undefined, key: string): string[] | undefined {
  if (parent === undefined) {
    return undefined;
  }
  const v = parent[key];
  if (!Array.isArray(v)) {
    return undefined;
  }
  const out: string[] = [];
  for (const item of v as Object[]) {
    if (typeof item === 'string') {
      out.push(item as string);
    }
  }
  return out;
}

/** Reads an object array field. */
export function objectArrayField(parent: Record<string, Object> | undefined, key: string): Record<string, Object>[] | undefined {
  if (parent === undefined) {
    return undefined;
  }
  const v = parent[key];
  if (!Array.isArray(v)) {
    return undefined;
  }
  const out: Record<string, Object>[] = [];
  for (const item of v as Object[]) {
    if (item !== undefined && typeof item === 'object') {
      out.push(item as Record<string, Object>);
    }
  }
  return out;
}

/**
 * The subset of `GET /api/settings` the phone's Settings pages read, with the
 * same defaults as `AppSettings.from` on Android/iOS.
 */
export class AppSettings {
  defaultModel: string | undefined = undefined;
  theme: string = 'system';
  language: string = 'en';
  darkTheme: string | undefined = undefined;
  lightTheme: string | undefined = undefined;
  favoriteModels: string[] = [];
  almaEnabled: boolean = true;
  herdrEnabled: boolean = true;
  hiddenFeatures: string[] = [];
  /** `chat.autoCollapseReasoning` */
  autoCollapseReasoning: boolean = false;
  /** `ui.toolCardDefaultExpand`: auto | always | never. */
  toolCardDefaultExpand: string = 'auto';
  /** `ui.projectThreadSort`: "recent" | "manual". */
  projectThreadSort: string = 'recent';
  showLeadChildrenInUnread: boolean = false;
  foldLeadThreads: boolean = false;
  muteLeadChildNotifications: boolean = true;
  notifyLeadChildNeedsYou: boolean = true;
  /** `toolModel.model` — null when none is set. */
  toolModel: string | undefined = undefined;
  /** `liveTranslation.model` — null when none is set. */
  translationModel: string | undefined = undefined;
  /** `liveTranslation.source` / `.target` shared with the computer. */
  translationSource: string = 'auto';
  translationTarget: string = 'zh-Hans';
  /** `skillExtraction.enabled` (on unless set false). */
  skillExtractionEnabled: boolean = true;
  skillExtractionAutoSave: boolean = false;

  static from(json: Record<string, Object> | undefined): AppSettings {
    const out = new AppSettings();
    if (json === undefined) {
      return out;
    }
    const chat = objectField(json, 'chat');
    const general = objectField(json, 'general');
    const themeConfig = objectField(json, 'themeConfig');
    const ui = objectField(json, 'ui');
    const toolModel = objectField(json, 'toolModel');
    const liveTranslation = objectField(json, 'liveTranslation');
    const skillExtraction = objectField(json, 'skillExtraction');

    out.defaultModel = stringField(chat, 'defaultModel');
    out.theme = AppSettings.themeValue(stringField(general, 'theme'));
    out.language = stringField(general, 'language') ?? 'en';
    out.herdrEnabled = boolField(general, 'herdrEnabled') ?? true;
    out.almaEnabled = (boolField(general, 'almaEnabled') ?? true) || !out.herdrEnabled;
    out.darkTheme = stringField(themeConfig, 'darkTheme');
    out.lightTheme = stringField(themeConfig, 'lightTheme');
    out.favoriteModels = stringArrayField(json, 'favoriteModels') ?? [];
    out.hiddenFeatures = stringArrayField(general, 'hiddenFeatures') ?? [];
    out.autoCollapseReasoning = boolField(chat, 'autoCollapseReasoning') ?? false;
    out.toolCardDefaultExpand = AppSettings.toolCardExpandValue(stringField(ui, 'toolCardDefaultExpand'));
    out.projectThreadSort = stringField(ui, 'projectThreadSort') ?? 'recent';
    out.showLeadChildrenInUnread = boolField(ui, 'showLeadChildrenInUnread') ?? false;
    out.foldLeadThreads = boolField(ui, 'foldLeadThreads') ?? false;
    out.muteLeadChildNotifications = boolField(ui, 'muteLeadChildNotifications') ?? true;
    out.notifyLeadChildNeedsYou = boolField(ui, 'notifyLeadChildNeedsYou') ?? true;
    const tool = stringField(toolModel, 'model');
    out.toolModel = tool !== undefined && tool.length > 0 ? tool : undefined;
    const translation = stringField(liveTranslation, 'model');
    out.translationModel = translation !== undefined && translation.length > 0 ? translation : undefined;
    out.translationSource = stringField(liveTranslation, 'source') ?? 'auto';
    out.translationTarget = stringField(liveTranslation, 'target') ?? 'zh-Hans';
    out.skillExtractionEnabled = boolField(skillExtraction, 'enabled') ?? true;
    out.skillExtractionAutoSave = boolField(skillExtraction, 'autoSave') ?? false;
    return out;
  }

  /** `general.theme` is normalized to system|light|dark (anything else is System). */
  static themeValue(raw: string | undefined): string {
    return raw === 'light' || raw === 'dark' ? raw : 'system';
  }

  /** `ui.toolCardDefaultExpand` accepts the same three values as the phone clients. */
  static toolCardExpandValue(raw: string | undefined): string {
    return raw === 'always' || raw === 'never' ? raw : 'auto';
  }

  /** A copy with `hiddenFeatures` replaced. */
  withHiddenFeatures(ids: string[]): AppSettings {
    const out = this.copy();
    out.hiddenFeatures = ids;
    return out;
  }

  /** A copy with `general.theme` replaced. */
  withTheme(theme: string): AppSettings {
    const out = this.copy();
    out.theme = AppSettings.themeValue(theme);
    return out;
  }

  /** A copy with one background model set (`tool` or `translation`). */
  withBackgroundModel(kind: BackgroundModelKind, id: string | undefined): AppSettings {
    const out = this.copy();
    const value = id !== undefined && id.length > 0 ? id : undefined;
    if (kind === BackgroundModelKind.Tool) {
      out.toolModel = value;
    } else {
      out.translationModel = value;
    }
    return out;
  }

  private copy(): AppSettings {
    const out = new AppSettings();
    out.defaultModel = this.defaultModel;
    out.theme = this.theme;
    out.language = this.language;
    out.darkTheme = this.darkTheme;
    out.lightTheme = this.lightTheme;
    out.favoriteModels = this.favoriteModels.slice();
    out.almaEnabled = this.almaEnabled;
    out.herdrEnabled = this.herdrEnabled;
    out.hiddenFeatures = this.hiddenFeatures.slice();
    out.autoCollapseReasoning = this.autoCollapseReasoning;
    out.toolCardDefaultExpand = this.toolCardDefaultExpand;
    out.projectThreadSort = this.projectThreadSort;
    out.showLeadChildrenInUnread = this.showLeadChildrenInUnread;
    out.foldLeadThreads = this.foldLeadThreads;
    out.muteLeadChildNotifications = this.muteLeadChildNotifications;
    out.notifyLeadChildNeedsYou = this.notifyLeadChildNeedsYou;
    out.toolModel = this.toolModel;
    out.translationModel = this.translationModel;
    out.translationSource = this.translationSource;
    out.translationTarget = this.translationTarget;
    out.skillExtractionEnabled = this.skillExtractionEnabled;
    out.skillExtractionAutoSave = this.skillExtractionAutoSave;
    return out;
  }
}

/** The two models that work behind the chats (`BackgroundModel` on both clients). */
export enum BackgroundModelKind {
  Tool = 'tool',
  Translation = 'translation'
}

/** What each background model's page shows and which settings group it edits. */
export class BackgroundModelInfo {
  readonly kind: BackgroundModelKind;
  readonly group: string;
  readonly title: string;
  readonly pageTitle: string;
  readonly none: string;

  constructor(kind: BackgroundModelKind, group: string, title: string, pageTitle: string, none: string) {
    this.kind = kind;
    this.group = group;
    this.title = title;
    this.pageTitle = pageTitle;
    this.none = none;
  }

  static of(kind: BackgroundModelKind): BackgroundModelInfo {
    if (kind === BackgroundModelKind.Tool) {
      return new BackgroundModelInfo(kind, 'toolModel', 'Tool Model', 'Tool Model', 'Automatic');
    }
    return new BackgroundModelInfo(kind, 'liveTranslation', 'Model', 'Live translation', 'Tool Model');
  }

  static all(): BackgroundModelInfo[] {
    return [BackgroundModelInfo.of(BackgroundModelKind.Tool), BackgroundModelInfo.of(BackgroundModelKind.Translation)];
  }

  /** A model's name, or its id without the provider when the phone doesn't
   *  list it: the computer also offers models its chats don't. */
  static modelName(id: string, models: ModelLike[]): string {
    for (const model of models) {
      if (model.id === id) {
        return model.name.length > 0 ? model.name : id;
      }
    }
    const colon = id.indexOf(':');
    if (colon >= 0 && colon + 1 < id.length) {
      return id.substring(colon + 1);
    }
    return id;
  }

  /** The setting's value in the settings list. */
  static value(kind: BackgroundModelKind, settings: AppSettings, models: ModelLike[]): string {
    const current = kind === BackgroundModelKind.Tool ? settings.toolModel : settings.translationModel;
    if (current === undefined || current.length === 0) {
      return BackgroundModelInfo.of(kind).none;
    }
    return BackgroundModelInfo.modelName(current, models);
  }

  /** What `PUT /api/settings` sends: that one key, so the group's others
   *  (the translation's languages) stay. "" is none, as on the desktop. */
  static body(kind: BackgroundModelKind, id: string | undefined): Record<string, Object> {
    const inner: Record<string, Object> = {};
    inner['model'] = id ?? '';
    const body: Record<string, Object> = {};
    body[BackgroundModelInfo.of(kind).group] = inner;
    return body;
  }

  static fromSettings(kind: BackgroundModelKind, settings: AppSettings): string | undefined {
    return kind === BackgroundModelKind.Tool ? settings.toolModel : settings.translationModel;
  }
}

/** What `optionModels()` needs from a model row. */
export class ModelLike {
  readonly id: string;
  readonly name: string;

  constructor(id: string, name: string) {
    this.id = id;
    this.name = name;
  }
}

/** The `PUT /api/settings` request bodies the Settings pages send. */
export class SettingsPatch {
  static generalTheme(theme: string): Record<string, Object> {
    const general: Record<string, Object> = {};
    general['theme'] = AppSettings.themeValue(theme);
    const body: Record<string, Object> = {};
    body['general'] = general;
    return body;
  }

  static hiddenFeatures(ids: string[]): Record<string, Object> {
    const list: string[] = [];
    for (const id of ids) {
      list.push(id);
    }
    const general: Record<string, Object> = {};
    general['hiddenFeatures'] = list;
    const body: Record<string, Object> = {};
    body['general'] = general;
    return body;
  }

  static uiSwitch(key: string, on: boolean): Record<string, Object> {
    const ui: Record<string, Object> = {};
    ui[key] = on;
    const body: Record<string, Object> = {};
    body['ui'] = ui;
    return body;
  }

  static skillExtraction(key: string, on: boolean): Record<string, Object> {
    const skillExtraction: Record<string, Object> = {};
    skillExtraction[key] = on;
    const body: Record<string, Object> = {};
    body['skillExtraction'] = skillExtraction;
    return body;
  }
}

/** One feature the phone can show or hide, by its id on the desktop. */
export class FeatureInfo {
  readonly id: string;
  readonly label: string;

  constructor(id: string, label: string) {
    this.id = id;
    this.label = label;
  }
}

/** A titled group of features on the Features to Show page. */
export class FeatureGroup {
  readonly title: string;
  readonly items: FeatureInfo[];

  constructor(title: string, items: FeatureInfo[]) {
    this.title = title;
    this.items = items;
  }
}

/**
 * Settings → Features to Show: the computer's Settings → General → Features
 * to show, for what the phone has of them. The unchecked ones are the
 * computer's `general.hiddenFeatures`.
 */
export class Feature {
  static readonly Bots: FeatureInfo = new FeatureInfo('bots', 'Bots & Rooms');
  static readonly Boards: FeatureInfo = new FeatureInfo('boards', 'Boards');
  static readonly Legion: FeatureInfo = new FeatureInfo('legion', 'Legion');
  static readonly Quota: FeatureInfo = new FeatureInfo('quota', 'Quota Left');
  static readonly Goals: FeatureInfo = new FeatureInfo('goals', 'Goals & Loops');
  static readonly ScheduledSend: FeatureInfo = new FeatureInfo('scheduledSend', 'Schedule a Send');
  static readonly PromptOptimize: FeatureInfo = new FeatureInfo('promptOptimize', 'Optimize prompt');
  static readonly SideChat: FeatureInfo = new FeatureInfo('sideChat', 'Side Chat');
  static readonly Ship: FeatureInfo = new FeatureInfo('ship', 'Ship');
  static readonly VoiceInput: FeatureInfo = new FeatureInfo('voiceInput', 'Voice input');
  static readonly Gtd: FeatureInfo = new FeatureInfo('gtd', 'GTD');
  static readonly Git: FeatureInfo = new FeatureInfo('git', 'Changes & Git');
  static readonly Terminal: FeatureInfo = new FeatureInfo('terminal', 'Terminal');
  static readonly Browser: FeatureInfo = new FeatureInfo('browser', 'Browser');
  static readonly Outputs: FeatureInfo = new FeatureInfo('outputs', 'Outputs');
  static readonly Simulator: FeatureInfo = new FeatureInfo('simulator', 'Simulators');

  static all(): FeatureInfo[] {
    return [
      Feature.Bots, Feature.Boards, Feature.Legion, Feature.Quota,
      Feature.Gtd, Feature.Goals, Feature.ScheduledSend, Feature.PromptOptimize, Feature.SideChat, Feature.Ship,
      Feature.VoiceInput,
      Feature.Git, Feature.Terminal, Feature.Browser, Feature.Outputs, Feature.Simulator
    ];
  }

  static groups(): FeatureGroup[] {
    return [
      new FeatureGroup('Lists', [Feature.Gtd, Feature.Bots, Feature.Boards, Feature.Legion, Feature.Quota]),
      new FeatureGroup('Chat', [Feature.Goals, Feature.ScheduledSend, Feature.PromptOptimize,
        Feature.SideChat, Feature.Ship, Feature.VoiceInput]),
      new FeatureGroup('Tools', [Feature.Git, Feature.Terminal, Feature.Browser, Feature.Outputs, Feature.Simulator])
    ];
  }

  /** `hidden` with `f` shown or not, every other id (a newer Alma's, the
   *  desktop's own) as it was. */
  static setting(f: FeatureInfo, shown: boolean, hidden: string[]): string[] {
    const rest: string[] = [];
    for (const id of hidden) {
      if (id !== f.id) {
        rest.push(id);
      }
    }
    if (!shown) {
      rest.push(f.id);
    }
    return rest;
  }

  /** How many of the phone's own are left out. */
  static hiddenCount(hidden: string[]): number {
    let count = 0;
    for (const f of Feature.all()) {
      if (hidden.indexOf(f.id) >= 0) {
        count++;
      }
    }
    return count;
  }

  /** The settings row's value: "All" or "N hidden". */
  static summary(hidden: string[]): string {
    const n = Feature.hiddenCount(hidden);
    return n === 0 ? 'All' : `${n} hidden`;
  }

  static shows(hidden: string[], id: string): boolean {
    return hidden.indexOf(id) < 0;
  }
}

/** One prompt the host stores (`GET /api/prompts`). */
export class PromptInfo {
  id: string = '';
  name: string = '';
  content: string = '';

  static from(raw: Record<string, Object>): PromptInfo | undefined {
    const id = stringField(raw, 'id');
    const name = stringField(raw, 'name');
    if (id === undefined || id.length === 0 || name === undefined) {
      return undefined;
    }
    const prompt = new PromptInfo();
    prompt.id = id;
    prompt.name = name;
    prompt.content = stringField(raw, 'content') ?? '';
    return prompt;
  }
}

/** A command one of the host's plugins registered (`GET /api/plugins/commands`). */
export class PluginCommandInfo {
  id: string = '';
  title: string = '';
  description: string = '';

  static from(raw: Record<string, Object>): PluginCommandInfo | undefined {
    const id = stringField(raw, 'id');
    if (id === undefined || id.length === 0) {
      return undefined;
    }
    const command = new PluginCommandInfo();
    command.id = id;
    command.title = stringField(raw, 'title') ?? '';
    command.description = stringField(raw, 'description') ?? '';
    return command;
  }

  name(): string {
    return this.title.length > 0 ? this.title : this.id;
  }

  subtitle(): string | undefined {
    if (this.description.length > 0) {
      return this.description;
    }
    return this.title.length > 0 ? this.title : undefined;
  }
}

/** One kind of object a message can point at (`GET /api/refs/kinds`). */
export class ReferenceKindInfo {
  kind: string = '';
  label: string = '';
  prefixes: string[] = [];
  order: number = 0;
  scope: string = '';
  available: boolean = true;

  static from(raw: Record<string, Object>): ReferenceKindInfo | undefined {
    const kind = stringField(raw, 'kind');
    if (kind === undefined || kind.length === 0) {
      return undefined;
    }
    const info = new ReferenceKindInfo();
    info.kind = kind;
    info.label = stringField(raw, 'label') ?? kind;
    info.prefixes = stringArrayField(raw, 'prefixes') ?? [];
    info.order = numberField(raw, 'order') ?? 0;
    info.scope = stringField(raw, 'scope') ?? '';
    info.available = boolField(raw, 'available') ?? true;
    return info;
  }

  scopeLabel(): string {
    if (this.scope === 'thread') {
      return 'this chat';
    }
    if (this.scope === 'project') {
      return 'project';
    }
    return 'everywhere';
  }
}

/** The computer's own Alma update (`GET /api/update/status`). */
export class DesktopUpdate {
  current: string | undefined = undefined;
  /** idle | checking | update-available | downloading | update-downloaded |
   *  unsupported | error. */
  status: string = 'idle';
  version: string | undefined = undefined;
  percent: number | undefined = undefined;
  supported: boolean = false;

  static from(json: Record<string, Object> | undefined): DesktopUpdate {
    const out = new DesktopUpdate();
    if (json === undefined) {
      return out;
    }
    out.current = stringField(json, 'version');
    const auto = objectField(json, 'autoUpdateStatus');
    out.status = stringField(auto, 'status') ?? 'idle';
    out.version = stringField(auto, 'version');
    out.percent = numberField(auto, 'percent');
    out.supported = boolField(json, 'autoUpdateSupported') === true;
    return out;
  }

  ready(): boolean {
    return this.status === 'update-downloaded';
  }

  available(): boolean {
    return this.status === 'update-available';
  }

  downloading(): boolean {
    return this.status === 'downloading';
  }

  checking(): boolean {
    return this.status === 'checking';
  }

  upToDate(): boolean {
    return this.status === 'update-not-available';
  }

  /** Check for Updates goes in the row: nothing found or under way yet. */
  canCheck(): boolean {
    return this.supported && !this.ready() && !this.available() && !this.downloading();
  }

  /** Worth a dot on the Settings button. */
  needsAttention(): boolean {
    return this.ready() || this.available();
  }

  /** What the update row's label says. */
  rowTitle(): string {
    if (this.ready()) {
      return 'Restart to Update';
    }
    if (this.available()) {
      return 'Download Update';
    }
    if (this.downloading()) {
      return 'Downloading Update';
    }
    if (this.checking()) {
      return 'Checking…';
    }
    if (!this.supported) {
      return '';
    }
    if (this.upToDate()) {
      return 'Up to date';
    }
    return 'Check for Updates';
  }
}

/** One file in a coding agent's failed install/update that explains why. */
export class CodingAgentFailure {
  readonly title: string;
  readonly hint: string;

  constructor(title: string, hint: string) {
    this.title = title;
    this.hint = hint;
  }
}

/** One coding agent as the computer lists it (`GET /api/herdr/agents/versions`). */
export class CodingAgent {
  kind: string = '';
  name: string = '';
  installed: boolean = false;
  installable: boolean = false;
  version: string = '';
  latest: string = '';
  update: boolean = false;
  /** "", "queued", "installing", "updating" or "failed". */
  phase: string = '';
  /** A download's part done, 0…1. */
  progress: number | undefined = undefined;
  error: string = '';
  code: string = '';

  busy(): boolean {
    return this.phase === 'queued' || this.phase === 'installing' || this.phase === 'updating';
  }

  failed(): boolean {
    return this.phase === 'failed';
  }

  /** What it runs, and what it can be updated to. */
  versionText(): string {
    if (this.update && this.version.length > 0 && this.latest.length > 0) {
      return `${this.version} → ${this.latest}`;
    }
    return this.version;
  }

  /** Why it failed and what to do about it, in desktop's words. */
  failure(): CodingAgentFailure {
    if (this.code === 'network') {
      return new CodingAgentFailure("Couldn't reach the download server", "Check the computer's internet connection or proxy, then try again.");
    }
    if (this.code === 'region') {
      return new CodingAgentFailure(`${this.name} isn't available in your region`, 'Its download was refused where the computer is.');
    }
    if (this.code === 'checksum') {
      return new CodingAgentFailure('The download was damaged', 'This usually passes. Try again.');
    }
    if (this.code === 'disk') {
      return new CodingAgentFailure('Not enough disk space', 'Free up some space on the computer, then try again.');
    }
    if (this.code === 'permission') {
      return new CodingAgentFailure("Alma couldn't write the files", "A folder on the computer isn't writable.");
    }
    if (this.code === 'timeout') {
      return new CodingAgentFailure('It took too long', 'The connection may be slow. Try again.');
    }
    if (this.code === 'unsupported') {
      return new CodingAgentFailure("This computer isn't supported yet", '');
    }
    if (this.code === 'needs') {
      return new CodingAgentFailure('Something the installer needs is missing', this.error);
    }
    return new CodingAgentFailure('Something went wrong', this.error);
  }

  /** The action label, or '' when there is nothing to press. */
  actionLabel(): string {
    if (this.busy()) {
      return '';
    }
    if (this.failed()) {
      return 'Try Again';
    }
    if (!this.installed) {
      return 'Install';
    }
    if (this.update) {
      return 'Update';
    }
    return '';
  }

  /** The status word for a busy agent. */
  phaseLabel(): string {
    if (this.phase === 'queued') {
      return 'Waiting';
    }
    if (this.phase === 'installing') {
      return this.progress !== undefined && this.progress > 0 && this.progress < 1
        ? `${Math.floor((this.progress ?? 0) * 100)}%`
        : 'Installing';
    }
    return this.phase === 'updating' ? 'Updating' : '';
  }

  static from(raw: Record<string, Object>): CodingAgent | undefined {
    const kind = stringField(raw, 'kind');
    if (kind === undefined || kind.length === 0) {
      return undefined;
    }
    const agent = new CodingAgent();
    agent.kind = kind;
    agent.name = CodingAgent.titleOf(kind) ?? stringField(raw, 'name') ?? kind;
    agent.installed = boolField(raw, 'installed') ?? false;
    agent.installable = boolField(raw, 'installable') ?? false;
    agent.version = stringField(raw, 'version') ?? '';
    agent.latest = stringField(raw, 'latest') ?? '';
    agent.update = boolField(raw, 'update') ?? false;
    agent.phase = stringField(raw, 'phase') ?? '';
    agent.progress = numberField(raw, 'progress');
    agent.error = stringField(raw, 'error') ?? '';
    agent.code = stringField(raw, 'code') ?? '';
    return agent;
  }

  /** The ones to list: installed, installable, busy or failed; installed first,
   *  then the rest, each ordered by the app's agent menus when known. */
  static sorted(list: CodingAgent[]): CodingAgent[] {
    const order = CodingAgent.kindOrder();
    const shown: CodingAgent[] = [];
    for (const agent of list) {
      if (agent.installed || agent.installable || agent.busy() || agent.failed()) {
        shown.push(agent);
      }
    }
    shown.sort((a: CodingAgent, b: CodingAgent) => {
      if (a.installed !== b.installed) {
        return a.installed ? -1 : 1;
      }
      const ia = order.indexOf(a.kind);
      const ib = order.indexOf(b.kind);
      const oa = ia < 0 ? 9999 : ia;
      const ob = ib < 0 ? 9999 : ib;
      if (oa !== ob) {
        return oa - ob;
      }
      return a.kind < b.kind ? -1 : (a.kind > b.kind ? 1 : 0);
    });
    return shown;
  }

  /** The agent menu order both clients use (AgentKind.kt / AgentKind.swift):
   *  a small, stable list of known CLIs. Unknown kinds sort after, by name. */
  static kindOrder(): string[] {
    return ['claude', 'codex', 'pi', 'omp', 'amp', 'opencode', 'devin', 'hermes', 'agy', 'grok'];
  }

  /** The display name for a known kind, or undefined (the host's `name` is
   *  used then, falling back to the kind itself). */
  static titleOf(kind: string): string | undefined {
    if (kind === 'claude') {
      return 'Claude Code';
    }
    if (kind === 'codex') {
      return 'Codex';
    }
    if (kind === 'pi') {
      return 'pi';
    }
    if (kind === 'omp') {
      return 'omp';
    }
    if (kind === 'amp') {
      return 'Amp';
    }
    if (kind === 'opencode') {
      return 'OpenCode';
    }
    if (kind === 'devin') {
      return 'Devin';
    }
    if (kind === 'hermes') {
      return 'Hermes';
    }
    if (kind === 'agy') {
      return 'Antigravity';
    }
    if (kind === 'grok') {
      return 'Grok Build';
    }
    return undefined;
  }
}

/** One chat in Recently Deleted (`GET /api/trash/threads`). */
export class TrashedThread {
  static readonly RETENTION_DAYS: number = 30;
  static readonly DAY_MS: number = 24 * 60 * 60 * 1000;

  id: string = '';
  title: string = '';
  deletedAt: number | undefined = undefined;
  expiresAt: number | undefined = undefined;
  messageCount: number = 0;

  /** Parses an ISO timestamp; undefined for anything unparseable. */
  static parseIso(raw: string | undefined): number | undefined {
    if (raw === undefined || raw.length === 0) {
      return undefined;
    }
    const ms = Date.parse(raw);
    return Number.isFinite(ms) ? ms : undefined;
  }

  static from(raw: Record<string, Object>): TrashedThread | undefined {
    const id = stringField(raw, 'id');
    if (id === undefined || id.length === 0) {
      return undefined;
    }
    const thread = new TrashedThread();
    thread.id = id;
    thread.title = stringField(raw, 'title') ?? '';
    thread.deletedAt = TrashedThread.parseIso(stringField(raw, 'deletedAt'));
    thread.expiresAt = TrashedThread.parseIso(stringField(raw, 'expiresAt'));
    thread.messageCount = numberField(raw, 'messageCount') ?? 0;
    return thread;
  }

  /** The answer's `threads`, newest deleted first whatever order it came in. */
  static list(json: Record<string, Object> | undefined): TrashedThread[] {
    const rows = objectArrayField(json, 'threads') ?? [];
    const out: TrashedThread[] = [];
    for (const raw of rows) {
      const thread = TrashedThread.from(raw);
      if (thread !== undefined) {
        out.push(thread);
      }
    }
    out.sort((a: TrashedThread, b: TrashedThread) => (b.deletedAt ?? 0) - (a.deletedAt ?? 0));
    return out;
  }

  displayTitle(): string {
    return this.title.length > 0 ? this.title : 'Untitled';
  }

  /** Whole days until it goes for good, rounded up: never under one while it
   *  is still here. */
  daysLeft(nowMs: number): number {
    const end = this.expiresAt
      ?? (this.deletedAt !== undefined ? this.deletedAt + TrashedThread.RETENTION_DAYS * TrashedThread.DAY_MS : undefined);
    if (end === undefined) {
      return TrashedThread.RETENTION_DAYS;
    }
    const ms = end - nowMs;
    const day = TrashedThread.DAY_MS;
    const days = Math.ceil(ms / day);
    return days < 1 ? 1 : days;
  }

  /** "12 days left" */
  static daysLeftLabel(days: number): string {
    return days === 1 ? '1 day left' : `${days} days left`;
  }
}

/** The `GET /api/trash/threads` answer, plus whether the host knows the route. */
export class TrashList {
  threads: TrashedThread[] = [];
  /** False on an Alma from before Recently Deleted (404). */
  supported: boolean = true;
}
