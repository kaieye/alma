import { HerdrClient } from '../../core/networking/HerdrClient';
import { AgentChatItem, AgentChatKind, HerdrChatAnswer, HerdrImage, HerdrToolCall, Wire } from '../../core/herdr/HerdrModels';
import { AgentChatStepGroup, AgentChatStepGroups } from '../../core/herdr/AgentChatStepGroups';
import { ActivityFoldSettings } from '../../core/chat/ActivityFolding';
import { ToolGroupSummaries, ToolGroupSummaryStore } from '../../core/chat/ToolGroupSummaries';
import { AppSettings } from '../../core/settings/AppSettings';
import { MarkdownBlock, MarkdownSplitter, BlockKind } from '../../core/markdown/MarkdownSplitter';
import { InlineMarkdown, InlineSpan, InlineStyle } from '../../core/markdown/InlineMarkdown';
import { TableParser } from '../../core/markdown/TableParser';
import { Haptics } from '../../platform/Haptics';
import { Palette, Tokens } from '../../design/Tokens';
import { GlassSurface } from '../../design/Glass';
import { RemoteImage } from '../../design/RemoteImage';
import { resourceText } from '../../design/SafeText';
import { ChatImageViewer } from '../chat/ChatImageViewer';

interface AgentSubagentPose {
  lift: number;
  stretch: number;
  tilt: number;
  turn: number;
}

/** The active `Agent` / `Task` calls that sit beside the pane's working bar. */
@Component
export struct AgentSubagentTray {
  @Prop items: AgentChatItem[] = [];
  @Prop expanded: boolean = false;
  @Prop dark: boolean = false;
  @Prop zh: boolean = false;
  @Prop effects: boolean = false;
  onToggle: (() => void) | undefined = undefined;
  onOpen: ((tool: HerdrToolCall) => void) | undefined = undefined;

  build() {
    Column({ space: 6 }) {
      if (this.expanded && this.items.length > 0) {
        Column({ space: 2 }) {
          ForEach(this.items, (item: AgentChatItem, index: number) => {
            this.subagentRow(item, index)
          }, (item: AgentChatItem) => `subagent-${item.tool?.id ?? item.id}`)
        }
        .width('100%')
        .padding(6)
        .borderRadius(24)
        .backgroundColor(this.effects ? GlassSurface.barFill(this.dark) : this.card())
        .backdropBlur(this.effects ? GlassSurface.barBlur(this.dark) : 0)
        .border({ width: 0.8, color: this.dark ? Palette.borderDark : Palette.border })
        .constraintSize({ maxHeight: 244 })
      }
      Row({ space: 7 }) {
        AgentSubagentFace({ side: 24, phase: 0, dark: this.dark, effects: this.effects })
        Text(`${this.items.length}`)
          .fontSize(Tokens.textCaption)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.ink())
          .fontFeature('tnum')
      }
      .height(44)
      .padding({ left: 10, right: 14 })
      .borderRadius(22)
      .backgroundColor(this.effects ? GlassSurface.barFill(this.dark) : this.card())
      .backdropBlur(this.effects ? GlassSurface.barBlur(this.dark) : 0)
      .border({ width: 0.8, color: this.dark ? Palette.borderDark : Palette.border })
      .onClick(() => {
        Haptics.selection();
        this.onToggle?.();
      })
      .accessibilityText(this.items.length === 1 ? this.label('1 subagent working', '1 个子代理正在工作')
        : this.label(`${this.items.length} subagents working`, `${this.items.length} 个子代理正在工作`))
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private subagentRow(item: AgentChatItem, index: number) {
    if (item.tool !== undefined) {
      Row({ space: 10 }) {
        AgentSubagentFace({ side: 34, phase: index * 0.9, dark: this.dark, effects: this.effects })
        Column({ space: 1 }) {
          Text(Wire.str(item.tool!.input, 'description') ?? item.tool!.summary ?? this.label('Subagent', '子代理'))
            .fontSize(Tokens.textCaption)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.ink())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(Wire.str(item.tool!.input, 'subagent_type') ?? 'general-purpose')
            .fontSize(Tokens.textCaption)
            .fontColor(this.secondary())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        if (item.time > 0) {
          Text(this.elapsed(item.time))
            .fontSize(Tokens.textCaption)
            .fontColor(this.secondary())
            .maxLines(1)
        }
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(13).fontColor([this.secondary()])
      }
      .width('100%')
      .constraintSize({ minHeight: 52 })
      .padding({ left: 8, right: 8, top: 7, bottom: 7 })
      .borderRadius(20)
      .onClick(() => {
        Haptics.selection();
        this.onOpen?.(item.tool!);
      })
    }
  }

  private elapsed(startedAt: number): string {
    const seconds = Math.max(0, Math.floor((Date.now() - startedAt) / 1000));
    const hours = Math.floor(seconds / 3600);
    const minutes = Math.floor(seconds / 60) % 60;
    const secs = seconds % 60;
    return hours > 0 ? `${hours}:${String(minutes).padStart(2, '0')}:${String(secs).padStart(2, '0')}`
      : `${Math.floor(seconds / 60)}:${String(secs).padStart(2, '0')}`;
  }

  private label(en: string, zh: string): string { return this.zh ? zh : en; }
  private card(): string { return this.dark ? Palette.cardDark : Palette.card; }
  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
}

/** One expressive face frame for the small, ongoing subagent indicator. */
@Component
struct AgentSubagentFace {
  side: number = 24;
  phase: number = 0;
  dark: boolean = false;
  @Prop @Watch('onEffectsChanged') effects: boolean = false;

  @State private now: number = Date.now();
  private timer: number = -1;
  private static readonly beats: number[][] = [
    [1, 1.6], [2, 0.11], [1, 0.9], [3, 1.0], [1, 0.35], [4, 1.3],
    [2, 0.11], [1, 0.6], [5, 0.85], [8, 0.55], [1, 1.2], [2, 0.11],
    [1, 0.7], [9, 0.6], [1, 0.9], [6, 0.75]
  ];

