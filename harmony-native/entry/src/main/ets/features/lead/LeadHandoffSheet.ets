import { common } from '@kit.AbilityKit';
import {
  LeadAgentOption,
  LeadComputerOption,
  LeadHandoffResult,
  LeadHandoffTarget,
  LeadTargets,
  leadTakesFolder
} from '../../core/lead/LeadModels';
import { LeadClient } from '../../core/networking/LeadClient';
import { Palette, Tokens } from '../../design/Tokens';
import { systemDark } from '../settings/SettingsTheme';

/**
 * Hand off…: a conversation goes on with another agent, on this computer or
 * another (`docs/lead.md`, Clients 4). The server starts the target with a
 * brief made from this chat and the note, and the new conversation opens.
 *
 * Port of iOS `Lead/LeadHandOffSheet.swift` and Android `lead/LeadViews.kt`
 * (`HandOffSheet`): Agent, Computer (this one and the paired ones), Note,
 * Advanced → Folder for coding agents.
 */
@Component
export struct LeadHandoffSheet {
  client: LeadClient | undefined = undefined;
  fromRef: string = '';
  themeMode: string = 'system';
  onCancel: (() => void) | undefined = undefined;
  onDone: ((result: LeadHandoffResult) => void) | undefined = undefined;

  @State private targets: LeadTargets | undefined = undefined;
  @State private error: string = '';
  @State private agent: string = '';
  /** Empty: the computer the chat is on. */
  @State private computer: string = '';
  @State private folder: string = '';
  @State private note: string = '';
  @State private advanced: boolean = false;
  @State private sending: boolean = false;
  private probed: string[] = [];

  aboutToAppear(): void {
    this.load();
  }

