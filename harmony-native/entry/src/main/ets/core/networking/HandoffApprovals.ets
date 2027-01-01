import { JsonRead } from './JsonRead';

/**
 * Tool approvals on the phone: a Bash command (or another tool) waiting on
 * the user's OK.
 *
 * Port of `ios-native/Alma/Networking/HandoffApprovals.swift` and
 * `android-native/.../networking/HandoffApprovals.kt`. The server raises the
 * card over `/ws/handoff/tool-approvals` (`{type:"show", request}` /
 * `{type:"resolved", decision}`), lists pending ones over
 * `GET /api/handoff/tool-approvals`, and answers with
 * `POST {requestId, response: {action}}`.
 */
export class PendingApproval {
  requestId: string = '';
  threadId: string | undefined = undefined;
  toolCallId: string | undefined = undefined;
  title: string = '';
  command: string | undefined = undefined;
  description: string | undefined = undefined;
  danger: boolean = false;
  /**
   * What it asks, in the server's words: all there is to read for a request
   * without a `command` (an ACP agent's, a script's).
   */
  message: string | undefined = undefined;

  id(): string {
    return this.requestId;
  }

  /** Matches this thread; a request with no `threadId` shows everywhere. */
  matchesThread(threadId: string): boolean {
    if (this.threadId === undefined || this.threadId.length === 0) {
      return true;
    }
    return this.threadId === threadId;
  }

  /**
   * What there is to read before answering: the command, else the server's
   * words when no `description` says it (`PendingApproval.asked`).
   */
  asked(): string | undefined {
    if (this.command !== undefined && this.command.length > 0) {
      return this.command;
    }
    if ((this.description === undefined || this.description.length === 0)
      && this.message !== undefined && this.message.length > 0) {
      return this.message;
    }
    return undefined;
  }

  /** What the card's title reads: the server's title, else the default. */
  shownTitle(): string {
    return this.title.length > 0 ? this.title : 'Allow Bash Command?';
  }

  static from(raw: Record<string, Object> | undefined): PendingApproval | undefined {
    if (raw === undefined) {
      return undefined;
    }
    const requestId = JsonRead.string(raw, 'requestId');
    if (requestId === undefined) {
      return undefined;
    }
    const metadata = JsonRead.object(raw, 'metadata');
    const approval = new PendingApproval();
    approval.requestId = requestId;
    approval.threadId = JsonRead.string(raw, 'threadId');
    approval.toolCallId = JsonRead.string(metadata, 'toolCallId');
    approval.command = JsonRead.string(metadata, 'command');
    approval.description = JsonRead.string(metadata, 'description');
    approval.title = JsonRead.string(raw, 'title') ?? '';
    approval.danger = JsonRead.string(raw, 'type') === 'danger';
    approval.message = JsonRead.string(raw, 'message');
    return approval;
  }
}