  aboutToAppear(): void { this.syncFrameLoop(); }
  aboutToDisappear(): void { this.stopFrameLoop(); }

  private onEffectsChanged(): void {
    this.syncFrameLoop();
  }

  private syncFrameLoop(): void {
    if (!this.effects) {
      this.stopFrameLoop();
      return;
    }
    this.scheduleFrame();
  }

  private stopFrameLoop(): void {
    if (this.timer !== -1) clearTimeout(this.timer);
    this.timer = -1;
  }

  private scheduleFrame(): void {
    if (!this.effects || this.timer !== -1) return;
    this.now = Date.now();
    // Harmony samples frame-driven effects at 30 Hz; beat holds and the
    // phase offset still use their original wall-clock timings.
    this.timer = setTimeout(() => {
      this.timer = -1;
      this.scheduleFrame();
    }, 33);
  }

  build() {
    Stack() {
      Image(this.resource())
        .width(this.side)
        .height(this.side)
        .objectFit(ImageFit.Contain)
        .scale({ x: 2 - this.pose().stretch, y: this.pose().stretch, centerX: this.side / 2, centerY: this.side })
        .rotate({
          angle: this.pose().turn,
          x: 0,
          y: 1,
          z: 0,
          centerX: this.side / 2,
          centerY: this.side / 2,
          centerZ: 0,
          // ArkUI takes eye distance; normalize the iOS relative value to
          // this face's width before applying the same turn.
          perspective: this.side / 0.45
        })
    }
      .width(this.side)
      .height(this.side)
      .rotate({ angle: this.pose().tilt, x: 0, y: 0, z: 1, centerX: this.side / 2, centerY: this.side })
      .translate({ x: 0, y: this.pose().lift * this.side })
      .shadow({ radius: this.dark ? 1.5 : 0, color: '#29000000', offsetX: 0, offsetY: 1 })
  }

  /** Android's lift/stretch/tilt curves plus iOS's additional cubic turn. */
  private pose(): AgentSubagentPose {
    if (!this.effects) return { lift: 0, stretch: 1, tilt: 0, turn: 0 };

    const rest = 0.9 + this.phase * 0.35;
    const cycle = 1.36 + rest;
    const seconds = this.now / 1000;
    const t = ((seconds % cycle) + cycle) % cycle;
    const lift = t < 0.32
      ? 0.025 * Math.sin(t / 0.32 * Math.PI / 2)
      : t < 0.66
        ? 0.025 + (-0.08 - 0.025) * Math.sin((t - 0.32) / 0.34 * Math.PI / 2)
        : t < 1.36
          ? -0.08 * (1 - (t - 0.66) / 0.7) * Math.max(Math.cos((t - 0.66) / 0.7 * Math.PI * 1.5), -0.3)
          : 0;
    const stretch = t < 0.32
      ? 1 - 0.035 * Math.sin(t / 0.32 * Math.PI / 2)
      : t < 0.62
        ? 0.965 + 0.06 * Math.sin((t - 0.32) / 0.3 * Math.PI / 2)
        : t < 1.36
          ? 1.025 - 0.025 * Math.sin((t - 0.62) / 0.74 * Math.PI / 2)
          : 1;
    const tilt = t < 0.2
      ? 0
      : t < 0.62
        ? -3.5 * Math.sin((t - 0.2) / 0.42 * Math.PI / 2)
        : t < 1.12
          ? -3.5 + 5.5 * Math.sin((t - 0.62) / 0.5 * Math.PI / 2)
          : 2 * Math.max(0, 1 - (t - 1.12) / (0.24 + rest));
    // iOS: hold 0 for 0.3 s, cubic to 8° over 0.5 s, to -3.5° over
    // 0.6 s, then back to 0° over rest - 0.04 s. CubicKeyframe keeps
    // velocity continuous, so use the neighboring keyframes' time slopes.
    const turnSlopeAtEight = -3.5 / 1.1;
    const turnSlopeAtMinusThree = -8 / (cycle - 0.8);
    const turn = t < 0.3
      ? 0
      : t < 0.8
        ? this.cubicKeyframe(0, 8, 0, turnSlopeAtEight, 0.5, t - 0.3)
        : t < 1.4
          ? this.cubicKeyframe(8, -3.5, turnSlopeAtEight, turnSlopeAtMinusThree, 0.6, t - 0.8)
          : this.cubicKeyframe(-3.5, 0, turnSlopeAtMinusThree, 0, rest - 0.04, t - 1.4);
    return { lift, stretch, tilt, turn };
  }

  private cubicKeyframe(start: number, end: number, startVelocity: number, endVelocity: number,
    duration: number, elapsed: number): number {
    const t = Math.max(0, Math.min(1, elapsed / duration));
    const t2 = t * t;
    const t3 = t2 * t;
    return (2 * t3 - 3 * t2 + 1) * start
      + (t3 - 2 * t2 + t) * duration * startVelocity
      + (-2 * t3 + 3 * t2) * end
      + (t3 - t2) * duration * endVelocity;
  }

  private resource(): Resource {
    const face = this.face();
    switch (face) {
      case 2: return $r('app.media.subagent_face2');
      case 3: return $r('app.media.subagent_face3');
      case 4: return $r('app.media.subagent_face4');
      case 5: return $r('app.media.subagent_face5');
      case 6: return $r('app.media.subagent_face6');
      case 7: return $r('app.media.subagent_face7');
      case 8: return $r('app.media.subagent_face8');
      case 9: return $r('app.media.subagent_face9');
      default: return $r('app.media.subagent_face1');
    }
  }

