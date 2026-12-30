import { i18n } from '@kit.LocalizationKit';
import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { systemShare } from '@kit.ShareKit';
import { url } from '@kit.ArkTS';
import { SettingsPageHeader, SettingsSectionHeader, SettingsStyle } from './SettingsTheme';
import { Tokens } from '../../design/Tokens';

/** Wire models for Settings → Quota Left (`GET /api/quotas`). */
export class QuotaWindowModel {
  name: string = '';
  group: string = '';
  used: number = 0;
  text: string = '';
  display: string = '';
  unlimited: boolean = false;
  resetsAt: string = '';

  static from(raw: Object): QuotaWindowModel | undefined {
    const value = raw as Record<string, Object>;
    const name = ExtendedSettingsJson.string(value, 'name');
    if (name.length === 0) return undefined;
    const out = new QuotaWindowModel();
    out.name = name;
    out.group = ExtendedSettingsJson.string(value, 'group');
    out.used = ExtendedSettingsJson.number(value, 'used');
    out.text = ExtendedSettingsJson.string(value, 'text');
    out.display = ExtendedSettingsJson.string(value, 'display');
    out.unlimited = ExtendedSettingsJson.boolean(value, 'unlimited');
    out.resetsAt = ExtendedSettingsJson.string(value, 'resetsAt');
    return out;
  }

  left(): number | undefined {
    if (this.text.length > 0 || this.unlimited) return undefined;
    return Math.max(0, Math.min(100, 100 - this.used));
  }

  figure(zh: boolean): string {
    if (this.text.length > 0) return this.text;
    if (this.unlimited) return zh ? '不限量' : 'Unlimited';
    if (this.display.length > 0) return this.display;
    return `${Math.round(this.left() ?? 0)}%`;
  }

  title(zh: boolean): string {
    const parts = this.name.split(' · ');
    let head = parts[0];
    if (parts[0] === '5 hours') head = zh ? '5 小时' : '5-hour';
    else if (parts[0] === '7 days') head = zh ? '7 天' : '7-day';
    else if (parts[0] === 'Weekly') head = zh ? '每周' : 'Weekly';
    else if (parts[0] === 'Monthly' || parts[0] === 'Month') head = zh ? '每月' : 'Monthly';
    return [head, ...parts.slice(1)].join(' · ');
  }

  resetLabel(nowMs: number, zh: boolean): string {
    const time = Date.parse(this.resetsAt);
    if (!Number.isFinite(time) || time <= nowMs) return '';
    const date = new Date(time);
    const short = time - nowMs >= 24 * 60 * 60 * 1000
      ? date.toLocaleDateString(zh ? 'zh-CN' : 'en-US', { month: 'short', day: 'numeric' })
      : date.toLocaleTimeString(zh ? 'zh-CN' : 'en-US', { hour: 'numeric', minute: '2-digit' });
    return zh ? `${short} 重置` : `resets ${short}`;
  }

  isOneModel(): boolean {
    return this.name.includes(' · ');
  }
}

export class QuotaAccountModel {
  id: string = '';
  provider: string = '';
  name: string = '';
  login: string = '';
  plan: string = '';
  balance: string = '';
  asOf: string = '';
  windows: QuotaWindowModel[] = [];

  static from(raw: Object): QuotaAccountModel | undefined {
    const value = raw as Record<string, Object>;
    const id = ExtendedSettingsJson.string(value, 'id');
    if (id.length === 0) return undefined;
    const out = new QuotaAccountModel();
    out.id = id;
    out.provider = ExtendedSettingsJson.string(value, 'provider');
    out.name = ExtendedSettingsJson.string(value, 'name', out.provider);
    const label = ExtendedSettingsJson.string(value, 'label');
    out.login = label.length > 0 ? label : ExtendedSettingsJson.string(value, 'account');
    out.plan = ExtendedSettingsJson.string(value, 'plan');
    out.balance = ExtendedSettingsJson.string(value, 'balance');
    out.asOf = ExtendedSettingsJson.string(value, 'asOf');
    const windows = ExtendedSettingsJson.array(value, 'windows');
    if (windows !== undefined) {
      const all: QuotaWindowModel[] = [];
      for (const item of windows) {
        if (item !== null && typeof item === 'object') {
          const window = QuotaWindowModel.from(item as Object);
          if (window !== undefined) all.push(window);
        }
      }
      const groups: string[] = [];
      for (const window of all) if (!groups.includes(window.group)) groups.push(window.group);
      for (const group of groups) {
        for (const window of all) if (window.group === group) out.windows.push(window);
      }
    }
    return out;
  }

  vendor(): string {
    const key = this.provider.toLowerCase();
    if (key === 'claude' || key === 'anthropic' || key === 'claude-subscription') return 'claude';
    if (key === 'codex' || key === 'openai' || key === 'chatgpt') return 'codex';
    if (key === 'agy' || key === 'agy-cli' || key === 'agy-tui' || key === 'antigravity') return 'agy';
    return key;
  }

  left(): number | undefined {
    const shareable = this.windows.filter((window: QuotaWindowModel) => window.left() !== undefined);
    const broad = shareable.filter((window: QuotaWindowModel) => !window.isOneModel());
    const candidates = broad.length > 0 ? broad : shareable;
    const groups: string[] = [];
    for (const window of candidates) if (!groups.includes(window.group)) groups.push(window.group);
    let best: number | undefined = undefined;
    for (const group of groups) {
      let tightest = 100;
      for (const window of candidates) {
        if (window.group === group) tightest = Math.min(tightest, window.left() ?? 100);
      }
      best = best === undefined ? tightest : Math.max(best, tightest);
    }
    return best;
  }

  static sorted(accounts: QuotaAccountModel[]): QuotaAccountModel[] {
    const unique: QuotaAccountModel[] = [];
    const ids = new Set<string>();
    for (const account of accounts) {
      if (!ids.has(account.id)) {
        ids.add(account.id);
        unique.push(account);
      }
    }
    const vendors = ['claude', 'codex', 'agy'];
    for (const account of unique) if (!vendors.includes(account.vendor())) vendors.push(account.vendor());
    const sorted: QuotaAccountModel[] = [];
    for (const vendor of vendors) {
      for (const account of unique) if (account.vendor() === vendor) sorted.push(account);
    }
    return sorted;
  }
}

export class QuotaLoadResult {
  accounts: QuotaAccountModel[] = [];
  pending: boolean = false;
  /** Old host versions answer 400/404 for this endpoint. */
  unsupported: boolean = false;

  static from(raw: Object): QuotaLoadResult {
    const value = raw as Record<string, Object>;
    const out = new QuotaLoadResult();
    out.pending = ExtendedSettingsJson.boolean(value, 'pending');
    const items = ExtendedSettingsJson.array(value, 'accounts');
    if (items !== undefined) {
      for (const item of items) {
        if (item !== null && typeof item === 'object') {
          const account = QuotaAccountModel.from(item as Object);
          if (account !== undefined) out.accounts.push(account);
        }
      }
    }
    out.accounts = QuotaAccountModel.sorted(out.accounts);
    return out;
  }
}

export type QuotaPageLoader = (refresh: boolean) => Promise<QuotaLoadResult>;

/** Settings → Quota Left. Host fetch is injected so this page can be routed
 * independently; `refresh=true` means POST /api/quotas/refresh. */
@Component
export struct QuotaPage {
  dark: boolean = false;
  load: QuotaPageLoader | undefined = undefined;
  onBack: (() => void) | undefined = undefined;
  @State private zh: boolean = false;
  @State private accounts: QuotaAccountModel[] = [];
  @State private state: string = 'loading';
  @State private pending: boolean = false;
  @State private busy: boolean = false;
  private pollTimer: number = -1;

