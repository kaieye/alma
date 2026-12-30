import { common } from '@kit.AbilityKit';
import { resourceText } from '../../design/SafeText';
import { i18n } from '@kit.LocalizationKit';
import { AgentGames, AgentGameEntry } from '../../core/herdr/AgentGames';
import { Haptics } from '../../platform/Haptics';
import { Palette, StatusColors, Tokens } from '../../design/Tokens';
import { AgentGameWebView } from './AgentGameWebView';
import { AgentFirewoodWebView } from './AgentFirewoodWebView';

/**
 * The persistent Games surface from iOS BubbleWrapSheet / Android
 * BubbleWrapSheet. Keep one instance mounted under AgentsView and drive its
 * shown property; Firewood then keeps the same remote WebView across game
 * changes and closing the sheet.
 */
@Component
export struct AgentGamesPanel {
  @Prop @Watch('onStripStateChanged') shown: boolean = false;
  @Prop dark: boolean = false;
  @Prop zh: boolean = false;
  @Prop @Watch('onSelectedGameChanged') selectedGame: string = '';
  @Prop agentName: string = '';
  @Prop status: string = '';
  @Prop @Watch('onStripStateChanged') working: boolean = false;
  @Prop needsYou: boolean = false;
  @Prop activity: string = '';
  @Prop @Watch('onStripStateChanged') startedAt: number = 0;
  onClose: (() => void) | undefined = undefined;
  onGameSelected: ((key: string) => void) | undefined = undefined;