  private face(): number {
    if (!this.effects) return 1;
    let total = 0;
    for (const beat of AgentSubagentFace.beats) total += beat[1];
    let at = ((this.now / 1000 + this.phase * 4.3) % total + total) % total;
    for (const beat of AgentSubagentFace.beats) {
      if (at < beat[1]) return beat[0];
      at -= beat[1];
    }
    return 1;
  }
}

/** The subagent's own file-backed transcript, refreshed while it is running. */
@Component
export struct AgentSubagentSheet {
  @Prop @Watch('onTargetChanged') paneID: string = '';
  @Prop @Watch('onTargetChanged') tool: HerdrToolCall = new HerdrToolCall();
  @Prop @Watch('onTargetChanged') herdr: HerdrClient | undefined = undefined;
  @Prop hostSettings: AppSettings = new AppSettings();
  @Prop dark: boolean = false;
  @Prop zh: boolean = false;
  onDismiss: (() => void) | undefined = undefined;

  @State private items: AgentChatItem[] = [];
  @State private phase: string = 'loading';
  @State private error: string = '';
  @State private agentType: string = '';
  @State private finished: boolean = false;
  @State private summaryRevision: number = 0;
  private readonly transcriptScroller: Scroller = new Scroller();
  private pollTimer: number = -1;
  private epoch: number = 0;
  private visible: boolean = false;
  private loadedPaneID: string = '';
  private loadedToolID: string = '';
  private loadedClient: HerdrClient | undefined = undefined;
  private summaryUnsubscribe: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    this.visible = true;
    this.summaryUnsubscribe = ToolGroupSummaryStore.shared.onChange(() => { this.summaryRevision++; });
    this.resetAndLoad();
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.epoch++;
    this.clearPoll();
    this.summaryUnsubscribe?.();
    this.summaryUnsubscribe = undefined;
  }

  private resetAndLoad(): void {
    this.epoch++;
    this.clearPoll();
    this.loadedPaneID = this.paneID;
    this.loadedToolID = this.tool.id;
    this.loadedClient = this.herdr;
    this.items = [];
    this.phase = 'loading';
    this.error = '';
    this.agentType = '';
    this.finished = false;
    void this.load(this.epoch);
  }

  onTargetChanged(): void {
    if (!this.visible || (this.loadedPaneID === this.paneID && this.loadedToolID === this.tool.id && this.loadedClient === this.herdr)) return;
    this.resetAndLoad();
  }

  private async load(epoch: number): Promise<void> {
    const client = this.herdr;
    if (client === undefined || client.isClosed()) {
      if (this.current(epoch)) {
        this.phase = 'failed';
        this.error = this.label('The computer is disconnected.', '电脑已断开连接。');
      }
      return;
    }
    const previousTail = this.tailSignature();
    const shouldFollow = previousTail.length === 0 || this.transcriptScroller.isAtEnd();
    let answer: HerdrChatAnswer;
    try {
      answer = await client.subagent(this.paneID, this.tool.id, 400);
    } catch (e) {
      if (!this.current(epoch)) return;
      if (this.items.length === 0) {
        this.phase = 'failed';
        this.error = e instanceof Error ? e.message : String(e);
      }
      this.schedulePoll(epoch);
      return;
    }
    if (!this.current(epoch)) return;
    if (answer.page !== undefined) {
      this.items = answer.page.items;
      this.agentType = answer.agentType;
      this.finished = answer.finished;
      this.phase = 'ready';
      this.resolveSummaries(client);
      if (shouldFollow && this.tailSignature() !== previousTail) this.scrollToTail();
    } else if (this.items.length === 0) {
      if (answer.errorCode === 'outdated') {
        this.phase = 'outdated';
      } else if (answer.errorCode === 'subagent_not_found' || answer.errorCode === 'pane_not_found') {
        this.phase = 'missing';
      } else {
        this.phase = 'failed';
        this.error = answer.errorMessage.length > 0 ? answer.errorMessage
          : this.label("Couldn't load the subagent transcript.", '无法加载子代理转录。');
      }
    }
    if (answer.errorCode !== 'outdated' && answer.errorCode !== 'subagent_not_found' && answer.errorCode !== 'pane_not_found') {
      this.schedulePoll(epoch);
    }
  }

  private resolveSummaries(client: HerdrClient): void {
    const groups = AgentChatStepGroups.summaryGroups(this.items);
    void ToolGroupSummaryStore.shared.resolveHerdr(client, this.paneID, `subagent:${this.tool.id}`, groups, this.running());
  }

  private schedulePoll(epoch: number): void {
    this.clearPoll();
    if (!this.current(epoch) || this.finished || this.phase === 'missing' || this.phase === 'outdated') return;
    this.pollTimer = setTimeout(() => {
      this.pollTimer = -1;
      void this.load(epoch);
    }, 2000);
  }

  private clearPoll(): void {
    if (this.pollTimer !== -1) clearTimeout(this.pollTimer);
    this.pollTimer = -1;
  }

  private current(epoch: number): boolean { return this.visible && epoch === this.epoch; }
  private running(): boolean { return !this.tool.done && !this.finished; }

  private toolString(key: string): string { return Wire.str(this.tool.input, key) ?? ''; }
  private toolCount(): number {
    return this.items.filter((item: AgentChatItem) => item.kind === AgentChatKind.Tool).length;
  }

  private tailSignature(): string {
    const tail = this.items.length > 0 ? this.items[this.items.length - 1] : undefined;
    if (tail === undefined) return '';
    return `${tail.id}|${tail.kind}|${tail.text}|${tail.summary}|${tail.tool?.summary ?? ''}|${tail.tool?.result ?? ''}`;
  }

  private scrollToTail(): void {
    const count = AgentChatStepGroups.grouping(this.items).length + (this.running() ? 2 : 1);
    setTimeout(() => {
      if (this.visible) this.transcriptScroller.scrollToIndex(count, false, ScrollAlign.END);
    }, 0);
  }

  build() {
    Column({ space: Tokens.spaceSm }) {
      Row({ space: Tokens.spaceSm }) {
        Text(this.agentType.length > 0 ? this.agentType : (this.toolString('subagent_type').length > 0
          ? this.toolString('subagent_type') : this.label('Subagent', '子代理')))
          .fontSize(Tokens.textHeadline)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.ink())
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Button(this.label('Done', '完成'))
          .height(40)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => this.onDismiss?.())
      }
      .width('100%')
      .padding({ left: Tokens.spaceLg, right: Tokens.spaceLg, top: Tokens.spaceSm })