  aboutToAppear(): void {
    this.zh = extendedSettingsIsChinese();
    this.refresh(false);
  }

  aboutToDisappear(): void {
    if (this.pollTimer !== -1) clearTimeout(this.pollTimer);
    this.pollTimer = -1;
  }

  build() {
    Column() {
      SettingsPageHeader({
        title: this.zh ? '剩余配额' : 'Quota Left',
        dark: this.dark,
        trailing: this.zh ? '刷新' : 'Refresh',
        onBack: () => this.onBack?.(),
        onTrailing: () => this.refresh(true)
      })
      List() {
        if (this.state === 'loading' && this.accounts.length === 0) {
          ListItem() { this.note(this.zh ? '正在加载…' : 'Loading…', true); }
        } else if (this.state === 'old') {
          ListItem() { this.note(this.zh ? '请更新电脑上的 Alma，然后再从这里查看。' : 'Update Alma on your computer to do this from here.', false); }
        } else if (this.state === 'failed') {
          ListItem() {
            Column({ space: 8 }) {
              Text(this.zh ? '无法加载配额。' : 'Could not load quotas.')
                .fontSize(SettingsStyle.text(Tokens.textBody)).fontColor(SettingsStyle.secondary(this.dark))
              Button(this.zh ? '重试' : 'Try Again')
                .fontSize(SettingsStyle.text(Tokens.textBody)).fontColor(SettingsStyle.accent(this.dark))
                .backgroundColor(Color.Transparent).onClick(() => this.refresh(false))
            }.width('100%').padding(SettingsStyle.PAGE_PAD_X)
          }
        } else if (this.accounts.length === 0 && !this.pending) {
          ListItem() { this.note(this.zh ? '电脑上没有已登录的订阅。' : 'No subscriptions signed in on your computer.', false); }
        } else {
          if (this.accounts.length === 0 && this.pending) {
            ListItem() { this.note(this.zh ? '正在查询供应商…' : 'Waiting for providers…', true); }
          }
          ForEach(this.accounts, (account: QuotaAccountModel) => {
            ListItem() { this.accountCard(account); }
          }, (account: QuotaAccountModel) => account.id)
        }
      }
      .width('100%').layoutWeight(1).scrollBar(BarState.Off)
      .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark) })
    }
    .width('100%').height('100%').backgroundColor(SettingsStyle.bg(this.dark))
  }

  @Builder
  private note(text: string, loading: boolean) {
    Row({ space: 8 }) {
      if (loading) LoadingProgress().width(16).height(16);
      Text(text).fontSize(SettingsStyle.text(Tokens.textBody)).fontColor(SettingsStyle.secondary(this.dark))
    }.width('100%').padding(SettingsStyle.PAGE_PAD_X)
  }

  @Builder
  private accountCard(account: QuotaAccountModel) {
    Column({ space: 14 }) {
      Row({ space: 10 }) {
        Text(account.name)
          .fontSize(SettingsStyle.text(Tokens.textBody)).fontWeight(FontWeight.Medium)
          .fontColor(SettingsStyle.fg(this.dark)).layoutWeight(1).maxLines(1)
        if (account.balance.length > 0) {
          Text(account.balance).fontSize(SettingsStyle.text(Tokens.textCaption))
            .fontColor(SettingsStyle.fg(this.dark)).maxLines(1)
        }
      }
      Row() {
        Text(quotaWho(account)).fontSize(SettingsStyle.text(Tokens.textCaption)).fontColor(SettingsStyle.secondary(this.dark))
          .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.pending) LoadingProgress().width(14).height(14);
      }
      ForEach(account.windows, (window: QuotaWindowModel, index: number) => {
        Column({ space: 5 }) {
          if (window.group.length > 0 && (index === 0 || account.windows[index - 1].group !== window.group)) {
            Text(window.group).fontSize(SettingsStyle.text(Tokens.textCaption)).fontColor(SettingsStyle.secondary(this.dark))
          }
          Row({ space: 8 }) {
            Text(window.title(this.zh)).fontSize(SettingsStyle.text(Tokens.textCaption))
              .fontColor(SettingsStyle.fg(this.dark)).layoutWeight(1).maxLines(1)
            if (window.resetLabel(Date.now(), this.zh).length > 0) Text(window.resetLabel(Date.now(), this.zh)).fontSize(SettingsStyle.text(Tokens.textCaption))
              .fontColor(SettingsStyle.secondary(this.dark)).maxLines(1)
            Text(window.figure(this.zh)).fontSize(SettingsStyle.text(Tokens.textCaption))
              .fontColor(window.left() !== undefined && Math.round(window.left() ?? 100) <= 10
                ? SettingsStyle.danger(this.dark) : SettingsStyle.fg(this.dark)).maxLines(1)
          }
          if (window.left() !== undefined) {
            Stack({ alignContent: Alignment.Start }) {
              Row().width('100%').height(4).backgroundColor(SettingsStyle.border(this.dark)).borderRadius(4)
              Row().width(`${Math.max(0, Math.min(100, window.left() ?? 0))}%`).height(4)
                .backgroundColor(window.left() !== undefined && Math.round(window.left() ?? 100) <= 10
                  ? SettingsStyle.danger(this.dark) : SettingsStyle.fg(this.dark)).borderRadius(4)
            }.width('100%').height(4)
          }
        }.width('100%')
      }, (window: QuotaWindowModel, index: number) => `${account.id}:${window.name}:${index}`)
      if (account.asOf.length > 0) {
        if (Number.isFinite(Date.parse(account.asOf))) {
          Text(`${this.zh ? '数据时间' : 'as of'} ${new Date(Date.parse(account.asOf)).toLocaleTimeString()}`)
            .fontSize(SettingsStyle.text(Tokens.textCaption)).fontColor(SettingsStyle.secondary(this.dark))
        }
      }
    }
    .width('100%').padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 16, bottom: 16 })
    .backgroundColor(SettingsStyle.cell(this.dark)).borderRadius(SettingsStyle.CARD_RADIUS)
    .margin({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 5, bottom: 5 })
  }

  private refresh(force: boolean): void {
    if (this.busy) return;
    if (this.load === undefined) {
      this.state = 'failed';
      return;
    }
    this.busy = true;
    if (force || this.accounts.length === 0) this.state = 'loading';
    this.load(force).then((result: QuotaLoadResult) => {
      this.accounts = result.accounts;
      this.pending = result.pending;
      this.state = result.unsupported ? 'old' : 'ready';
      this.busy = false;
      if (this.pollTimer !== -1) clearTimeout(this.pollTimer);
      this.pollTimer = this.pending ? setTimeout(() => this.refresh(false), 2000) : -1;
    }).catch(() => {
      this.state = this.accounts.length > 0 ? 'ready' : 'failed';
      this.busy = false;
    });
  }
}

function quotaWho(account: QuotaAccountModel): string {
  return [account.login, account.plan].filter((item: string) => item.length > 0).join(' · ');
}

export enum UsagePeriodModel {
  Day = 'day',
  Week = 'week',
  Month = 'month',
  Year = 'year',
  All = 'all'
}

export enum UsageMetricModel {
  Cost = 'cost',
  Tokens = 'tokens'
}

export class UsageShareModel {
  id: string = '';
  name: string = '';
  from: string = '';
  tokens: number = 0;
  cost: number = 0;
  pricing: string = 'priced';

  static from(raw: Object, model: boolean): UsageShareModel {
    const value = raw as Record<string, Object>;
    const out = new UsageShareModel();
    const provider = ExtendedSettingsJson.string(value, 'providerId');
    const id = model ? ExtendedSettingsJson.string(value, 'modelId') : provider;
    out.id = model ? `${provider}:${id}` : id;
    out.name = model ? id : ExtendedSettingsJson.string(value, 'providerName', id);
    out.from = model ? ExtendedSettingsJson.string(value, 'providerName', provider) : '';
    out.tokens = ExtendedSettingsJson.number(value, 'totalTokens');
    out.cost = ExtendedSettingsJson.number(value, 'cost');
    out.pricing = ExtendedSettingsJson.string(value, 'pricingStatus', 'priced');
    return out;
  }
}

