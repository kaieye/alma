import {
  AppSettings,
  BackgroundModelInfo,
  BackgroundModelKind,
  CodingAgent,
  Feature,
  FeatureGroup,
  FeatureInfo,
  ModelLike,
  TrashedThread,
  TrashList
} from '../../core/settings/AppSettings';
import { SkillInfo } from '../../core/networking/AlmaApi';
import { ModelInfo } from '../../core/networking/AlmaApi';
import { SettingsHandlers } from './SettingsHandlers';
import { SettingsPageHeader, SettingsSectionFooter, SettingsSectionHeader, SettingsStyle, SettingsToggleRow } from './SettingsTheme';
import { Tokens } from '../../design/Tokens';
import { Logger } from '../../platform/Logger';

const SETTINGS_LOG = Logger.lane('app');

/**
 * Settings → Features to Show: the computer's Settings → General → Features to
 * show, for what the phone has of them. The unchecked ones are the computer's
 * `general.hiddenFeatures`.
 *
 * Port of `ios-native/Alma/Settings/Features.swift` and
 * `android-native/.../settings/Features.kt`.
 */
@Component
export struct FeaturesPage {
  dark: boolean = false;
  handlers: SettingsHandlers = new SettingsHandlers();
  /** The host's settings at the time the page opened. */
  initial: AppSettings = new AppSettings();
  onBack: (() => void) | undefined = undefined;
  onChanged: ((settings: AppSettings) => void) | undefined = undefined;

  @State private hidden: string[] = [];
  @State private busy: boolean = false;

  aboutToAppear(): void {
    this.hidden = this.initial.hiddenFeatures.slice();
  }

  build() {
    Column() {
      SettingsPageHeader({
        title: 'Features to Show',
        dark: this.dark,
        onBack: () => {
          this.onBack?.();
        }
      })
      List() {
        ForEach(Feature.groups(), (group: FeatureGroup) => {
          ListItemGroup({ header: this.sectionHeader(group.title) }) {
            ForEach(group.items, (feature: FeatureInfo) => {
              ListItem() {
                SettingsToggleRow({
                  title: feature.label,
                  checked: Feature.shows(this.hidden, feature.id),
                  active: !this.busy,
                  dark: this.dark,
                  onToggle: (next: boolean) => {
                    this.toggle(feature, next);
                  }
                })
              }
            }, (feature: FeatureInfo) => feature.id)
          }
        }, (group: FeatureGroup) => group.title)
      }
      .width('100%')
      .layoutWeight(1)
      .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark) })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(SettingsStyle.bg(this.dark))
  }

  @Builder
  private sectionHeader(title: string) {
    SettingsSectionHeader({
      title: title,
      dark: this.dark
    })
  }

  /** Optimistic local update then PUT /api/settings `general.hiddenFeatures`;
   *  a failure puts the list back (Android's `AppModel.setFeature`). */
  private toggle(feature: FeatureInfo, shown: boolean): void {
    const save = this.handlers.saveSettings;
    if (save === undefined || this.busy) {
      return;
    }
    const before = this.hidden.slice();
    const next = Feature.setting(feature, shown, before);
    this.hidden = next;
    this.busy = true;
    const patch: Record<string, Object> = {};
    const general: Record<string, Object> = {};
    general['hiddenFeatures'] = next;
    patch['general'] = general;
    save(patch)
      .then((settings: AppSettings | undefined) => {
        this.busy = false;
        if (settings === undefined) {
          this.hidden = before;
          return;
        }
        this.hidden = settings.hiddenFeatures.slice();
        this.onChanged?.(settings);
      })
      .catch(() => {
        this.busy = false;
        this.hidden = before;
      });
  }
}

/**
 * Settings → Coding Agents: the computer's coding agents — which are installed,
 * their versions, and installing or updating them from the phone.
 *
 * Port of `ios-native/Alma/Settings/CodingAgentsSettings.swift` and
 * `android-native/.../settings/CodingAgentsSettings.kt`.
 */
@Component
export struct CodingAgentsPage {
  dark: boolean = false;
  handlers: SettingsHandlers = new SettingsHandlers();
  onBack: (() => void) | undefined = undefined;

  /** Null until the computer has said. */
  @State private agents: CodingAgent[] | undefined = undefined;
  /** Its Alma is from before this page (404/400). */
  @State private old: boolean = false;
  @State private failure: string = '';
  /** Kinds currently mid-update, applied optimistically. */
  @State private pending: string[] = [];
  private pollTimer: number = -1;