      if (this.phase === 'loading') {
        Column() {
          LoadingProgress().width(28).height(28)
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else if (this.phase === 'missing' || this.phase === 'outdated') {
        Scroll() {
          Column({ space: Tokens.spaceMd }) {
            this.header()
            Text(this.phase === 'outdated'
              ? this.label("Update Alma on your computer to follow the subagent's own steps. Its result is below.",
                '请更新电脑上的 Alma，以查看子代理的步骤。它的结果如下。')
              : this.label('No transcript was found for this subagent.', '找不到此子代理的转录。'))
              .fontSize(Tokens.textCaption)
              .fontColor(this.secondary())
              .width('100%')
            if (this.tool.result.length > 0) AgentSubagentMarkdown({ text: this.tool.result, dark: this.dark })
          }
          .width('100%')
          .padding({ left: Tokens.spaceLg, right: Tokens.spaceLg, bottom: Tokens.spaceLg })
        }.layoutWeight(1).scrollBar(BarState.Off)
      } else if (this.phase === 'failed') {
        Column({ space: Tokens.spaceSm }) {
          Text(this.label("Couldn't load the subagent", '无法加载子代理'))
            .fontSize(Tokens.textBody).fontColor(this.ink())
          Text(this.error).fontSize(Tokens.textCaption).fontColor(this.secondary())
        }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(Tokens.spaceLg)
      } else {
        List({ scroller: this.transcriptScroller }) {
          ListItem() {
            this.header()
          }
          ForEach(AgentChatStepGroups.grouping(this.items), (group: AgentChatStepGroup) => {
            ListItem() {
              AgentSubagentTranscriptGroup({
                paneID: this.paneID, group: group, running: this.running(),
                held: AgentChatStepGroups.held(this.items, this.running()).has(group.id),
                liveThought: this.running() && group.items[group.items.length - 1]?.kind === AgentChatKind.Thinking,
                hostSettings: this.hostSettings, herdr: this.herdr, dark: this.dark, zh: this.zh,
                summaryRevision: this.summaryRevision
              })
            }
            .width('100%')
          }, (group: AgentChatStepGroup) => group.id)
          if (this.running()) {
            ListItem() {
              Row() { LoadingProgress().width(20).height(20) }
                .width('100%').justifyContent(FlexAlign.Center).padding({ top: 8, bottom: 8 })
            }
          }
          ListItem() { Column().height(Tokens.spaceLg) }
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: Tokens.spaceLg, right: Tokens.spaceLg, top: Tokens.spaceSm })
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .height('100%')
    .padding({ top: Tokens.spaceXs })
    .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private header() {
    Column({ space: 4 }) {
      if (this.toolString('description').length > 0 || this.tool.summary.length > 0) {
        Text(this.toolString('description').length > 0 ? this.toolString('description') : this.tool.summary)
          .fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.ink()).width('100%')
      }
      Row({ space: 6 }) {
        Text(this.running() ? this.label('Working', '工作中') : (this.tool.isError ? this.label('Failed', '失败') : this.label('Done', '完成')))
          .fontSize(Tokens.textCaption).fontColor(this.secondary())
        if (this.toolCount() > 0) {
          Text(`· ${this.toolCount()} ${this.label(this.toolCount() === 1 ? 'tool call' : 'tool calls', '个工具调用')}`)
            .fontSize(Tokens.textCaption).fontColor(this.secondary())
        }
      }
      this.resultImages(this.tool)
    }
    .width('100%')
    .padding({ top: Tokens.spaceSm, bottom: Tokens.spaceSm })
  }

  @Builder
  private resultImages(tool: HerdrToolCall) {
    if (tool.resultImages.length > 0) {
      AgentSubagentImageStrip({ images: tool.resultImages, herdr: this.herdr, dark: this.dark, zh: this.zh })
    }
  }

  private label(en: string, zh: string): string { return this.zh ? zh : en; }
  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
}

/** The pane and subagent transcripts share one markdown block parser. */
@Component
export struct AgentSubagentMarkdown {
  @Prop text: string = '';
  @Prop dark: boolean = false;
  @State private openDetails: string[] = [];

