import { pasteboard } from '@kit.BasicServicesKit';
import { ChatMessageDto, ThreadSummary, ThreadWithMessages, ModelInfo, MessageAttachment, ContextUsage } from '../../core/networking/AlmaApi';
import { ThreadSocket, ThreadEvent } from '../../core/networking/ThreadSocket';
import { ThreadLedger } from '../../core/ledger/ThreadLedger';
import { ChatMessage, ChatMessageMetadata } from '../../core/ledger/ChatModels';
import { Palette, Tokens } from '../../design/Tokens';
import { SettingsStore } from '../settings/SettingsStore';
import { Logger } from '../../platform/Logger';
import { MarkdownSplitter, MarkdownBlock, BlockKind } from '../../core/markdown/MarkdownSplitter';
import { InlineMarkdown, InlineSpan, InlineStyle } from '../../core/markdown/InlineMarkdown';
import { TableParser, MarkdownTable, TableAlign } from '../../core/markdown/TableParser';

/**
 * One conversation: the messages, a composer, and the send path.
 *
 * Behaviour reference: `ios-native/Alma/Chat/ChatView.swift` and
 * `android-native/.../chat/ChatView.kt`. The ledger does the merging; this view
 * only renders what the ledger holds and asks it to fold in what arrives.
 *
 * Sending follows the protocol both clients use: insert an optimistic bubble
 * keyed by `optimistic-<ms>`, send `generate_response` over `/ws/threads`, and
 * let the ledger merge the server's row into the bubble by its `optimisticId`
 * (postmortem/364 — the bubble must not float in twice).
 */
@Component
export struct ChatView {
  /** Mirrored from SettingsStore by the shell so a theme change repaints this screen. */
  themeMode: string = 'system';
  /** The thread being shown; a change reloads the messages. */
  @Prop @Watch('onThreadChanged') thread: ThreadSummary | undefined = undefined;
  /** Provided by the shell: the API, the socket, and the ledger. */
  api: ((id: string) => Promise<ThreadWithMessages | undefined>) | undefined = undefined;
  /** Deletes one message on the host (supplied by the shell's API client). */
  onDeleteMessage: ((id: string) => Promise<boolean>) | undefined = undefined;
  /** Branches a new conversation at a message. */
  onBranchThread: ((threadId: string, messageId: string) => void) | undefined = undefined;
  /** Adds or removes one emoji reaction on a message. */
  onReact: ((messageId: string, emoji: string, add: boolean) => void) | undefined = undefined;
  socket: ThreadSocket | undefined = undefined;
  ledger: ThreadLedger | undefined = undefined;
  /** The models the host offers, for the composer's picker. */
  models: ModelInfo[] = [];
  /** Loads the context-window usage for this thread; the shell supplies it. */
  onLoadUsage: ((id: string, model: string) => Promise<ContextUsage | undefined>) | undefined = undefined;
  onBack: (() => void) | undefined = undefined;

  @State private messages: ChatMessageDto[] = [];
  @State private draft: string = '';
  @State private loading: boolean = true;
  @State private sending: boolean = false;
  @State private error: string = '';
  @State private generating: boolean = false;
  /** The model this chat sends with; empty means the host's default. */
  @State private model: string = '';
  /** How full the context is, when the host reports it. */
  @State private usage: ContextUsage | undefined = undefined;