  aboutToAppear(): void {
    this.load();
    this.pollTimer = setInterval(() => {
      if (this.anyBusy()) {
        this.load();
      }
    }, 1500);
  }

  aboutToDisappear(): void {
    if (this.pollTimer !== -1) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  build() {
    Column() {
      SettingsPageHeader({
        title: 'Coding Agents',
        dark: this.dark,
        trailing: this.outdatedCount() > 1 ? 'Update All' : '',
        onBack: () => {
          this.onBack?.();
        },
        onTrailing: () => {
          this.updateAll();
        }
      })

      if (this.old) {
        Column() {
          Text('Update Alma on your computer to do this from here.')
            .fontSize(SettingsStyle.text(Tokens.textBody))
            .fontColor(SettingsStyle.secondary(this.dark))
            .padding(Tokens.spaceMd)
        }
        .width('100%')
        .layoutWeight(1)
      } else if (this.agents === undefined && this.failure.length === 0) {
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
          if (this.failure.length > 0) {
            ListItem() {
              Text(this.failure)
                .fontSize(SettingsStyle.text(Tokens.textBody))
                .fontColor(SettingsStyle.danger(this.dark))
                .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 12, bottom: 12 })
            }
          }
          if (this.installedAgents().length > 0) {
            ListItemGroup({ header: this.sectionHeader('Installed') }) {
              ForEach(this.installedAgents(), (agent: CodingAgent) => {
                ListItem() {
                  this.agentRow(agent)
                }
              }, (agent: CodingAgent) => agent.kind)
            }
          }
          if (this.otherAgents().length > 0) {
            ListItemGroup({ header: this.sectionHeader('Not Installed') }) {
              ForEach(this.otherAgents(), (agent: CodingAgent) => {
                ListItem() {
                  this.agentRow(agent)
                }
              }, (agent: CodingAgent) => agent.kind)
            }
          }
          if (this.failure.length > 0 && this.agents === undefined) {
            ListItem() {
              Button('Try Again')
                .fontSize(SettingsStyle.text(Tokens.textBody))
                .fontColor(SettingsStyle.accent(this.dark))
                .backgroundColor(Color.Transparent)
                .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 8, bottom: 8 })
                .onClick(() => {
                  this.load();
                })
            }
          }
        }
        .width('100%')
        .layoutWeight(1)
        .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark) })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(SettingsStyle.bg(this.dark))
  }

  @Builder
  private sectionHeader(title: string) {
    SettingsSectionHeader({
      title: title,
      dark: this.dark
    })
  }

  @Builder
  private agentRow(agent: CodingAgent) {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(agent.name.length > 0 ? agent.name : agent.kind)
          .fontSize(SettingsStyle.text(Tokens.textBody))
          .fontColor(SettingsStyle.fg(this.dark))
          .maxLines(1)
        if (this.isBusy(agent)) {
          Text(this.phaseLabel(agent))
            .fontSize(SettingsStyle.text(Tokens.textCaption))
            .fontColor(SettingsStyle.secondary(this.dark))
        } else if (agent.failed()) {
          Text(agent.failure().title)
            .fontSize(SettingsStyle.text(Tokens.textCaption))
            .fontColor(SettingsStyle.danger(this.dark))
          if (agent.failure().hint.length > 0) {
            Text(agent.failure().hint)
              .fontSize(SettingsStyle.text(Tokens.textCaption))
              .fontColor(SettingsStyle.secondary(this.dark))
              .maxLines(3)
          }
        } else if (agent.versionText().length > 0) {
          Text(agent.versionText())
            .fontSize(SettingsStyle.text(Tokens.textCaption))
            .fontColor(SettingsStyle.secondary(this.dark))
            .maxLines(1)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.actionLabel(agent).length > 0) {
        Button(this.actionLabel(agent))
          .fontSize(SettingsStyle.text(Tokens.textCaption))
          .height(30)
          .borderRadius(8)
          .fontColor(SettingsStyle.fg(this.dark))
          .backgroundColor(SettingsStyle.input(this.dark))
          .onClick(() => {
            this.update([agent.kind]);
          })
      }
    }
    .width('100%')
    .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 10, bottom: 10 })
  }

  private load(): void {
    const load = this.handlers.loadCodingAgents;
    if (load === undefined) {
      return;
    }
    load()
      .then((rows: CodingAgent[] | undefined) => {
        if (rows === undefined) {
          this.old = true;
        } else {
          this.agents = rows;
        }
        this.failure = '';
      })
      .catch((e: Error) => {
        this.failure = e.message.length > 0 ? e.message : 'Failed';
      });
  }

  private isBusy(agent: CodingAgent): boolean {
    return agent.busy() || this.pending.indexOf(agent.kind) >= 0;
  }

  private anyBusy(): boolean {
    for (const agent of this.agents ?? []) {
      if (this.isBusy(agent)) {
        return true;
      }
    }
    return false;
  }

  private phaseLabel(agent: CodingAgent): string {
    if (agent.phase.length > 0) {
      return agent.phaseLabel();
    }
    return 'Waiting';
  }

  private actionLabel(agent: CodingAgent): string {
    if (this.isBusy(agent)) {
      return '';
    }
    if (agent.failed()) {
      return 'Try Again';
    }
    if (!agent.installed) {
      return 'Install';
    }
    if (agent.update) {
      return 'Update';
    }
    return '';
  }

  private installedAgents(): CodingAgent[] {
    return (this.agents ?? []).filter((agent: CodingAgent) => agent.installed);
  }

  private otherAgents(): CodingAgent[] {
    return (this.agents ?? []).filter((agent: CodingAgent) => !agent.installed);
  }

  private outdatedCount(): number {
    let count = 0;
    for (const agent of this.agents ?? []) {
      if (agent.installed && agent.update && !this.isBusy(agent)) {
        count++;
      }
    }
    return count;
  }

  private updateAll(): void {
    const kinds: string[] = [];
    for (const agent of this.agents ?? []) {
      if (agent.installed && agent.update && !this.isBusy(agent)) {
        kinds.push(agent.kind);
      }
    }
    this.update(kinds);
  }

  private update(kinds: string[]): void {
    const send = this.handlers.updateCodingAgents;
    if (send === undefined || kinds.length === 0) {
      return;
    }
    this.pending = this.pending.concat(kinds);
    send(kinds)
      .then((rows: CodingAgent[]) => {
        this.pending = this.pending.filter((k: string) => kinds.indexOf(k) < 0);
        if (rows.length > 0) {
          this.agents = rows;
        }
      })
      .catch(() => {
        this.pending = this.pending.filter((k: string) => kinds.indexOf(k) < 0);
        SETTINGS_LOG.warn('could not update the coding agents');
      });
  }
}

