import { AgentChatItem, AgentChatKind, HerdrChatTurn } from './HerdrModels';
import { TurnRailMark } from '../../features/chat/TurnRail';

/** Turn rail marks for a Herdr transcript, port of Android `AgentRail`. */
export class AgentRail {
  /**
   * `turns` is the host's full list for this session. Keep loaded user
   * messages the host has not listed yet at their surrounding positions; a
   * turn list from another session falls back to the loaded page.
   */
  static marks(turns: HerdrChatTurn[] | undefined, items: AgentChatItem[], zh: boolean): TurnRailMark[] {
    const loadedUsers = items.filter((item: AgentChatItem) => item.kind === AgentChatKind.User);
    const loaded = loadedUsers.map((item: AgentChatItem) =>
      TurnRailMark.of(item.id, AgentRail.display(item.text), zh));
    if (turns === undefined || turns.length === 0) return loaded;

    const listed = new Set<string>();
    const out: TurnRailMark[] = [];
    for (const turn of turns) {
      if (turn.id.length === 0 || listed.has(turn.id)) continue;
      listed.add(turn.id);
      out.push(TurnRailMark.of(turn.id, AgentRail.display(turn.text), zh));
    }
    if (loadedUsers.length > 0 && !loadedUsers.some((item: AgentChatItem) => listed.has(item.id))) return loaded;

    const at = new Map<string, number>();
    for (let i = 0; i < out.length; i++) at.set(out[i].id, i);
    let cursor: number | undefined = undefined;
    let pending: TurnRailMark[] = [];
    const seen = new Set<string>(listed);
    for (const mark of loaded) {
      const index = at.get(mark.id);
      if (index !== undefined) {
        if (pending.length > 0) {
          const pendingCount = pending.length;
          out.splice(index, 0, ...pending);
          pending = [];
          AgentRail.reindex(out, at);
          cursor = index + pendingCount + 1;
        } else {
          cursor = index + 1;
        }
      } else if (!seen.has(mark.id)) {
        seen.add(mark.id);
        if (cursor === undefined) {
          pending.push(mark);
        } else {
          out.splice(cursor, 0, mark);
          cursor++;
          AgentRail.reindex(out, at);
        }
      }
    }
    out.push(...pending);
    return out;
  }

  /** Strips bracketed-paste wrappers the two phone clients hide in bubbles. */
  private static display(text: string): string {
    return text.indexOf('pasted_content') < 0
      ? text.trim() : text.replace(/<\/?pasted_content[^>]*>/g, '').trim();
  }

  private static reindex(marks: TurnRailMark[], at: Map<string, number>): void {
    at.clear();
    for (let i = 0; i < marks.length; i++) at.set(marks[i].id, i);
  }
}
