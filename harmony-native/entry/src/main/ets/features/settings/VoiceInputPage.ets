import { common } from '@kit.AbilityKit';
import { DoubaoCredentials, DoubaoTestResult } from '../../platform/DoubaoDictation';
import { ASRDownloadState, ASRDownloads, ASRModel, ASRModels } from '../../core/speech/LocalASR';
import { SettingsPageHeader, SettingsSectionFooter, SettingsSectionHeader, SettingsStyle } from './SettingsTheme';
import { resourceText } from '../../design/SafeText';
import { Tokens } from '../../design/Tokens';

class VoiceInputModelStatus {
  readonly modelId: string;
  readonly state: ASRDownloadState;

  constructor(modelId: string, state: ASRDownloadState) {
    this.modelId = modelId;
    this.state = state;
  }
}

/** Harmony's available dictation engines, matching the two phone clients. */
@Component
export struct VoiceInputPage {
  dark: boolean = false;
  zh: boolean = false;
  @Prop engine: string = 'alma';
  onBack: (() => void) | undefined = undefined;
  onEngineChange: ((engine: string) => void) | undefined = undefined;

  @State private apiKey: string = '';
  @State private appId: string = '';
  @State private accessToken: string = '';
  @State private resourceId: string = '';
  @State private loaded: boolean = false;
  @State private testing: boolean = false;
  @State private testMessage: string = '';
  @State private testSucceeded: boolean = false;
  @State private modelRoot: string = '';
  @State private modelStatuses: VoiceInputModelStatus[] = [];
  private unsubscribeDownloads: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    const context = this.getUIContext().getHostContext() as common.Context | undefined;
    if (context !== undefined) {
      this.modelRoot = context.filesDir;
      this.refreshModelStatuses();
    }
    this.unsubscribeDownloads = ASRDownloads.onChange((modelId: string, state: ASRDownloadState): void => {
      const next: VoiceInputModelStatus[] = [];
      for (const item of this.modelStatuses) {
        if (item.modelId !== modelId) next.push(item);
      }
      next.push(new VoiceInputModelStatus(modelId, state));
      this.modelStatuses = next;
    });
    DoubaoCredentials.load().then((credentials: DoubaoCredentials | undefined) => {
      if (credentials === undefined) {
        this.loaded = true;
        return;
      }
      this.apiKey = credentials.apiKey;
      this.appId = credentials.appId;
      this.accessToken = credentials.accessToken;
      this.resourceId = credentials.resourceId === DoubaoCredentials.DEFAULT_RESOURCE ? '' : credentials.resourceId;
      this.loaded = true;
    });
  }

  aboutToDisappear(): void {
    this.unsubscribeDownloads?.();
    this.unsubscribeDownloads = undefined;
  }

  private title(resource: Resource, fallback: string): string {
    return resourceText(this.getUIContext().getHostContext()?.resourceManager, resource, fallback);
  }

  private header(resource: Resource, fallback: string): string {
    return this.title(resource, fallback);
  }

  private credentials(): DoubaoCredentials {
    const result = new DoubaoCredentials();
    result.apiKey = this.apiKey;
    result.appId = this.appId;
    result.accessToken = this.accessToken;
    result.resourceId = this.resourceId;
    return result;
  }

  private saveCredentials(): void {
    if (!this.loaded) return;
    DoubaoCredentials.save(this.credentials());
    this.testMessage = '';
  }

  private selectEngine(value: string): void {
    this.onEngineChange?.(value);
    if (value === 'fireRed' || this.modelRoot.length === 0) return;
    for (const model of this.modelsFor(value)) {
      if (this.modelStatus(model).status === 'missing') ASRDownloads.start(this.modelRoot, model);
    }
  }

  private engines(): string[] {
    return ['alma', 'system', 'streaming', 'senseVoice', 'fireRed', 'doubao'];
  }

  private engineTitle(engine: string): string {
    switch (engine) {
      case 'alma': return this.title($r('app.string.voice_input_engine_alma'), 'Alma');
      case 'system': return this.title($r('app.string.voice_input_engine_system'), 'System');
      case 'streaming': return this.title($r('app.string.voice_input_engine_paraformer'), 'Paraformer');
      case 'senseVoice': return this.title($r('app.string.voice_input_engine_sensevoice'), 'SenseVoice');
      case 'fireRed': return this.title($r('app.string.voice_input_engine_firered'), 'FireRedASR');
      default: return this.title($r('app.string.voice_input_engine_doubao'), 'Doubao');
    }
  }

  private engineDescription(engine: string): string {
    switch (engine) {
      case 'alma':
        return this.title($r('app.string.voice_input_alma_description'),
          'On this device. Words appear as you speak; SenseVoice re-reads them when you finish.');
      case 'system':
        return this.title($r('app.string.voice_input_system_description'),
          "Your phone's own recognizer, in its language. Nothing to set up.");
      case 'streaming':
        return this.title($r('app.string.voice_input_paraformer_description'),
          'On this device. Chinese and English, typed as you speak; punctuated at each pause.');
      case 'senseVoice':
        return this.title($r('app.string.voice_input_sensevoice_description'),
          'On this device. Chinese, English, Japanese, Korean and Cantonese, mixed freely.');
      case 'fireRed':
        return this.title($r('app.string.voice_input_firered_description'),
          'On this device. The most accurate for Mandarin; a large download, and slower.');
      default:
        return this.title($r('app.string.voice_input_doubao_description'),
          "Volcengine's cloud recognizer, the one in the Doubao keyboard. Uses your own keys.");
    }
  }

  private modelsFor(engine: string): ASRModel[] {
    switch (engine) {
      case 'alma':
      case 'senseVoice':
        return [ASRModels.senseVoice];
      case 'streaming':
        return [ASRModels.paraformer, ASRModels.punctuation];
      case 'fireRed':
        return [ASRModels.fireRed, ASRModels.punctuation];
      default:
        return [];
    }
  }

  private refreshModelStatuses(): void {
    if (this.modelRoot.length === 0) return;
    this.modelStatuses = ASRModels.all.map((model: ASRModel): VoiceInputModelStatus =>
      new VoiceInputModelStatus(model.id, ASRDownloads.status(this.modelRoot, model)));
  }

  private modelStatus(model: ASRModel): ASRDownloadState {
    for (const item of this.modelStatuses) {
      if (item.modelId === model.id) return item.state;
    }
    return ASRDownloads.status(this.modelRoot, model);
  }

  private modelSize(model: ASRModel): string {
    return `${(model.totalBytes() / 1000000).toFixed(1)} MB`;
  }

  private startModel(model: ASRModel): void {
    if (this.modelRoot.length > 0) ASRDownloads.start(this.modelRoot, model);
  }

  private cancelModel(model: ASRModel): void {
    if (this.modelRoot.length > 0) ASRDownloads.cancel(this.modelRoot, model);
  }

  private removeModel(model: ASRModel): void {
    if (this.modelRoot.length === 0) return;
    ASRDownloads.remove(this.modelRoot, model);
    if (this.engine !== 'alma' && this.modelsFor(this.engine).some((item: ASRModel): boolean => item.id === model.id)) {
      this.selectEngine('system');
    }
  }

  private confirmRemoveModel(model: ASRModel): void {
    this.getUIContext().showAlertDialog({
      title: this.title($r('app.string.voice_input_remove_confirm_title'), 'Remove the %s model?')
        .replace('%s', model.title),
      message: this.title($r('app.string.voice_input_remove_confirm_message'),
        'Frees %s. Voice input switches back to System until you download it again.')
        .replace('%s', this.modelSize(model)),
      autoCancel: true,
      primaryButton: { value: this.title($r('app.string.voice_input_cancel'), 'Cancel'), action: () => {} },
      secondaryButton: { value: this.title($r('app.string.voice_input_remove'), 'Remove'), action: () => { this.removeModel(model); } }
    });
  }

  private async testConnection(): Promise<void> {
    if (this.testing || !this.credentials().usable()) return;
    this.testing = true;
    this.testMessage = '';
    const resourceTyped = this.resourceId.trim().length > 0;
    const result: DoubaoTestResult = await DoubaoCredentials.test(this.credentials(), resourceTyped);
    this.testing = false;
    this.testSucceeded = result.accepted;
    if (result.accepted) {
      this.testMessage = this.title($r('app.string.voice_input_connected'), 'Connected (%s)')
        .replace('%s', result.resourceId);
      if (!resourceTyped && result.resourceId !== DoubaoCredentials.DEFAULT_RESOURCE) {
        this.resourceId = result.resourceId;
        this.saveCredentials();
      }
    } else {
      this.testMessage = result.message;
    }
  }

  @Builder
  private sectionHeader(text: string) {
    SettingsSectionHeader({ title: text, dark: this.dark })
  }

  @Builder
  private engineRow(engine: string) {
    Row({ space: 10 }) {
      Column({ space: 3 }) {
        Text(this.engineTitle(engine))
          .fontSize(SettingsStyle.text(Tokens.textBody))
          .fontColor(SettingsStyle.fg(this.dark))
        Text(this.engineDescription(engine))
          .fontSize(SettingsStyle.text(Tokens.textCaption))
          .fontColor(SettingsStyle.secondary(this.dark))
      }
      .layoutWeight(1)
      if (this.engine === engine) {
        Text('✓').fontSize(SettingsStyle.text(Tokens.textBody)).fontColor(SettingsStyle.accent(this.dark))
      }
    }
    .width('100%')
    .constraintSize({ minHeight: SettingsStyle.ROW_MIN_HEIGHT })
    .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 6, bottom: 6 })
    .onClick(() => { this.selectEngine(engine); })
  }

  @Builder
  private modelRows(model: ASRModel, state: ASRDownloadState) {
    if (state.status === 'missing') {
      ListItem() {
        Button(this.title($r('app.string.voice_input_download'), 'Download (%s)').replace('%s', this.modelSize(model)))
          .enabled(this.modelRoot.length > 0)
          .fontSize(SettingsStyle.text(Tokens.textBody))
          .fontColor(SettingsStyle.accent(this.dark))
          .backgroundColor(Color.Transparent)
          .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 8, bottom: 8 })
          .onClick(() => { this.startModel(model); })
      }
    } else if (state.status === 'downloading') {
      ListItem() {
        Column({ space: 8 }) {
          Row() {
            Text(this.title($r('app.string.voice_input_downloading'), 'Downloading…'))
              .fontSize(SettingsStyle.text(Tokens.textBody))
              .fontColor(SettingsStyle.fg(this.dark))
              .layoutWeight(1)
            Text(`${Math.round(state.progress * 100)}%`)
              .fontSize(SettingsStyle.text(Tokens.textBody))
              .fontColor(SettingsStyle.secondary(this.dark))
          }.width('100%')
          Progress({ value: Math.round(state.progress * 100), total: 100, type: ProgressType.Linear })
            .width('100%').height(3).color(SettingsStyle.accent(this.dark))
          Button(this.title($r('app.string.voice_input_cancel'), 'Cancel'))
            .fontSize(SettingsStyle.text(Tokens.textCaption))
            .fontColor(SettingsStyle.accent(this.dark))
            .backgroundColor(Color.Transparent)
            .onClick(() => { this.cancelModel(model); })
        }
        .width('100%')
        .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 8, bottom: 8 })
      }
    } else if (state.status === 'ready') {
      ListItem() {
        Row() {
          Text(this.title($r('app.string.voice_input_status'), 'Status'))
            .fontSize(SettingsStyle.text(Tokens.textBody))
            .fontColor(SettingsStyle.fg(this.dark))
            .layoutWeight(1)
          Text(this.title($r('app.string.voice_input_ready'), 'Ready'))
            .fontSize(SettingsStyle.text(Tokens.textBody))
            .fontColor(SettingsStyle.secondary(this.dark))
        }
        .width('100%')
        .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 8, bottom: 4 })
      }
      ListItem() {
        Button(this.title($r('app.string.voice_input_remove_model'), 'Remove Model'))
          .fontSize(SettingsStyle.text(Tokens.textBody))
          .fontColor(SettingsStyle.danger(this.dark))
          .backgroundColor(Color.Transparent)
          .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 6, bottom: 8 })
          .onClick(() => { this.confirmRemoveModel(model); })
      }
    } else {
      ListItem() {
        Text(state.error)
          .fontSize(SettingsStyle.text(Tokens.textCaption))
          .fontColor(SettingsStyle.danger(this.dark))
          .width('100%')
          .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 8, bottom: 4 })
      }
      ListItem() {
        Button(this.title($r('app.string.voice_input_try_again'), 'Try Again'))
          .fontSize(SettingsStyle.text(Tokens.textBody))
          .fontColor(SettingsStyle.accent(this.dark))
          .backgroundColor(Color.Transparent)
          .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 6, bottom: 8 })
          .onClick(() => { this.startModel(model); })
      }
    }
  }

  build() {
    Column() {
      SettingsPageHeader({
        title: this.title($r('app.string.voice_input_title'), 'Voice Input'),
        dark: this.dark,
        onBack: () => { this.onBack?.(); }
      })
      List() {
        ListItemGroup({ header: this.sectionHeader(this.header($r('app.string.voice_input_engine_section'), 'Dictation Engine')) }) {
          ForEach(this.engines(), (value: string) => {
            ListItem() { this.engineRow(value); }
          }, (value: string) => value)
        }
        .backgroundColor(SettingsStyle.cell(this.dark))
        .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark), startMargin: SettingsStyle.PAGE_PAD_X, endMargin: SettingsStyle.PAGE_PAD_X })

        ForEach(this.modelsFor(this.engine), (model: ASRModel) => {
          ListItemGroup({ header: this.sectionHeader(model.title) }) {
            this.modelRows(model, this.modelStatus(model))
          }
          .backgroundColor(SettingsStyle.cell(this.dark))
          .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark), startMargin: SettingsStyle.PAGE_PAD_X, endMargin: SettingsStyle.PAGE_PAD_X })
        }, (model: ASRModel) => model.id)
        if (this.modelsFor(this.engine).length > 0) {
          ListItem() {
            SettingsSectionFooter({
              text: this.title($r('app.string.voice_input_local_models_note'),
                'These models run entirely on this device; your voice never leaves it.'),
              dark: this.dark
            })
          }
        }

        if (this.engine === 'doubao') {
          ListItemGroup({ header: this.sectionHeader(this.header($r('app.string.voice_input_doubao_keys'), 'Volcengine Keys')) }) {
            ListItem() {
              TextInput({ text: this.apiKey, placeholder: this.title($r('app.string.voice_input_api_key'), 'API Key') })
                .width('100%').height(42).borderRadius(10)
                .backgroundColor(SettingsStyle.input(this.dark))
                .fontColor(SettingsStyle.fg(this.dark))
                .type(InputType.Password)
                .onChange((value: string) => { this.apiKey = value; this.saveCredentials(); })
            }.padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 6, bottom: 6 })
            ListItem() {
              TextInput({ text: this.appId, placeholder: this.title($r('app.string.voice_input_app_id'), 'App ID') })
                .width('100%').height(42).borderRadius(10)
                .backgroundColor(SettingsStyle.input(this.dark))
                .fontColor(SettingsStyle.fg(this.dark))
                .onChange((value: string) => { this.appId = value; this.saveCredentials(); })
            }.padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 6, bottom: 6 })
            ListItem() {
              TextInput({ text: this.accessToken, placeholder: this.title($r('app.string.voice_input_access_token'), 'Access Token') })
                .width('100%').height(42).borderRadius(10)
                .backgroundColor(SettingsStyle.input(this.dark))
                .fontColor(SettingsStyle.fg(this.dark))
                .type(InputType.Password)
                .onChange((value: string) => { this.accessToken = value; this.saveCredentials(); })
            }.padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 6, bottom: 6 })
            ListItem() {
              TextInput({ text: this.resourceId, placeholder: DoubaoCredentials.DEFAULT_RESOURCE })
                .width('100%').height(42).borderRadius(10)
                .backgroundColor(SettingsStyle.input(this.dark))
                .fontColor(SettingsStyle.fg(this.dark))
                .onChange((value: string) => { this.resourceId = value; this.saveCredentials(); })
            }.padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 6, bottom: 6 })
          }
          .backgroundColor(SettingsStyle.cell(this.dark))
          .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark), startMargin: SettingsStyle.PAGE_PAD_X, endMargin: SettingsStyle.PAGE_PAD_X })
          ListItem() {
            SettingsSectionFooter({
              text: this.title($r('app.string.voice_input_doubao_keys_note'),
                'The current Doubao Speech console gives one API Key; legacy accounts use App ID and Access Token. Keys stay encrypted on this device, and audio goes to Volcengine while you dictate. Leave Resource ID blank to try known products.'),
              dark: this.dark
            })
          }
          ListItemGroup() {
            ListItem() {
              Button(this.testing
                ? this.title($r('app.string.voice_input_testing'), 'Testing…')
                : this.title($r('app.string.voice_input_test_connection'), 'Test Connection'))
                .enabled(!this.testing && this.credentials().usable())
                .fontSize(SettingsStyle.text(Tokens.textBody))
                .fontColor(SettingsStyle.primaryFg(this.dark))
                .backgroundColor(SettingsStyle.primaryBg(this.dark))
                .borderRadius(10)
                .height(42)
                .width('100%')
                .onClick(() => { this.testConnection(); })
            }.padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 8, bottom: 8 })
            if (this.testMessage.length > 0) {
              ListItem() {
                Text(this.testMessage)
                  .fontSize(SettingsStyle.text(Tokens.textCaption))
                  .fontColor(this.testSucceeded ? SettingsStyle.secondary(this.dark) : SettingsStyle.danger(this.dark))
                  .width('100%')
                  .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 2, bottom: 10 })
              }
            }
          }
          .backgroundColor(SettingsStyle.cell(this.dark))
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
}