/**
 * Settings → Advanced → Skills: the computer's skills and whether Alma draws
 * new ones from finished chats.
 *
 * Port of `ios-native/Alma/Settings/SkillsSettings.swift` and
 * `android-native/.../settings/SettingsView.kt` (`SkillsSettings`).
 */
@Component
export struct SkillsPage {
  dark: boolean = false;
  handlers: SettingsHandlers = new SettingsHandlers();
  /** The host's settings when the page opened (for skillExtraction prefs). */
  initialSettings: AppSettings = new AppSettings();
  onBack: (() => void) | undefined = undefined;
  onChanged: ((settings: AppSettings) => void) | undefined = undefined;

  @State private skills: SkillInfo[] | undefined = undefined;
  @State private learnEnabled: boolean = true;
  @State private autoSave: boolean = false;
  @State private failure: string = '';

  aboutToAppear(): void {
    this.learnEnabled = this.initialSettings.skillExtractionEnabled;
    this.autoSave = this.initialSettings.skillExtractionAutoSave;
    this.load();
  }

  build() {
    Column() {
      SettingsPageHeader({
        title: 'Skills',
        dark: this.dark,
        onBack: () => {
          this.onBack?.();
        }
      })
      List() {
        ListItemGroup({ header: this.blankHeader() }) {
          ListItem() {
            SettingsToggleRow({
              title: 'Learn skills from chats',
              checked: this.learnEnabled,
              dark: this.dark,
              onToggle: (next: boolean) => {
                this.setExtraction('enabled', next);
              }
            })
          }
          if (this.learnEnabled) {
            ListItem() {
              SettingsToggleRow({
                title: 'Save without asking',
                checked: this.autoSave,
                dark: this.dark,
                onToggle: (next: boolean) => {
                  this.setExtraction('autoSave', next);
                }
              })
            }
          }
        }
        ListItem() {
          SettingsSectionFooter({
            text: this.autoSave
              ? 'After a chat with many tool calls, Alma saves what it learned as a skill.'
              : 'After a chat with many tool calls, Alma suggests a skill under the reply for you to create or dismiss.',
            dark: this.dark
          })
        }
        ListItemGroup({ header: this.sectionHeader('Skills') }) {
          if (this.skills !== undefined && this.skills.length === 0) {
            ListItem() {
              Text('No skills yet')
                .fontSize(SettingsStyle.text(Tokens.textBody))
                .fontColor(SettingsStyle.secondary(this.dark))
                .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 12, bottom: 12 })
            }
          }
          ForEach(this.skills ?? [], (skill: SkillInfo) => {
            ListItem() {
              SettingsToggleRow({
                title: skill.name,
                subtitle: skill.description,
                checked: skill.enabled,
                dark: this.dark,
                onToggle: (next: boolean) => {
                  this.setSkill(skill, next);
                }
              })
            }
          }, (skill: SkillInfo) => skill.id)
        }
        if (this.failure.length > 0) {
          ListItem() {
            Text(this.failure)
              .fontSize(SettingsStyle.text(Tokens.textBody))
              .fontColor(SettingsStyle.danger(this.dark))
              .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 12, bottom: 12 })
          }
        }
      }
      .width('100%')
      .layoutWeight(1)
      .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark) })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(SettingsStyle.bg(this.dark))
  }

  @Builder
  private sectionHeader(title: string) {
    SettingsSectionHeader({
      title: title,
      dark: this.dark
    })
  }

  @Builder
  private blankHeader() {
    Row()
      .width('100%')
      .height(4)
  }

  private load(): void {
    const loadSkills = this.handlers.loadSkills;
    if (loadSkills === undefined) {
      return;
    }
    loadSkills()
      .then((rows: SkillInfo[]) => {
        this.skills = rows;
        this.failure = '';
      })
      .catch((e: Error) => {
        this.failure = e.message.length > 0 ? e.message : 'Failed';
      });
  }

  private setExtraction(key: string, on: boolean): void {
    const set = this.handlers.setSkillExtraction;
    const before = this.learnEnabled;
    const beforeAuto = this.autoSave;
    if (key === 'enabled') {
      this.learnEnabled = on;
    } else {
      this.autoSave = on;
    }
    if (set === undefined) {
      return;
    }
    set(key, on)
      .then((ok: boolean) => {
        if (!ok) {
          this.learnEnabled = before;
          this.autoSave = beforeAuto;
          this.failure = 'Could not save the setting';
          return;
        }
        this.failure = '';
      })
      .catch(() => {
        this.learnEnabled = before;
        this.autoSave = beforeAuto;
        this.failure = 'Could not save the setting';
      });
  }

  private setSkill(skill: SkillInfo, next: boolean): void {
    const set = this.handlers.setSkillEnabled;
    const before = this.skills;
    const updated: SkillInfo[] = [];
    for (const s of this.skills ?? []) {
      if (s.id === skill.id) {
        const copy = new SkillInfo();
        copy.id = s.id;
        copy.name = s.name;
        copy.description = s.description;
        copy.source = s.source;
        copy.enabled = next;
        updated.push(copy);
      } else {
        updated.push(s);
      }
    }
    this.skills = updated;
    if (set === undefined) {
      return;
    }
    set(skill.id, next)
      .then((ok: boolean) => {
        if (!ok) {
          this.skills = before;
          this.failure = 'Could not toggle the skill';
        } else {
          this.failure = '';
        }
      })
      .catch(() => {
        this.skills = before;
        this.failure = 'Could not toggle the skill';
      });
  }
}