  build() {
    Column({ space: Tokens.spaceSm }) {
      Row({ space: Tokens.spaceSm }) {
        Button('Cancel').height(34).fontSize(Tokens.textCaption).fontColor(this.secondary())
          .backgroundColor(Color.Transparent).enabled(!this.sending)
          .onClick(() => { this.onCancel?.(); })
        Text('Hand off').fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.fg())
          .layoutWeight(1).textAlign(TextAlign.Center)
        if (this.sending) {
          LoadingProgress().width(20).height(20)
        } else {
          Button('Hand off').height(34).fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium)
            .fontColor(this.fg()).backgroundColor(Color.Transparent)
            .enabled(this.targets !== undefined && this.agent.length > 0)
            .onClick(() => { this.send(); })
        }
      }.width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: Tokens.spaceSm })

      if (this.targets === undefined) {
        Column() {
          if (this.error.length === 0) {
            LoadingProgress().width(28).height(28)
          } else {
            Text(this.error).fontSize(Tokens.textCaption).fontColor(Palette.destructive)
              .textAlign(TextAlign.Center).padding(Tokens.spaceMd)
          }
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
        this.form(this.targets)
      }
    }
    .width('100%').height('100%').backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private form(targets: LeadTargets) {
    Scroll() {
      Column({ space: Tokens.spaceSm }) {
        Text('Agent').fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.secondary())
          .width('100%').padding({ left: Tokens.spaceXs, top: Tokens.spaceSm })
        ForEach(this.installedAgents(targets), (option: LeadAgentOption) => {
          Row({ space: Tokens.spaceSm }) {
            Text(option.label).fontSize(Tokens.textBody).fontColor(this.fg()).layoutWeight(1)
            if (this.agent === option.id) {
              Text('✓').fontSize(Tokens.textBody).fontColor(this.fg())
            }
          }.width('100%').height(42).padding({ left: Tokens.spaceSm, right: Tokens.spaceSm })
            .onClick(() => { this.agent = option.id; })
        }, (option: LeadAgentOption) => option.id)

        if (this.showComputers(targets)) {
          Text('Computer').fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.secondary())
            .width('100%').padding({ left: Tokens.spaceXs, top: Tokens.spaceSm })
          Row({ space: Tokens.spaceSm }) {
            Text('This computer').fontSize(Tokens.textBody).fontColor(this.fg()).layoutWeight(1)
            if (this.computer.length === 0) {
              Text('✓').fontSize(Tokens.textBody).fontColor(this.fg())
            }
          }.width('100%').height(42).padding({ left: Tokens.spaceSm, right: Tokens.spaceSm })
            .onClick(() => { this.selectComputer(''); })
          ForEach(targets.computers, (option: LeadComputerOption) => {
            Row({ space: Tokens.spaceSm }) {
              Text(option.isOffline() ? `${option.label} · offline` : option.label)
                .fontSize(Tokens.textBody).fontColor(this.fg()).layoutWeight(1)
              if (this.computer === option.id) {
                Text('✓').fontSize(Tokens.textBody).fontColor(this.fg())
              }
            }.width('100%').height(42).padding({ left: Tokens.spaceSm, right: Tokens.spaceSm })
              .onClick(() => { this.selectComputer(option.id); })
          }, (option: LeadComputerOption) => option.id)
        }

        Text('Note').fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.secondary())
          .width('100%').padding({ left: Tokens.spaceXs, top: Tokens.spaceSm })
        TextArea({ placeholder: 'What should it pick up?', text: this.note })
          .width('100%').height(84).fontSize(Tokens.textBody)
          .fontColor(this.fg()).backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
          .onChange((value: string) => { this.note = value; })

        if (leadTakesFolder(this.agent)) {
          Row({ space: Tokens.spaceXs }) {
            Text(this.advanced ? '▾ Advanced' : '▸ Advanced').fontSize(Tokens.textCaption).fontColor(this.secondary())
            Blank()
          }.width('100%').padding({ left: Tokens.spaceXs, top: Tokens.spaceSm })
            .onClick(() => { this.advanced = !this.advanced; })
          if (this.advanced) {
            Text('Folder').fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.secondary())
              .width('100%').padding({ left: Tokens.spaceXs })
            TextInput({ placeholder: 'Folder', text: this.folder })
              .width('100%').height(42).fontSize(Tokens.textBody)
              .fontColor(this.fg()).backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
              .onChange((value: string) => { this.folder = value; })
          }
        }

        if (this.error.length > 0) {
          Text(this.error).fontSize(Tokens.textCaption).fontColor(Palette.destructive)
            .width('100%').padding({ left: Tokens.spaceXs, top: Tokens.spaceXs })
        }
        Blank().height(Tokens.spaceLg)
      }
      .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceLg })
    }
    .width('100%').layoutWeight(1).scrollBar(BarState.Auto)
  }

  private installedAgents(targets: LeadTargets): LeadAgentOption[] {
    return targets.installedAgents(this.computer);
  }

  private showComputers(targets: LeadTargets): boolean {
    return targets.computers.length > 0 && (this.agent !== 'alma' || !targets.hasCoding(this.computer));
  }

  private load(): void {
    const client = this.client;
    if (client === undefined) {
      this.error = 'Lead is not connected to a computer.';
      return;
    }
    this.error = '';
    client.targets(this.fromRef).then((targets: LeadTargets) => {
      this.targets = targets;
      this.agent = targets.defaultAgentFor(this.computer);
      this.folder = targets.cwd;
      if (targets.installedAgents(this.computer).length === 0) {
        this.error = 'No agents are installed on this computer.';
      }
    }).catch((error: Error) => {
      this.error = error.message;
    });
  }

  private selectComputer(next: string): void {
    this.computer = next;
    const targets = this.targets;
    if (targets === undefined) {
      return;
    }
    this.agent = targets.reconciledAgent(this.agent, next);
    const option = targets.computers.find((item: LeadComputerOption) => item.id === next);
    if (next.length > 0 && option !== undefined && option.agents === undefined && !this.probed.includes(next)) {
      this.probed.push(next);
      const client = this.client;
      if (client === undefined) {
        return;
      }
      client.targets(this.fromRef, next).then((fresh: LeadTargets) => {
        const latest = this.targets;
        if (latest === undefined) {
          return;
        }
        const merged = latest.mergingAgents(fresh, next);
        this.targets = merged;
        if (this.computer === next) {
          this.agent = merged.reconciledAgent(this.agent, next);
        }
      }).catch((error: Error) => {
        this.error = error.message;
      });
    }
  }

  private send(): void {
    const client = this.client;
    const targets = this.targets;
    if (client === undefined || targets === undefined || this.agent.length === 0 || this.sending) {
      return;
    }
    this.sending = true;
    this.error = '';
    const coding = leadTakesFolder(this.agent);
    const to = new LeadHandoffTarget();
    to.agent = this.agent;
    to.computer = this.agent === 'alma' ? '' : this.computer;
    to.cwd = coding ? this.folder.trim() : '';
    to.projectId = coding ? '' : targets.projectId;
    client.handoff(this.fromRef, to, this.note).then((result: LeadHandoffResult) => {
      this.sending = false;
      this.onDone?.(result);
    }).catch((error: Error) => {
      this.sending = false;
      this.error = error.message;
    });
  }

  private fg(): string { return this.dark() ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private dark(): boolean {
    const context = this.getUIContext().getHostContext() as common.Context | undefined;
    if (this.themeMode === 'dark') {
      return true;
    }
    if (this.themeMode === 'light') {
      return false;
    }
    return systemDark(context);
  }
}