export class UsageBarModel {
  id: string = '';
  tokens: number = 0;
  cost: number = 0;
}

/** Wire response to GET /api/usage/stats?period=… */
export class UsageStatsModel {
  cost: number = 0;
  tokens: number = 0;
  input: number = 0;
  output: number = 0;
  cacheRead: number = 0;
  cacheWrite: number = 0;
  messages: number = 0;
  unpriced: number = 0;
  pricesPending: boolean = false;
  providers: UsageShareModel[] = [];
  models: UsageShareModel[] = [];
  days: UsageBarModel[] = [];

  static from(raw: Object | undefined): UsageStatsModel | undefined {
    if (raw === undefined) return undefined;
    const value = raw as Record<string, Object>;
    const summaryRaw = value['summary'];
    if (summaryRaw === undefined || summaryRaw === null || typeof summaryRaw !== 'object') return undefined;
    const summary = summaryRaw as Record<string, Object>;
    const out = new UsageStatsModel();
    out.cost = ExtendedSettingsJson.number(summary, 'totalCost');
    out.tokens = ExtendedSettingsJson.number(summary, 'totalTokens');
    out.input = ExtendedSettingsJson.number(summary, 'totalInputTokens');
    out.output = ExtendedSettingsJson.number(summary, 'totalOutputTokens');
    out.cacheRead = ExtendedSettingsJson.number(summary, 'totalCachedTokens');
    out.cacheWrite = ExtendedSettingsJson.number(summary, 'totalCacheWriteTokens');
    out.messages = ExtendedSettingsJson.number(summary, 'messageCount');
    out.unpriced = Math.floor(ExtendedSettingsJson.number(summary, 'unknownPricingModelCount'));
    out.pricesPending = value['pricingReady'] === false;
    const providers = ExtendedSettingsJson.array(value, 'byProvider');
    if (providers !== undefined) out.providers = providers.filter((item: Object) => item !== null && typeof item === 'object')
      .map((item: Object) => UsageShareModel.from(item, false));
    const models = ExtendedSettingsJson.array(value, 'byModel');
    if (models !== undefined) out.models = models.filter((item: Object) => item !== null && typeof item === 'object')
      .map((item: Object) => UsageShareModel.from(item, true));
    const days = ExtendedSettingsJson.array(value, 'byDate');
    if (days !== undefined) {
      for (const item of days) {
        if (item === null || typeof item !== 'object') continue;
        const entry = item as Record<string, Object>;
        const id = ExtendedSettingsJson.string(entry, 'date').slice(0, 10);
        if (id.length === 10) {
          const bar = new UsageBarModel();
          bar.id = id;
          bar.tokens = ExtendedSettingsJson.number(entry, 'totalTokens');
          bar.cost = ExtendedSettingsJson.number(entry, 'cost');
          out.days.push(bar);
        }
      }
    }
    return out;
  }

  isEmpty(): boolean { return this.tokens === 0 && this.messages === 0; }

  static tokens(value: number): string {
    if (value >= 1_000_000_000) return `${(value / 1_000_000_000).toFixed(2)}B`;
    if (value >= 1_000_000) return `${(value / 1_000_000).toFixed(2)}M`;
    if (value >= 1_000) return `${(value / 1_000).toFixed(1)}K`;
    return `${Math.trunc(value)}`;
  }

  static money(value: number): string {
    if (value <= 0) return '$0';
    if (value < 0.01) return '<$0.01';
    return `$${value.toFixed(2)}`;
  }

  bars(period: UsagePeriodModel, today: string): UsageBarModel[] {
    if (period === UsagePeriodModel.Day) return [];
    const monthly = period === UsagePeriodModel.Year || period === UsagePeriodModel.All;
    const sums = new Map<string, UsageBarModel>();
    for (const day of this.days) {
      const key = monthly ? day.id.slice(0, 7) : day.id;
      let bar = sums.get(key);
      if (bar === undefined) {
        bar = new UsageBarModel();
        bar.id = key;
        sums.set(key, bar);
      }
      bar.tokens += day.tokens;
      bar.cost += day.cost;
    }
    let from = today;
    if (period === UsagePeriodModel.Week) from = shiftDate(today, -7);
    else if (period === UsagePeriodModel.Month) from = `${today.slice(0, 7)}-01`;
    else if (period === UsagePeriodModel.Year) from = `${today.slice(0, 4)}-01-01`;
    const observed = this.days.map((bar: UsageBarModel) => monthly ? bar.id : bar.id).sort();
    if (observed.length > 0 && observed[0] < from) from = monthly ? `${observed[0].slice(0, 7)}-01` : observed[0];
    const to = observed.length > 0 && observed[observed.length - 1] > today ? observed[observed.length - 1] : today;
    const out: UsageBarModel[] = [];
    let cursor = monthly ? `${from.slice(0, 7)}-01` : from;
    const end = monthly ? `${to.slice(0, 7)}-01` : to;
    while (cursor <= end && out.length < 1200) {
      const key = monthly ? cursor.slice(0, 7) : cursor;
      const found = sums.get(key);
      const item = new UsageBarModel();
      item.id = key;
      item.tokens = found?.tokens ?? 0;
      item.cost = found?.cost ?? 0;
      out.push(item);
      cursor = monthly ? nextMonth(cursor) : shiftDate(cursor, 1);
    }
    return out;
  }

  static sorted(shares: UsageShareModel[], metric: UsageMetricModel): UsageShareModel[] {
    return shares.slice().sort((a: UsageShareModel, b: UsageShareModel) => {
      const first = metric === UsageMetricModel.Cost ? b.cost - a.cost : b.tokens - a.tokens;
      if (first !== 0) return first;
      const second = metric === UsageMetricModel.Cost ? b.tokens - a.tokens : b.cost - a.cost;
      return second !== 0 ? second : a.id.localeCompare(b.id);
    });
  }
}

export type UsagePageLoader = (period: string) => Promise<UsageStatsModel | undefined>;

/** Settings → Usage. The host returns totals and history; this view only
 * renders the API model and lets the caller fetch one of the five periods. */
@Component
export struct UsagePage {
  dark: boolean = false;
  load: UsagePageLoader | undefined = undefined;
  onBack: (() => void) | undefined = undefined;
  @State private zh: boolean = false;
  @State private period: UsagePeriodModel = UsagePeriodModel.Month;
  @State private metric: UsageMetricModel = UsageMetricModel.Cost;
  @State private stats: UsageStatsModel | undefined = undefined;
  @State private shownPeriod: UsagePeriodModel | undefined = undefined;
  @State private selectedBar: string = '';
  @State private state: string = 'loading';
  @State private allModels: boolean = false;
  private requestId: number = 0;
  private pricePolls: number = 0;
  private priceTimer: number = -1;

  aboutToAppear(): void {
    this.zh = extendedSettingsIsChinese();
    this.fetch(this.period);
  }

  aboutToDisappear(): void {
    if (this.priceTimer !== -1) clearTimeout(this.priceTimer);
    this.priceTimer = -1;
  }

  private bars(): UsageBarModel[] {
    const stats = this.stats;
    if (stats === undefined) {
      return [];
    }
    return stats.bars(this.shownPeriod ?? this.period, todayDateKey());
  }

  private selectedBarValue(): UsageBarModel | undefined {
    return this.bars().find((bar: UsageBarModel) => bar.id === this.selectedBar);
  }