/**
 * Settings → Recently Deleted: chats deleted on the list stay on the computer
 * for 30 days; restore or delete for good before then.
 *
 * Port of `ios-native/Alma/Threads/RecentlyDeletedView.swift` and
 * `android-native/.../threads/RecentlyDeleted.kt`.
 */
@Component
export struct RecentlyDeletedPage {
  dark: boolean = false;
  handlers: SettingsHandlers = new SettingsHandlers();
  onBack: (() => void) | undefined = undefined;

  @State private threads: TrashedThread[] | undefined = undefined;
  /** False when the host predates the route (404). */
  @State private supported: boolean = true;
  @State private loadError: string = '';
  /** The chat a restore or delete is on its way for. */
  @State private busy: string = '';

  aboutToAppear(): void {
    this.load();
  }

  build() {
    Column() {
      SettingsPageHeader({
        title: 'Recently Deleted',
        dark: this.dark,
        onBack: () => {
          this.onBack?.();
        }
      })

      if (this.loadError.length > 0 && this.threads === undefined) {
        Column({ space: 8 }) {
          Text("Couldn't Load Recently Deleted")
            .fontSize(SettingsStyle.text(Tokens.textBody))
            .fontColor(SettingsStyle.fg(this.dark))
          Text(this.loadError)
            .fontSize(SettingsStyle.text(Tokens.textCaption))
            .fontColor(SettingsStyle.secondary(this.dark))
          Button('Try Again')
            .fontSize(SettingsStyle.text(Tokens.textBody))
            .fontColor(SettingsStyle.accent(this.dark))
            .backgroundColor(Color.Transparent)
            .onClick(() => {
              this.load();
            })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.threads === undefined) {
        Column() {
          LoadingProgress()
            .width(28)
            .height(28)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.threads.length === 0) {
        Column({ space: 8 }) {
          Text('No Recently Deleted Chats')
            .fontSize(SettingsStyle.text(Tokens.textBody))
            .fontColor(SettingsStyle.secondary(this.dark))
          if (!this.supported) {
            Text('Update Alma on the computer to keep deleted chats for 30 days.')
              .fontSize(SettingsStyle.text(Tokens.textCaption))
              .fontColor(SettingsStyle.secondary(this.dark))
              .textAlign(TextAlign.Center)
              .padding({ left: Tokens.spaceLg, right: Tokens.spaceLg })
          }
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        List() {
          ForEach(this.threads, (thread: TrashedThread) => {
            ListItem() {
              Row({ space: 8 }) {
                Column({ space: 2 }) {
                  Text(thread.displayTitle())
                    .fontSize(SettingsStyle.text(Tokens.textBody))
                    .fontColor(SettingsStyle.fg(this.dark))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(TrashedThread.daysLeftLabel(thread.daysLeft(Date.now())))
                    .fontSize(SettingsStyle.text(Tokens.textCaption))
                    .fontColor(SettingsStyle.secondary(this.dark))
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                if (this.busy === thread.id) {
                  LoadingProgress()
                    .width(18)
                    .height(18)
                }
              }
              .width('100%')
              .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 10, bottom: 10 })
              .onClick(() => {
                if (this.busy.length === 0) {
                  this.pick(thread);
                }
              })
              .gesture(LongPressGesture().onAction(() => {
                if (this.busy.length === 0) {
                  this.pick(thread);
                }
              }))
            }
          }, (thread: TrashedThread) => thread.id)
        }
        .width('100%')
        .layoutWeight(1)
        .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark) })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(SettingsStyle.bg(this.dark))
  }

  private load(): void {
    const load = this.handlers.loadTrash;
    if (load === undefined) {
      return;
    }
    load()
      .then((list: TrashList) => {
        this.supported = list.supported;
        this.threads = list.threads;
        this.loadError = '';
      })
      .catch((e: Error) => {
        if (this.threads === undefined) {
          this.loadError = e.message.length > 0 ? e.message : 'Failed';
        }
      });
  }

  /** Tapped: Restore or Delete Now (which asks again), as both clients offer
   *  in their confirmation dialog for a deleted chat. */
  private pick(thread: TrashedThread): void {
    this.getUIContext().showActionSheet({
      title: thread.displayTitle(),
      message: TrashedThread.daysLeftLabel(thread.daysLeft(Date.now())),
      autoCancel: true,
      confirm: {
        value: 'Cancel',
        action: () => {
        }
      },
      sheets: [
        {
          title: 'Restore',
          action: () => {
            this.restore(thread);
          }
        },
        {
          title: 'Delete Now',
          action: () => {
            this.confirmPurge(thread);
          }
        }
      ]
    });
  }

  private restore(thread: TrashedThread): void {
    const restore = this.handlers.restoreThread;
    if (restore === undefined || this.busy.length > 0) {
      return;
    }
    this.busy = thread.id;
    restore(thread.id)
      .then((ok: boolean) => {
        this.busy = '';
        if (!ok) {
          this.load();
          return;
        }
        this.threads = (this.threads ?? []).filter((t: TrashedThread) => t.id !== thread.id);
      })
      .catch(() => {
        this.busy = '';
        this.load();
      });
  }

  private confirmPurge(thread: TrashedThread): void {
    this.getUIContext().showAlertDialog({
      title: 'Delete Now?',
      message: "This chat will be deleted for good. This can't be undone.",
      autoCancel: true,
      primaryButton: {
        value: 'Cancel',
        action: () => {
        }
      },
      secondaryButton: {
        value: 'Delete',
        action: () => {
          this.purge(thread);
        }
      }
    });
  }

  private purge(thread: TrashedThread): void {
    const purge = this.handlers.purgeThread;
    if (purge === undefined || this.busy.length > 0) {
      return;
    }
    this.busy = thread.id;
    purge(thread.id)
      .then((ok: boolean) => {
        this.busy = '';
        if (!ok) {
          return;
        }
        this.threads = (this.threads ?? []).filter((t: TrashedThread) => t.id !== thread.id);
      })
      .catch(() => {
        this.busy = '';
      });
  }
}

/**
 * Settings → Tool Model / Live translation → Model (BackgroundModel.swift /
 * BackgroundModel.kt): pick the model the computer works with behind the
 * chats. The first row clears the choice ("Automatic" / "Tool Model").
 */
@Component
export struct BackgroundModelPage {
  dark: boolean = false;
  kind: BackgroundModelKind = BackgroundModelKind.Tool;
  /** The host's models (`GET /api/models`). */
  models: ModelInfo[] = [];
  handlers: SettingsHandlers = new SettingsHandlers();
  initialSettings: AppSettings = new AppSettings();
  onBack: (() => void) | undefined = undefined;
  onChanged: ((settings: AppSettings) => void) | undefined = undefined;