  build() {
    Column({ space: 7 }) {
      ForEach(MarkdownSplitter.split(this.text), (block: MarkdownBlock) => {
        if (block.kind === BlockKind.Code || block.kind === BlockKind.Math) {
          Column({ space: 4 }) {
            if (this.codeLanguage(block).length > 0) {
              Text(this.codeLanguage(block)).fontSize(10).fontColor(this.secondary()).width('100%')
            }
            Text(block.text).fontSize(Tokens.textCaption).fontColor(this.ink()).fontFamily('monospace').width('100%')
          }
          .width('100%').padding(10).borderRadius(8)
          .backgroundColor(this.dark ? Palette.cardDark : Palette.card)
        } else if (block.kind === BlockKind.List) {
          Column({ space: 2 }) {
            ForEach(block.text.split('\n'), (line: string, index: number) => {
              Row({ space: 6 }) {
                Text(this.marker(line)).fontSize(Tokens.textBody).fontColor(this.secondary()).width(20)
                AgentSubagentInlineLine({ line: line.replace(/^\s*(?:[-*+]|\d+[.)])\s+/, ''), dark: this.dark })
              }.width('100%').alignItems(VerticalAlign.Top)
            }, (line: string, index: number) => `${index}`)
          }.width('100%').alignItems(HorizontalAlign.Start)
        } else if (block.kind === BlockKind.Table) {
          this.table(block)
        } else if (block.kind === BlockKind.Details) {
          this.details(block)
        } else if (block.kind === BlockKind.Footnotes) {
          this.lines(block.text)
        } else {
          this.lines(block.text)
        }
      }, (block: MarkdownBlock) => `${block.id}:${block.kind}:${block.language}:${block.summary}:${block.text}`)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  private table(block: MarkdownBlock) {
    if (block.text.split('\n').length >= 2 && TableParser.startsAt(block.text.split('\n'), 0)) {
      Column({ space: 4 }) {
        ForEach(this.tableHeader(block), (cell: string, index: number) => {
          AgentSubagentInlineLine({ line: cell, dark: this.dark, bold: true })
        }, (cell: string, index: number) => `h${index}`)
        Divider().color(this.secondary()).strokeWidth(0.5)
        ForEach(this.tableRows(block), (row: string[], rowIndex: number) => {
          Row({ space: 8 }) {
            ForEach(row, (cell: string, cellIndex: number) => {
              AgentSubagentInlineLine({ line: cell, dark: this.dark })
                .layoutWeight(1)
            }, (cell: string, cellIndex: number) => `${cellIndex}`)
          }.width('100%').alignItems(VerticalAlign.Top)
        }, (row: string[], rowIndex: number) => `r${rowIndex}`)
      }
      .width('100%').padding(8).borderRadius(8)
      .backgroundColor(this.dark ? Palette.cardDark : Palette.card)
    }
  }

  @Builder
  private lines(text: string) {
    Column({ space: 2 }) {
      ForEach(text.split('\n'), (line: string, index: number) => {
        AgentSubagentInlineLine({ line: line, dark: this.dark })
      }, (line: string, index: number) => `${index}`)
    }.width('100%')
  }

  @Builder
  private details(block: MarkdownBlock) {
    Column({ space: 4 }) {
      Row({ space: 6 }) {
        Text(this.detailsOpen(block) ? '▾' : '▸').fontSize(Tokens.textCaption).fontColor(this.secondary())
        Text(block.summary.length > 0 ? block.summary : 'Details')
          .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink()).layoutWeight(1)
      }
      .width('100%')
      .onClick(() => { this.toggleDetails(block); })
      if (this.detailsOpen(block) && block.text.length > 0) this.lines(block.text)
    }
    .width('100%')
  }

  private tableHeader(block: MarkdownBlock): string[] {
    return TableParser.parse(block.text.split('\n'), 0).table.header;
  }

  private codeLanguage(block: MarkdownBlock): string {
    return block.kind === BlockKind.Math ? 'math' : block.language;
  }

  private tableRows(block: MarkdownBlock): string[][] {
    return TableParser.parse(block.text.split('\n'), 0).table.rows;
  }

  private detailsOpen(block: MarkdownBlock): boolean {
    return this.openDetails.indexOf(`${block.id}`) >= 0;
  }

  private toggleDetails(block: MarkdownBlock): void {
    const key = `${block.id}`;
    this.openDetails = this.detailsOpen(block)
      ? this.openDetails.filter((row: string) => row !== key)
      : this.openDetails.concat([key]);
  }

  private marker(line: string): string {
    const match = /^\s*(?:([-*+])|(\d+)[.)])\s+/.exec(line);
    return match === null ? '•' : (match[2] !== undefined ? `${match[2]}.` : '•');
  }
  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
}

@Component
struct AgentSubagentInlineLine {
  @Prop line: string = '';
  @Prop dark: boolean = false;
  @Prop bold: boolean = false;

  build() {
    Text() {
      ForEach(InlineMarkdown.parse(this.line), (span: InlineSpan) => {
        Span(span.style === InlineStyle.Math ? `${span.mathOpen}${span.text}${span.mathClose}` : span.text)
          .fontWeight(span.style === InlineStyle.Bold || this.bold ? FontWeight.Bold : FontWeight.Normal)
          .fontStyle(span.style === InlineStyle.Italic ? FontStyle.Italic : FontStyle.Normal)
          .fontFamily(span.style === InlineStyle.Code || span.style === InlineStyle.Math ? 'monospace' : '')
          .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground)
          .decoration(span.style === InlineStyle.Link ? { type: TextDecorationType.Underline } : { type: TextDecorationType.None })
      }, (span: InlineSpan, index: number) => `${index}:${span.text.length}:${span.style}`)
    }
    .fontSize(Tokens.textBody)
    .width('100%')
  }
}

@Component
struct AgentSubagentTranscriptGroup {
  @Prop paneID: string = '';
  @Prop group: AgentChatStepGroup = new AgentChatStepGroup();
  @Prop running: boolean = false;
  @Prop held: boolean = false;
  @Prop liveThought: boolean = false;
  @Prop summaryRevision: number = 0;
  @Prop hostSettings: AppSettings = new AppSettings();
  @Prop herdr: HerdrClient | undefined = undefined;
  @Prop dark: boolean = false;
  @Prop zh: boolean = false;
  @State private choice: boolean | undefined = undefined;

  build() {
    if (this.group.isSteps) {
      this.steps()
    } else {
      ForEach(this.group.items, (item: AgentChatItem) => {
        AgentSubagentTranscriptItem({ paneID: this.paneID, item: item, previousTime: this.group.prevTime,
          running: this.running && this.held, liveThought: this.liveThought, hostSettings: this.hostSettings,
          herdr: this.herdr, dark: this.dark, zh: this.zh })
      }, (item: AgentChatItem) => item.id)
    }
  }

