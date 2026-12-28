import { BotsClient } from '../../core/networking/BotsClient';
import { ModelInfo } from '../../core/networking/AlmaApi';
import { BotRoutineDraft } from '../../core/personal/BotRoutineDraft';
import { PersonalBot, PersonalRoutine } from '../../core/personal/PersonalModels';
import { Palette, Tokens } from '../../design/Tokens';
import { BotRoutineEditor } from './BotRoutineEditor';

@Component
export struct BotRoutinesSection {
  @Prop bot: PersonalBot = new PersonalBot();
  client: BotsClient | undefined = undefined;
  models: ModelInfo[] = [];
  @Prop dark: boolean = false;
  zh: boolean = false;

  @State private routines: PersonalRoutine[] = [];
  @State private loading: boolean = true;
  @State private supported: boolean = false;
  @State private error: string = '';
  @State private toggling: boolean = false;
  @State private showEditor: boolean = false;
  @State private editorBusy: boolean = false;
  @State private editing: PersonalRoutine | undefined = undefined;
  private visible: boolean = false;

  aboutToAppear(): void {
    this.visible = true;
    this.load();
  }

  aboutToDisappear(): void {
    this.visible = false;
  }

  build() {
    if (this.loading || this.supported || this.error.length > 0) {
      Column({ space: Tokens.spaceSm }) {
        Text(this.zh ? '例行任务' : 'Routines').fontSize(Tokens.textBody).fontWeight(FontWeight.Medium)
          .fontColor(this.ink()).width('100%')
        if (this.loading) {
          LoadingProgress().width(24).height(24)
        }
        if (this.error.length > 0) {
          Text(this.error).fontSize(Tokens.textCaption)
            .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
          if (!this.supported && !this.loading) {
            Button(this.zh ? '重试' : 'Retry').onClick(() => { this.load(); })
          }
        }
        if (this.supported) {
          ForEach(this.routines, (routine: PersonalRoutine) => {
            this.routineRow(routine)
          }, (routine: PersonalRoutine) => routine.id + '/' + routine.enabled + '/' + routine.name + '/' +
            routine.schedule + '/' + routine.scheduleType + '/' + routine.deliverTo + '/' + routine.deliveryPlatform)
          Button(this.zh ? '新建例行任务' : 'New Routine')
            .fontSize(Tokens.textCaption).height(38).borderRadius(12)
            .fontColor(this.ink()).backgroundColor(this.surface())
            .enabled(!this.toggling).onClick(() => { this.openEditor(undefined); })
        }
      }
      .width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceMd)
      .backgroundColor(this.dark ? '#242429' : '#f6f6f8').borderRadius(Tokens.radiusCard)
      .bindSheet($$this.showEditor, this.editor(), {
        detents: [SheetSize.LARGE],
        showClose: false,
        backgroundColor: this.dark ? Palette.backgroundDark : Palette.background,
        onWillDismiss: (action: DismissSheetAction) => {
          if (!this.editorBusy) { action.dismiss(); }
        }
      })
    }
  }

  @Builder
  private routineRow(routine: PersonalRoutine) {
    Row({ space: Tokens.spaceSm }) {
      Column({ space: 3 }) {
        Text(routine.name).fontSize(Tokens.textBody).fontColor(this.ink())
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.scheduleLabel(routine)).fontSize(Tokens.textCaption)
          .fontColor(this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1).constraintSize({ minHeight: 44 })
        .onClick(() => { this.openEditor(this.routines.find(row => row.id === routine.id)); })
      Toggle({ type: ToggleType.Switch, isOn: routine.enabled })
        .accessibilityText(routine.name).enabled(!this.toggling)
        .selectedColor(this.dark ? Palette.primaryDark : Palette.primary)
        .onChange((enabled: boolean) => { this.toggle(routine, enabled); })
    }.width('100%')
  }

  @Builder
  private editor() {
    BotRoutineEditor({
      bot: this.bot,
      original: this.editing,
      client: this.client,
      models: this.models,
      dark: this.dark,
      zh: this.zh,
      busy: $editorBusy,
      onClose: () => { this.showEditor = false; },
      onSaved: (routine: PersonalRoutine) => {
        this.routines = this.sorted(this.routines.filter((row: PersonalRoutine) => row.id !== routine.id).concat(routine));
        this.showEditor = false;
      },
      onDeleted: (id: string) => {
        this.routines = this.routines.filter((row: PersonalRoutine) => row.id !== id);
        this.showEditor = false;
      }
    })
  }

  private openEditor(routine: PersonalRoutine | undefined): void {
    if (this.toggling) { return; }
    this.editing = routine;
    this.showEditor = true;
  }

  private load(): void {
    const client = this.client;
    if (client === undefined) {
      this.loading = false;
      return;
    }
    this.loading = true;
    this.error = '';
    client.botRoutines(this.bot.id).then((routines: PersonalRoutine[] | undefined) => {
      if (this.visible) {
        this.supported = routines !== undefined;
        this.routines = this.sorted(routines ?? []);
      }
    }).catch((error: Error) => {
      if (this.visible) { this.error = error.message; }
    }).finally(() => {
      if (this.visible) { this.loading = false; }
    });
  }

  private toggle(routine: PersonalRoutine, enabled: boolean): void {
    const client = this.client;
    if (client === undefined || this.toggling || routine.enabled === enabled) { return; }
    this.toggling = true;
    this.error = '';
    this.replace(routine.copyEnabled(enabled));
    client.toggleRoutine(routine.id, enabled).catch((error: Error) => {
      if (this.visible) {
        this.replace(routine);
        this.error = error.message;
      }
    }).finally(() => {
      if (this.visible) { this.toggling = false; }
    });
  }

  private replace(routine: PersonalRoutine): void {
    this.routines = this.sorted(this.routines.map((row: PersonalRoutine) => row.id === routine.id ? routine : row));
  }

  private sorted(routines: PersonalRoutine[]): PersonalRoutine[] {
    return routines.sort((a: PersonalRoutine, b: PersonalRoutine) => Number(b.enabled) - Number(a.enabled) ||
      a.schedule.localeCompare(b.schedule) || a.name.localeCompare(b.name));
  }

  private scheduleLabel(routine: PersonalRoutine): string {
    const destination = BotRoutineDraft.savedChannel(routine);
    const channel = this.bot.channels.find(row => row.id === destination?.id) ?? destination;
    const date = Date.parse(routine.schedule);
    const schedule = routine.scheduleType === 'at' && Number.isFinite(date)
      ? new Date(date).toLocaleString() : routine.schedule;
    return channel === undefined ? schedule : schedule + ' · ' + channel.label;
  }

  private ink(): string {
    return this.dark ? Palette.foregroundDark : Palette.foreground;
  }

  private surface(): string {
    return this.dark ? Palette.pillDark : Palette.pill;
  }
}