  @State private game: string = 'bubbles';
  @State private catScore: string = '';
  @State private cookieScore: string = '';
  @State private bubbleScore: string = '0 / 0';
  @State private nowMs: number = Date.now();
  private context: common.UIAbilityContext | undefined = undefined;
  private elapsedTimer: number = -1;

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (this.selectedGame.length > 0) this.game = AgentGames.fromKey(this.selectedGame).key;
    else if (this.context !== undefined) this.game = AgentGames.load(this.context);
    this.syncElapsedTimer();
  }

  aboutToDisappear(): void {
    this.stopElapsedTimer();
  }

  onStripStateChanged(): void {
    this.nowMs = Date.now();
    this.syncElapsedTimer();
  }

  private syncElapsedTimer(): void {
    if (!this.shown || !this.working || this.startedAt <= 0) {
      this.stopElapsedTimer();
      return;
    }
    if (this.elapsedTimer === -1) {
      this.elapsedTimer = setInterval(() => { this.nowMs = Date.now(); }, 1000);
    }
  }

  private stopElapsedTimer(): void {
    if (this.elapsedTimer !== -1) clearInterval(this.elapsedTimer);
    this.elapsedTimer = -1;
  }

  private elapsed(): string {
    const seconds = Math.max(0, Math.floor((this.nowMs - this.startedAt) / 1000));
    const two = (value: number): string => value < 10 ? `0${value}` : String(value);
    if (seconds >= 3600) {
      return `${Math.floor(seconds / 3600)}:${two(Math.floor(seconds / 60) % 60)}:${two(seconds % 60)}`;
    }
    return `${Math.floor(seconds / 60)}:${two(seconds % 60)}`;
  }

  onSelectedGameChanged(): void {
    if (this.selectedGame.length === 0) return;
    const next = AgentGames.fromKey(this.selectedGame).key;
    if (next === this.game) return;
    this.game = next;
    this.catScore = '';
    this.cookieScore = '';
  }

  private selected(): AgentGameEntry {
    return AgentGames.fromKey(this.game);
  }

  private label(en: string, zh: string): string {
    return i18n.System.getSystemLanguage().toLowerCase().startsWith('zh') ? zh : en;
  }

  private uiText(resource: Resource, fallback: string): string {
    return resourceText(this.context?.resourceManager, resource, fallback);
  }

  private choose(key: string): void {
    if (key === this.game) {
      this.onGameSelected?.(key);
      return;
    }
    this.game = key;
    this.catScore = '';
    this.cookieScore = '';
    Haptics.selection();
    this.onGameSelected?.(key);
    if (this.context !== undefined) AgentGames.save(this.context, key);
  }

  private score(): string {
    if (this.game === 'bubbles') return this.bubbleScore;
    if (this.game === 'cat') return this.catScore;
    if (this.game === 'cookie') return this.cookieScore;
    return this.label('by shapiro500', 'shapiro500 制作');
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      if (this.shown) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#60000000')
          .onClick(() => { this.onClose?.(); })
      }
      Column() {
        Row({ space: Tokens.spaceSm }) {
          Column({ space: 2 }) {
            Button() {
              Row({ space: 5 }) {
                Text(this.selected().title)
                  .fontSize(Tokens.textHeadline)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground)
                  .maxLines(1)
        Text('⌃⌄')
                  .fontSize(Tokens.textCaption)
          .fontColor(this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground)
              }
            }
            .height(34)
            .padding(0)
            .backgroundColor(Color.Transparent)
            .bindMenu(this.gameMenu())
            Text(this.score())
              .fontSize(Tokens.textCaption)
              .fontColor(this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground)
              .maxLines(1)
              .accessibilityText(this.score())
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Button('×')
            .width(34).height(34).borderRadius(17).fontSize(21)
            .fontColor(this.dark ? Palette.foreground2Dark : Palette.foreground2)
            .backgroundColor(this.dark ? Palette.pillDark : Palette.pill)
            .accessibilityText(this.label('Close', '关闭'))
            .onClick(() => { this.onClose?.(); })
        }
        .width('100%')
        .padding({ left: 20, right: 18, top: 18, bottom: 10 })

        if (this.agentName.length > 0) this.agentStrip()

        Stack({ alignContent: Alignment.Center }) {
          AgentFirewoodWebView({
            active: this.shown && this.game === 'firewood',
            dark: this.dark,
            zh: this.zh
          })
            .visibility(this.game === 'firewood' ? Visibility.Visible : Visibility.Hidden)
            .width('100%')
            .height('100%')

          // The phone sheets create these local pages only while open. Keeping
          // this guard also prevents an invisible WebView from starting its
          // game timers or audio as soon as the Agents page appears. Saves
          // are held in preferences, so closing the sheet does not lose them.
          if (this.shown) {
            if (this.game === 'bubbles') {
              AgentGameWebView({
                game: 'bubbles', dark: this.dark, zh: this.zh,
                onScore: (score: string) => { this.bubbleScore = score; }
              })
            } else if (this.game === 'cookie') {
              AgentGameWebView({
                game: 'cookie', dark: this.dark, zh: this.zh,
                onScore: (score: string) => { this.cookieScore = score; }
              })
            } else if (this.game === 'cat') {
              AgentGameWebView({
                game: 'cat', dark: this.dark, zh: this.zh,
                onScore: (score: string) => { this.catScore = score; }
              })
            }
          }
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 12, right: 12, bottom: 12 })
      }
      .width('100%')
      .height('92%')
      .borderRadius({ topLeft: 22, topRight: 22 })
      .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
      .visibility(this.shown ? Visibility.Visible : Visibility.Hidden)
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(this.shown ? HitTestMode.Block : HitTestMode.None)
  }

  @Builder
  private gameMenu() {
    Menu() {
      MenuItem({ content: $r('app.string.agent_game_bubbles') })
        .selectIcon(true).selected(this.game === 'bubbles')
        .onClick(() => { this.choose('bubbles'); })
      MenuItem({ content: $r('app.string.agent_game_firewood') })
        .selectIcon(true).selected(this.game === 'firewood')
        .onClick(() => { this.choose('firewood'); })
      MenuItem({ content: $r('app.string.agent_game_cookie') })
        .selectIcon(true).selected(this.game === 'cookie')
        .onClick(() => { this.choose('cookie'); })
      MenuItem({ content: $r('app.string.agent_game_cat') })
        .selectIcon(true).selected(this.game === 'cat')
        .onClick(() => { this.choose('cat'); })
    }
  }

  @Builder
  private agentStrip() {
    Row({ space: Tokens.spaceSm }) {
      if (this.working && !this.waits()) {
        LoadingProgress().width(20).height(20)
        Text(`${this.agentName} · ${this.activity.length > 0 ? this.activity : this.label('Working…', '工作中…')}`)
          .fontSize(Tokens.textCaption)
          .fontColor(this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Text(this.elapsed())
          .fontSize(Tokens.textCaption)
          .fontColor(this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground)
          .fontFamily('monospace').maxLines(1)
          .margin({ right: 6 })
      } else {
        SymbolGlyph(this.waits() ? $r('sys.symbol.exclamationmark_circle_fill') : $r('sys.symbol.checkmark_circle_fill'))
          .fontSize(Tokens.textBody)
          .fontColor([this.waits()
            ? (this.dark ? StatusColors.waitingDark : StatusColors.waiting)
            : (this.dark ? StatusColors.doneDark : StatusColors.done)])
        Text(`${this.agentName} · ${this.uiText(
          this.waits() ? $r('app.string.agent_game_needs_you') : $r('app.string.agent_game_done'),
          this.waits() ? 'Needs you' : 'Done')}`)
          .fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium)
          .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Button(this.uiText($r('app.string.agent_game_back_to_chat'), 'Back to Chat'))
          .height(26).padding({ left: 12, right: 12 }).borderRadius(13)
          .fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium)
          .fontColor(this.dark ? Palette.backgroundDark : Palette.background)
          .backgroundColor(this.dark ? Palette.foregroundDark : Palette.foreground)
          .accessibilityText($r('app.string.agent_game_back_to_chat'))
          .onClick(() => { this.onClose?.(); })
      }
    }
    .width('100%').height(36).padding({ left: 10, right: 4 })
    .margin({ left: 16, right: 16, bottom: 12 }).borderRadius(18)
    .backgroundColor(this.waits() ? (this.dark ? 'rgba(203,168,135,0.12)' : 'rgba(174,125,83,0.12)') : Color.Transparent)
    .border({ width: 0.8, color: this.waits()
      ? (this.dark ? 'rgba(203,168,135,0.5)' : 'rgba(174,125,83,0.5)')
      : (this.dark ? Palette.line2Dark : Palette.line2) })
  }

  private waits(): boolean {
    return this.needsYou || (!this.working && this.status.toLowerCase().includes('blocked'));
  }
}
