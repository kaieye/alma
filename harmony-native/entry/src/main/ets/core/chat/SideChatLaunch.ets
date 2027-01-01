import { ReplyTo } from './MessageReply';
import { SideAgent } from './SideChat';
import { ThreadSummary } from '../networking/AlmaApi';

/** A Side Chat opening, from a chat menu, slash command, or selected passage. */
export class SideChatLaunch {
  readonly parent: ThreadSummary;
  readonly lastMessageId: string | undefined;
  readonly question: string | undefined;
  readonly reply: ReplyTo | undefined;
  readonly agent: SideAgent | undefined;
  /** Pairing id used to keep the side composer draft on the right host. */
  readonly draftHostId: string;
  /** Machine-backed panes have no Alma on their remote machine, so answer locally. */
  readonly routeToCurrentHost: boolean;

  constructor(parent: ThreadSummary, lastMessageId?: string, question?: string, reply?: ReplyTo, agent?: SideAgent,
    draftHostId: string = '', routeToCurrentHost: boolean = false) {
    this.parent = parent;
    this.lastMessageId = lastMessageId;
    this.question = question;
    this.reply = reply;
    this.agent = agent;
    this.draftHostId = draftHostId;
    this.routeToCurrentHost = routeToCurrentHost;
  }
}

/** A side chat transcript returned to an agent composer as a quote. */
export class SideChatReturn {
  readonly token: string;
  readonly text: string;

  constructor(text: string) {
    this.token = `${Date.now()}-${Math.floor(Math.random() * 1000000)}`;
    this.text = text;
  }
}
