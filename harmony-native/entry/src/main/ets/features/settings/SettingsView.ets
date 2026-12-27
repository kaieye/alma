import { Pairing } from '../pairing/Pairing';
import { ProviderConfig, SkillInfo, ProviderModelRow } from '../../core/networking/AlmaApi';
import { Palette, Tokens } from '../../design/Tokens';

/**
 * Settings: the paired hosts, and forgetting one.
 *
 * Behaviour reference: `ios-native/Alma/Settings/SettingsView.swift` and
 * `android-native/.../settings/SettingsView.kt` (the Device section and the
 * Forget confirmation). The full settings surface — providers, agents,
 * skills, appearance — lands with those features; this is the host list the
 * pairing screen feeds.
 */
@Component
export struct SettingsView {
  /** Every pairing this phone holds. */
  pairings: Pairing[] = [];
  /** The one currently in use, if any. */
  activeId: string | undefined = undefined;
  onForget: ((id: string) => void) | undefined = undefined;
  onClose: (() => void) | undefined = undefined;
  /** Opens the pairing page to add another host. */
  onAddDevice: (() => void) | undefined = undefined;
  /** The current connection: 'online' | 'connecting' | 'offline' | 'idle'. */
  connState: string = 'idle';
  /** The host the active pairing dials. */
  hostLabel: string = '';
  /** The AI providers configured on the host. */
  providers: ProviderConfig[] = [];
  /** Toggles one provider's enabled flag on the host. */
  onToggleProvider: ((id: string, enabled: boolean) => void) | undefined = undefined;
  /** Deletes one provider on the host. */
  onDeleteProvider: ((id: string) => void) | undefined = undefined;
  /** Adds one provider on the host: name, type, optional key and base URL. */
  onAddProvider: ((name: string, type: string, apiKey: string, baseURL: string) => void) | undefined = undefined;
  /** Sets one provider's API key. */
  onSetProviderKey: ((id: string, apiKey: string) => void) | undefined = undefined;
  /** Loads one provider's models. */
  onLoadProviderModels: ((id: string) => Promise<ProviderModelRow[]>) | undefined = undefined;
  /** Saves one provider's enabled model ids. */
  onSetProviderModels: ((id: string, modelIds: string[]) => void) | undefined = undefined;