  private visibleModels(): UsageShareModel[] {
    const stats = this.stats;
    if (stats === undefined) {
      return [];
    }
    const sorted = UsageStatsModel.sorted(stats.models, this.metric);
    return this.allModels ? sorted : sorted.slice(0, 8);
  }

  private barTop(bars: UsageBarModel[]): number {
    let top = 0;
    for (const bar of bars) {
      top = Math.max(top, this.metric === UsageMetricModel.Cost ? bar.cost : bar.tokens);
    }
    return top;
  }

  private barHeight(bar: UsageBarModel, bars: UsageBarModel[]): number {
    const top = this.barTop(bars);
    const value = this.metric === UsageMetricModel.Cost ? bar.cost : bar.tokens;
    return top > 0 && value > 0 ? Math.max(2, 108 * value / top) : 0;
  }

  build() {
    Column() {
      SettingsPageHeader({
        title: this.zh ? '使用量' : 'Usage',
        dark: this.dark,
        trailing: this.zh ? '刷新' : 'Refresh',
        onBack: () => this.onBack?.(),
        onTrailing: () => this.fetch(this.period)
      })
      List() {
        ListItem() { this.periodPicker(); }
        if (this.state === 'loading') {
          ListItem() { this.message(this.zh ? '正在加载…' : 'Loading…', true); }
        } else if (this.state === 'old') {
          ListItem() { this.message(this.zh ? '请更新电脑上的 Alma，然后再从这里查看。' : 'Update Alma on your computer to do this from here.', false); }
        } else if (this.state === 'failed') {
          ListItem() {
            Column({ space: 8 }) {
              this.message(this.zh ? '无法加载使用量。' : 'Could not load usage.', false)
              Button(this.zh ? '重试' : 'Try Again').fontSize(SettingsStyle.text(Tokens.textBody))
                .fontColor(SettingsStyle.accent(this.dark)).backgroundColor(Color.Transparent)
                .onClick(() => this.fetch(this.period))
            }.width('100%').padding(SettingsStyle.PAGE_PAD_X)
          }
        } else if (this.stats === undefined || this.stats.isEmpty()) {
          ListItem() { this.message(this.zh ? '暂无使用量。' : 'No usage yet.', false); }
        } else {
          ListItem() { this.summaryCard(this.stats as UsageStatsModel); }
          if (UsageStatsModel.sorted((this.stats as UsageStatsModel).providers, this.metric).length > 0) {
            ListItemGroup({ header: this.section(this.zh ? '按 Provider' : 'By Provider') }) {
              ForEach(UsageStatsModel.sorted((this.stats as UsageStatsModel).providers, this.metric), (share: UsageShareModel) => {
                ListItem() { this.shareRow(share, this.stats?.pricesPending ?? false); }
              }, (share: UsageShareModel) => `provider:${share.id}`)
            }
          }
          if (UsageStatsModel.sorted((this.stats as UsageStatsModel).models, this.metric).length > 0) {
            ListItemGroup({
              header: this.section(this.zh ? '按模型' : 'By Model'),
              footer: this.footer(this.zh
                ? '费用按公开标价估算，不包括 coding agent 自己的会话。'
                : "Costs are estimated from list prices. Coding agents' own sessions aren't included.")
            }) {
              ForEach(this.visibleModels(), (share: UsageShareModel) => {
                ListItem() { this.shareRow(share, this.stats?.pricesPending ?? false); }
              }, (share: UsageShareModel) => `model:${share.id}`)
              if (!this.allModels && UsageStatsModel.sorted((this.stats as UsageStatsModel).models, this.metric).length > 8) {
                ListItem() {
                  Button(this.zh ? `显示全部 ${UsageStatsModel.sorted((this.stats as UsageStatsModel).models, this.metric).length} 项`
                    : `Show All ${UsageStatsModel.sorted((this.stats as UsageStatsModel).models, this.metric).length}`)
                    .fontSize(SettingsStyle.text(Tokens.textBody)).fontColor(SettingsStyle.accent(this.dark))
                    .backgroundColor(Color.Transparent).padding({ left: SettingsStyle.PAGE_PAD_X, top: 8, bottom: 8 })
                    .onClick(() => { this.allModels = true; })
                }
              }
            }
          }
        }
      }
      .width('100%').layoutWeight(1).scrollBar(BarState.Off)
      .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark) })
    }
    .width('100%').height('100%').backgroundColor(SettingsStyle.bg(this.dark))
  }

  @Builder
  private periodPicker() {
    Row({ space: 3 }) {
      ForEach([
        UsagePeriodModel.Day, UsagePeriodModel.Week, UsagePeriodModel.Month, UsagePeriodModel.Year, UsagePeriodModel.All
      ], (value: UsagePeriodModel) => {
        Text(this.periodTitle(value))
          .fontSize(SettingsStyle.text(Tokens.textCaption))
          .fontColor(this.period === value ? SettingsStyle.fg(this.dark) : SettingsStyle.secondary(this.dark))
          .backgroundColor(this.period === value ? SettingsStyle.input(this.dark) : Color.Transparent)
          .borderRadius(8).padding({ left: 8, right: 8, top: 7, bottom: 7 }).layoutWeight(1)
          .textAlign(TextAlign.Center)
          .onClick(() => {
            if (this.period !== value) {
              this.period = value;
              this.selectedBar = '';
              this.allModels = false;
              this.fetch(value);
            }
          })
      }, (value: UsagePeriodModel) => value)
    }
    .width('100%').padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 9, bottom: 9 })
  }

  @Builder
  private summaryCard(stats: UsageStatsModel) {
    Column({ space: 16 }) {
      Row({ space: 12 }) {
        Column({ space: 4 }) {
          Text(this.selectedBar.length > 0 && this.selectedBarValue() !== undefined
            ? `${this.zh ? '费用' : 'Cost'} · ${usageBarLabel(this.selectedBarValue()?.id ?? '', this.zh)}`
            : (this.zh ? '预估费用' : 'Estimated Cost'))
            .fontSize(SettingsStyle.text(Tokens.textCaption)).fontColor(SettingsStyle.secondary(this.dark)).maxLines(1)
          Text(stats.pricesPending && this.metric === UsageMetricModel.Cost ? '–'
            : this.metric === UsageMetricModel.Cost
              ? UsageStatsModel.money(this.selectedBarValue()?.cost ?? stats.cost)
              : UsageStatsModel.tokens(this.selectedBarValue()?.tokens ?? stats.tokens))
            .fontSize(SettingsStyle.text(26)).fontColor(SettingsStyle.fg(this.dark)).fontWeight(FontWeight.Medium).maxLines(1)
        }.layoutWeight(1).onClick(() => { this.metric = UsageMetricModel.Cost; })
        Column({ space: 4 }) {
          Text(this.selectedBar.length > 0 && this.selectedBarValue() !== undefined
            ? `${this.zh ? '令牌' : 'Tokens'} · ${usageBarLabel(this.selectedBarValue()?.id ?? '', this.zh)}` : (this.zh ? '令牌' : 'Tokens'))
            .fontSize(SettingsStyle.text(Tokens.textCaption)).fontColor(SettingsStyle.secondary(this.dark)).maxLines(1)
          Text(UsageStatsModel.tokens(this.selectedBarValue()?.tokens ?? stats.tokens))
            .fontSize(SettingsStyle.text(26)).fontColor(SettingsStyle.fg(this.dark)).fontWeight(FontWeight.Medium).maxLines(1)
        }.layoutWeight(1).onClick(() => { this.metric = UsageMetricModel.Tokens; })
      }
      if (this.bars().length > 1) this.chart(this.bars())
      Column({ space: 8 }) {
        this.totalLine(this.zh ? '输入' : 'Input', UsageStatsModel.tokens(stats.input))
        this.totalLine(this.zh ? '输出' : 'Output', UsageStatsModel.tokens(stats.output))
        if (stats.cacheRead > 0) this.totalLine(this.zh ? '缓存读取' : 'Cache Read', UsageStatsModel.tokens(stats.cacheRead))
        if (stats.cacheWrite > 0) this.totalLine(this.zh ? '缓存写入' : 'Cache Write', UsageStatsModel.tokens(stats.cacheWrite))
        this.totalLine(this.zh ? '消息' : 'Messages', `${Math.trunc(stats.messages)}`)
      }
      if (stats.pricesPending) Text(this.zh ? '正在读取价格…' : 'Reading price list…')
        .fontSize(SettingsStyle.text(Tokens.textCaption)).fontColor(SettingsStyle.secondary(this.dark))
    }
    .width('100%').padding(SettingsStyle.PAGE_PAD_X)
    .backgroundColor(SettingsStyle.cell(this.dark)).borderRadius(SettingsStyle.CARD_RADIUS)
    .margin({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 6, bottom: 6 })
    .opacity(this.shownPeriod === this.period ? 1 : 0.55)
  }

  @Builder
  private chart(bars: UsageBarModel[]) {
    Column({ space: 3 }) {
      Row() {
        Blank().layoutWeight(1)
        Text(this.metric === UsageMetricModel.Cost ? UsageStatsModel.money(this.barTop(bars)) : UsageStatsModel.tokens(this.barTop(bars)))
          .fontSize(SettingsStyle.text(Tokens.textCaption - 1)).fontColor(SettingsStyle.secondary(this.dark))
      }.width('100%')
      Row({ space: 2 }) {
        ForEach(bars, (bar: UsageBarModel) => {
          Column() {
            Blank().layoutWeight(1)
            Row().width('100%').height(this.barHeight(bar, bars))
              .backgroundColor(bar.id === this.selectedBar ? SettingsStyle.fg(this.dark) : SettingsStyle.input(this.dark))
              .borderRadius({ topLeft: 3, topRight: 3, bottomLeft: 0, bottomRight: 0 })
          }
          .layoutWeight(1).height(112)
          .opacity(this.selectedBar.length === 0 || this.selectedBar === bar.id ? 1 : 0.4)
          .onClick(() => { this.selectedBar = this.selectedBar === bar.id ? '' : bar.id; })
        }, (bar: UsageBarModel) => bar.id)
      }.width('100%').height(112)
      Row() {
        Text(bars.length > 0 ? usageBarLabel(bars[0].id, this.zh) : '')
          .fontSize(SettingsStyle.text(Tokens.textCaption - 1)).fontColor(SettingsStyle.secondary(this.dark)).layoutWeight(1)
        Text(bars.length > 0 ? usageBarLabel(bars[bars.length - 1].id, this.zh) : '')
          .fontSize(SettingsStyle.text(Tokens.textCaption - 1)).fontColor(SettingsStyle.secondary(this.dark))
      }.width('100%')
    }.width('100%')
  }

  @Builder
  private totalLine(title: string, value: string) {
    Row() {
      Text(title).fontSize(SettingsStyle.text(Tokens.textCaption)).fontColor(SettingsStyle.fg(this.dark)).layoutWeight(1)
      Text(value).fontSize(SettingsStyle.text(Tokens.textCaption)).fontColor(SettingsStyle.fg(this.dark))
    }.width('100%')
  }

  @Builder
  private section(title: string) { SettingsSectionHeader({ title: title, dark: this.dark }); }

  @Builder
  private footer(text: string) { Text(text).fontSize(SettingsStyle.text(Tokens.textCaption))
    .fontColor(SettingsStyle.secondary(this.dark)).padding({ left: 32, right: 32, top: 5, bottom: 10 }); }

  @Builder
  private message(text: string, loading: boolean) {
    Row({ space: 8 }) {
      if (loading) LoadingProgress().width(16).height(16);
      Text(text).fontSize(SettingsStyle.text(Tokens.textBody)).fontColor(SettingsStyle.secondary(this.dark))
    }.width('100%').padding(SettingsStyle.PAGE_PAD_X)
  }

  @Builder
  private shareRow(share: UsageShareModel, pricesPending: boolean) {
    Row({ space: 10 }) {
      Column({ space: 3 }) {
        Text(share.name).fontSize(SettingsStyle.text(Tokens.textBody)).fontColor(SettingsStyle.fg(this.dark))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (share.from.length > 0) Text(share.from).fontSize(SettingsStyle.text(Tokens.textCaption))
          .fontColor(SettingsStyle.secondary(this.dark)).maxLines(1)
      }.layoutWeight(1)
      Column({ space: 3 }) {
        Text(pricesPending ? '–' : (this.metric === UsageMetricModel.Cost
          ? share.cost > 0 ? UsageStatsModel.money(share.cost)
            : share.pricing === 'included' ? (this.zh ? '已包含' : 'Included')
              : share.pricing === 'unknown' ? (this.zh ? '无价格' : 'No Price') : UsageStatsModel.money(0)
          : UsageStatsModel.tokens(share.tokens)))
          .fontSize(SettingsStyle.text(Tokens.textCaption)).fontColor(SettingsStyle.fg(this.dark))
        Text(this.metric === UsageMetricModel.Cost ? UsageStatsModel.tokens(share.tokens)
          : pricesPending ? '–' : UsageStatsModel.money(share.cost))
          .fontSize(SettingsStyle.text(Tokens.textCaption - 1)).fontColor(SettingsStyle.secondary(this.dark))
      }.alignItems(HorizontalAlign.End)
    }.width('100%').padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 10, bottom: 10 })
  }

  private periodTitle(period: UsagePeriodModel): string {
    if (this.zh) {
      if (period === UsagePeriodModel.Day) return '今天';
      if (period === UsagePeriodModel.Week) return '7 天';
      if (period === UsagePeriodModel.Month) return '本月';
      if (period === UsagePeriodModel.Year) return '本年';
      return '全部';
    }
    if (period === UsagePeriodModel.Day) return 'Today';
    if (period === UsagePeriodModel.Week) return '7 Days';
    if (period === UsagePeriodModel.Month) return 'Month';
    if (period === UsagePeriodModel.Year) return 'Year';
    return 'All';
  }

  private fetch(period: UsagePeriodModel): void {
    const loader = this.load;
    if (loader === undefined) { this.state = 'failed'; return; }
    const requestId = ++this.requestId;
    if (this.shownPeriod !== period) this.pricePolls = 0;
    if (this.stats === undefined || this.shownPeriod !== period) this.state = 'loading';
    loader(period).then((stats: UsageStatsModel | undefined) => {
      if (requestId !== this.requestId) return;
      if (stats === undefined) {
        this.state = 'old';
      } else {
        this.stats = stats;
        this.shownPeriod = period;
        this.metric = stats.cost > 0 || stats.pricesPending ? UsageMetricModel.Cost : UsageMetricModel.Tokens;
        this.state = 'ready';
        if (stats.pricesPending && this.pricePolls < 10) {
          this.pricePolls++;
          if (this.priceTimer !== -1) clearTimeout(this.priceTimer);
          this.priceTimer = setTimeout(() => { if (requestId === this.requestId) this.fetch(period); }, 2000);
        }
      }
    }).catch(() => {
      if (requestId === this.requestId) this.state = this.stats === undefined ? 'failed' : 'ready';
    });
  }
}

