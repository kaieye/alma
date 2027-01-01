import { i18n } from '@kit.LocalizationKit';
import { ModelInfo } from '../../core/networking/AlmaApi';
import { BotsClient } from '../../core/networking/BotsClient';
import { PersonalRoutine, PersonalRoutineRun } from '../../core/personal/PersonalModels';
import { Palette, Tokens } from '../../design/Tokens';

/** Personal Routines detail, following the run and effort controls on iOS and Android. */
@Component
export struct RoutineDetailView {
  routine: PersonalRoutine = new PersonalRoutine();
  client: BotsClient | undefined = undefined;
  models: ModelInfo[] = [];
  dark: boolean = false;
  onUpdate: ((routine: PersonalRoutine) => void) | undefined = undefined;
  onClose: (() => void) | undefined = undefined;
  onDelete: (() => void) | undefined = undefined;

  @State private current: PersonalRoutine = new PersonalRoutine();
  @State private runs: PersonalRoutineRun[] = [];
  @State private busy: boolean = false;
  @State private loadingRuns: boolean = true;
  @State private error: string = '';
  private zh: boolean = false;
  private visible: boolean = false;

  aboutToAppear(): void {
    this.visible = true;
    this.zh = i18n.System.getSystemLanguage().toLowerCase().startsWith('zh');
    this.current = this.routine;
    this.loadRuns();
  }

  aboutToDisappear(): void {
    this.visible = false;
  }

