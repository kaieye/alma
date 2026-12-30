import { i18n } from '@kit.LocalizationKit';
import { resourceText } from '../../design/SafeText';
import { AlmaApi, ChatMessageDto, ContextUsage, MessageAttachment, ModelInfo, ThreadSummary, ThreadWithMessages, UploadedImage } from '../../core/networking/AlmaApi';
import { ThreadEvent, ThreadSocket } from '../../core/networking/ThreadSocket';
import { ThreadLedger } from '../../core/ledger/ThreadLedger';
import { VoiceNoteHost } from '../../platform/VoiceNoteMedia';
import { SideAgent, SideChat, SideChatCreated, SideChatMemory, SideChatRemembered, SideChatRow, SideChatTranscriptMessage, SideContext, SideContextApi, SideContextResponse, SideRecord, SideTurn } from '../../core/chat/SideChat';
import { SideChatLaunch } from '../../core/chat/SideChatLaunch';
import { ReplyTo } from '../../core/chat/MessageReply';
import { ChatView } from './ChatView';
import { Palette, Tokens } from '../../design/Tokens';
import { IconButton } from '../../design/Controls';

/** Explicit adapter for ArkTS, which does not use structural typing. */
class SideContextRequest implements SideContextApi {
  private readonly api: AlmaApi;

  constructor(api: AlmaApi) {
    this.api = api;
  }

  async requestResponse(method: string, path: string, jsonBody?: string): Promise<SideContextResponse> {
    const raw = await this.api.requestResponse(method, path, jsonBody);
    const response = new SideContextResponse();
    response.status = raw.status;
    response.text = raw.text;
    return response;
  }
}

/** The iOS/Android SideChatPage port, hosted above the parent chat by AppShell. */
@Component
export struct SideChatPage {
  @Prop launch: SideChatLaunch = new SideChatLaunch(new ThreadSummary());
  @Prop api: AlmaApi | undefined = undefined;
  @Prop socket: ThreadSocket | undefined = undefined;
  @Prop ledger: ThreadLedger | undefined = undefined;
  @Prop models: ModelInfo[] = [];
  @Prop themeMode: string = 'system';
  @Prop onDeleteMessage: ((id: string) => Promise<boolean>) | undefined = undefined;
  @Prop onLoadUsage: ((id: string, model: string) => Promise<ContextUsage | undefined>) | undefined = undefined;
  @Prop onUploadImage: ((data: Uint8Array, mediaType: string) => Promise<UploadedImage | undefined>) | undefined = undefined;
  @Prop onLoadImage: ((src: string) => Promise<Uint8Array | undefined>) | undefined = undefined;
  @Prop voiceHost: VoiceNoteHost | undefined = undefined;
  @Prop onClose: (() => void) | undefined = undefined;
  /** The parent composer receives a snippet reference; Agent Chat receives a quoted transcript. */
  @Prop onBringBack: ((text: string, lastMessageId: string | undefined) => void) | undefined = undefined;

