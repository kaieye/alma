/**
 * The thread's message and thread shapes, as the ledger needs them.
 *
 * Port of the fields the ledger reads from `shared/types/chat.ts`
 * (`ChatMessage`, `ChatThreadWithMessages`). Deliberately minimal: a full API
 * model lands with the network client, and the ledger only ever touches these.
 */

export class ChatMessageMetadata {
  /** Stable slot across versions (edit / retry). Defaults to the id. */
  slotId: string | undefined = undefined;
  /** The client's optimistic placeholder id, echoed back by the server. */
  optimisticId: string | undefined = undefined;
  depth: number | undefined = undefined;
  /** The new-chat pre-warm marker. */
  fromNewChatPreview: boolean = false;
}

export class ChatMessage {
  readonly id: string;
  readonly threadId: string;
  readonly role: string;
  readonly metadata: ChatMessageMetadata;

  constructor(id: string, threadId: string, role: string, metadata?: ChatMessageMetadata) {
    this.id = id;
    this.threadId = threadId;
    this.role = role;
    this.metadata = metadata ?? new ChatMessageMetadata();
  }

  /** A placeholder the client inserted before the server row arrived. */
  isOptimistic(): boolean {
    return this.id.startsWith('optimistic-');
  }

  /** The slot this row occupies: `metadata.slotId`, else the id. */
  slotId(): string {
    return this.metadata.slotId ?? this.id;
  }

  /**
   * The message's identity across the optimistic -> server swap: the
   * placeholder's id, which the server keeps in its row's metadata.
   *
   * Whatever the chat keeps per row (list key, remembered state, appear
   * animation) is keyed by this, never by `id`: the id changes when the
   * server's row takes the placeholder's place, and a row keyed by it is
   * composed again from scratch — the sent bubble floats in twice
   * (postmortem/364).
   */
  sendKey(): string {
    return this.metadata.optimisticId ?? this.id;
  }

  /** A copy with the slot from `other` when this row has none of its own. */
  withSlotFrom(other: ChatMessage): ChatMessage {
    const slot = other.metadata.slotId;
    if (slot === undefined || slot === this.metadata.slotId) {
      return this;
    }
    const metadata = new ChatMessageMetadata();
    metadata.slotId = slot;
    metadata.optimisticId = this.metadata.optimisticId;
    metadata.depth = this.metadata.depth;
    metadata.fromNewChatPreview = this.metadata.fromNewChatPreview;
    return new ChatMessage(this.id, this.threadId, this.role, metadata);
  }
}

export class ChatThread {
  readonly id: string;
  title: string = '';
  messages: ChatMessage[] = [];
  activePath: string[] = [];
  isGenerating: boolean = false;

  constructor(id: string, messages?: ChatMessage[]) {
    this.id = id;
    if (messages !== undefined) {
      this.messages = messages;
    }
  }

  /** A shallow copy whose message list is `messages`. */
  withMessages(messages: ChatMessage[]): ChatThread {
    const next = new ChatThread(this.id, messages);
    next.title = this.title;
    next.activePath = this.activePath;
    next.isGenerating = this.isGenerating;
    return next;
  }

  /** A shallow copy whose message list is a mutable copy of this one. */
  copy(): ChatThread {
    const next = new ChatThread(this.id, this.messages.slice());
    next.title = this.title;
    next.activePath = this.activePath.slice();
    next.isGenerating = this.isGenerating;
    return next;
  }
}
