import { Palette, Tokens } from '../../design/Tokens';
import { Haptics } from '../../platform/Haptics';

/** The prompts and labels shared by the iOS and Android Ship control. */
export enum AgentShipAction {
  Ship = 'ship',
  Commit = 'commit',
  Push = 'push',
  PullRequest = 'pull_request',
  Review = 'review',
  Test = 'test'
}

@Component
export struct AgentShipActions {
  @Prop zh: boolean = false;
  @Prop dark: boolean = false;
  @Prop busy: boolean = false;
  onSend: ((prompt: string) => void) | undefined = undefined;

  build() {
    Row() {
      Button() {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.paperplane'))
            .fontSize(Tokens.textCaption)
            .fontColor([this.ink()])
          Text(this.label(AgentShipAction.Ship))
            .fontSize(Tokens.textCaption)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.ink())
        }
        .padding({ left: 14, right: 10 })
      }
      .height(38)
      .backgroundColor(Color.Transparent)
      .enabled(!this.busy)
      .onClick(() => { this.send(AgentShipAction.Ship); })

      Divider()
        .vertical(true)
        .height(18)
        .color(this.dark ? '#35ffffff' : '#26000000')

      Button() {
        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(Tokens.textCaption)
          .fontColor([this.secondary()])
      }
      .height(38)
      .width(34)
      .backgroundColor(Color.Transparent)
      .enabled(!this.busy)
      .bindMenu(this.moreMenu)
    }
    .height(38)
    .borderRadius(19)
    .backgroundColor(this.dark ? Palette.pillDark : Palette.pill)
    .opacity(this.busy ? 0.55 : 1)
  }

  @Builder
  private moreMenu() {
    Menu() {
      MenuItem({ content: this.label(AgentShipAction.Commit) })
        .onClick(() => { this.send(AgentShipAction.Commit); })
      MenuItem({ content: this.label(AgentShipAction.Push) })
        .onClick(() => { this.send(AgentShipAction.Push); })
      MenuItem({ content: this.label(AgentShipAction.PullRequest) })
        .onClick(() => { this.send(AgentShipAction.PullRequest); })
      MenuItem({ content: this.label(AgentShipAction.Review) })
        .onClick(() => { this.send(AgentShipAction.Review); })
      MenuItem({ content: this.label(AgentShipAction.Test) })
        .onClick(() => { this.send(AgentShipAction.Test); })
    }
  }

  private send(action: AgentShipAction): void {
    Haptics.light();
    this.onSend?.(this.prompt(action));
  }

  private label(action: AgentShipAction): string {
    switch (action) {
      case AgentShipAction.Ship: return 'Ship';
      case AgentShipAction.Commit: return this.zh ? '提交' : 'Commit';
      case AgentShipAction.Push: return this.zh ? '推送' : 'Push';
      case AgentShipAction.PullRequest: return this.zh ? '开一个 PR' : 'Open a Pull Request';
      case AgentShipAction.Review: return this.zh ? '审查改动' : 'Review the Changes';
      case AgentShipAction.Test: return this.zh ? '跑测试' : 'Run the Tests';
      default: return 'Ship';
    }
  }

  private prompt(action: AgentShipAction): string {
    if (this.zh) {
      switch (action) {
        case AgentShipAction.Ship: return '提交这些改动并推送。';
        case AgentShipAction.Commit: return '提交这些改动。';
        case AgentShipAction.Push: return '推送提交。';
        case AgentShipAction.PullRequest: return '为这些改动开一个 PR。';
        case AgentShipAction.Review: return '发之前先审查一遍这些改动，找找 bug。';
        case AgentShipAction.Test: return '跑一下测试。';
        default: return '提交这些改动并推送。';
      }
    }
    switch (action) {
      case AgentShipAction.Ship: return 'Commit these changes and push them.';
      case AgentShipAction.Commit: return 'Commit these changes.';
      case AgentShipAction.Push: return 'Push the commits.';
      case AgentShipAction.PullRequest: return 'Open a pull request for these changes.';
      case AgentShipAction.Review: return 'Review these changes for bugs before we ship them.';
      case AgentShipAction.Test: return 'Run the tests.';
      default: return 'Commit these changes and push them.';
    }
  }

  private ink(): ResourceColor {
    return this.dark ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }
}