/** A public card link managed from Settings → Shared Web Pages. */
export class SharedPageModel {
  sourceKey: string = '';
  cardId: string = '';
  slug: string = '';
  shareUrl: string = '';
  title: string = '';
  visibility: string = 'unlisted';
  viewCount: number = 0;
  expiresAt: string = '';
  publishedHash: string = '';
  currentHash: string = '';

  static from(raw: Object): SharedPageModel | undefined {
    const value = raw as Record<string, Object>;
    const sourceKey = ExtendedSettingsJson.string(value, 'sourceKey');
    const slug = ExtendedSettingsJson.string(value, 'slug');
    const shareUrl = ExtendedSettingsJson.string(value, 'shareUrl');
    if (sourceKey.length === 0 || slug.length === 0 || shareUrl.length === 0) return undefined;
    const out = new SharedPageModel();
    out.sourceKey = sourceKey;
    out.cardId = ExtendedSettingsJson.string(value, 'cardId');
    out.slug = slug;
    out.shareUrl = shareUrl;
    out.title = ExtendedSettingsJson.string(value, 'title');
    out.visibility = ExtendedSettingsJson.string(value, 'visibility', 'unlisted');
    out.viewCount = Math.max(0, Math.trunc(ExtendedSettingsJson.number(value, 'viewCount')));
    out.expiresAt = ExtendedSettingsJson.string(value, 'expiresAt');
    out.publishedHash = ExtendedSettingsJson.string(value, 'publishedHash');
    out.currentHash = ExtendedSettingsJson.string(value, 'currentHash');
    return out;
  }