  /** Unsubscribes from the thread socket when the view goes away. */
  private unsubscribe: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    this.load();
    // Subscribed once per mount and dropped on unmount: without the drop,
    // every re-entry into the chat adds another listener and each event is
    // handled twice (a streamed delta would append twice).
    this.unsubscribe = this.socket?.onEvent((event: ThreadEvent) => {
      this.onEvent(event);
    });
  }

  aboutToDisappear(): void {
    this.unsubscribe?.();
    this.unsubscribe = undefined;
  }

  /** A different thread was opened in the same view: load it. */
  onThreadChanged(): void {
    this.messages = [];
    this.error = '';
    this.model = '';
    this.generating = false;
    this.load();
  }

  build() {
    Column() {
      this.header()
      if (this.loading) {
        Column() {
          LoadingProgress()
            .width(28)
            .height(28)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        this.messageList()
      }
      this.composer()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private header() {
    Row({ space: 8 }) {
      Button('‹')
        .fontSize(22)
        .width(36)
        .height(36)
        .borderRadius(18)
        .fontColor(this.fg())
        .backgroundColor(Color.Transparent)
        .onClick(() => {
          this.onBack?.();
        })
      Text(this.thread?.title !== undefined && this.thread.title.length > 0 ? this.thread.title : 'Untitled')
        .fontSize(this.fs(Tokens.textBody))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.fg())
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      if (this.models.length > 0) {
        // The model picker: what the composer sends with.
        Button(this.model.length > 0 ? this.model : 'Model')
          .fontSize(this.fs(Tokens.textCaption))
          .height(28)
          .borderRadius(8)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.chooseModel();
          })
      }
      if (this.generating) {
        LoadingProgress()
          .width(16)
          .height(16)
      }
    }
    .width('100%')
    .padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
  }

  @Builder
  private messageList() {
    List() {
      ForEach(this.messages, (message: ChatMessageDto) => {
        ListItem() {
          Column({ space: 4 }) {
            Text(message.role === 'user' ? 'You' : 'Alma')
              .fontSize(this.fs(Tokens.textCaption))
              .fontColor(this.secondary())
            this.messageBody(message)
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
          .gesture(LongPressGesture().onAction(() => {
            this.messageActions(message);
          }))
        }
      }, (message: ChatMessageDto) => message.id)
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private composer() {
    Column({ space: 6 }) {
      if (this.error.length > 0) {
        Text(this.error)
          .fontSize(this.fs(Tokens.textCaption))
          .fontColor(this.danger())
          .width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      }
      Row({ space: 8 }) {
        if (this.usage !== undefined) {
          // The context gauge: "48K · 12%", as the composer's ring shows it.
          Text(`${ContextUsage.brief(this.usage.totalTokens)} · ${this.usage.shown()}%`)
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor(this.secondary())
            .padding({ left: Tokens.spaceMd })
        }
        TextInput({ placeholder: 'Message Alma…', text: this.draft })
          .layoutWeight(1)
          .height(40)
          .borderRadius(10)
          .backgroundColor(this.inputColor())
          .fontColor(this.fg())
          .placeholderColor(this.secondary())
          .onChange((value: string) => {
            this.draft = value;
          })
        Button('↻')
          .fontSize(this.fs(Tokens.textBody))
          .width(40)
          .height(40)
          .borderRadius(10)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .enabled(!this.generating)
          .onClick(() => {
            this.regenerate();
          })
        Button('Send')
          .fontSize(this.fs(Tokens.textBody))
          .height(40)
          .borderRadius(10)
          .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
          .enabled(!this.sending && this.draft.trim().length > 0)
          .onClick(() => {
            this.send();
          })
      }
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceMd })
    }
    .width('100%')
  }

  /** Long press: the message's actions (Copy, Delete). */
  private messageActions(message: ChatMessageDto): void {
    this.getUIContext().showActionSheet({
      title: message.role === 'user' ? 'Your message' : 'Alma\'s reply',
      message: 'Choose an action',
      autoCancel: true,
      confirm: {
        value: 'Cancel',
        action: () => {
        }
      },
      sheets: [
        {
          title: 'Copy',
          action: () => {
            this.copyMessage(message);
          }
        },
        {
          title: '👍',
          action: () => {
            this.onReact?.(message.id, '👍', true);
          }
        },
        {
          title: '❤️',
          action: () => {
            this.onReact?.(message.id, '❤️', true);
          }
        },
        {
          title: '😂',
          action: () => {
            this.onReact?.(message.id, '😂', true);
          }
        },
        {
          title: 'Branch from here',
          action: () => {
            const threadId = this.thread?.id;
            if (threadId !== undefined) {
              this.onBranchThread?.(threadId, message.id);
            }
          }
        },
        {
          title: 'Delete',
          action: () => {
            this.deleteMessage(message);
          }
        }
      ]
    });
  }

  /** Deletes one message through the host. */
  private deleteMessage(message: ChatMessageDto): void {
    const del = this.onDeleteMessage;
    if (del === undefined) {
      return;
    }
    del(message.id)
      .then((ok: boolean) => {
        if (!ok) {
          return;
        }
        this.messages = this.messages.filter((m: ChatMessageDto) => m.id !== message.id);
      })
      .catch(() => {
        Logger.warn('could not delete the message');
      });
  }

  /** Long press: copy the message's text to the system clipboard. */
  private copyMessage(message: ChatMessageDto): void {
    if (message.text.length === 0) {
      return;
    }
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, message.text);
    pasteboard.getSystemPasteboard().setData(data)
      .then(() => {
        this.error = '';
      })
      .catch(() => {
        Logger.warn('could not copy the message');
      });
  }

  /** Retries the last turn: `generate_response` with `regenerate: true`. */
  private regenerate(): void {
    const id = this.thread?.id;
    if (id === undefined || this.generating) {
      return;
    }
    const model = this.model.length > 0 ? this.model : this.thread?.model;
    const sent = this.socket?.regenerate(id, model) ?? false;
    if (!sent) {
      this.error = 'Not connected to your computer — could not regenerate.';
      return;
    }
    this.error = '';
    this.generating = true;
  }

  /** Reloads the context-window usage for the open thread. */
  private loadUsage(): void {
    const id = this.thread?.id;
    const load = this.onLoadUsage;
    if (id === undefined || load === undefined) {
      return;
    }
    const model = this.model.length > 0 ? this.model : (this.thread?.model ?? '');
    load(id, model)
      .then((usage: ContextUsage | undefined) => {
        this.usage = usage;
      })
      .catch(() => {
      });
  }

  private load(): void {
    const id = this.thread?.id;
    if (id === undefined || this.api === undefined) {
      this.loading = false;
      return;
    }
    this.loading = true;
    this.api(id)
      .then((result: ThreadWithMessages | undefined) => {
        this.loading = false;
        if (result === undefined) {
          this.error = 'Could not load the conversation.';
          return;
        }
        // Order by the server's active path when it sent one: the path is
        // what the desktop's ledger sorts by (`orderedByPath`), and a list
        // without it can drift from the desktop's row order.
        const ledger = this.ledger;
        if (ledger !== undefined && result.activePath.length > 0) {
          const sorted = ThreadLedger.orderedByPath(this.toLedgerMessages(result.messages), result.activePath);
          const byId = new Map<string, ChatMessageDto>();
          for (const dto of result.messages) {
            byId.set(dto.id, dto);
          }
          const ordered: ChatMessageDto[] = [];
          for (const m of sorted) {
            const dto = byId.get(m.id);
            if (dto !== undefined) {
              ordered.push(dto);
            }
          }
          this.messages = ordered;
        } else {
          this.messages = result.messages;
        }
        this.generating = result.thread?.isGenerating ?? false;
        if (result.thread?.model !== undefined && result.thread.model.length > 0) {
          this.model = result.thread.model;
        }
        this.loadUsage();
      })
      .catch((e: Error) => {
        this.loading = false;
        this.error = e.message;
      });
  }

  /** The model picker sheet. */
  private chooseModel(): void {
    const sheets: SheetInfo[] = [];
    sheets.push({
      title: 'Default',
      action: () => {
        this.model = '';
      }
    });
    for (const m of this.models) {
      sheets.push({
        title: m.name,
        action: () => {
          this.model = m.id;
        }
      });
    }
    this.getUIContext().showActionSheet({
      title: 'Model',
      message: 'Choose a model for this chat',
      autoCancel: true,
      confirm: {
        value: 'Cancel',
        action: () => {
        }
      },
      sheets: sheets
    });
  }

  private send(): void {
    const text = this.draft.trim();
    const id = this.thread?.id;
    if (text.length === 0 || id === undefined || this.sending) {
      return;
    }
    this.draft = '';
    this.error = '';
    this.sending = true;

    // The optimistic bubble, keyed by the send so the server's row can claim it.
    const optimisticId = `optimistic-${Date.now()}`;
    const optimistic = new ChatMessageDto();
    optimistic.id = optimisticId;
    optimistic.threadId = id;
    optimistic.role = 'user';
    optimistic.text = text;
    this.messages = this.messages.concat([optimistic]);
    const ledger = this.ledger;
    if (ledger !== undefined) {
      ledger.markLiveWrite(optimisticId);
    }

    const model = this.model.length > 0 ? this.model : this.thread?.model;
    const sent = this.socket?.sendMessage(id, text, optimisticId, model) ?? false;
    this.sending = false;
    if (!sent) {
      this.error = 'Not connected to your computer — the message was not sent.';
      // Put the words back so the reader does not lose them, and take the
      // optimistic bubble back out: it never left the phone.
      this.draft = text;
      this.messages = this.messages.filter((m: ChatMessageDto) => m.id !== optimisticId);
      return;
    }
    this.generating = true;
  }

  private onEvent(event: ThreadEvent): void {
    const id = this.thread?.id;
    if (id === undefined) {
      return;
    }
    const eventThread = event.threadId();
    if (eventThread !== undefined && eventThread !== id) {
      return;
    }
    if (event.type === 'thread_generating') {
      const on = event.isGenerating();
      if (on !== undefined) {
        this.generating = on;
      }
      return;
    }
    if (event.type === 'message_added' || event.type === 'message_updated' || event.type === 'message_streaming') {
      this.upsertFromEvent(event);
      return;
    }
    if (event.type === 'message_delta') {
      this.applyDelta(event);
      return;
    }
    if (event.type === 'generation_completed' || event.type === 'generation_error') {
      // The turn ended: stop the spinner. A `generation_error` also shows its
      // message, as the other clients do.
      this.generating = false;
      if (event.type === 'generation_error') {
        const message = event.raw['error'];
        this.error = typeof message === 'string' ? message as string : 'The turn failed.';
      }
      return;
    }
    if (event.type === 'message_deleted' || event.type === 'message_rollback') {
      const messageId = event.messageId();
      if (messageId !== undefined) {
        this.messages = this.messages.filter((m: ChatMessageDto) => m.id !== messageId);
      }
      return;
    }
  }

  /**
   * Fold a message_added/updated/streaming event into the list through the
   * ledger, so the optimistic bubble is claimed by `optimisticId` and the
   * slot is kept (postmortem/364). Hand-rolled matching here is what made the
   * sent bubble float in twice.
   */
  private upsertFromEvent(event: ThreadEvent): void {
    const raw = event.raw;
    const message = raw['message'];
    if (message === undefined || typeof message !== 'object') {
      return;
    }
    const id = event.messageId();
    if (id === undefined) {
      return;
    }
    const dto = new ChatMessageDto();
    dto.id = id;
    dto.threadId = event.threadId() ?? this.thread?.id ?? '';
    dto.role = (message as Record<string, Object>)['role'] as string ?? '';
    dto.text = ChatView.textOf(message as Record<string, Object>);

    const metadata = raw['metadata'];
    if (metadata !== undefined && typeof metadata === 'object') {
      const meta = metadata as Record<string, Object>;
      const optimisticId = meta['optimisticId'];
      if (typeof optimisticId === 'string') {
        dto.optimisticId = optimisticId as string;
      }
      const slotId = meta['slotId'];
      if (typeof slotId === 'string') {
        dto.slotId = slotId as string;
      }
      const depth = meta['depth'];
      if (typeof depth === 'number') {
        dto.depth = depth as number;
      }
    }

    const ledger = this.ledger;
    if (ledger === undefined) {
      // No ledger: the view cannot merge correctly, so do not pretend to.
      this.messages = this.messages.concat([dto]);
      return;
    }
    const live = this.toLedgerMessages(this.messages);
    ledger.markLiveWrite(id);
    const merged = ledger.merge(this.toChatMessage(dto), live);
    this.messages = this.fromLedgerMessages(merged);
  }

  /**
   * A streamed delta grows the message's text.
   *
   * The wire shape is `data.deltas: [{ type, seq, text?, ... }]`, not a
   * string: `text_append` carries the text and a `seq` the receiver tracks so
   * a gap can be noticed (`DeltaAccumulator.kt:111`). Only `text_append`
   * matters here; the richer deltas (tool calls, part updates) land with
   * their renderers.
   */
  private applyDelta(event: ThreadEvent): void {
    const id = event.messageId();
    if (id === undefined) {
      return;
    }
    const deltas = event.raw['deltas'];
    if (!Array.isArray(deltas)) {
      return;
    }
    let appended = '';
    for (const raw of deltas as Record<string, Object>[]) {
      const type = raw['type'];
      if (type !== 'text_append') {
        continue;
      }
      const text = raw['text'];
      if (typeof text === 'string') {
        appended += text as string;
      }
    }
    if (appended.length === 0) {
      return;
    }

    const list = this.messages.slice();
    for (let i = 0; i < list.length; i++) {
      if (list[i].id === id) {
        const next = new ChatMessageDto();
        next.id = list[i].id;
        next.threadId = list[i].threadId;
        next.role = list[i].role;
        next.slotId = list[i].slotId;
        next.optimisticId = list[i].optimisticId;
        next.depth = list[i].depth;
        next.text = list[i].text + appended;
        list[i] = next;
        break;
      }
    }
    this.messages = list;
    const ledger = this.ledger;
    if (ledger !== undefined) {
      ledger.markLiveWrite(id);
    }
  }

  /** The DTO list as ledger messages (metadata is what the rules read). */
  private toLedgerMessages(list: ChatMessageDto[]): ChatMessage[] {
    const out: ChatMessage[] = [];
    for (const dto of list) {
      out.push(this.toChatMessage(dto));
    }
    return out;
  }

  private toChatMessage(dto: ChatMessageDto): ChatMessage {
    const meta = new ChatMessageMetadata();
    meta.slotId = dto.slotId;
    meta.optimisticId = dto.optimisticId;
    meta.depth = dto.depth;
    return new ChatMessage(dto.id, dto.threadId, dto.role, meta);
  }

  private fromLedgerMessages(list: ChatMessage[]): ChatMessageDto[] {
    const out: ChatMessageDto[] = [];
    for (const m of list) {
      // Find the previous copy by the SEND, not the id: a server row that
      // claims an optimistic bubble has a new id, and looking it up by id
      // would lose the text the bubble already showed.
      const existing = this.messages.find((d: ChatMessageDto) => d.id === m.sendKey())
        ?? this.messages.find((d: ChatMessageDto) => d.id === m.id);
      const dto = new ChatMessageDto();
      dto.id = m.id;
      dto.threadId = m.threadId;
      dto.role = m.role;
      dto.slotId = m.metadata.slotId;
      dto.optimisticId = m.metadata.optimisticId;
      dto.depth = m.metadata.depth;
      dto.text = existing !== undefined ? existing.text : '';
      out.push(dto);
    }
    return out;
  }

  /**
   * The message text, split into prose and code blocks: a fence renders in a
   * monospace surface so a streaming code reply stays readable.
   */
  @Builder
  private messageBody(message: ChatMessageDto) {
    Column({ space: 6 }) {
      if (message.attachments.length > 0) {
        ForEach(message.attachments, (attachment: MessageAttachment, index: number) => {
          // A file part: an image preview when it is one, else a file chip.
          if (attachment.mediaType.startsWith('image/') && attachment.url.length > 0) {
            Image(attachment.url)
              .width('100%')
              .constraintSize({ maxHeight: 240 })
              .objectFit(ImageFit.Contain)
              .borderRadius(8)
          } else {
            Text(attachment.filename.length > 0 ? attachment.filename : (attachment.mediaType.length > 0 ? attachment.mediaType : 'file'))
              .fontSize(this.fs(Tokens.textCaption))
              .fontColor(this.secondary())
              .width('100%')
              .padding(8)
              .borderRadius(6)
              .backgroundColor(this.inputColor())
          }
        }, (attachment: MessageAttachment, index: number) => `${index}`)
      }
      if (message.reasoning.length > 0) {
        // The model's thinking, dimmed and marked: the desktop shows it above
        // the answer so the reader can tell it from the reply.
        Text(`Thinking: ${message.reasoning}`)
          .fontSize(this.fs(Tokens.textCaption))
          .fontColor(this.secondary())
          .width('100%')
          .padding({ left: 8, top: 4, bottom: 4 })
          .border({ width: { left: 2 }, color: this.secondary() })
      }
      if (message.hasTool) {
        Text(`Used ${message.toolName.length > 0 ? message.toolName : 'a tool'}${message.toolState.length > 0 ? ` · ${message.toolState}` : ''}`)
          .fontSize(this.fs(Tokens.textCaption))
          .fontColor(this.secondary())
          .width('100%')
          .padding(8)
          .borderRadius(6)
          .backgroundColor(this.inputColor())
      }
      ForEach(MarkdownSplitter.split(message.text.length > 0 ? message.text : '…'), (block: MarkdownBlock) => {
        if (block.kind === BlockKind.Code) {
          Column({ space: 4 }) {
            if (block.language.length > 0) {
              // The fence's language, as the desktop's code block labels it.
              // A mermaid diagram has no native draw yet: it still shows its
              // source under a label that says what it is, rather than
              // pretending to be a picture.
              Text(block.language === 'mermaid' ? 'mermaid (source)' : block.language)
                .fontSize(10)
                .fontColor(this.secondary())
                .width('100%')
            }
            Text(block.text)
              .fontSize(this.fs(Tokens.textCaption))
              .fontColor(this.fg())
              .fontFamily('monospace')
              .width('100%')
          }
          .width('100%')
          .padding(10)
          .borderRadius(8)
          .backgroundColor(this.inputColor())
        } else if (block.kind === BlockKind.Table) {
          this.tableView(block.text)
        } else if (block.kind === BlockKind.List) {
          // A list: one line per item, inline marks inside each item.
          Column({ space: 2 }) {
            ForEach(block.text.split('\n'), (item: string, index: number) => {
              Row() {
                Text(this.listMarker(item))
                  .fontSize(this.fs(Tokens.textBody))
                  .fontColor(this.secondary())
                  .width(20)
                Text(InlineMarkdown.plainText(item.replace(/^\s*(?:[-*+]|\d+[.)])\s+/, '')))
                  .fontSize(this.fs(Tokens.textBody))
                  .fontColor(this.fg())
                  .layoutWeight(1)
              }
              .width('100%')
            }, (item: string, index: number) => `${index}`)
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
        } else {
          // Prose: inline marks per line, so bold/code read as the desktop's.
          Column({ space: 2 }) {
            ForEach(block.text.split('\n'), (line: string, index: number) => {
              Row({ space: 0 }) {
                ForEach(InlineMarkdown.parse(line), (span: InlineSpan) => {
                  Text(span.text)
                    .fontSize(this.fs(Tokens.textBody))
                    .fontColor(span.style === InlineStyle.Code || span.style === InlineStyle.Link ? this.secondary() : this.fg())
                    .fontWeight(span.style === InlineStyle.Bold ? FontWeight.Bold : FontWeight.Normal)
                    .fontStyle(span.style === InlineStyle.Italic ? FontStyle.Italic : FontStyle.Normal)
                    .fontFamily(span.style === InlineStyle.Code ? 'monospace' : '')
                    .decoration({ type: span.style === InlineStyle.Link ? TextDecorationType.Underline : TextDecorationType.None })
                }, (span: InlineSpan, i: number) => `${index}-${i}`)
              }
              .width('100%')
            }, (line: string, index: number) => `${index}`)
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
        }
      }, (block: MarkdownBlock) => `${block.id}`)
    }
    .width('100%')
  }

  /**
   * A GFM table: the header row, then one row per body line, in a scrolling
   * column so a wide table does not squeeze the message.
   */
  @Builder
  private tableView(raw: string) {
    Column({ space: 0 }) {
      ForEach(this.tableRows(raw), (row: string[], rowIndex: number) => {
        Row() {
          ForEach(row, (cell: string, cellIndex: number) => {
            Text(cell)
              .fontSize(this.fs(Tokens.textCaption))
              .fontColor(rowIndex === 0 ? this.fg() : this.secondary())
              .fontWeight(rowIndex === 0 ? FontWeight.Medium : FontWeight.Normal)
              .layoutWeight(1)
              .padding(6)
              .border({ width: { bottom: 0.5 }, color: this.secondary() })
          }, (cell: string, cellIndex: number) => `${rowIndex}-${cellIndex}`)
        }
        .width('100%')
      }, (row: string[], rowIndex: number) => `${rowIndex}`)
    }
    .width('100%')
    .padding(6)
    .borderRadius(8)
    .backgroundColor(this.inputColor())
  }

  /** The table's rows (header first) from its raw block text. */
  private tableRows(raw: string): string[][] {
    const lines = raw.split('\n');
    if (!TableParser.startsAt(lines, 0)) {
      return [];
    }
    const parsed = TableParser.parse(lines, 0);
    const rows: string[][] = [];
    rows.push(parsed.table.header);
    for (const row of parsed.table.rows) {
      rows.push(row);
    }
    return rows;
  }

  /** The bullet or number shown before a list item. */
  private listMarker(item: string): string {
    const trimmed = item.replace(/^\s+/, '');
    if (trimmed.startsWith('- ') || trimmed.startsWith('* ') || trimmed.startsWith('+ ')) {
      return '•';
    }
    const match = /^(\d+)[.)] /.exec(trimmed);
    if (match !== null) {
      return `${match[1]}.`;
    }
    return '•';
  }

  private static textOf(message: Record<string, Object>): string {
    const parts = message['parts'];
    if (!Array.isArray(parts)) {
      return '';
    }
    const texts: string[] = [];
    for (const part of parts as Record<string, Object>[]) {
      const text = part['text'];
      if (typeof text === 'string') {
        texts.push(text as string);
      }
    }
    return texts.join('\n\n');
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

  private danger(): string {
    return this.dark() ? '#f28b82' : '#d64545';
  }

  private inputColor(): string {
    return this.dark() ? Palette.borderDark : '#f1f1f4';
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
