import { ProviderConfig, ProviderModelRow, ProviderTestResult } from '../../core/networking/AlmaApi';
import { SettingsHandlers } from './SettingsHandlers';
import { SettingsPageHeader, SettingsSectionFooter, SettingsSectionHeader, SettingsStyle, SettingsToggleRow } from './SettingsTheme';
import { Tokens } from '../../design/Tokens';
import { Logger } from '../../platform/Logger';

const PROVIDER_LOG = Logger.lane('app');

/** The API formats the custom provider picker offers. */
export class ProviderApiFormat {
  static readonly ALL: string[] = ['openai-chat', 'openai-responses', 'anthropic', 'gemini'];

  static title(id: string): string {
    if (id === 'openai-chat') {
      return 'OpenAI Chat Completions';
    }
    if (id === 'openai-responses') {
      return 'OpenAI Responses';
    }
    if (id === 'anthropic') {
      return 'Anthropic Messages';
    }
    if (id === 'gemini') {
      return 'Google Gemini';
    }
    return id;
  }
}

/** A provider kind the Add form offers: the desktop's predefined ones that
 *  take a key, then an endpoint of one's own. */
export class ProviderKind {
  readonly id: string;
  readonly name: string;
  readonly type: string;
  readonly baseURL: string;
  readonly needsBaseURL: boolean;
  readonly noKey: boolean;

  constructor(id: string, name: string, type: string, baseURL: string, needsBaseURL: boolean, noKey: boolean) {
    this.id = id;
    this.name = name;
    this.type = type;
    this.baseURL = baseURL;
    this.needsBaseURL = needsBaseURL;
    this.noKey = noKey;
  }

  static offered(): ProviderKind[] {
    return [
      new ProviderKind('magpie', 'Magpie', 'custom', 'http://127.0.0.1:3425/v1', false, true),
      new ProviderKind('openai', 'OpenAI', 'openai', 'https://api.openai.com/v1', false, false),
      new ProviderKind('anthropic', 'Anthropic', 'anthropic', '', false, false),
      new ProviderKind('gemini', 'Google Gemini', 'google', '', false, false),
      new ProviderKind('ollama', 'Ollama', 'ollama', 'http://127.0.0.1:11434/v1', false, true),
      new ProviderKind('', 'Custom (OpenAI-compatible)', 'custom', '', true, false)
    ];
  }
}

/** Settings → Providers: the computer's model providers — list, add, delete. */
@Component
export struct ProvidersPage {
  dark: boolean = false;
  handlers: SettingsHandlers = new SettingsHandlers();
  initial: ProviderConfig[] = [];
  onBack: (() => void) | undefined = undefined;
  /** Opens one provider's detail page. */
  onOpenProvider: ((provider: ProviderConfig) => void) | undefined = undefined;

  @State private providers: ProviderConfig[] = [];
  @State private adding: boolean = false;
  @State private failure: string = '';

  // Add form state.
  @State private addKindIndex: number = 0;
  @State private addName: string = '';
  @State private addKey: string = '';
  @State private addBaseURL: string = '';
  @State private addFormat: string = 'openai-chat';
  @State private addBusy: boolean = false;

  aboutToAppear(): void {
    this.providers = this.initial;
    this.pickKind(0);
  }

