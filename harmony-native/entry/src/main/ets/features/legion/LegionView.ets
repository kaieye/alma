import { common } from '@kit.AbilityKit';
import { LegionAsk, LegionMember, LegionSquad, legionStateLabel } from '../../core/legion/LegionModels';
import { LegionClient } from '../../core/networking/LegionClient';
import { Palette, Tokens } from '../../design/Tokens';
import { systemDark } from '../settings/SettingsTheme';

@Component
export struct LegionView {
  client: LegionClient | undefined = undefined;
  themeMode: string = 'system';
  onBack: (() => void) | undefined = undefined;

  @State private squads: LegionSquad[] = [];
  @State private selectedId: string = '';
  @State private loading: boolean = true;
  @State private busy: boolean = false;
  @State private error: string = '';
  @State private askText: string = '';
  @State private activeAsk: string = '';

  aboutToAppear(): void { this.reload(); }

  build() {
    Column() {
      Row({ space: Tokens.spaceSm }) {
        Button('‹').width(36).height(36).borderRadius(18).backgroundColor(Color.Transparent)
          .fontColor(this.fg()).onClick(() => {
            if (this.selectedId.length > 0) {
              this.selectedId = '';
              this.activeAsk = '';
              this.askText = '';
            } else {
              this.onBack?.();
            }
          })
        Text(this.selected()?.name ?? 'Legion').fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium)
          .fontColor(this.fg()).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Button('Refresh').height(30).borderRadius(8).fontSize(Tokens.textCaption)
          .fontColor(this.secondary()).backgroundColor(Color.Transparent).enabled(!this.busy)
          .onClick(() => { this.reload(); })
      }.width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })

      if (this.error.length > 0) {
        Text(this.error).fontSize(Tokens.textCaption).fontColor(this.secondary())
          .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
      }
      if (this.selectedId.length > 0) {
        this.squadDetail()
      } else {
        this.squadList()
      }
    }.width('100%').height('100%').backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private squadList() {
    if (this.loading && this.squads.length === 0) {
      Column() { LoadingProgress().width(28).height(28) }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
    } else if (this.squads.length === 0) {
      if (this.error.length > 0) {
        Column({ space: 6 }) {
          Text('Could not load Legion').fontSize(Tokens.textBody).fontColor(this.fg())
          Button('Retry').height(34).borderRadius(8).onClick(() => { this.reload(); })
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(Tokens.spaceLg)
      } else {
        Column({ space: 6 }) {
          Text('No squads on this computer').fontSize(Tokens.textBody).fontColor(this.fg())
          Text('Set up a squad in Legion on your computer, then refresh to see its members here.')
            .fontSize(Tokens.textCaption).fontColor(this.secondary()).textAlign(TextAlign.Center)
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(Tokens.spaceLg)
      }
    } else {
      List() {
        ForEach(this.squads, (squad: LegionSquad) => {
          ListItem() {
            Column({ space: 4 }) {
              Row({ space: 8 }) {
                Text(squad.name).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg()).layoutWeight(1)
                Text(squad.opId.length > 0 ? (squad.paused ? 'Paused' : 'In operation') : 'Ready')
                  .fontSize(Tokens.textCaption).fontColor(this.secondary())
              }.width('100%')
              Text(`${squad.folder() || squad.cwd || 'Project folder unavailable'} · ${squad.members.length} members · ${squad.formation}`)
                .fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }.alignItems(HorizontalAlign.Start).width('100%')
              .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 12, bottom: 12 })
              .onClick(() => { this.selectedId = squad.id; })
          }
        }, (squad: LegionSquad) => squad.id)
      }.width('100%').layoutWeight(1)
    }
  }

  @Builder
  private squadDetail() {
    List() {
      ListItem() {
        Column({ space: Tokens.spaceSm }) {
          Row({ space: Tokens.spaceSm }) {
            Text(`${this.selected()?.formation ?? 'relay'} formation`).fontSize(Tokens.textCaption).fontColor(this.secondary()).layoutWeight(1)
            if (this.selected()?.opId.length) {
              Button(this.selected()?.paused === true ? 'Resume' : 'Pause')
                .height(30).borderRadius(8).fontSize(Tokens.textCaption).enabled(!this.busy)
                .onClick(() => { this.togglePause(); })
            }
          }.width('100%')
          if (!this.selected()?.cwd) {
            Text('Project folder unavailable').fontSize(Tokens.textCaption).fontColor(this.secondary())
          } else {
            Text(this.selected()?.cwd ?? '').fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
          }
        }.alignItems(HorizontalAlign.Start).width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
      }
      if (this.selected()?.asks.filter((ask: LegionAsk) => ask.open()).length) {
        ListItem() { this.asksSection() }
      }
      ListItem() {
        Text(`Members · ${this.selected()?.members.length ?? 0}`)
          .fontSize(Tokens.textCaption).fontColor(this.secondary())
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: 4 })
      }
      ForEach(this.selected()?.members ?? [], (member: LegionMember) => {
        ListItem() { this.memberRow(member) }
      }, (member: LegionMember) => member.id.length > 0 ? member.id : member.callsign)
    }.width('100%').layoutWeight(1)
  }

  @Builder
  private memberRow(member: LegionMember) {
    Column({ space: 3 }) {
      Row({ space: 8 }) {
        Text(member.callsign).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg()).layoutWeight(1)
        Text(legionStateLabel(member.state)).fontSize(Tokens.textCaption).fontColor(this.secondary())
      }.width('100%')
      Text(this.memberMeta(member)).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
    }.alignItems(HorizontalAlign.Start).width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 9, bottom: 9 })
  }

  private memberMeta(member: LegionMember): string {
    return [member.rankName, member.role, member.agent, member.model].filter((part: string) => part.length > 0).join(' · ');
  }

  @Builder
  private asksSection() {
    Column({ space: Tokens.spaceSm }) {
      Text('Needs you').fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.fg())
      ForEach(this.selected()?.asks ?? [], (ask: LegionAsk) => {
        if (ask.open()) {
          this.askCard(ask)
        }
      }, (ask: LegionAsk) => ask.id)
    }.alignItems(HorizontalAlign.Start).width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
  }

  @Builder
  private askCard(ask: LegionAsk) {
    Column({ space: 6 }) {
      Text(ask.text.length > 0 ? ask.text : `${ask.from || 'Squad'} is waiting for your answer.`)
        .fontSize(Tokens.textBody).fontColor(this.fg()).width('100%')
      ForEach(ask.options, (option: string, index: number) => {
        Button(option).height(34).borderRadius(8).fontSize(Tokens.textCaption).enabled(!this.busy)
          .onClick(() => { this.sendAnswer(ask, option); })
      }, (option: string, index: number) => `${ask.id}-${index}`)
      if (ask.options.length === 0 || this.activeAsk === ask.id) {
        TextInput({ placeholder: 'Answer in your own words', text: this.askText })
          .width('100%').onChange((value: string) => { this.askText = value; })
        Button('Send answer').height(34).borderRadius(8).fontSize(Tokens.textCaption)
          .enabled(!this.busy && this.askText.trim().length > 0)
          .onClick(() => { this.sendAnswer(ask, this.askText.trim()); })
      } else {
        Button('Answer in your own words').height(32).borderRadius(8).fontSize(Tokens.textCaption)
          .backgroundColor(Color.Transparent).fontColor(this.secondary())
          .onClick(() => { this.activeAsk = ask.id; this.askText = ''; })
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceSm)
      .borderRadius(10).backgroundColor(this.dark() ? '#26262c' : '#f3f3f5')
  }

  private selected(): LegionSquad | undefined {
    return this.squads.find((squad: LegionSquad) => squad.id === this.selectedId);
  }

  private reload(): void {
    const client = this.client;
    if (client === undefined) {
      this.loading = false;
      this.error = 'Legion is not connected to a computer.';
      return;
    }
    this.error = '';
    client.squads().then((squads: LegionSquad[]) => {
      this.squads = squads;
      this.loading = false;
    }).catch((error: Error) => {
      this.loading = false;
      this.error = error.message;
    });
  }

  private sendAnswer(ask: LegionAsk, answer: string): void {
    const client = this.client;
    const squad = this.selected();
    if (client === undefined || squad === undefined || !squad.opId) {
      return;
    }
    this.busy = true;
    client.answer(squad.opId, ask.id, answer).then(() => {
      this.busy = false;
      this.activeAsk = '';
      this.askText = '';
      this.reload();
    }).catch((error: Error) => {
      this.busy = false;
      this.error = error.message;
    });
  }

  private togglePause(): void {
    const client = this.client;
    const squad = this.selected();
    if (client === undefined || squad === undefined || !squad.opId) {
      return;
    }
    this.busy = true;
    client.pause(squad.opId, !squad.paused).then(() => {
      this.busy = false;
      this.reload();
    }).catch((error: Error) => {
      this.busy = false;
      this.error = error.message;
    });
  }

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

  private fg(): string { return this.dark() ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground; }
}