  hasUpdate(): boolean {
    return this.publishedHash.length > 0 && this.currentHash.length > 0 &&
      this.publishedHash.toLowerCase() !== this.currentHash.toLowerCase();
  }

  isProtected(): boolean { return this.visibility === 'passcode'; }
}

export class SharedPageConfigModel {
  shareServerUrl: string = '';
  defaultShareServerUrl: string = 'https://share.alma.now';
  hasToken: boolean = false;

  static from(raw: Object | undefined): SharedPageConfigModel {
    const out = new SharedPageConfigModel();
    if (raw === undefined || raw === null || typeof raw !== 'object') return out;
    const value = raw as Record<string, Object>;
    out.shareServerUrl = ExtendedSettingsJson.string(value, 'shareServerUrl');
    out.defaultShareServerUrl = ExtendedSettingsJson.string(value, 'defaultShareServerUrl', out.defaultShareServerUrl);
    out.hasToken = ExtendedSettingsJson.boolean(value, 'hasToken');
    return out;
  }
}

export class SharedPagesSnapshot {
  shares: SharedPageModel[] = [];
  config: SharedPageConfigModel = new SharedPageConfigModel();

  static from(sharesRaw: Object[], configRaw: Object | undefined): SharedPagesSnapshot {
    const out = new SharedPagesSnapshot();
    for (const raw of sharesRaw) {
      if (raw === null || typeof raw !== 'object') continue;
      const share = SharedPageModel.from(raw);
      if (share !== undefined) out.shares.push(share);
    }
    out.shares.sort((a: SharedPageModel, b: SharedPageModel) => b.slug.localeCompare(a.slug));
    out.config = SharedPageConfigModel.from(configRaw);
    return out;
  }
}

export type SharedPagesLoader = (refresh: boolean) => Promise<SharedPagesSnapshot>;
export type SharedPagesSaveConfig =
  (serverUrl: string, token: string, clearToken: boolean) => Promise<SharedPageConfigModel | undefined>;
export type SharedPagesStop = (sourceKey: string, slug: string) => Promise<boolean>;

/** Settings → Shared Web Pages: links, access state and share-server config.
 * API work is passed as closures so the main shell can bind its active host. */
@Component
export struct SharedWebPagesPage {
  dark: boolean = false;
  load: SharedPagesLoader | undefined = undefined;
  saveConfig: SharedPagesSaveConfig | undefined = undefined;
  stopSharing: SharedPagesStop | undefined = undefined;
  onBack: (() => void) | undefined = undefined;
  @State private zh: boolean = false;
  @State private shares: SharedPageModel[] = [];
  @State private config: SharedPageConfigModel = new SharedPageConfigModel();
  @State private loading: boolean = true;
  @State private refreshing: boolean = false;
  @State private listError: string = '';
  @State private configError: string = '';
  @State private configNotice: string = '';
  @State private urlDraft: string = '';
  @State private tokenDraft: string = '';
  @State private clearToken: boolean = false;
  @State private saving: boolean = false;
  @State private busySlug: string = '';
  @State private copiedSlug: string = '';
  private requestId: number = 0;
  private configSynced: boolean = false;

  aboutToAppear(): void {
    this.zh = extendedSettingsIsChinese();
    this.reload(false);
  }