  build() {
    Column() {
      SettingsPageHeader({
        title: 'Providers',
        dark: this.dark,
        trailing: 'Add',
        onBack: () => {
          this.onBack?.();
        },
        onTrailing: () => {
          this.adding = !this.adding;
        }
      })

      if (this.adding) {
        this.addForm()
      }

      List() {
        if (this.providers.length === 0) {
          ListItem() {
            Text('No providers yet')
              .fontSize(SettingsStyle.text(Tokens.textBody))
              .fontColor(SettingsStyle.secondary(this.dark))
              .width('100%')
              .constraintSize({ minHeight: SettingsStyle.ROW_MIN_HEIGHT })
              .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 6, bottom: 6 })
          }
        } else {
          ForEach(this.providers, (provider: ProviderConfig) => {
            ListItem() {
              Row({ space: 8 }) {
                Text(provider.name)
                  .fontSize(SettingsStyle.text(Tokens.textBody))
                  .fontColor(SettingsStyle.fg(this.dark))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                if (!provider.enabled) {
                  Text('Off')
                    .fontSize(SettingsStyle.text(Tokens.textCaption))
                    .fontColor(SettingsStyle.secondary(this.dark))
                } else if (provider.modelCount > 0) {
                  Text(`${provider.modelCount}`)
                    .fontSize(SettingsStyle.text(Tokens.textCaption))
                    .fontColor(SettingsStyle.secondary(this.dark))
                }
                SymbolGlyph($r('sys.symbol.chevron_right'))
                  .fontSize(15)
                  .fontColor([SettingsStyle.secondary(this.dark)])
              }
              .width('100%')
              .constraintSize({ minHeight: SettingsStyle.ROW_MIN_HEIGHT })
              .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 6, bottom: 6 })
              .onClick(() => {
                this.onOpenProvider?.(provider);
              })
              .gesture(LongPressGesture().onAction(() => {
                this.confirmDelete(provider);
              }))
            }
          }, (provider: ProviderConfig) => provider.id)
        }
      }
      .width('100%')
      .layoutWeight(1)
      .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark) })

      if (this.failure.length > 0) {
        SettingsSectionFooter({
          text: this.failure,
          dark: this.dark
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(SettingsStyle.bg(this.dark))
  }

  @Builder
  private addForm() {
    Column({ space: 8 }) {
      Scroll() {
        Row({ space: 6 }) {
          ForEach(ProviderKind.offered(), (kind: ProviderKind, index: number) => {
            Button(kind.id === '' ? 'Custom' : kind.name)
              .fontSize(SettingsStyle.text(Tokens.textCaption))
              .fontColor(index === this.addKindIndex ? SettingsStyle.primaryFg(this.dark) : SettingsStyle.fg(this.dark))
              .backgroundColor(index === this.addKindIndex ? SettingsStyle.primaryBg(this.dark) : SettingsStyle.input(this.dark))
              .borderRadius(18)
              .height(36)
              .padding({ left: 12, right: 12 })
              .onClick(() => {
                this.pickKind(index);
              })
          }, (kind: ProviderKind) => kind.id + kind.name)
        }
        .height(40)
      }
      .width('100%')
      .height(40)
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)

      if (this.currentKind().id === '') {
        TextInput({ placeholder: 'Name', text: this.addName })
          .width('100%')
          .height(40)
          .borderRadius(10)
          .backgroundColor(SettingsStyle.input(this.dark))
          .fontColor(SettingsStyle.fg(this.dark))
          .onChange((v: string) => {
            this.addName = v;
          })
      }
      if (!this.currentKind().noKey || this.currentKind().id === 'magpie') {
        TextInput({ placeholder: this.currentKind().noKey ? 'API Key (optional)' : 'API Key', text: this.addKey })
          .width('100%')
          .height(40)
          .borderRadius(10)
          .backgroundColor(SettingsStyle.input(this.dark))
          .fontColor(SettingsStyle.fg(this.dark))
          .type(InputType.Password)
          .onChange((v: string) => {
            this.addKey = v;
          })
      }
      if (this.currentKind().needsBaseURL || this.currentKind().baseURL.length > 0) {
        TextInput({ placeholder: 'Base URL', text: this.addBaseURL })
          .width('100%')
          .height(40)
          .borderRadius(10)
          .backgroundColor(SettingsStyle.input(this.dark))
          .fontColor(SettingsStyle.fg(this.dark))
          .onChange((v: string) => {
            this.addBaseURL = v;
          })
      }
      if (this.currentKind().type === 'custom' && this.currentKind().id === '') {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(ProviderApiFormat.ALL, (format: string) => {
              Button(ProviderApiFormat.title(format))
                .fontSize(SettingsStyle.text(Tokens.textCaption))
                .fontColor(format === this.addFormat ? SettingsStyle.primaryFg(this.dark) : SettingsStyle.fg(this.dark))
                .backgroundColor(format === this.addFormat ? SettingsStyle.primaryBg(this.dark) : SettingsStyle.input(this.dark))
                .borderRadius(18)
                .height(36)
                .padding({ left: 12, right: 12 })
                .onClick(() => {
                  this.addFormat = format;
                })
            }, (format: string) => format)
          }
          .height(40)
        }
        .width('100%')
        .height(40)
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
      }
      Row() {
        Blank()
        Button('Cancel')
          .fontSize(SettingsStyle.text(Tokens.textBody))
          .fontColor(SettingsStyle.secondary(this.dark))
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.adding = false;
          })
        Button(this.addBusy ? 'Adding…' : 'Add')
          .fontSize(SettingsStyle.text(Tokens.textBody))
          .fontWeight(FontWeight.Medium)
          .fontColor(SettingsStyle.primaryFg(this.dark))
          .backgroundColor(SettingsStyle.primaryBg(this.dark))
          .borderRadius(10)
          .margin({ left: Tokens.spaceSm })
          .enabled(this.canAdd() && !this.addBusy)
          .onClick(() => {
            this.add();
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 8, bottom: 8 })
    .backgroundColor(SettingsStyle.cell(this.dark))
  }

  private pickKind(index: number): void {
    const kinds = ProviderKind.offered();
    this.addKindIndex = index;
    this.addBaseURL = kinds[index].baseURL;
    this.addKey = '';
  }

  private currentKind(): ProviderKind {
    return ProviderKind.offered()[this.addKindIndex];
  }

  private canAdd(): boolean {
    const kind = this.currentKind();
    const name = kind.id.length === 0 ? this.addName.trim() : kind.name;
    const needsKey = !kind.noKey && kind.type !== 'custom';
    return name.length > 0
      && (!kind.needsBaseURL || this.addBaseURL.trim().length > 0)
      && (!needsKey || this.addKey.trim().length > 0);
  }

  private add(): void {
    const create = this.handlers.createProvider;
    if (create === undefined || this.addBusy) {
      return;
    }
    const kind = this.currentKind();
    let key = this.addKey.trim();
    if (key.length === 0) {
      if (kind.id === 'magpie') {
        key = 'magpie-alma';
      } else if (kind.type === 'ollama') {
        key = 'ollama';
      }
    }
    const name = kind.id.length === 0 ? this.addName.trim() : kind.name;
    this.addBusy = true;
    create(name, kind.type, key, this.addBaseURL.trim())
      .then((ok: boolean) => {
        this.addBusy = false;
        if (!ok) {
          this.failure = 'Could not add the provider';
          return;
        }
        this.failure = '';
        this.adding = false;
        this.addName = '';
        this.addKey = '';
        this.refresh();
      })
      .catch(() => {
        this.addBusy = false;
        this.failure = 'Could not add the provider';
      });
  }

  private refresh(): void {
    const load = this.handlers.loadProviders;
    if (load === undefined) {
      return;
    }
    load()
      .then((rows: ProviderConfig[]) => {
        this.providers = rows;
      })
      .catch(() => {
        PROVIDER_LOG.warn('could not refresh the providers');
      });
  }

  private confirmDelete(provider: ProviderConfig): void {
    if (provider.isPlugin()) {
      return;
    }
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
          this.remove(provider);
        }
      }
    });
  }

  private remove(provider: ProviderConfig): void {
    const del = this.handlers.deleteProvider;
    if (del === undefined) {
      return;
    }
    del(provider.id)
      .then((ok: boolean) => {
        if (ok) {
          this.providers = this.providers.filter((p: ProviderConfig) => p.id !== provider.id);
        } else {
          this.failure = 'Could not delete the provider';
        }
      })
      .catch(() => {
        this.failure = 'Could not delete the provider';
      });
  }
}