  @State private query: string = '';
  @State private chosen: string = '';
  @State private saving: boolean = false;

  aboutToAppear(): void {
    const current = BackgroundModelInfo.fromSettings(this.kind, this.initialSettings);
    this.chosen = current ?? '';
  }

  build() {
    Column() {
      SettingsPageHeader({
        title: BackgroundModelInfo.of(this.kind).pageTitle,
        dark: this.dark,
        onBack: () => {
          this.onBack?.();
        }
      })
      TextInput({ placeholder: 'Search models', text: this.query })
        .width('90%')
        .height(36)
        .borderRadius(10)
        .backgroundColor(SettingsStyle.input(this.dark))
        .fontColor(SettingsStyle.fg(this.dark))
        .placeholderColor(SettingsStyle.secondary(this.dark))
        .margin({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, bottom: 8 })
        .onChange((v: string) => {
          this.query = v;
        })
      List() {
        if (this.query.trim().length === 0) {
          ListItem() {
            this.choiceRow(BackgroundModelInfo.of(this.kind).none, this.chosen.length === 0, () => {
              this.pick(undefined);
            })
          }
        }
        ForEach(this.filteredModels(), (model: ModelInfo) => {
          ListItem() {
            this.choiceRow(model.name.length > 0 ? model.name : model.id, this.chosen === model.id, () => {
              this.pick(model.id);
            })
          }
        }, (model: ModelInfo) => model.id)
      }
      .width('100%')
      .layoutWeight(1)
      .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark) })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(SettingsStyle.bg(this.dark))
  }

  @Builder
  private choiceRow(title: string, selected: boolean, act: () => void) {
    Row({ space: 8 }) {
      Text(title)
        .fontSize(SettingsStyle.text(Tokens.textBody))
        .fontColor(SettingsStyle.fg(this.dark))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      if (selected) {
        Text('✓')
          .fontSize(SettingsStyle.text(16))
          .fontWeight(FontWeight.Medium)
          .fontColor(SettingsStyle.accent(this.dark))
      }
    }
    .width('100%')
    .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 12, bottom: 12 })
    .onClick(() => {
      act();
    })
  }

  private filteredModels(): ModelInfo[] {
    const q = this.query.trim().toLowerCase();
    if (q.length === 0) {
      return this.models;
    }
    return this.models.filter((m: ModelInfo) =>
      m.id.toLowerCase().indexOf(q) >= 0 || m.name.toLowerCase().indexOf(q) >= 0);
  }

  private pick(id: string | undefined): void {
    const save = this.handlers.saveSettings;
    const before = this.chosen;
    this.chosen = id ?? '';
    if (save === undefined) {
      this.onBack?.();
      return;
    }
    this.saving = true;
    const patch = BackgroundModelInfo.body(this.kind, id);
    save(patch)
      .then((settings: AppSettings | undefined) => {
        this.saving = false;
        if (settings === undefined) {
          this.chosen = before;
          return;
        }
        this.onChanged?.(settings);
        this.onBack?.();
      })
      .catch(() => {
        this.saving = false;
        this.chosen = before;
      });
  }
}