  build() {
    Scroll() {
      Column({ space: Tokens.spaceMd }) {
        Text(this.current.name).fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.color())
        Text(this.current.schedule).fontSize(Tokens.textCaption).fontColor(this.secondary())
        if (this.current.prompt.length > 0) {
          Column({ space: Tokens.spaceSm }) {
            Text(this.zh ? 'Alma 会做什么' : 'What Alma does')
              .fontSize(Tokens.textCaption).fontColor(this.secondary())
            Text(this.current.prompt).fontSize(Tokens.textBody).fontColor(this.color()).copyOption(CopyOptions.LocalDevice)
          }
          .width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceMd)
          .backgroundColor(this.surface()).borderRadius(Tokens.radiusCard)
        }
        Column({ space: Tokens.spaceSm }) {
          if (this.current.model.length > 0) {
            Row({ space: Tokens.spaceSm }) {
              Text(this.zh ? '模型' : 'Model').fontSize(Tokens.textBody).fontColor(this.color()).layoutWeight(1)
              Text(this.modelName()).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
            }.width('100%')
          }
          Row({ space: Tokens.spaceSm }) {
            Text(this.zh ? '推理强度' : 'Thinking').fontSize(Tokens.textBody).fontColor(this.color()).layoutWeight(1)
            Button(this.effortLabel(this.current.reasoningEffort))
              .fontSize(Tokens.textCaption).fontColor(this.secondary()).backgroundColor(Color.Transparent)
              .height(36).enabled(!this.busy)
              .onClick(() => { this.chooseEffort(); })
          }.width('100%')
        }.padding(Tokens.spaceMd).backgroundColor(this.surface()).borderRadius(Tokens.radiusCard)
        if (this.loadingRuns) {
          LoadingProgress().width(24).height(24)
        } else if (this.runs.length > 0) {
          this.runHistory()
        }
        if (this.error.length > 0) {
          Text(this.error).fontSize(Tokens.textCaption)
            .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
        }
        Row({ space: Tokens.spaceSm }) {
          Button(this.zh ? '立即运行' : 'Run now').height(48).layoutWeight(1)
            .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
            .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
            .enabled(!this.busy).onClick(() => { this.runNow(); })
          Button(this.zh ? '删除' : 'Delete').height(48)
            .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
            .backgroundColor(this.surface()).enabled(!this.busy)
            .onClick(() => { this.confirmDelete(); })
        }.width('100%')
      }
      .width('100%').alignItems(HorizontalAlign.Start)
      .padding({ top: Tokens.spaceSm, left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceLg })
    }.width('100%').layoutWeight(1).scrollBar(BarState.Auto)
  }

  @Builder
  private runHistory() {
    Column({ space: Tokens.spaceSm }) {
      Text(this.zh ? '最近运行' : 'Recent runs').fontSize(Tokens.textCaption).fontColor(this.secondary())
      ForEach(this.runs, (run: PersonalRoutineRun) => {
        Row({ space: Tokens.spaceSm }) {
          Text(this.runDate(run.startedAt)).fontSize(Tokens.textCaption).fontColor(this.secondary()).width(94)
          Text(this.runResult(run))
            .fontSize(Tokens.textBody).layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            .fontColor(run.error.length > 0 ? (this.dark ? Palette.destructiveDark : Palette.destructive) : this.color())
        }.width('100%').alignItems(VerticalAlign.Top)
      }, (run: PersonalRoutineRun) => run.id)
    }.width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceMd)
      .backgroundColor(this.surface()).borderRadius(Tokens.radiusCard)
  }

  private loadRuns(): void {
    const client = this.client;
    if (client === undefined) {
      this.loadingRuns = false;
      return;
    }
    client.routineRuns(this.current.id).then((runs: PersonalRoutineRun[]) => {
      if (this.visible) {
        this.runs = runs;
      }
    }).catch((error: Error) => {
      if (this.visible && !this.busy) {
        this.error = error.message;
      }
    }).finally(() => {
      if (this.visible) {
        this.loadingRuns = false;
      }
    });
  }

  private modelName(): string {
    return this.models.find((model: ModelInfo) => model.id === this.current.model)?.name ?? this.current.model;
  }

  private effortLabel(level: string): string {
    if (level.length === 0) {
      return this.zh ? '自动' : 'Automatic';
    }
    return level.charAt(0).toUpperCase() + level.slice(1);
  }

  private chooseEffort(): void {
    const model = this.models.find((value: ModelInfo) => value.id === this.current.model);
    const supported = model?.reasoningLevels ?? [];
    const levels = ['', 'off'];
    for (const level of supported.length > 0 ? supported : ['low', 'medium', 'high', 'xhigh', 'max', 'ultra', 'persistent']) {
      if (!levels.includes(level)) {
        levels.push(level);
      }
    }
    if (!levels.includes(this.current.reasoningEffort)) {
      levels.push(this.current.reasoningEffort);
    }
    const sheets: SheetInfo[] = levels.map((level: string): SheetInfo => ({
      title: (level === this.current.reasoningEffort ? '✓ ' : '') + this.effortLabel(level),
      action: () => { this.changeEffort(level); }
    }));
    this.getUIContext().showActionSheet({
      title: this.zh ? '推理强度' : 'Thinking',
      message: '',
      autoCancel: true,
      confirm: { value: this.zh ? '取消' : 'Cancel', action: () => {} },
      sheets: sheets
    });
  }

  private changeEffort(level: string): void {
    const client = this.client;
    if (client === undefined || this.busy || level === this.current.reasoningEffort) {
      return;
    }
    this.busy = true;
    this.error = '';
    client.updateRoutineEffort(this.current.id, level).then((routine: PersonalRoutine) => {
      if (this.visible) {
        this.current = routine;
        this.onUpdate?.(routine);
      }
    }).catch((error: Error) => {
      if (this.visible) {
        this.error = error.message;
      }
    }).finally(() => {
      if (this.visible) {
        this.busy = false;
      }
    });
  }

  private runNow(): void {
    const client = this.client;
    if (client === undefined || this.busy) {
      return;
    }
    this.completeAction(client.runRoutine(this.current.id), this.onClose);
  }

  private confirmDelete(): void {
    this.getUIContext().showAlertDialog({
      title: this.zh ? `删除「${this.current.name}」？` : `Delete “${this.current.name}”?`,
      message: '',
      autoCancel: true,
      primaryButton: { value: this.zh ? '取消' : 'Cancel', action: () => {} },
      secondaryButton: {
        value: this.zh ? '删除' : 'Delete',
        fontColor: this.dark ? Palette.destructiveDark : Palette.destructive,
        action: () => {
          if (this.client !== undefined && !this.busy) {
            this.completeAction(this.client.deleteRoutine(this.current.id), this.onDelete);
          }
        }
      }
    });
  }

  private completeAction(result: Promise<void>, complete: (() => void) | undefined): void {
    this.busy = true;
    this.error = '';
    result.then(() => {
      if (this.visible) {
        complete?.();
      }
    }).catch((error: Error) => {
      if (this.visible) {
        this.error = error.message;
      }
    }).finally(() => {
      if (this.visible) {
        this.busy = false;
      }
    });
  }

  private runDate(value: string): string {
    const date = new Date(value);
    return Number.isFinite(date.getTime()) ? date.toLocaleString() : '—';
  }

  private runResult(run: PersonalRoutineRun): string {
    if (run.skipped) {
      return this.zh ? '没有需要发送的内容' : 'Nothing to say';
    }
    const fallback = run.completedAt.length > 0 ? (this.zh ? '已完成' : 'Done') : (this.zh ? '运行中…' : 'Running…');
    return run.error || run.result || fallback;
  }

  private color(): string {
    return this.dark ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark ? Palette.foreground2Dark : Palette.foreground2;
  }

  private surface(): string {
    return this.dark ? Palette.pillDark : Palette.pill;
  }
}