  @State private addingProvider: boolean = false;
  @State private newName: string = '';
  @State private newType: string = '';
  @State private newKey: string = '';
  @State private newBaseURL: string = '';
  /** The API key dialog: which provider and the draft key. */
  @State private keyProvider: ProviderConfig | undefined = undefined;
  @State private keyDraft: string = '';
  @State private keyOpen: boolean = false;
  /** The model list sheet: which provider and its rows. */
  @State private modelsProvider: ProviderConfig | undefined = undefined;
  @State private models: ProviderModelRow[] = [];
  @State private modelsOpen: boolean = false;
  /** The skills the host has loaded. */
  skills: SkillInfo[] = [];
  /** Toggles one skill's enabled flag on the host. */
  onToggleSkill: ((id: string, enabled: boolean) => void) | undefined = undefined;
  /** Settings › General › "Auto-approve all tool requests" on the host. */
  autoApproveToolRequests: boolean = false;
  /** Sets `security.autoApproveToolRequests` on the host. */
  onSetAutoApproveToolRequests: ((on: boolean) => void) | undefined = undefined;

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
            this.onClose?.();
          })
        Text('Settings')
          .fontSize(Tokens.textBody)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.fg())
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })

      Row() {
        Text('Providers')
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
          .layoutWeight(1)
        Button('+ Add')
          .fontSize(Tokens.textCaption)
          .height(28)
          .borderRadius(8)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.addingProvider = true;
          })
      }
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceSm, top: Tokens.spaceSm, bottom: 4 })

      if (this.addingProvider) {
        Column({ space: 8 }) {
          TextInput({ placeholder: 'Name', text: this.newName })
            .width('100%')
            .height(40)
            .borderRadius(10)
            .backgroundColor(this.inputColor())
            .fontColor(this.fg())
            .onChange((v: string) => {
              this.newName = v;
            })
          TextInput({ placeholder: 'Type (openai, anthropic, ...)', text: this.newType })
            .width('100%')
            .height(40)
            .borderRadius(10)
            .backgroundColor(this.inputColor())
            .fontColor(this.fg())
            .onChange((v: string) => {
              this.newType = v;
            })
          TextInput({ placeholder: 'API key (optional)', text: this.newKey })
            .width('100%')
            .height(40)
            .borderRadius(10)
            .backgroundColor(this.inputColor())
            .fontColor(this.fg())
            .type(InputType.Password)
            .onChange((v: string) => {
              this.newKey = v;
            })
          TextInput({ placeholder: 'Base URL (optional)', text: this.newBaseURL })
            .width('100%')
            .height(40)
            .borderRadius(10)
            .backgroundColor(this.inputColor())
            .fontColor(this.fg())
            .onChange((v: string) => {
              this.newBaseURL = v;
            })
          Row() {
            Blank()
            Button('Cancel')
              .fontSize(Tokens.textBody)
              .fontColor(this.secondary())
              .backgroundColor(Color.Transparent)
              .onClick(() => {
                this.addingProvider = false;
              })
            Button('Add')
              .fontSize(Tokens.textBody)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
              .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
              .borderRadius(10)
              .margin({ left: Tokens.spaceSm })
              .enabled(this.newName.trim().length > 0 && this.newType.trim().length > 0)
              .onClick(() => {
                this.onAddProvider?.(this.newName.trim(), this.newType.trim(), this.newKey.trim(), this.newBaseURL.trim());
                this.addingProvider = false;
                this.newName = '';
                this.newType = '';
                this.newKey = '';
                this.newBaseURL = '';
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 4, bottom: 8 })
      }

      if (this.providers.length > 0) {
        ForEach(this.providers, (provider: ProviderConfig) => {
          Row({ space: 8 }) {
            Column({ space: 2 }) {
              Text(provider.name)
                .fontSize(Tokens.textBody)
                .fontColor(this.fg())
              Text(`${provider.type} · ${provider.modelCount} models${provider.hasKey ? '' : ' · no key'}`)
                .fontSize(Tokens.textCaption)
                .fontColor(this.secondary())
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Button(provider.enabled ? 'On' : 'Off')
              .fontSize(Tokens.textCaption)
              .height(26)
              .borderRadius(8)
              .fontColor(this.secondary())
              .backgroundColor(Color.Transparent)
              .onClick(() => {
                this.onToggleProvider?.(provider.id, !provider.enabled);
              })
          }
          .width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 8, bottom: 8 })
          .onClick(() => {
            this.providerActions(provider);
          })
          .gesture(LongPressGesture().onAction(() => {
            this.confirmDeleteProvider(provider);
          }))
        }, (provider: ProviderConfig) => provider.id)
      }

      if (this.skills.length > 0) {
        Row() {
          Text('Skills')
            .fontSize(Tokens.textCaption)
            .fontColor(this.secondary())
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: 4 })
        ForEach(this.skills, (skill: SkillInfo) => {
          Row({ space: 8 }) {
            Column({ space: 2 }) {
              Text(skill.name)
                .fontSize(Tokens.textBody)
                .fontColor(this.fg())
              Text(skill.description.length > 0 ? skill.description : skill.source)
                .fontSize(Tokens.textCaption)
                .fontColor(this.secondary())
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Button(skill.enabled ? 'On' : 'Off')
              .fontSize(Tokens.textCaption)
              .height(26)
              .borderRadius(8)
              .fontColor(this.secondary())
              .backgroundColor(Color.Transparent)
              .onClick(() => {
                this.onToggleSkill?.(skill.id, !skill.enabled);
              })
          }
          .width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 8, bottom: 8 })
        }, (skill: SkillInfo) => skill.id)
      }

      // Security: the same auto-approve switch the Mac's Settings › General
      // has (`security.autoApproveToolRequests`); turning it on makes every
      // later tool run without a card.
      Row() {
        Text('Security')
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: 4 })
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text('Auto-approve all tool requests')
            .fontSize(Tokens.textBody)
            .fontColor(this.fg())
          Text('Run every tool without asking from now on')
            .fontSize(Tokens.textCaption)
            .fontColor(this.secondary())
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.autoApproveToolRequests })
          .selectedColor(this.dark() ? Palette.primaryDark : Palette.primary)
          .onChange((isOn: boolean) => {
            if (isOn !== this.autoApproveToolRequests) {
              this.onSetAutoApproveToolRequests?.(isOn);
            }
          })
      }
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 10, bottom: 10 })

      // Connection: what the host is, as the other clients show it in
      // Settings → Connection.
      Row() {
        Text('Connection')
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: 4 })
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(this.hostLabel.length > 0 ? this.hostLabel : 'No host')
            .fontSize(Tokens.textBody)
            .fontColor(this.fg())
          Text(this.connLabel())
            .fontSize(Tokens.textCaption)
            .fontColor(this.secondary())
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 10, bottom: 10 })

      Row() {
        Text('Your devices')
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
          .layoutWeight(1)
        // The same "Add a Device" entry the other clients put in Settings.
        Button('Add a Device')
          .fontSize(Tokens.textCaption)
          .height(28)
          .borderRadius(8)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.onAddDevice?.();
          })
      }
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceSm, top: Tokens.spaceSm, bottom: 4 })

      List() {
        ForEach(this.pairings, (pairing: Pairing) => {
          ListItem() {
            Row() {
              Column({ space: 2 }) {
                Text(pairing.title())
                  .fontSize(Tokens.textBody)
                  .fontColor(this.fg())
                Text(pairing.link.e2e ? 'End-to-end encrypted' : 'Not end-to-end encrypted')
                  .fontSize(Tokens.textCaption)
                  .fontColor(this.secondary())
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              if (pairing.id === this.activeId) {
                Text('In use')
                  .fontSize(Tokens.textCaption)
                  .fontColor(this.secondary())
              }
              Button('Forget')
                .fontSize(Tokens.textCaption)
                .height(30)
                .borderRadius(8)
                .fontColor(this.danger())
                .backgroundColor(Color.Transparent)
                .onClick(() => {
                  this.confirmForget(pairing);
                })
            }
            .width('100%')
            .padding({ left: Tokens.spaceMd, right: Tokens.spaceSm, top: 12, bottom: 12 })
          }
        }, (pairing: Pairing) => pairing.id)
      }
      .width('100%')
      .layoutWeight(1)
      .divider({ strokeWidth: 0.5, color: this.dark() ? Palette.borderDark : Palette.border })

      // About: what this build is.
      Text('Alma for HarmonyOS')
        .fontSize(Tokens.textCaption)
        .fontColor(this.secondary())
        .width('100%')
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceMd })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
    .bindContentCover(this.keyOpen, this.keySheet(), { modalTransition: ModalTransition.DEFAULT })
    .bindContentCover(this.modelsOpen, this.modelsSheet(), { modalTransition: ModalTransition.DEFAULT })
  }

  /** Tap a provider: set its key or pick its models. */
  private providerActions(provider: ProviderConfig): void {
    this.getUIContext().showActionSheet({
      title: provider.name,
      message: 'Choose an action',
      autoCancel: true,
      confirm: {
        value: 'Cancel',
        action: () => {
        }
      },
      sheets: [
        {
          title: 'Set API key',
          action: () => {
            this.keyProvider = provider;
            this.keyDraft = '';
            this.keyOpen = true;
          }
        },
        {
          title: 'Models',
          action: () => {
            this.openModels(provider);
          }
        }
      ]
    });
  }

  /** Opens the model list for one provider. */
  private openModels(provider: ProviderConfig): void {
    const load = this.onLoadProviderModels;
    if (load === undefined) {
      return;
    }
    this.modelsProvider = provider;
    this.models = [];
    load(provider.id)
      .then((rows: ProviderModelRow[]) => {
        this.models = rows;
        this.modelsOpen = true;
      })
      .catch(() => {
        this.modelsOpen = true;
      });
  }

  /** Toggles one model and saves the provider's model list. */
  private toggleModel(row: ProviderModelRow): void {
    const provider = this.modelsProvider;
    if (provider === undefined) {
      return;
    }
    const next: ProviderModelRow[] = [];
    for (const m of this.models) {
      const copy = new ProviderModelRow();
      copy.id = m.id;
      copy.name = m.name;
      copy.isManual = m.isManual;
      copy.enabled = m.id === row.id ? !m.enabled : m.enabled;
      next.push(copy);
    }
    this.models = next;
    const enabledIds: string[] = [];
    for (const m of next) {
      if (m.enabled) {
        enabledIds.push(m.id);
      }
    }
    this.onSetProviderModels?.(provider.id, enabledIds);
  }

  /** The models sheet: each model with its enabled state. */
  @Builder
  private modelsSheet() {
    Column() {
      Row({ space: 8 }) {
        Text(`Models · ${this.modelsProvider?.name ?? ''}`)
          .fontSize(Tokens.textTitle)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.fg())
          .layoutWeight(1)
        Button('Done')
          .fontSize(Tokens.textBody)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.modelsOpen = false;
          })
      }
      .width('100%')
      .padding({ bottom: Tokens.spaceSm })
      List() {
        ForEach(this.models, (row: ProviderModelRow) => {
          ListItem() {
            Row({ space: 8 }) {
              Text(row.name.length > 0 ? row.name : row.id)
                .fontSize(Tokens.textBody)
                .fontColor(this.fg())
                .layoutWeight(1)
              Button(row.enabled ? '✓' : '○')
                .fontSize(Tokens.textBody)
                .width(36)
                .height(32)
                .borderRadius(8)
                .fontColor(row.enabled ? this.fg() : this.secondary())
                .backgroundColor(Color.Transparent)
                .onClick(() => {
                  this.toggleModel(row);
                })
            }
            .width('100%')
            .padding({ top: 8, bottom: 8 })
          }
        }, (row: ProviderModelRow) => row.id)
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding(Tokens.spaceMd)
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  /** The API key sheet: a password field and Cancel/Save. */
  @Builder
  private keySheet() {
    Column() {
      Blank()
      Column({ space: 12 }) {
        Text(`API key for ${this.keyProvider?.name ?? ''}`)
          .fontSize(Tokens.textTitle)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.fg())
          .width('100%')
        TextInput({ placeholder: 'Paste the key', text: this.keyDraft })
          .width('100%')
          .height(44)
          .borderRadius(Tokens.radiusCard)
          .backgroundColor(this.inputColor())
          .fontColor(this.fg())
          .type(InputType.Password)
          .onChange((v: string) => {
            this.keyDraft = v;
          })
        Row() {
          Blank()
          Button('Cancel')
            .fontSize(Tokens.textBody)
            .fontColor(this.secondary())
            .backgroundColor(Color.Transparent)
            .onClick(() => {
              this.keyOpen = false;
            })
          Button('Save')
            .fontSize(Tokens.textBody)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
            .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
            .borderRadius(10)
            .margin({ left: Tokens.spaceSm })
            .enabled(this.keyDraft.trim().length > 0)
            .onClick(() => {
              const provider = this.keyProvider;
              if (provider !== undefined) {
                this.onSetProviderKey?.(provider.id, this.keyDraft.trim());
              }
              this.keyOpen = false;
              this.keyProvider = undefined;
              this.keyDraft = '';
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding(Tokens.spaceLg)
      .borderRadius({ topLeft: Tokens.radiusCard, topRight: Tokens.radiusCard })
      .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
    }
    .width('100%')
    .height('100%')
  }

  /** Long press a provider: confirm before deleting it. */
  private confirmDeleteProvider(provider: ProviderConfig): void {
    this.getUIContext().showAlertDialog({
      title: `Delete ${provider.name}?`,
      message: 'Its models will stop being available until you add it again.',
      autoCancel: true,
      primaryButton: {
        value: 'Cancel',
        action: () => {
        }
      },
      secondaryButton: {
        value: 'Delete',
        action: () => {
          this.onDeleteProvider?.(provider.id);
        }
      }
    });
  }

  /** What the connection line says, as the other clients word it. */
  private connLabel(): string {
    if (this.connState === 'online') {
      return 'Connected';
    }
    if (this.connState === 'connecting') {
      return 'Connecting…';
    }
    if (this.connState === 'offline') {
      return 'Offline';
    }
    return 'Not connected';
  }

  /** The confirmation both clients show before forgetting a device. */
  private confirmForget(pairing: Pairing): void {
    this.getUIContext().showAlertDialog({
      title: `Forget ${pairing.title()}?`,
      message: "You'll need to scan the QR code again to reconnect.",
      autoCancel: true,
      primaryButton: {
        value: 'Cancel',
        action: () => {
        }
      },
      secondaryButton: {
        value: 'Forget',
        action: () => {
          this.onForget?.(pairing.id);
        }
      }
    });
  }

  private inputColor(): string {
    return this.dark() ? Palette.borderDark : '#f1f1f4';
  }

  private fg(): string {
    return this.dark() ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  private danger(): string {
    return this.dark() ? '#f28b82' : '#d64545';
  }

  private dark(): boolean {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return false;
    }
    return context.resourceManager.getConfigurationSync().colorMode === 0;
  }
}
