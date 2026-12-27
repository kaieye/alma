import { AgentsInfo, AgentTask, AgentTaskDetail, AgentTaskMessage, DiscoveredAgent } from '../../core/networking/AlmaApi';
import { Palette, Tokens } from '../../design/Tokens';
import { SettingsStore } from '../settings/SettingsStore';

/**
 * Agents: the CLI agents the host discovered and the subagent tasks it runs.
 *
 * Behaviour reference: `ios-native/Alma/Agents/AgentsHomeView.swift` and
 * `android-native/.../agents/AgentsModel.kt` (the Agents home). This first
 * cut shows what `GET /api/agents` reports — installed CLIs, running tasks and
 * recent ones; opening a task's screen lands with the agent session view.
 */
@Component
export struct AgentsView {
  /** Mirrored from SettingsStore by the shell so a theme change repaints this screen. */
  themeMode: string = 'system';
  info: AgentsInfo = new AgentsInfo();
  onClose: (() => void) | undefined = undefined;
  /** Loads one task's detail; the shell supplies the API call. */
  loadTask: ((id: string) => Promise<AgentTaskDetail | undefined>) | undefined = undefined;
  /** Resumes a stopped task on the host. */
  onResumeTask: ((id: string) => Promise<boolean>) | undefined = undefined;

  @State private detail: AgentTaskDetail | undefined = undefined;
  @State private loadingDetail: boolean = false;

  build() {
    Column() {
      Row({ space: 8 }) {
        Button('‹')
          .fontSize(22)
          .width(36)
          .height(36)
          .borderRadius(18)
          .fontColor(this.fg())
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            if (this.detail !== undefined) {
              this.detail = undefined;
            } else {
              this.onClose?.();
            }
          })
        Text(this.detail !== undefined ? (this.detail.description.length > 0 ? this.detail.description : 'Task') : 'Agents')
          .fontSize(this.fs(Tokens.textBody))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.fg())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })

      if (this.detail !== undefined) {
        this.detailView()
      } else if (this.loadingDetail) {
        Column() {
          LoadingProgress()
            .width(28)
            .height(28)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
      List() {
        if (this.info.running.length > 0) {
          ListItemGroup({ header: this.section('Running') }) {
            ForEach(this.info.running, (task: AgentTask) => {
              ListItem() {
                this.taskRow(task)
              }
            }, (task: AgentTask) => task.id)
          }
        }
        if (this.info.discovered.length > 0) {
          ListItemGroup({ header: this.section('Installed') }) {
            ForEach(this.info.discovered, (agent: DiscoveredAgent) => {
              ListItem() {
                Row({ space: 8 }) {
                  Text(agent.icon.length > 0 ? agent.icon : '•')
                    .fontSize(18)
                  Column({ space: 2 }) {
                    Text(agent.name)
                      .fontSize(this.fs(Tokens.textBody))
                      .fontColor(this.fg())
                    Text(agent.installed ? (agent.version ?? 'installed') : 'not installed')
                      .fontSize(this.fs(Tokens.textCaption))
                      .fontColor(this.secondary())
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                }
                .width('100%')
                .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 10, bottom: 10 })
              }
            }, (agent: DiscoveredAgent) => agent.name)
          }
        }
        if (this.info.recent.length > 0) {
          ListItemGroup({ header: this.section('Recent') }) {
            ForEach(this.info.recent, (task: AgentTask) => {
              ListItem() {
                this.taskRow(task)
              }
            }, (task: AgentTask) => task.id)
          }
        }
      }
      .width('100%')
      .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  /** One task: its prompt, status and transcript. */
  @Builder
  private detailView() {
    List() {
      ListItem() {
        Column({ space: 4 }) {
          Row({ space: 8 }) {
            Text(`Status: ${this.detail?.status ?? ''}`)
              .fontSize(this.fs(Tokens.textCaption))
              .fontColor(this.secondary())
              .layoutWeight(1)
            if (this.detail !== undefined && this.canResume(this.detail.status)) {
              Button('Resume')
                .fontSize(this.fs(Tokens.textCaption))
                .height(28)
                .borderRadius(8)
                .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
                .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
                .onClick(() => {
                  this.resume();
                })
            }
          }
          .width('100%')
          if (this.detail !== undefined && this.detail.prompt.length > 0) {
            Text(this.detail.prompt)
              .fontSize(this.fs(Tokens.textBody))
              .fontColor(this.fg())
          }
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 10, bottom: 10 })
      }
      ForEach(this.detail?.messages ?? [], (message: AgentTaskMessage) => {
        ListItem() {
          Column({ space: 2 }) {
            Text(message.role)
              .fontSize(this.fs(Tokens.textCaption))
              .fontColor(this.secondary())
            Text(message.content)
              .fontSize(this.fs(Tokens.textBody))
              .fontColor(this.fg())
              .width('100%')
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 8, bottom: 8 })
        }
      }, (message: AgentTaskMessage, index: number) => `${index}`)
    }
    .width('100%')
    .layoutWeight(1)
  }

  /** Whether a task in this state can be resumed (not already running). */
  private canResume(status: string): boolean {
    return status !== 'running' && status !== 'created' && status !== 'resumed';
  }

  /** Resumes the open task and refreshes its detail. */
  private resume(): void {
    const task = this.detail;
    const run = this.onResumeTask;
    if (task === undefined || run === undefined) {
      return;
    }
    const id = task.id;
    run(id)
      .then((ok: boolean) => {
        if (!ok) {
          return;
        }
        const load = this.loadTask;
        if (load !== undefined) {
          load(id).then((detail: AgentTaskDetail | undefined) => {
            if (detail !== undefined) {
              this.detail = detail;
            }
          });
        }
      })
      .catch(() => {
      });
  }

  /** Opens one task's detail. */
  private openTask(task: AgentTask): void {
    const load = this.loadTask;
    if (load === undefined) {
      return;
    }
    this.loadingDetail = true;
    load(task.id)
      .then((detail: AgentTaskDetail | undefined) => {
        this.loadingDetail = false;
        if (detail !== undefined) {
          this.detail = detail;
        }
      })
      .catch(() => {
        this.loadingDetail = false;
      });
  }

  @Builder
  private section(title: string) {
    Text(title)
      .fontSize(this.fs(Tokens.textCaption))
      .fontColor(this.secondary())
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: 4 })
  }

  @Builder
  private taskRow(task: AgentTask) {
    Column({ space: 2 }) {
      Text(task.description.length > 0 ? task.description : task.id)
        .fontSize(this.fs(Tokens.textBody))
        .fontColor(this.fg())
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(`${task.type.length > 0 ? task.type : 'task'} · ${task.status}`)
        .fontSize(this.fs(Tokens.textCaption))
        .fontColor(this.secondary())
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 10, bottom: 10 })
    .onClick(() => {
      this.openTask(task);
    })
  }

  /** A font size scaled by Settings → Appearance → Text Size (Standard is 1x). */
  private fs(size: number): number {
    return Math.round(size * SettingsStore.textSizeScale() * 10) / 10;
  }

  private fg(): string {
    return this.dark() ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  /** Dark mode: the saved Appearance choice (System / Light / Dark) applied
   *  over the device's colour mode. */
  private dark(): boolean {
    const context = this.getUIContext().getHostContext();
    const mode = this.themeMode;
    if (mode === 'dark') {
      return true;
    }
    if (mode === 'light') {
      return false;
    }
    if (context === undefined) {
      return false;
    }
    return context.resourceManager.getConfigurationSync().colorMode === 0;
  }
}