  @Builder
  private steps() {
    Column({ space: 6 }) {
      Row({ space: 5 }) {
        if (this.stepLive() && this.stepDoneTools().length === 0) LoadingProgress().width(10).height(10)
        if (this.summaryRevision >= 0) {
          Text(this.summary())
            .fontSize(Tokens.textCaption).fontColor(this.secondary()).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        if (!this.stepLive() && this.stepError()) Text('!').fontSize(Tokens.textCaption).fontColor(this.secondary())
        Text(this.visibleSteps() === 'line' ? '›' : '⌄').fontSize(Tokens.textCaption).fontColor(this.secondary())
      }
      .width('100%').height(32).onClick(() => { this.choice = this.visibleSteps() === 'line'; })
      if (this.visibleSteps() === 'all' || this.visibleSteps() === 'tail') {
        Row() {
          Rect().width(1).fill(this.dark ? Palette.borderDark : Palette.border)
          Column({ space: 4 }) {
            ForEach(this.visibleStepItems(), (item: AgentChatItem) => {
              AgentSubagentTranscriptItem({ paneID: this.paneID, item: item,
                previousTime: this.itemPreviousTime(item), running: this.running && this.held,
                liveThought: this.liveThought && item.id === this.group.items[this.group.items.length - 1].id,
                hostSettings: this.hostSettings, herdr: this.herdr, dark: this.dark, zh: this.zh })
            }, (item: AgentChatItem) => item.id)
          }.layoutWeight(1).padding({ left: 12, top: 4, bottom: 4 })
        }.width('100%').alignItems(VerticalAlign.Top)
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  private visibleSteps(): string {
    return new ActivityFoldSettings(this.hostSettings.toolCardDefaultExpand,
      this.hostSettings.autoCollapseReasoning).readOnly().steps(this.choice, this.stepLive());
  }

  private visibleStepItems(): AgentChatItem[] {
    const start = this.visibleSteps() === 'tail' ? Math.max(0, this.group.items.length - 4) : 0;
    return this.group.items.slice(start);
  }

  private stepTools(): HerdrToolCall[] {
    const out: HerdrToolCall[] = [];
    for (const item of this.group.items) if (item.kind === AgentChatKind.Tool && item.tool !== undefined) out.push(item.tool);
    return out;
  }
  private stepDoneTools(): HerdrToolCall[] { return this.stepTools().filter((tool: HerdrToolCall) => tool.done); }
  private stepLive(): boolean { return this.stepTools().some((tool: HerdrToolCall) => !tool.done) || (this.running && this.held); }
  private stepError(): boolean { return this.stepTools().some((tool: HerdrToolCall) => tool.isError); }
  private itemPreviousTime(item: AgentChatItem): number {
    const index = this.group.items.indexOf(item);
    return index > 0 ? this.group.items[index - 1].time : this.group.prevTime;
  }

  private summary(): string {
    const live = this.stepLive();
    const tools = live ? this.stepDoneTools() : this.stepTools();
    const result = AgentChatStepGroups.summary(tools, (kind: string, count: number) => this.stepPhrase(kind, count));
    if (live && tools.length === 0) return this.label('Working…', '工作中…');
    if (live) return result;
    const groups = AgentChatStepGroups.summaryGroups(this.group.items);
    if (groups.length > 0) {
      const summary = ToolGroupSummaryStore.shared.summary(ToolGroupSummaries.herdrKey(groups[0].items), this.hostSettings.language);
      if (summary !== undefined && summary.length > 0) return summary;
    }
    const thought = this.group.items.some((item: AgentChatItem) => item.kind === AgentChatKind.Thinking);
    return (thought ? this.label('Thought · ', '思考 · ') : '') + result;
  }

  private stepPhrase(kind: string, count: number): string {
    const one = count === 1;
    if (kind === 'command') return this.label(one ? 'ran 1 command' : `ran ${count} commands`, one ? '运行了1条命令' : `运行了${count}条命令`);
    if (kind === 'edit') return this.label(one ? 'edited 1 file' : `edited ${count} files`, one ? '编辑了1个文件' : `编辑了${count}个文件`);
    if (kind === 'read') return this.label(one ? 'read 1 file' : `read ${count} files`, one ? '读取了1个文件' : `读取了${count}个文件`);
    if (kind === 'search') return this.label(one ? 'searched once' : `searched ${count} times`, one ? '搜索了1次' : `搜索了${count}次`);
    if (kind === 'web') return this.label(one ? 'looked up 1 page' : `looked up ${count} pages`, one ? '查阅了1个页面' : `查阅了${count}个页面`);
    if (kind === 'agent') return this.label(one ? 'ran 1 subagent' : `ran ${count} subagents`, one ? '运行了1个子代理' : `运行了${count}个子代理`);
    return this.label(one ? '1 other step' : `${count} other steps`, one ? '1个其他步骤' : `${count}个其他步骤`);
  }

  private label(en: string, zh: string): string { return this.zh ? zh : en; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
}

@Component
struct AgentSubagentTranscriptItem {
  @Prop paneID: string = '';
  @Prop item: AgentChatItem = new AgentChatItem();
  @Prop previousTime: number = 0;
  @Prop running: boolean = false;
  @Prop liveThought: boolean = false;
  @Prop hostSettings: AppSettings = new AppSettings();
  @Prop herdr: HerdrClient | undefined = undefined;
  @Prop dark: boolean = false;
  @Prop zh: boolean = false;
  @State private thoughtChoice: boolean | undefined = undefined;

  build() {
    Column() {
      if (this.item.kind === AgentChatKind.Tool && this.item.tool !== undefined) {
        AgentSubagentToolRow({ paneID: this.paneID, tool: this.item.tool, herdr: this.herdr,
          hostSettings: this.hostSettings, dark: this.dark, zh: this.zh })
      } else if (this.item.kind === AgentChatKind.Thinking) {
        Column({ space: 4 }) {
          Row({ space: 5 }) {
            Text(this.thinkingLabel()).fontSize(Tokens.textCaption).fontColor(this.secondary()).layoutWeight(1)
            Text(this.thinkingOpen() ? '⌄' : '›').fontSize(Tokens.textCaption).fontColor(this.secondary())
          }
          .width('100%').height(28).onClick(() => { this.thoughtChoice = !this.thinkingOpen(); })
          if (this.thinkingOpen() && this.item.text.trim().length > 0) {
            AgentSubagentMarkdown({ text: this.item.text, dark: this.dark })
          }
        }.width('100%')
      } else if (this.item.kind === AgentChatKind.User) {
        AgentSubagentMarkdown({ text: this.item.text, dark: this.dark })
          .padding(10).borderRadius(Tokens.radiusCard)
          .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
      } else if (this.item.kind === AgentChatKind.Recap) {
        Column({ space: 3 }) {
          Text(this.label('Recap', '摘要')).fontSize(Tokens.textCaption).fontColor(this.secondary())
          if (this.item.ask.length > 0) Text(this.item.ask).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
          AgentSubagentMarkdown({ text: this.item.text, dark: this.dark })
        }.width('100%')
      } else {
        AgentSubagentMarkdown({ text: this.item.text, dark: this.dark })
      }
      this.images()
    }
    .width('100%').padding({ top: 3, bottom: 3 })
  }

  @Builder
  private images() {
    if (this.item.images.length > 0) {
      AgentSubagentImageStrip({ images: this.item.images, herdr: this.herdr, dark: this.dark, zh: this.zh })
    }
  }

  private thinkingOpen(): boolean { return this.thoughtChoice ?? !this.hostSettings.autoCollapseReasoning; }
  private thinkingLabel(): string {
    if (this.liveThought) return this.label('Thinking', '思考中');
    const seconds = this.previousTime > 0 && this.item.time > this.previousTime
      ? Math.round((this.item.time - this.previousTime) / 1000) : 0;
    return seconds > 0 && seconds < 3600
      ? this.label(`Thought for ${seconds}s`, `思考了${seconds}秒`)
      : this.label('Thought', '思考');
  }
  private label(en: string, zh: string): string { return this.zh ? zh : en; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
}

/** An actionable tool row; subagent tools open their own transcript sheet. */
@Component
export struct AgentSubagentToolRow {
  @Prop paneID: string = '';
  @Prop tool: HerdrToolCall = new HerdrToolCall();
  @Prop herdr: HerdrClient | undefined = undefined;
  @Prop hostSettings: AppSettings = new AppSettings();
  @Prop dark: boolean = false;
  @Prop zh: boolean = false;
  onOpenSubagent: ((tool: HerdrToolCall) => void) | undefined = undefined;
  @State private expanded: boolean = false;
  @State private nestedTool: HerdrToolCall | undefined = undefined;

  build() {
    Column() {
      Row({ space: 8 }) {
        Text(this.tool.name).fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.ink()).maxLines(1)
        Text(this.tool.summary).fontSize(Tokens.textCaption).fontColor(this.secondary()).layoutWeight(1)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (!this.tool.done) LoadingProgress().width(14).height(14)
        else Text(this.tool.isError ? '!' : '✓').fontSize(Tokens.textCaption).fontColor(this.secondary())
      }
      .width('100%').padding({ top: 5, bottom: 5 })
      .onClick(() => {
        if (this.isSubagent()) {
          if (this.onOpenSubagent !== undefined) this.onOpenSubagent(this.tool);
          else this.nestedTool = this.tool;
        } else {
          this.expanded = !this.expanded;
        }
      })
      if (this.expanded && !this.isSubagent()) this.detail()
      if (this.tool.resultImages.length > 0) this.images()
    }
    .width('100%')
    .bindSheet(this.nestedTool !== undefined, this.nestedSheet(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      showClose: true,
      backgroundColor: this.dark ? Palette.backgroundDark : Palette.background,
      onDisappear: () => { this.nestedTool = undefined; }
    })
  }

  @Builder
  private detail() {
    Column({ space: Tokens.spaceSm }) {
      if (this.tool.name === 'Bash') {
        if (this.toolString('command').length > 0) this.codeBlock(this.toolString('command'), 'sh')
      } else if (this.tool.name === 'Edit') {
        this.editDiff(this.toolString('old_string'), this.toolString('new_string'))
      } else if (this.tool.name === 'MultiEdit') {
        ForEach(Wire.list(this.tool.input, 'edits'), (edit: Record<string, Object>) => {
          Column({ space: 4 }) {
            if ((Wire.str(edit, 'file_path') ?? '').length > 0) {
              Text(Wire.str(edit, 'file_path') ?? '').fontSize(10).fontFamily('monospace').fontColor(this.secondary()).width('100%')
            }
            this.editDiff(Wire.str(edit, 'old_string') ?? '', Wire.str(edit, 'new_string') ?? '')
          }.width('100%')
        }, (_edit: Record<string, Object>, index: number) => `edit-${index}`)
      } else if (this.tool.name === 'Write') {
        if (this.toolString('content').length > 0) {
          this.codeBlock(this.toolString('content'), this.extension(this.toolString('file_path')))
        }
      } else if (this.isTodoTool()) {
        this.todoList()
      } else if (this.tool.name === 'eval') {
        if (this.toolString('code').length > 0) {
          this.codeBlock(this.toolString('code'), this.toolLanguage())
        } else if (this.toolInputJson() !== '{}') {
          this.codeBlock(this.toolInputJson(), 'json')
        }
      } else if (this.toolInputJson() !== '{}') {
        this.codeBlock(this.toolInputJson(), 'json')
      }
      if (this.toolString('file_path').length > 0) {
        Text(this.toolString('file_path')).fontSize(10).fontFamily('monospace').fontColor(this.secondary()).width('100%')
      }
      if (this.tool.result.length > 0) {
        if (!this.isTodoTool() || this.tool.isError) {
          Text(this.label('Output', '输出')).fontSize(10).fontColor(this.secondary()).width('100%')
          AgentSubagentMarkdown({ text: this.tool.result, dark: this.dark })
        }
      }
      if (this.toolInputJson() === '{}' && this.tool.result.length === 0 && this.todoRows().length === 0) {
        Text(this.label('No input or output yet.', '暂无输入或输出。'))
          .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
      }
    }
    .width('100%').padding({ left: 26, top: 4, bottom: 4 })
  }

  @Builder
  private codeBlock(source: string, language: string) {
    AgentSubagentMarkdown({
      text: '```' + language + '\n' + source + '\n```',
      dark: this.dark
    })
  }

  @Builder
  private editDiff(oldText: string, newText: string) {
    Column({ space: 4 }) {
      if (oldText.length > 0) {
        Text('− ' + oldText).fontSize(Tokens.textCaption).fontColor(this.dark ? '#fca5a5' : '#991b1b')
          .fontFamily('monospace').width('100%').padding(6).borderRadius(5)
          .backgroundColor(this.dark ? '#3f1d24' : '#fee2e2')
      }
      if (newText.length > 0) {
        Text('+ ' + newText).fontSize(Tokens.textCaption).fontColor(this.dark ? '#86efac' : '#166534')
          .fontFamily('monospace').width('100%').padding(6).borderRadius(5)
          .backgroundColor(this.dark ? '#153326' : '#dcfce7')
      }
    }.width('100%')
  }

  @Builder
  private todoList() {
    Column({ space: 6 }) {
      ForEach(this.todoRows(), (row: AgentSubagentTodo) => {
        Row({ space: 8 }) {
          Text(row.status === 'completed' ? '✓' : (row.status === 'in_progress' ? '◌' : '○'))
            .fontSize(Tokens.textBody)
            .fontColor(row.status === 'completed' ? (this.dark ? Palette.primaryDark : Palette.primary) : this.secondary())
          Text(row.text)
            .fontSize(Tokens.textCaption)
            .fontColor(row.status === 'completed' ? this.secondary() : this.ink())
            .decoration({ type: row.status === 'completed' ? TextDecorationType.LineThrough : TextDecorationType.None })
            .layoutWeight(1)
        }.width('100%').alignItems(VerticalAlign.Top)
      }, (row: AgentSubagentTodo, index: number) => `todo-${index}`)
    }.width('100%')
  }

  private todoRows(): AgentSubagentTodo[] {
    let field = '';
    let primary = '';
    if (this.tool.name === 'TodoWrite' || this.tool.name === 'todo_write' || this.tool.name === 'todowrite') {
      field = 'todos'; primary = 'content';
    } else if (this.tool.name === 'update_plan') {
      field = 'plan'; primary = 'step';
    } else if (this.tool.name === 'update_steps') {
      field = 'steps'; primary = 'title';
    }
    if (field.length === 0) return [];
    const out: AgentSubagentTodo[] = [];
    for (const raw of Wire.list(this.tool.input, field)) {
      const text = Wire.str(raw, primary) ?? Wire.str(raw, 'text') ?? '';
      if (text.trim().length === 0) continue;
      const rawStatus = (Wire.str(raw, 'status') ?? '').toLowerCase();
      const status = rawStatus === 'completed' || rawStatus === 'done' ? 'completed'
        : rawStatus === 'in_progress' || rawStatus === 'in-progress' ? 'in_progress' : 'pending';
      out.push(new AgentSubagentTodo(text, status));
    }
    return out;
  }

  private isTodoTool(): boolean {
    return this.tool.name === 'TodoWrite' || this.tool.name === 'todo_write' || this.tool.name === 'todowrite' ||
      this.tool.name === 'update_plan' || this.tool.name === 'update_steps';
  }

  private toolString(key: string): string {
    return Wire.str(this.tool.input, key) ?? '';
  }

  private toolInputJson(): string {
    return JSON.stringify(this.tool.input, null, 2);
  }

  private toolLanguage(): string {
    const language = this.toolString('language');
    return language === 'py' ? 'python' : language === 'js' ? 'javascript' : language;
  }

  private extension(path: string): string {
    const name = path.substring(path.lastIndexOf('/') + 1);
    const dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(dot + 1) : '';
  }

  @Builder
  private images() {
    AgentSubagentImageStrip({ images: this.tool.resultImages, herdr: this.herdr, dark: this.dark, zh: this.zh })
      .padding({ left: 26, top: 4, bottom: 4 })
  }

  @Builder
  private nestedSheet() {
    if (this.nestedTool !== undefined) {
      AgentSubagentSheet({ paneID: this.paneID, tool: this.nestedTool, herdr: this.herdr,
        hostSettings: this.hostSettings, dark: this.dark, zh: this.zh,
        onDismiss: () => { this.nestedTool = undefined; } })
    }
  }

  private isSubagent(): boolean { return this.tool.name === 'Agent' || this.tool.name === 'Task'; }
  private label(en: string, zh: string): string { return this.zh ? zh : en; }
  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private card(): string { return this.dark ? Palette.cardDark : Palette.card; }
}

class AgentSubagentTodo {
  text: string;
  status: string;

  constructor(text: string, status: string) {
    this.text = text;
    this.status = status;
  }
}

@Component
struct AgentSubagentImageStrip {
  @Prop images: HerdrImage[] = [];
  @Prop herdr: HerdrClient | undefined = undefined;
  @Prop dark: boolean = false;
  @Prop zh: boolean = false;
  @State private viewerShown: boolean = false;
  @State private selectedIndex: number = 0;

  build() {
    Column({ space: Tokens.spaceSm }) {
      ForEach(this.images, (picture: HerdrImage, index: number) => {
        RemoteImage({
          src: AgentSubagentMedia.url(picture.url),
          loadImage: (src: string) => this.loadImage(src),
          onTap: () => {
            this.selectedIndex = index;
            this.viewerShown = true;
          }
        })
      }, (picture: HerdrImage) => picture.url)
    }
    .width('100%')
    .bindContentCover(this.viewerShown, this.viewer(), {
      onDisappear: () => { this.viewerShown = false; }
    })
  }

  @Builder
  private viewer() {
    ChatImageViewer({
      urls: this.urls(),
      selectedIndex: this.selectedIndex,
      dark: this.dark,
      zh: this.zh,
      loadImage: (src: string) => this.loadImage(src),
      onClose: () => { this.viewerShown = false; }
    })
  }

  private urls(): string[] { return this.images.map((picture: HerdrImage) => AgentSubagentMedia.url(picture.url)); }
  private loadImage(src: string): Promise<Uint8Array | undefined> {
    return this.herdr?.imageData(src) ?? Promise.resolve(undefined);
  }
}

class AgentSubagentMedia {
  static url(ref: string): string { return ref.startsWith('/api/') ? ref : `/api/herdr/file?path=${encodeURIComponent(ref)}`; }
}
