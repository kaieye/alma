// The host owns scheduling and column transitions (docs/board.md). The phone
// renders the returned card even when a run failed and it went back to To do.
import { AgentStatus, AgentStatuses, Wire } from '../herdr/HerdrModels';

export class BoardColumn {
  id: string;
  title: string;
  /** The title as a phone-width tab shows it ("In progress" is too wide). */
  shortTitle: string;

  constructor(id: string, title: string, shortTitle?: string) {
    this.id = id;
    this.title = title;
    this.shortTitle = shortTitle !== undefined && shortTitle.length > 0 ? shortTitle : title;
  }
}

export const BOARD_COLUMNS: BoardColumn[] = [
  new BoardColumn('todo', 'To do'),
  new BoardColumn('doing', 'In progress', 'Doing'),
  new BoardColumn('review', 'Review'),
  new BoardColumn('done', 'Done')
];

export function boardColumn(id: string): BoardColumn {
  return BOARD_COLUMNS.find((column: BoardColumn) => column.id === id) ?? BOARD_COLUMNS[0];
}

function count(value: number | undefined): number {
  return value !== undefined && Number.isFinite(value) ? Math.max(0, Math.floor(value)) : 0;
}

/** Remember the last non-zero limit per board; a new board defaults to five. */
export function parallelPatch(on: boolean, previousCount: number = 0): Record<string, Object> {
  const patch: Record<string, Object> = {};
  const previous = count(previousCount);
  patch['parallel'] = on ? (previous > 0 ? Math.min(20, previous) : 5) : 0;
  return patch;
}

/** No index means bottom on a column change, unchanged in the same column. */
export function movePatch(column: string, index?: number): Record<string, Object> {
  const patch: Record<string, Object> = {};
  patch['column'] = boardColumn(column).id;
  if (index !== undefined) {
    patch['index'] = count(index);
  }
  return patch;
}

export function foldBoardContext(text: string): string {
  const at = text.indexOf('\n\n---\n[Board context]');
  return at < 0 ? text : text.substring(0, at);
}

export class BoardCounts {
  todo: number = 0;
  doing: number = 0;
  review: number = 0;
  done: number = 0;
  needsYou: number = 0;

  static from(raw: Record<string, Object> | undefined): BoardCounts {
    const counts = new BoardCounts();
    if (raw !== undefined) {
      counts.todo = count(Wire.num(raw, 'todo'));
      counts.doing = count(Wire.num(raw, 'doing'));
      counts.review = count(Wire.num(raw, 'review'));
      counts.done = count(Wire.num(raw, 'done'));
      counts.needsYou = count(Wire.num(raw, 'needsYou'));
    }
    return counts;
  }
}

export class Board {
  id: string = '';
  name: string = '';
  parallel: number = 0;
  counts: BoardCounts = new BoardCounts();

  static from(raw: Record<string, Object> | undefined): Board | undefined {
    if (raw === undefined) {
      return undefined;
    }
    const id = Wire.str(raw, 'id')?.trim() ?? '';
    if (id.length === 0) {
      return undefined;
    }
    const board = new Board();
    board.id = id;
    board.name = Wire.str(raw, 'name')?.trim() || id;
    board.parallel = Math.min(20, count(Wire.num(raw, 'parallel')));
    board.counts = BoardCounts.from(Wire.obj(raw, 'counts'));
    return board;
  }

  static list(raw: Record<string, Object>): Board[] {
    const boards: Board[] = [];
    for (const item of Wire.list(raw, 'boards')) {
      const board = Board.from(item);
      if (board !== undefined) {
        boards.push(board);
      }
    }
    return boards;
  }
}

export class BoardCard {
  id: string = '';
  boardId: string = '';
  title: string = '';
  body: string = '';
  column: string = 'todo';
  order: number = 0;
  paneId: string = '';
  chatTitle: string = '';
  /** Empty before the first run. A closed pane is gone, not idle. */
  status: string = '';
  needsYou: boolean = false;
  error: string = '';
  lastReply: string = '';

  hasLiveChat(): boolean {
    return this.paneId.length > 0 && this.status !== 'gone';
  }

  statusLabel(): string {
    if (this.needsYou) {
      return 'Needs you';
    }
    if (this.error.length > 0) {
      return 'Error';
    }
    if (this.status === 'gone') {
      return 'Chat closed';
    }
    const status = AgentStatuses.fromRaw(this.status);
    return status === AgentStatus.Unknown ? boardColumn(this.column).title : AgentStatuses.label(status);
  }

  static from(raw: Record<string, Object> | undefined): BoardCard | undefined {
    if (raw === undefined) {
      return undefined;
    }
    const id = Wire.str(raw, 'id')?.trim() ?? '';
    if (id.length === 0) {
      return undefined;
    }
    const card = new BoardCard();
    card.id = id;
    card.boardId = Wire.str(raw, 'boardId') ?? '';
    card.title = Wire.str(raw, 'title') ?? '';
    card.body = Wire.str(raw, 'body') ?? '';
    card.column = boardColumn(Wire.str(raw, 'column') ?? '').id;
    card.order = Wire.num(raw, 'order') ?? Wire.num(raw, 'index') ?? 0;
    card.error = Wire.str(raw, 'error')?.trim() ?? '';
    card.lastReply = Wire.str(raw, 'lastReply')?.trim() ?? '';
    const chat = Wire.obj(raw, 'chat');
    if (chat !== undefined) {
      card.paneId = Wire.str(chat, 'paneId') ?? '';
      card.chatTitle = Wire.str(chat, 'title')?.trim() ?? '';
      const status = Wire.str(chat, 'status');
      card.status = status === 'gone' ? 'gone' : AgentStatuses.fromRaw(status);
    }
    // Boards differ from the Agents home: a finished turn is not blocked.
    card.needsYou = Wire.bool(raw, 'needsYou') ?? (card.status === AgentStatus.Blocked);
    return card;
  }
}

export class BoardDetail {
  board: Board;
  cards: BoardCard[] = [];

  constructor(board: Board) {
    this.board = board;
  }

  lane(column: string): BoardCard[] {
    return this.cards.filter((card: BoardCard) => card.column === column)
      .sort((a: BoardCard, b: BoardCard) => a.order - b.order);
  }

  static from(raw: Record<string, Object>): BoardDetail | undefined {
    const board = Board.from(Wire.obj(raw, 'board'));
    if (board === undefined) {
      return undefined;
    }
    const detail = new BoardDetail(board);
    for (const item of Wire.list(raw, 'cards')) {
      const card = BoardCard.from(item);
      if (card !== undefined) {
        detail.cards.push(card);
      }
    }
    return detail;
  }
}