  build() {
    Column() {
      SettingsPageHeader({
        title: this.zh ? '共享网页' : 'Shared Web Pages',
        dark: this.dark,
        trailing: this.refreshing ? (this.zh ? '正在刷新…' : 'Refreshing…') : (this.zh ? '刷新' : 'Refresh'),
        onBack: () => this.onBack?.(),
        onTrailing: () => this.reload(true)
      })
      List() {
        if (this.listError.length > 0) {
          ListItem() { this.errorRow(this.listError); }
        }
        ListItemGroup({ header: this.section(this.zh ? '共享页面' : 'Shared Pages') }) {
          if (this.loading && this.shares.length === 0) {
            ListItem() { this.message(this.zh ? '正在加载…' : 'Loading…', true); }
          } else if (this.shares.length === 0) {
            ListItem() {
              Column({ space: 4 }) {
                Text(this.zh ? '还没有共享网页' : 'No shared web pages yet')
                  .fontSize(SettingsStyle.text(Tokens.textBody)).fontColor(SettingsStyle.fg(this.dark))
                Text(this.zh ? '在聊天中共享交互卡片，即可发布为网页链接。'
                  : 'Share an interactive card from a chat to publish it as a web link.')
                  .fontSize(SettingsStyle.text(Tokens.textCaption)).fontColor(SettingsStyle.secondary(this.dark))
              }.width('100%').padding(SettingsStyle.PAGE_PAD_X)
            }
          } else {
            ForEach(this.shares, (share: SharedPageModel) => {
              ListItem() { this.sharedRow(share); }
            }, (share: SharedPageModel) => share.sourceKey)
          }
        }
        ListItemGroup({
          header: this.section(this.zh ? '共享服务器' : 'Share Server'),
          footer: this.footer(this.zh
            ? '默认使用 https://share.alma.now。留空可恢复默认服务器，也可以填写自建共享服务器。'
            : 'Default is https://share.alma.now. Leave blank to use the default server, or enter your self-hosted share server URL.')
        }) {
          ListItem() {
            Column({ space: 5 }) {
              Text(this.zh ? '服务器 URL' : 'Server URL').fontSize(SettingsStyle.text(Tokens.textCaption))
                .fontColor(SettingsStyle.secondary(this.dark))
              TextInput({ placeholder: this.config.defaultShareServerUrl, text: this.urlDraft })
                .width('100%').height(40).borderRadius(10).backgroundColor(SettingsStyle.input(this.dark))
                .fontColor(SettingsStyle.fg(this.dark)).onChange((value: string) => {
                  this.urlDraft = value;
                  this.configNotice = '';
                  this.configError = '';
                })
            }.width('100%').padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 8, bottom: 8 })
          }
          ListItem() {
            Column({ space: 5 }) {
              Row({ space: 8 }) {
                Text('API Token').fontSize(SettingsStyle.text(Tokens.textCaption)).fontColor(SettingsStyle.secondary(this.dark))
                if (this.config.hasToken && !this.clearToken) {
                  Text(this.zh ? '已配置' : 'Configured').fontSize(SettingsStyle.text(Tokens.textCaption - 1))
                    .fontColor(SettingsStyle.accent(this.dark))
                }
              }
              TextInput({ placeholder: this.config.hasToken ? (this.zh ? '替换 API Token（可选）' : 'Replace API Token (optional)')
                : (this.zh ? 'API Token（可选）' : 'API Token (optional)'), text: this.tokenDraft })
                .width('100%').height(40).borderRadius(10).backgroundColor(SettingsStyle.input(this.dark))
                .fontColor(SettingsStyle.fg(this.dark)).type(InputType.Password).onChange((value: string) => {
                  this.tokenDraft = value;
                  if (value.length > 0) this.clearToken = false;
                  this.configNotice = '';
                  this.configError = '';
                })
            }.width('100%').padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 8, bottom: 8 })
          }
          if (this.config.hasToken && !this.clearToken) {
            ListItem() {
              Button(this.zh ? '清除 Token' : 'Clear Token')
                .fontSize(SettingsStyle.text(Tokens.textBody)).fontColor(SettingsStyle.danger(this.dark))
                .backgroundColor(Color.Transparent).padding({ left: SettingsStyle.PAGE_PAD_X, top: 7, bottom: 7 })
                .enabled(!this.saving).onClick(() => {
                  this.clearToken = true;
                  this.tokenDraft = '';
                  this.configNotice = '';
                })
            }
          } else if (this.clearToken) {
            ListItem() { this.message(this.zh ? '保存时将清除 Token' : 'Token will be cleared on Save', false); }
          }
          ListItem() {
            Row({ space: 12 }) {
              Button(this.saving ? (this.zh ? '正在保存…' : 'Saving…') : (this.zh ? '保存' : 'Save'))
                .fontSize(SettingsStyle.text(Tokens.textBody)).fontColor(SettingsStyle.accent(this.dark))
                .backgroundColor(Color.Transparent).enabled(!this.saving && this.hasConfigChanges())
                .onClick(() => this.persistConfig(false))
              if (this.configNotice.length > 0) Text(this.configNotice)
                .fontSize(SettingsStyle.text(Tokens.textCaption)).fontColor(SettingsStyle.accent(this.dark))
            }.width('100%').padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 6, bottom: 6 })
          }
          if (this.canReset()) {
            ListItem() {
              Button(this.zh ? '恢复默认' : 'Reset to Default')
                .fontSize(SettingsStyle.text(Tokens.textBody)).fontColor(SettingsStyle.danger(this.dark))
                .backgroundColor(Color.Transparent).padding({ left: SettingsStyle.PAGE_PAD_X, top: 7, bottom: 7 })
                .enabled(!this.saving).onClick(() => this.persistConfig(true))
            }
          }
          if (this.configError.length > 0) ListItem() { this.errorRow(this.configError); }
        }
      }
      .width('100%').layoutWeight(1).scrollBar(BarState.Off)
      .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark) })
    }
    .width('100%').height('100%').backgroundColor(SettingsStyle.bg(this.dark))
  }

  @Builder
  private sharedRow(share: SharedPageModel) {
    Column({ space: 9 }) {
      Row({ space: 6 }) {
        Text(share.title.trim().length > 0 ? share.title : (this.zh ? '未命名' : 'Untitled'))
          .fontSize(SettingsStyle.text(Tokens.textBody)).fontWeight(FontWeight.Medium)
          .fontColor(SettingsStyle.fg(this.dark)).layoutWeight(1).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (share.isProtected()) this.badge(this.zh ? '已加锁' : 'Passcode')
        if (share.hasUpdate()) this.badge(this.zh ? '有更新' : 'Update')
        if (this.busySlug === share.slug) LoadingProgress().width(14).height(14)
      }
      Text(share.shareUrl).fontSize(SettingsStyle.text(Tokens.textCaption))
        .fontColor(SettingsStyle.secondary(this.dark)).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Row({ space: 8 }) {
        Text(`${share.viewCount} ${this.zh ? '次浏览' : (share.viewCount === 1 ? 'view' : 'views')}`)
          .fontSize(SettingsStyle.text(Tokens.textCaption)).fontColor(SettingsStyle.secondary(this.dark))
        Text(this.expiry(share.expiresAt)).fontSize(SettingsStyle.text(Tokens.textCaption))
          .fontColor(SettingsStyle.secondary(this.dark))
      }
      Row({ space: 12 }) {
        Button(this.copiedSlug === share.slug ? (this.zh ? '已复制' : 'Copied') : (this.zh ? '复制' : 'Copy'))
          .fontSize(SettingsStyle.text(Tokens.textCaption)).fontColor(SettingsStyle.accent(this.dark))
          .backgroundColor(Color.Transparent).onClick(() => this.copy(share))
        Button(this.zh ? '分享' : 'Share').fontSize(SettingsStyle.text(Tokens.textCaption))
          .fontColor(SettingsStyle.accent(this.dark)).backgroundColor(Color.Transparent).onClick(() => this.share(share))
        Button(this.zh ? '打开' : 'Open').fontSize(SettingsStyle.text(Tokens.textCaption))
          .fontColor(SettingsStyle.accent(this.dark)).backgroundColor(Color.Transparent).onClick(() => this.open(share))
        Blank()
        Button(this.zh ? '停止共享' : 'Stop Sharing').fontSize(SettingsStyle.text(Tokens.textCaption))
          .fontColor(SettingsStyle.danger(this.dark)).backgroundColor(Color.Transparent)
          .enabled(this.busySlug.length === 0).onClick(() => this.confirmStop(share))
      }
      if (share.hasUpdate()) Text(this.zh ? '共享内容有更新' : 'Update available')
        .fontSize(SettingsStyle.text(Tokens.textCaption)).fontColor(SettingsStyle.secondary(this.dark))
    }
    .width('100%').padding(SettingsStyle.PAGE_PAD_X)
    .backgroundColor(SettingsStyle.cell(this.dark)).borderRadius(SettingsStyle.CARD_RADIUS)
    .margin({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 5, bottom: 5 })
  }

  @Builder
  private badge(text: string) {
    Text(text).fontSize(SettingsStyle.text(Tokens.textCaption - 1)).fontColor(SettingsStyle.accent(this.dark))
      .backgroundColor(SettingsStyle.input(this.dark)).borderRadius(8).padding({ left: 6, right: 6, top: 2, bottom: 2 })
  }

  @Builder
  private section(title: string) { SettingsSectionHeader({ title: title, dark: this.dark }); }

  @Builder
  private footer(text: string) {
    Text(text).fontSize(SettingsStyle.text(Tokens.textCaption)).fontColor(SettingsStyle.secondary(this.dark))
      .padding({ left: SettingsStyle.PAGE_PAD_X * 2, right: SettingsStyle.PAGE_PAD_X * 2, top: 5, bottom: 10 })
  }

  @Builder
  private errorRow(text: string) {
    Text(text).fontSize(SettingsStyle.text(Tokens.textCaption)).fontColor(SettingsStyle.danger(this.dark))
      .width('100%').padding(SettingsStyle.PAGE_PAD_X)
  }

  @Builder
  private message(text: string, loading: boolean) {
    Row({ space: 8 }) {
      if (loading) LoadingProgress().width(16).height(16);
      Text(text).fontSize(SettingsStyle.text(Tokens.textBody)).fontColor(SettingsStyle.secondary(this.dark))
    }.width('100%').padding(SettingsStyle.PAGE_PAD_X)
  }

  private reload(refresh: boolean): void {
    const loader = this.load;
    if (this.refreshing) return;
    if (loader === undefined) {
      this.loading = false;
      this.listError = this.zh ? '尚未连接到电脑。' : 'Not connected to a computer.';
      return;
    }
    const requestId = ++this.requestId;
    this.refreshing = true;
    this.loading = this.shares.length === 0;
    loader(refresh).then((snapshot: SharedPagesSnapshot) => {
      if (requestId !== this.requestId) return;
      this.shares = snapshot.shares;
      this.config = snapshot.config;
      if (!this.configSynced) {
        this.urlDraft = snapshot.config.shareServerUrl;
        this.configSynced = true;
      }
      this.listError = '';
      this.configError = '';
      this.refreshing = false;
      this.loading = false;
    }).catch(() => {
      if (requestId !== this.requestId) return;
      this.listError = this.zh ? '无法加载共享网页。' : "Couldn't load shared web pages.";
      this.refreshing = false;
      this.loading = false;
    });
  }

  private hasConfigChanges(): boolean {
    return this.urlDraft.trim() !== this.config.shareServerUrl || this.tokenDraft.trim().length > 0 || this.clearToken;
  }

  private canReset(): boolean {
    return this.config.shareServerUrl.length > 0 || this.urlDraft.trim().length > 0 ||
      this.config.hasToken || this.tokenDraft.trim().length > 0;
  }

  private persistConfig(reset: boolean): void {
    const save = this.saveConfig;
    if (this.saving) return;
    if (save === undefined) {
      this.configError = this.zh ? '尚未连接到电脑。' : 'Not connected to a computer.';
      return;
    }
    let serverUrl = reset ? '' : this.urlDraft.trim();
    if (serverUrl.length > 0) {
      while (serverUrl.endsWith('/')) serverUrl = serverUrl.slice(0, -1);
      try {
        const parsed = url.URL.parseURL(serverUrl);
        if (!/^https?:\/\//i.test(serverUrl) || parsed.hostname.length === 0) {
          throw new Error('invalid');
        }
      } catch (e) {
        this.configError = this.zh ? '请输入有效的 http:// 或 https:// URL。' : 'Enter a valid http:// or https:// URL.';
        this.configNotice = '';
        return;
      }
    }
    const clear = reset ? this.config.hasToken : this.clearToken;
    const token = reset ? '' : this.tokenDraft.trim();
    this.saving = true;
    this.configError = '';
    this.configNotice = '';
    save(serverUrl, token, clear).then((updated: SharedPageConfigModel | undefined) => {
      this.saving = false;
      if (updated === undefined) {
        this.configError = this.zh ? '保存失败。' : 'Could not save the share server settings.';
        return;
      }
      this.config = updated;
      this.urlDraft = updated.shareServerUrl;
      this.configSynced = true;
      this.tokenDraft = '';
      this.clearToken = false;
      this.configNotice = this.zh ? '已保存' : 'Saved';
    }).catch(() => {
      this.saving = false;
      this.configError = this.zh ? '保存失败。' : 'Could not save the share server settings.';
    });
  }

  private confirmStop(share: SharedPageModel): void {
    const title = share.title.trim().length > 0 ? share.title : (this.zh ? '未命名' : 'Untitled');
    this.getUIContext().showAlertDialog({
      title: this.zh ? `停止共享“${title}”？` : `Stop sharing “${title}”?`,
      message: this.zh ? '公开链接将立即失效。' : 'Anyone with the link will no longer be able to view this page.',
      autoCancel: true,
      primaryButton: { value: this.zh ? '取消' : 'Cancel', action: () => {} },
      secondaryButton: { value: this.zh ? '停止共享' : 'Stop Sharing', action: () => this.stop(share) }
    });
  }

  private stop(share: SharedPageModel): void {
    const stop = this.stopSharing;
    if (stop === undefined || this.busySlug.length > 0) return;
    this.busySlug = share.slug;
    stop(share.sourceKey, share.slug).then((ok: boolean) => {
      this.busySlug = '';
      if (ok) this.shares = this.shares.filter((item: SharedPageModel) => item.sourceKey !== share.sourceKey);
      else this.listError = this.zh ? '停止共享失败。' : 'Could not stop sharing this page.';
    }).catch(() => {
      this.busySlug = '';
      this.listError = this.zh ? '停止共享失败。' : 'Could not stop sharing this page.';
    });
  }

  private copy(share: SharedPageModel): void {
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, share.shareUrl);
    pasteboard.getSystemPasteboard().setData(data).then(() => {
      this.copiedSlug = share.slug;
      setTimeout(() => { if (this.copiedSlug === share.slug) this.copiedSlug = ''; }, 1800);
    }).catch(() => {
      this.listError = this.zh ? '无法复制链接。' : 'Could not copy the link.';
    });
  }

  private open(share: SharedPageModel): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (context === undefined) return;
    context.startAbility({ action: 'ohos.want.action.viewData', entities: ['entity.system.browsable'], uri: share.shareUrl })
      .catch(() => { this.listError = this.zh ? '无法打开链接。' : 'Could not open the link.'; });
  }

  private share(share: SharedPageModel): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (context === undefined) return;
    try {
      const data = new systemShare.SharedData({ utd: uniformTypeDescriptor.UniformDataType.HYPERLINK, content: share.shareUrl });
      new systemShare.ShareController(data).show(context, {}).catch(() => {
        this.listError = this.zh ? '无法分享链接。' : 'Could not share the link.';
      });
    } catch (e) {
      this.listError = this.zh ? '无法分享链接。' : 'Could not share the link.';
    }
  }

  private expiry(iso: string): string {
    if (iso.length === 0) return this.zh ? '无到期时间' : 'No expiry';
    const value = Date.parse(iso);
    if (!Number.isFinite(value)) return this.zh ? '到期时间未知' : 'Expiry unknown';
    if (value <= Date.now()) return this.zh ? '已过期' : 'Expired';
    return `${this.zh ? '到期' : 'Expires'} ${new Date(value).toLocaleDateString(this.zh ? 'zh-CN' : 'en-US')}`;
  }
}