  @State private thread: ThreadSummary | undefined = undefined;
  @State private side: SideChat = new SideChat(new SideRecord(''));
  @State private sideDraftId: string = '';
  @State private rows: SideChatRow[] = [];
  @State private messages: ChatMessageDto[] = [];
  @State private initialQuestion: string = '';
  @State private initialReply: ReplyTo | undefined = undefined;
  @State private busy: boolean = false;
  @State private isGenerating: boolean = false;
  @State private error: string = '';
  private zh: boolean = false;
  private revision: number = 0;
  private openingMemory: SideChatRemembered | undefined = undefined;
  private loadingThreadId: string = '';
  private loadingGeneration: boolean | undefined = undefined;
  private socketUnsubscribe: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    this.zh = i18n.System.getSystemLanguage().toLowerCase().startsWith('zh');
    this.side = new SideChat(new SideRecord(this.parentId()), this.launch.agent);
    this.initialQuestion = this.launch.question ?? '';
    this.initialReply = this.launch.reply;
    const key = this.memoryKey();
    const asks = this.launch.question !== undefined && this.launch.question.length > 0;
    this.openingMemory = asks ? SideChatMemory.newDraft(key, this.side) : SideChatMemory.get(key);
    if (this.openingMemory === undefined) {
      this.openingMemory = SideChatMemory.newDraft(key, this.side);
    }
    this.side = this.openingMemory.side;
    this.sideDraftId = this.openingMemory.draftId;
    this.socketUnsubscribe = this.socket?.onEvent((event: ThreadEvent) => {
      if (event.type !== 'thread_generating') return;
      const id = event.threadId();
      const generating = event.isGenerating();
      if (id === undefined || generating === undefined) return;
      if (id === this.thread?.id) this.isGenerating = generating;
      if (id === this.loadingThreadId) this.loadingGeneration = generating;
    });
    this.loadRows();
  }

  aboutToDisappear(): void {
    this.socketUnsubscribe?.();
    this.socketUnsubscribe = undefined;
  }

  private txt(resource: Resource, fallback: string): string {
    return resourceText(this.getUIContext().getHostContext()?.resourceManager, resource, fallback);
  }

  private loadRows(): void {
    const api = this.api;
    if (api === undefined) return;
    const current = ++this.revision;
    api.sideChats(this.parentId()).then((rows: SideChatRow[] | undefined) => {
      if (current !== this.revision) return;
      if (rows === undefined) {
        this.openRememberedThread();
        return;
      }
      this.rows = rows;
      this.openRememberedThread();
    }).catch(() => {
      // Older Alma versions may lack the list route. The remembered thread is
      // still readable directly; a new side chat remains available either way.
      if (current === this.revision) this.openRememberedThread();
    });
  }

  private openRememberedThread(): void {
    const remembered = this.openingMemory;
    if ((this.launch.question !== undefined && this.launch.question.length > 0) || this.thread !== undefined ||
      remembered === undefined || remembered.threadId.length === 0) return;
    const row = this.rows.find((candidate: SideChatRow) => candidate.id === remembered.threadId);
    if (row !== undefined) {
      this.selectThread(row.id, row.side, true);
    } else {
      this.selectThread(remembered.threadId, remembered.side, true);
    }
  }

  private loadThread(id: string): Promise<ThreadWithMessages | undefined> {
    const api = this.api;
    return api === undefined ? Promise.resolve(undefined) : api.thread(id);
  }

  private parentId(): string {
    return this.launch.agent?.parent() ?? this.launch.parent.id;
  }

  private memoryKey(): string {
    return `${this.launch.draftHostId}::${this.parentId()}`;
  }

  private selectRow(row: SideChatRow): void {
    this.selectThread(row.id, row.side);
  }

  private selectThread(id: string, side: SideChat, preserveInitialReply: boolean = false): void {
    const api = this.api;
    if (api === undefined || this.busy) return;
    this.busy = true;
    const revision = ++this.revision;
    this.loadingThreadId = id;
    this.loadingGeneration = undefined;
    api.thread(id).then((loaded: ThreadWithMessages | undefined) => {
      if (revision !== this.revision) return;
      this.busy = false;
      const loadingGeneration = this.loadingThreadId === id ? this.loadingGeneration : undefined;
      this.loadingThreadId = '';
      this.loadingGeneration = undefined;
      if (loaded?.thread === undefined) {
        this.error = this.txt($r('app.string.chat_side_chat_open_failed'), this.zh ? '无法打开旁聊。' : 'Could not open the side chat.');
        return;
      }
      this.thread = loaded.thread;
      this.isGenerating = loadingGeneration ?? loaded.thread.isGenerating;
      this.side = side;
      this.sideDraftId = '';
      SideChatMemory.rememberThread(this.memoryKey(), id, side);
      if (!preserveInitialReply) {
        this.initialQuestion = '';
        this.initialReply = undefined;
      }
      this.messages = loaded.messages;
      this.error = '';
    }).catch(() => {
      if (revision === this.revision) {
        this.busy = false;
        this.loadingThreadId = '';
        this.loadingGeneration = undefined;
        this.error = this.txt($r('app.string.chat_side_chat_open_failed'), this.zh ? '无法打开旁聊。' : 'Could not open the side chat.');
      }
    });
  }

  private newSideChat(): void {
    this.revision++;
    this.loadingThreadId = '';
    this.loadingGeneration = undefined;
    const side = new SideChat(new SideRecord(this.parentId()), this.launch.agent);
    const draft = SideChatMemory.newDraft(this.memoryKey(), side);
    this.sideDraftId = draft.draftId;
    this.thread = undefined;
    this.isGenerating = false;
    this.side = side;
    this.initialQuestion = '';
    this.initialReply = undefined;
    this.messages = [];
    this.error = '';
  }

  private async createSideThread(question: string): Promise<ThreadSummary | undefined> {
    const api = this.api;
    if (api === undefined || this.busy) return undefined;
    this.busy = true;
    this.error = '';
    const title = SideChat.displayName(question) || this.txt($r('app.string.chat_side_chat'), this.zh ? '旁聊' : 'Side Chat');
    let created: SideChatCreated | undefined = undefined;
    const agent = this.side.agent;
    try {
      if (agent !== undefined) {
        const workspace = !agent.away && agent.cwd.length > 0 ? await api.resolveWorkspacePath(agent.cwd) : undefined;
        created = await api.createSideChat(agent, title, this.launch.parent.model, this.side.record.run, workspace?.id);
      } else if (this.launch.lastMessageId !== undefined && this.launch.lastMessageId.length > 0) {
        created = await api.branchSideChat(this.parentId(), this.launch.lastMessageId, title, this.side.record.run);
      } else {
        const thread = await api.createThread(title, this.launch.parent.model, this.launch.parent.workspaceId);
        if (thread !== undefined) {
          const record = new SideRecord(this.parentId(), 0, this.side.record.run);
          if (await api.saveSide(thread.id, record)) created = new SideChatCreated(thread, new SideChat(record), 0);
          else await api.deleteThread(thread.id);
        }
      }
    } catch (e) {
      this.error = e instanceof Error ? e.message : this.txt($r('app.string.chat_side_chat_create_failed'), this.zh ? '无法创建旁聊。' : 'Could not create the side chat.');
    }
    this.busy = false;
    if (created === undefined) {
      if (this.error.length === 0) this.error = this.txt($r('app.string.chat_side_chat_create_retry'), this.zh ? '无法创建旁聊。请重试。' : 'Could not create the side chat. Try again.');
      return undefined;
    }
    const thread = ThreadSummary.from(created.thread as Record<string, Object>);
    if (thread === undefined || thread.id.length === 0) {
      this.error = this.txt($r('app.string.chat_side_chat_unreadable'), this.zh ? '电脑返回的旁聊信息无法读取。' : 'The host returned an unreadable side chat.');
      return undefined;
    }
    const record = new SideRecord(this.parentId(), created.base, this.side.record.run);
    this.side = new SideChat(record, agent);
    this.thread = thread;
    this.sideDraftId = '';
    SideChatMemory.rememberThread(this.memoryKey(), thread.id, this.side);
    this.isGenerating = thread.isGenerating;
    this.rows = [new SideChatRow(thread.id, thread.title, thread.model, this.side, thread.isGenerating, thread.updatedAt)]
      .concat(this.rows.filter((row: SideChatRow) => row.id !== thread.id));
    return thread;
  }

  private prepareTurn(side: SideChat): Promise<SideTurn> {
    const agent = side.agent;
    const api = this.api;
    if (agent === undefined) return Promise.resolve(side.turn());
    if (api === undefined) return Promise.resolve(side.turn(SideChat.unread(agent, undefined)));
    return SideContext.read(new SideContextRequest(api), agent.pane, !agent.away).then((context: string | undefined) =>
      side.turn(context ?? SideChat.unread(agent, undefined)));
  }

  private changeCommandPermission(allowed: boolean): void {
    const before = this.side;
    if (before.agent?.away === true || before.record.run === allowed || this.busy) return;
    const next = new SideChat(new SideRecord(before.record.parent, before.record.base, allowed), before.agent);
    this.side = next;
    const thread = this.thread;
    const api = this.api;
    if (thread === undefined || api === undefined) {
      this.rememberCurrent();
      return;
    }
    SideChatMemory.rememberThread(this.memoryKey(), thread.id, next);
    this.busy = true;
    api.saveSide(thread.id, next.record).then((saved: boolean) => {
      this.busy = false;
      if (!saved) {
        this.side = before;
        SideChatMemory.rememberThread(this.memoryKey(), thread.id, before);
        this.error = this.txt($r('app.string.chat_side_chat_permission_failed'), this.zh ? '无法保存命令权限。' : 'Could not save the command permission.');
      } else {
        this.error = '';
      }
    }).catch(() => {
      this.busy = false;
      this.side = before;
      SideChatMemory.rememberThread(this.memoryKey(), thread.id, before);
      this.error = this.txt($r('app.string.chat_side_chat_permission_failed'), this.zh ? '无法保存命令权限。' : 'Could not save the command permission.');
    });
  }

  private rememberCurrent(): void {
    const key = this.memoryKey();
    if (this.thread !== undefined) {
      SideChatMemory.rememberThread(key, this.thread.id, this.side);
    } else {
      SideChatMemory.rememberDraft(key, this.sideDraftId, this.side);
    }
  }

  private async bringBack(): Promise<void> {
    const thread = this.thread;
    const api = this.api;
    const bring = this.onBringBack;
    if (thread === undefined || api === undefined || bring === undefined || this.busy) return;
    this.busy = true;
    try {
      const loaded = await api.thread(thread.id);
      if (loaded === undefined) {
        this.error = this.txt($r('app.string.chat_side_chat_load_failed'), this.zh ? '无法读取完整旁聊记录。' : 'Could not load the full side chat.');
        return;
      }
      const messages = this.sideMessages(loaded);
      const said = SideChat.transcript(messages.map((message: ChatMessageDto) =>
        new SideChatTranscriptMessage(message.id, message.role, message.optimisticId, message.isCompactionSummary, message.text)));
      if (said.text.length === 0) return;
      if (this.launch.agent !== undefined) {
        bring(SideChat.backed(said.text), said.lastId);
      } else {
        const first = SideChat.cut(SideChat.displayName(said.question), 40);
        const sideChatLabel = this.txt($r('app.string.chat_side_chat'), this.zh ? '旁聊' : 'Side Chat');
        const label = first.length === 0 ? sideChatLabel : `${sideChatLabel}: ${first}`;
        const uri = await api.createSnippet(thread.id, said.lastId, said.text, label);
        if (uri === undefined || uri.length === 0) {
          this.error = this.txt($r('app.string.chat_side_chat_create_failed'), this.zh ? '无法创建旁聊。' : 'Could not create the side chat.');
          return;
        }
        bring(`@[${SideChat.sanitizeReferenceLabel(label)}](${uri}) `, said.lastId);
      }
      this.onClose?.();
    } catch (e) {
      this.error = e instanceof Error ? e.message : this.txt($r('app.string.chat_side_chat_load_failed'), this.zh ? '无法读取完整旁聊记录。' : 'Could not load the full side chat.');
    } finally {
      this.busy = false;
    }
  }

  /** The first `side.base` messages are the parent's branch copies. */
  private sideMessages(loaded: ThreadWithMessages): ChatMessageDto[] {
    const base = this.side.record.base;
    if (base <= 0) return loaded.messages;
    if (loaded.activePath.length > 0) {
      const copied = new Set<string>(loaded.activePath.slice(0, base));
      return loaded.messages.filter((message: ChatMessageDto) => !copied.has(message.id));
    }
    return loaded.messages.slice(this.side.copies(0, loaded.messages.length));
  }

  private confirmDelete(): void {
    const thread = this.thread;
    if (thread === undefined || this.busy) return;
    this.getUIContext().showAlertDialog({
      title: this.zh ? '删除旁聊？' : 'Delete side chat?',
      message: '',
      autoCancel: true,
      primaryButton: { value: $r('app.string.boards_cancel'), action: () => {} },
      secondaryButton: { value: this.zh ? '删除' : 'Delete', action: () => { this.deleteCurrentSideChat(thread.id); } }
    });
  }

  private async deleteCurrentSideChat(id: string): Promise<void> {
    const api = this.api;
    if (api === undefined || this.busy || this.thread?.id !== id) return;
    this.busy = true;
    this.error = '';
    try {
      const deleted = await api.deleteThread(id);
      if (!deleted) {
        this.error = this.zh ? '无法删除旁聊。' : 'Could not delete the side chat.';
        return;
      }
      this.rows = this.rows.filter((row: SideChatRow) => row.id !== id);
      SideChatMemory.forget(this.memoryKey());
      this.newSideChat();
    } catch (e) {
      this.error = e instanceof Error ? e.message : (this.zh ? '无法删除旁聊。' : 'Could not delete the side chat.');
    } finally {
      this.busy = false;
    }
  }

  build() {
    Column() {
      Row({ space: Tokens.spaceSm }) {
        IconButton({
          icon: $r('sys.symbol.xmark'),
          iconSize: 18,
          diameter: 36,
          immersive: true,
          tint: this.dark() ? Palette.foregroundDark : Palette.foreground,
          dark: this.dark(),
          label: this.txt($r('app.string.chat_close_side_chat'), this.zh ? '关闭旁聊' : 'Close Side Chat'),
          onTap: () => { this.onClose?.(); }
        })
        Text(this.thread?.title ?? this.txt($r('app.string.chat_side_chat'), this.zh ? '旁聊' : 'Side Chat'))
          .fontSize(Tokens.textHeadline)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.dark() ? Palette.foregroundDark : Palette.foreground)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (this.thread !== undefined || this.rows.some((row: SideChatRow) => row.id !== this.thread?.id)) {
          Button(this.txt($r('app.string.chat_side_chats'), this.zh ? '旁聊记录' : 'Side Chats'))
            .height(36)
            .fontSize(Tokens.textCaption)
            .fontColor(this.dark() ? Palette.foregroundDark : Palette.foreground)
            .backgroundColor(this.dark() ? '#2d2d33' : '#e9e9ee')
            .onClick(() => { this.showHistory(); })
        }
        Button(this.txt($r('app.string.chat_new_side_chat'), this.zh ? '新旁聊' : 'New Side Chat'))
          .height(36)
          .fontSize(Tokens.textCaption)
          .fontColor(this.dark() ? Palette.foregroundDark : Palette.foreground)
          .backgroundColor(this.dark() ? '#2d2d33' : '#e9e9ee')
          .onClick(() => { this.newSideChat(); })
      }
      .width('100%')
      .padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })

      if (this.side.agent?.away !== true) {
        Row({ space: Tokens.spaceSm }) {
          Text(this.txt($r('app.string.chat_allow_commands'), this.zh ? '允许执行命令' : 'Can run commands'))
            .fontSize(Tokens.textCaption)
            .fontColor(this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground)
            .layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.side.record.run })
            .enabled(!this.busy)
            .onChange((allowed: boolean) => { this.changeCommandPermission(allowed); })
        }
        .width('100%')
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceXs })
      }
      if (this.error.length > 0) {
        Text(this.error)
          .fontSize(Tokens.textCaption)
          .fontColor(this.dark() ? Palette.destructiveDark : Palette.destructive)
          .width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceXs })
      }
      ChatView({
        thread: this.thread,
        sideChat: this.side,
        initialSend: this.initialQuestion,
        initialReply: this.initialReply,
        hideHeader: true,
        themeMode: this.themeMode,
        api: (id: string) => this.loadThread(id),
        onDeleteMessage: this.onDeleteMessage,
        socket: this.socket,
        ledger: this.ledger,
        models: this.models,
        onLoadUsage: this.onLoadUsage,
        onUploadImage: this.onUploadImage,
        onLoadImage: this.onLoadImage,
        voiceHost: this.voiceHost,
        onCreateSideThread: (question: string) => this.createSideThread(question),
        sideDraftId: this.sideDraftId,
        draftHostId: this.launch.draftHostId,
        onPrepareSideTurn: (side: SideChat) => this.prepareTurn(side),
        onMessagesChanged: (messages: ChatMessageDto[]) => { this.messages = messages; },
        onBack: () => { this.onClose?.(); }
      })
        .layoutWeight(1)
        .width('100%')
      if (!this.isGenerating && this.messages.some((message: ChatMessageDto) => message.role === 'assistant' && message.text.trim().length > 0)) {
        Button(this.txt($r('app.string.chat_bring_back'), this.zh ? '带回' : 'Bring Back'))
          .height(40)
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
          .margin({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
          .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
          .enabled(!this.busy)
          .onClick(() => { this.bringBack(); })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  private showHistory(): void {
    const sheets: SheetInfo[] = [];
    for (const row of this.rows.filter((candidate: SideChatRow) => candidate.id !== this.thread?.id).slice(0, 12)) {
      sheets.push({
        title: row.title.length > 0 ? row.title : this.txt($r('app.string.chat_side_chat'), this.zh ? '旁聊' : 'Side Chat'),
        action: () => { this.selectRow(row); }
      });
    }
    if (this.thread !== undefined) {
      sheets.push({
        title: this.zh ? '删除旁聊' : 'Delete Side Chat',
        action: () => { this.confirmDelete(); }
      });
    }
    this.getUIContext().showActionSheet({
      title: this.txt($r('app.string.chat_side_chats'), this.zh ? '旁聊记录' : 'Side Chats'),
      message: '',
      autoCancel: true,
      confirm: { value: this.zh ? '取消' : 'Cancel', action: () => {} },
      sheets: sheets
    });
  }

  private dark(): boolean {
    return this.themeMode === 'dark';
  }
}