/** Settings → Providers → one provider: enabled, key, base URL, models,
 *  fetch, test, delete. */
@Component
export struct ProviderDetailPage {
  dark: boolean = false;
  provider: ProviderConfig = new ProviderConfig();
  handlers: SettingsHandlers = new SettingsHandlers();
  onBack: (() => void) | undefined = undefined;
  onDeleted: (() => void) | undefined = undefined;

  @State private current: ProviderConfig = new ProviderConfig();
  @State private rows: ProviderModelRow[] = [];
  @State private query: string = '';
  @State private keyDraft: string = '';
  @State private baseDraft: string = '';
  @State private busy: string = '';
  @State private note: string = '';
  @State private failure: string = '';
  @State private newModel: string = '';
  @State private addingModel: boolean = false;

  aboutToAppear(): void {
    this.current = this.provider;
    this.baseDraft = this.provider.baseURL;
    this.loadModels();
  }

  build() {
    Column() {
      SettingsPageHeader({
        title: this.current.name,
        dark: this.dark,
        onBack: () => {
          this.onBack?.();
        }
      })

      List() {
        // Enabled (not for plugin providers)
        if (!this.current.isPlugin()) {
          ListItem() {
            SettingsToggleRow({
              title: 'Enabled',
              checked: this.current.enabled,
              dark: this.dark,
              onToggle: (next: boolean) => {
                this.setEnabled(next);
              }
            })
          }
        }

        // Key and base URL (not plugin, not ACP)
        if (!this.current.isPlugin() && !this.current.isAcp()) {
          ListItem() {
            TextInput({
              placeholder: this.current.hasKey
                ? (this.current.keyHint.length > 0 ? `••••${this.current.keyHint}` : '••••••••')
                : 'API Key',
              text: this.keyDraft
            })
              .width('100%')
              .height(40)
              .borderRadius(10)
              .backgroundColor(SettingsStyle.input(this.dark))
              .fontColor(SettingsStyle.fg(this.dark))
              .type(InputType.Password)
              .onChange((v: string) => {
                this.keyDraft = v;
              })
          }
          ListItem() {
            TextInput({ placeholder: 'Base URL', text: this.baseDraft })
              .width('100%')
              .height(40)
              .borderRadius(10)
              .backgroundColor(SettingsStyle.input(this.dark))
              .fontColor(SettingsStyle.fg(this.dark))
              .onChange((v: string) => {
                this.baseDraft = v;
              })
          }
          if (this.keyDraft.trim().length > 0 || this.baseDraft.trim() !== this.current.baseURL) {
            ListItem() {
              Button(this.busy === 'save' ? 'Saving…' : 'Save')
                .fontSize(SettingsStyle.text(Tokens.textBody))
                .fontColor(SettingsStyle.accent(this.dark))
                .backgroundColor(Color.Transparent)
                .padding({ left: SettingsStyle.PAGE_PAD_X, top: 6, bottom: 6 })
                .onClick(() => {
                  this.saveChanges();
                })
            }
          }
        }

        // Models (search field, as iOS's .searchable "Search models")
        ListItem() {
          TextInput({ placeholder: 'Search models', text: this.query })
            .width('90%')
            .height(36)
            .borderRadius(10)
            .backgroundColor(SettingsStyle.input(this.dark))
            .fontColor(SettingsStyle.fg(this.dark))
            .placeholderColor(SettingsStyle.secondary(this.dark))
            .margin({ left: SettingsStyle.PAGE_PAD_X, top: 8 })
            .onChange((v: string) => {
              this.query = v;
            })
        }
        ListItemGroup({ header: this.modelsHeader() }) {
          ForEach(this.shownModels(), (row: ProviderModelRow) => {
            ListItem() {
              Row({ space: 8 }) {
                Column({ space: 2 }) {
                  Text(row.name.length > 0 && row.name !== row.id ? row.name : row.id)
                    .fontSize(SettingsStyle.text(Tokens.textBody))
                    .fontColor(SettingsStyle.fg(this.dark))
                    .maxLines(1)
                  if (row.name.length > 0 && row.name !== row.id) {
                    Text(row.id)
                      .fontSize(SettingsStyle.text(Tokens.textCaption))
                      .fontColor(SettingsStyle.secondary(this.dark))
                      .maxLines(1)
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: row.enabled })
                  .selectedColor(SettingsStyle.primaryBg(this.dark))
                  .onChange((isOn: boolean) => {
                    this.setModel(row, isOn);
                  })
              }
              .width('100%')
              .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 6, bottom: 6 })
            }
          }, (row: ProviderModelRow) => row.id)
          if (this.query.trim().length === 0) {
            if (!this.current.isAcp()) {
              ListItem() {
                Button(this.busy === 'fetch' ? 'Fetching…' : 'Fetch Models')
                  .fontSize(SettingsStyle.text(Tokens.textBody))
                  .fontColor(SettingsStyle.accent(this.dark))
                  .backgroundColor(Color.Transparent)
                  .padding({ left: SettingsStyle.PAGE_PAD_X, top: 8, bottom: 8 })
                  .onClick(() => {
                    this.fetchModels();
                  })
              }
            }
            if (!this.current.isPlugin()) {
              ListItem() {
                if (this.addingModel) {
                  Row({ space: 8 }) {
                    TextInput({ placeholder: 'Model ID', text: this.newModel })
                      .layoutWeight(1)
                      .height(36)
                      .borderRadius(10)
                      .backgroundColor(SettingsStyle.input(this.dark))
                      .fontColor(SettingsStyle.fg(this.dark))
                      .onChange((v: string) => {
                        this.newModel = v;
                      })
                    Button('Add')
                      .fontSize(SettingsStyle.text(Tokens.textBody))
                      .fontColor(SettingsStyle.accent(this.dark))
                      .backgroundColor(Color.Transparent)
                      .onClick(() => {
                        this.addModel();
                      })
                  }
                  .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 4, bottom: 4 })
                } else {
                  Button('Add Model…')
                    .fontSize(SettingsStyle.text(Tokens.textBody))
                    .fontColor(SettingsStyle.accent(this.dark))
                    .backgroundColor(Color.Transparent)
                    .padding({ left: SettingsStyle.PAGE_PAD_X, top: 8, bottom: 8 })
                    .onClick(() => {
                      this.addingModel = true;
                    })
                }
              }
            }
          }
        }

        // Test connection + delete
        ListItem() {
          Button(this.busy === 'test' ? 'Testing…' : 'Test Connection')
            .fontSize(SettingsStyle.text(Tokens.textBody))
            .fontColor(SettingsStyle.accent(this.dark))
            .backgroundColor(Color.Transparent)
            .padding({ left: SettingsStyle.PAGE_PAD_X, top: 8, bottom: 8 })
            .onClick(() => {
              this.test();
            })
        }
        if (!this.current.isPlugin()) {
          ListItem() {
            Button('Delete Provider')
              .fontSize(SettingsStyle.text(Tokens.textBody))
              .fontColor(SettingsStyle.danger(this.dark))
              .backgroundColor(Color.Transparent)
              .padding({ left: SettingsStyle.PAGE_PAD_X, top: 8, bottom: 8 })
              .onClick(() => {
                this.confirmDelete();
              })
          }
        }
        if (this.note.length > 0) {
          ListItem() {
            SettingsSectionFooter({
              text: this.note,
              dark: this.dark
            })
          }
        }
        if (this.failure.length > 0) {
          ListItem() {
            SettingsSectionFooter({
              text: this.failure,
              dark: this.dark
            })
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
  private modelsHeader() {
    Text(this.query.trim().length > 0
      ? 'Models'
      : (this.rows.length > 0
        ? `Models (${this.enabledCount()}/${this.rows.length})`
        : 'Models'))
      .fontSize(SettingsStyle.text(Tokens.textCaption))
      .fontColor(SettingsStyle.secondary(this.dark))
      .width('100%')
      .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: Tokens.spaceSm, bottom: 4 })
  }

  private enabledCount(): number {
    let n = 0;
    for (const row of this.rows) {
      if (row.enabled) {
        n++;
      }
    }
    return n;
  }

  private shownModels(): ProviderModelRow[] {
    const q = this.query.trim().toLowerCase();
    if (q.length === 0) {
      return this.rows;
    }
    return this.rows.filter((row: ProviderModelRow) =>
      row.id.toLowerCase().indexOf(q) >= 0 || row.name.toLowerCase().indexOf(q) >= 0);
  }

  private loadModels(): void {
    const load = this.handlers.loadProviderModels;
    if (load === undefined) {
      return;
    }
    load(this.current)
      .then((rows: ProviderModelRow[]) => {
        this.rows = rows;
      })
      .catch(() => {
        this.rows = [];
      });
  }

  private setEnabled(on: boolean): void {
    const update = this.handlers.updateProvider;
    if (update === undefined) {
      return;
    }
    const before = this.current.enabled;
    this.current = this.withEnabled(on);
    const patch: Record<string, Object> = {};
    patch['enabled'] = on;
    update(this.current.id, patch)
      .then((ok: boolean) => {
        if (!ok) {
          this.current = this.withEnabled(before);
        }
      })
      .catch(() => {
        this.current = this.withEnabled(before);
      });
  }

  private withEnabled(on: boolean): ProviderConfig {
    const copy = ProviderConfig.from(this.providerToRecord(this.current)) ?? new ProviderConfig();
    copy.enabled = on;
    return copy;
  }

  /** A ProviderConfig round-trips through the same record shape the API sends,
   *  so a copy keeps every field. */
  private providerToRecord(p: ProviderConfig): Record<string, Object> {
    const record: Record<string, Object> = {};
    record['id'] = p.id;
    record['name'] = p.name;
    record['type'] = p.type;
    record['baseURL'] = p.baseURL;
    record['apiFormat'] = p.apiFormat;
    record['enabled'] = p.enabled;
    const models: string[] = [];
    for (const m of p.models) {
      models.push(m);
    }
    record['models'] = models;
    record['apiKey'] = p.hasKey ? 'xxxxxxxxxxxx' : '';
    return record;
  }

  private saveChanges(): void {
    const patch: Record<string, Object> = {};
    const key = this.keyDraft.trim();
    if (key.length > 0) {
      patch['apiKey'] = key;
    }
    if (this.baseDraft.trim() !== this.current.baseURL) {
      patch['baseURL'] = this.baseDraft.trim();
    }
    const update = this.handlers.updateProvider;
    if (update === undefined || Object.keys(patch).length === 0) {
      return;
    }
    this.busy = 'save';
    update(this.current.id, patch)
      .then((ok: boolean) => {
        this.busy = '';
        if (!ok) {
          this.failure = 'Could not save the provider';
          return;
        }
        this.failure = '';
        this.keyDraft = '';
        const updated = ProviderConfig.from(this.providerToRecord(this.current)) ?? new ProviderConfig();
        updated.baseURL = this.baseDraft.trim();
        updated.hasKey = updated.hasKey || key.length > 0;
        this.current = updated;
        this.baseDraft = updated.baseURL;
        this.loadModels();
      })
      .catch(() => {
        this.busy = '';
        this.failure = 'Could not save the provider';
      });
  }

  private setModel(row: ProviderModelRow, on: boolean): void {
    const save = this.handlers.setProviderModels;
    if (save === undefined) {
      return;
    }
    const next: ProviderModelRow[] = [];
    const ids: string[] = [];
    for (const r of this.rows) {
      const copy = new ProviderModelRow();
      copy.id = r.id;
      copy.name = r.name;
      copy.isManual = r.isManual;
      copy.enabled = r.id === row.id ? on : r.enabled;
      next.push(copy);
      if (copy.enabled) {
        ids.push(copy.id);
      }
    }
    this.rows = next;
    save(this.current.id, ids)
      .then((ok: boolean) => {
        if (!ok) {
          this.failure = 'Could not save the model list';
        } else {
          this.failure = '';
        }
      })
      .catch(() => {
        this.failure = 'Could not save the model list';
      });
  }

  /** Adds a model by hand: appends it to the enabled ids and the available
   *  list, as iOS's `addModel` does. */
  private addModel(): void {
    const id = this.newModel.trim();
    if (id.length === 0) {
      return;
    }
    const save = this.handlers.setProviderModels;
    if (save === undefined) {
      return;
    }
    const ids: string[] = [];
    for (const row of this.rows) {
      if (row.enabled) {
        ids.push(row.id);
      }
      if (row.id === id) {
        return;
      }
    }
    ids.push(id);
    const available: Record<string, Object>[] = [];
    for (const row of this.rows) {
      const entry: Record<string, Object> = {};
      entry['id'] = row.id;
      entry['name'] = row.name;
      entry['isManual'] = row.isManual;
      available.push(entry);
    }
    const added: Record<string, Object> = {};
    added['id'] = id;
    added['name'] = id;
    added['isManual'] = true;
    available.push(added);
    this.newModel = '';
    this.addingModel = false;
    save(this.current.id, ids, available)
      .then((ok: boolean) => {
        if (!ok) {
          this.failure = 'Could not add the model';
          return;
        }
        this.failure = '';
        this.loadModels();
      })
      .catch(() => {
        this.failure = 'Could not add the model';
      });
  }

  private fetchModels(): void {
    const fetch = this.handlers.fetchProviderModels;
    if (fetch === undefined) {
      return;
    }
    this.busy = 'fetch';
    this.note = '';
    fetch(this.current.id)
      .then((warning: string | undefined) => {
        this.busy = '';
        if (warning !== undefined && warning.length > 0) {
          this.note = warning;
        }
        this.loadModels();
      })
      .catch(() => {
        this.busy = '';
        this.failure = 'Could not fetch the models';
      });
  }

  private test(): void {
    const test = this.handlers.testProvider;
    if (test === undefined) {
      return;
    }
    this.busy = 'test';
    this.note = '';
    const modelId = this.rows.length > 0 ? this.rows[0].id : undefined;
    test(this.current.id, modelId)
      .then((result: ProviderTestResult) => {
        this.busy = '';
        if (result.success) {
          this.failure = '';
          this.note = result.latencyMs !== undefined ? `Connected · ${result.latencyMs} ms` : 'Connected';
        } else {
          this.failure = result.error ?? 'Could not connect';
        }
      })
      .catch(() => {
        this.busy = '';
        this.failure = 'Could not connect';
      });
  }

  private confirmDelete(): void {
    this.getUIContext().showAlertDialog({
      title: `Delete ${this.current.name}?`,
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
          this.remove();
        }
      }
    });
  }

  private remove(): void {
    const del = this.handlers.deleteProvider;
    if (del === undefined) {
      return;
    }
    del(this.current.id)
      .then((ok: boolean) => {
        if (!ok) {
          this.failure = 'Could not delete the provider';
          return;
        }
        this.onDeleted?.();
        this.onBack?.();
      })
      .catch(() => {
        this.failure = 'Could not delete the provider';
      });
  }
}