class ExtendedSettingsJson {
  static string(value: Record<string, Object>, key: string, fallback: string = ''): string {
    const field = value[key];
    return typeof field === 'string' ? field as string : fallback;
  }

  static number(value: Record<string, Object>, key: string): number {
    const field = value[key];
    return typeof field === 'number' ? field as number : 0;
  }

  static boolean(value: Record<string, Object>, key: string): boolean {
    return value[key] === true;
  }

  static array(value: Record<string, Object>, key: string): Object[] | undefined {
    const field = value[key];
    return Array.isArray(field) ? field as Object[] : undefined;
  }
}

function extendedSettingsIsChinese(): boolean {
  try { return i18n.System.getSystemLanguage().toLowerCase().startsWith('zh'); } catch (e) { return false; }
}

function todayDateKey(): string {
  const date = new Date();
  return `${date.getFullYear()}-${twoDigits(date.getMonth() + 1)}-${twoDigits(date.getDate())}`;
}

function twoDigits(value: number): string { return value < 10 ? `0${value}` : `${value}`; }

function shiftDate(key: string, days: number): string {
  const parts = key.split('-');
  if (parts.length !== 3) return key;
  const date = new Date(Date.UTC(Number(parts[0]), Number(parts[1]) - 1, Number(parts[2]) + days));
  return `${date.getUTCFullYear()}-${twoDigits(date.getUTCMonth() + 1)}-${twoDigits(date.getUTCDate())}`;
}

function nextMonth(key: string): string {
  const parts = key.split('-');
  if (parts.length < 2) return key;
  let year = Number(parts[0]);
  let month = Number(parts[1]) + 1;
  if (month > 12) { month = 1; year++; }
  return `${year}-${twoDigits(month)}-01`;
}

function usageBarLabel(key: string, zh: boolean): string {
  const parts = key.split('-');
  if (parts.length < 2) return key;
  const year = Number(parts[0]);
  const month = Number(parts[1]);
  if (parts.length > 2) return zh ? `${month}月${Number(parts[2])}日` : `${month}/${Number(parts[2])}`;
  return zh ? `${year}年${month}月` : `${month}/${year}`;
}
