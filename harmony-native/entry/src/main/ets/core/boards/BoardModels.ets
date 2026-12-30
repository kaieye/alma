// The host owns scheduling and column transitions (docs/board.md). The phone
// renders the returned card even when a run failed and it went back to To do.
import { AgentStatus, AgentStatuses, HerdrPaths, Wire } from '../herdr/HerdrModels';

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
  workspace: string = '';
  workspaceFolder: string = '';
  cwd: string = '';
  agent: string = '';
  model: string = '';
  parallel: number = 0;
  follow: boolean = false;
  projectDir: string = '';
  counts: BoardCounts = new BoardCounts();
  issues: BoardIssueSync | undefined = undefined;
  issueRemote: BoardRemote | undefined = undefined;
  issuesError: string = '';
  projectSync: BoardProjectSync | undefined = undefined;
  projectSyncError: string = '';

  canSyncProject(): boolean { return this.issueRemote !== undefined || this.projectSync !== undefined; }

  syncErrors(): string[] {
    const errors: string[] = [];
    if (this.issuesError.length > 0) errors.push(this.issuesError);
    if (this.projectSyncError.length > 0 && errors.indexOf(this.projectSyncError) < 0) errors.push(this.projectSyncError);
    return errors;
  }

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
    board.workspace = Wire.str(raw, 'workspace')?.trim() ?? '';
    board.workspaceFolder = Wire.str(raw, 'workspaceFolder')?.trim() ?? '';
    board.cwd = Wire.str(raw, 'cwd')?.trim() ?? '';
    board.agent = Wire.str(raw, 'agent')?.trim() ?? '';
    board.model = Wire.str(raw, 'model')?.trim() ?? '';
    board.parallel = Math.min(20, count(Wire.num(raw, 'parallel')));
    board.follow = Wire.bool(raw, 'follow') ?? false;
    board.projectDir = Wire.str(raw, 'projectDir')?.trim() ?? '';
    board.counts = BoardCounts.from(Wire.obj(raw, 'counts'));
    board.issues = BoardIssueSync.from(Wire.obj(raw, 'issues'));
    board.issueRemote = BoardRemote.from(Wire.obj(raw, 'issueRemote'));
    board.issuesError = Wire.str(raw, 'issuesError')?.trim() ?? '';
    board.projectSync = BoardProjectSync.from(Wire.obj(raw, 'projectSync'));
    board.projectSyncError = Wire.str(raw, 'projectSyncError')?.trim() ?? '';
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

/** The board repo used for issue sync. */
export class BoardRemote {
  provider: string = 'github';
  host: string = '';
  repo: string = '';

  static from(raw: Record<string, Object> | undefined): BoardRemote | undefined {
    if (raw === undefined) return undefined;
    const repo = Wire.str(raw, 'repo')?.trim() ?? '';
    if (repo.length === 0) return undefined;
    const remote = new BoardRemote();
    remote.provider = Wire.str(raw, 'provider') ?? 'github';
    remote.host = Wire.str(raw, 'host') ?? '';
    remote.repo = repo;
    return remote;
  }
}

export class BoardIssueSync {
  remote: BoardRemote = new BoardRemote();
  label: string = '';
  close: boolean = true;

  static from(raw: Record<string, Object> | undefined): BoardIssueSync | undefined {
    const remote = BoardRemote.from(raw);
    if (raw === undefined || remote === undefined) return undefined;
    const issues = new BoardIssueSync();
    issues.remote = remote;
    issues.label = Wire.str(raw, 'label')?.trim() ?? '';
    issues.close = Wire.bool(raw, 'close') ?? true;
    return issues;
  }
}

export class BoardProjectSync {
  provider: string = 'github';
  host: string = '';
  owner: string = '';
  number: number = 0;
  repo: string = '';
  title: string = '';

  static from(raw: Record<string, Object> | undefined): BoardProjectSync | undefined {
    if (raw === undefined) return undefined;
    const owner = Wire.str(raw, 'owner')?.trim() ?? '';
    const number = Wire.num(raw, 'number') ?? 0;
    if (owner.length === 0 || number <= 0) return undefined;
    const project = new BoardProjectSync();
    project.provider = Wire.str(raw, 'provider') ?? 'github';
    project.host = Wire.str(raw, 'host') ?? '';
    project.owner = owner;
    project.number = number;
    project.repo = Wire.str(raw, 'repo')?.trim() ?? '';
    project.title = Wire.str(raw, 'title')?.trim() ?? '';
    return project;
  }

  ref(): string { return `${this.repo.length > 0 ? this.repo : this.owner}/${this.number}`; }
  name(): string { return this.title.length > 0 ? this.title : this.ref(); }
}

export class BoardProject {
  owner: string = '';
  number: number = 0;
  title: string = '';
  repo: string = '';
  url: string = '';
  closed: boolean = false;

  ref(): string { return `${this.repo.length > 0 ? this.repo : this.owner}/${this.number}`; }
  name(): string { return this.title.length > 0 ? this.title : this.ref(); }
  id(): string { return this.ref().toLowerCase(); }

  static from(raw: Record<string, Object>): BoardProject | undefined {
    const owner = Wire.str(raw, 'owner')?.trim() ?? '';
    const number = Wire.num(raw, 'number') ?? 0;
    if (owner.length === 0 || number <= 0) return undefined;
    const project = new BoardProject();
    project.owner = owner;
    project.number = number;
    project.title = Wire.str(raw, 'title')?.trim() ?? '';
    project.repo = Wire.str(raw, 'repo')?.trim() ?? '';
    project.url = Wire.str(raw, 'url')?.trim() ?? '';
    project.closed = Wire.bool(raw, 'closed') ?? false;
    return project;
  }

  patch(): Record<string, Object> {
    const fields: Record<string, Object> = {};
    fields['owner'] = this.owner;
    fields['number'] = this.number;
    if (this.repo.length > 0) fields['repo'] = this.repo;
    if (this.title.length > 0) fields['title'] = this.title;
    return fields;
  }

  linked(sync: BoardProjectSync | undefined): boolean {
    return sync !== undefined && sync.owner.toLowerCase() === this.owner.toLowerCase()
      && sync.number === this.number && sync.repo.toLowerCase() === this.repo.toLowerCase();
  }
}

export class BoardIssue {
  remote: BoardRemote = new BoardRemote();
  number: number = 0;
  url: string = '';
  closed: boolean = false;

  static from(raw: Record<string, Object> | undefined): BoardIssue | undefined {
    if (raw === undefined) return undefined;
    const remote = BoardRemote.from(raw);
    const number = Wire.num(raw, 'number') ?? 0;
    if (remote === undefined || number <= 0) return undefined;
    const issue = new BoardIssue();
    issue.remote = remote;
    issue.number = number;
    issue.url = Wire.str(raw, 'url') ?? '';
    issue.closed = Wire.bool(raw, 'closed') === true;
    return issue;
  }
}

export class BoardItem {
  id: string = '';
  status: string = '';

  static from(raw: Record<string, Object> | undefined): BoardItem | undefined {
    if (raw === undefined) return undefined;
    const id = Wire.str(raw, 'id')?.trim() ?? '';
    if (id.length === 0) return undefined;
    const item = new BoardItem();
    item.id = id;
    item.status = Wire.str(raw, 'status')?.trim() ?? '';
    return item;
  }
}

/** Files on a card are read through the board attachment route. */
export class BoardAttachment {
  id: string = '';
  name: string = '';
  path: string = '';
  image: boolean = false;
  bytes: number = 0;
  mime: string = '';

  static route(card: string, attachment: string, thumb?: number): string {
    return `/api/boards/cards/${encodeURIComponent(card)}/attachments/${encodeURIComponent(attachment)}`
      + (thumb === undefined ? '' : `?thumb=${thumb}`);
  }

  static from(raw: Record<string, Object>): BoardAttachment | undefined {
    const id = Wire.str(raw, 'id')?.trim() ?? '';
    if (id.length === 0) return undefined;
    const attachment = new BoardAttachment();
    attachment.id = id;
    attachment.name = Wire.str(raw, 'name') ?? '';
    attachment.path = Wire.str(raw, 'path') ?? '';
    attachment.image = Wire.str(raw, 'kind') === 'image';
    attachment.bytes = Math.max(0, Wire.num(raw, 'bytes') ?? 0);
    attachment.mime = Wire.str(raw, 'mime') ?? '';
    return attachment;
  }
}

/** One model and optional thinking levels offered by the host. */
export class BoardModelOption {
  id: string = '';
  label: string = '';
  group: string = '';
  efforts: string[] = [];
  hasEfforts: boolean = false;

  title(): string { return this.label.length > 0 ? this.label : this.id; }

  static from(raw: Record<string, Object>): BoardModelOption | undefined {
    const id = Wire.str(raw, 'id')?.trim() ?? '';
    if (id.length === 0) return undefined;
    const model = new BoardModelOption();
    model.id = id;
    model.label = Wire.str(raw, 'label')?.trim() ?? '';
    model.group = Wire.str(raw, 'group')?.trim() ?? '';
    const efforts = Wire.strings(raw, 'efforts');
    model.hasEfforts = efforts !== undefined;
    model.efforts = efforts ?? [];
    return model;
  }
}

/** The start choices from GET /api/herdr/models?agent=&cwd=. */
export class BoardModelCatalog {
  models: BoardModelOption[] = [];
  efforts: string[] = [];
  modelArgs: string[] = [];
  effortArgs: string[] = [];
  currentModel: string = '';

  canPickModel(): boolean { return this.modelArgs.length > 0 && (this.models.length > 0 || this.currentModel.length > 0); }

  effortsFor(modelID: string): string[] {
    const id = modelID.length > 0 ? modelID : this.currentModel;
    const model = this.models.find((item: BoardModelOption) => item.id === id);
    return model !== undefined && model.hasEfforts ? model.efforts : this.efforts;
  }

  canPickEffort(modelID: string): boolean {
    return this.effortArgs.length > 0 && this.effortsFor(modelID).length > 0;
  }

  static from(raw: Record<string, Object>): BoardModelCatalog {
    const catalog = new BoardModelCatalog();
    for (const value of Wire.list(raw, 'models')) {
      const model = BoardModelOption.from(value);
      if (model !== undefined) catalog.models.push(model);
    }
    catalog.efforts = Wire.strings(raw, 'efforts') ?? [];
    const launch = Wire.obj(raw, 'launch');
    if (launch !== undefined) {
      catalog.modelArgs = Wire.strings(launch, 'model') ?? [];
      catalog.effortArgs = Wire.strings(launch, 'effort') ?? [];
    }
    const current = Wire.obj(raw, 'current');
    catalog.currentModel = current === undefined ? '' : (Wire.str(current, 'model')?.trim() ?? '');
    return catalog;
  }
}

/** The folder and inherited model rules shared by the iOS and Android card forms. */
export class BoardWorkspaceChoice {
  id: string = '';
  label: string = '';
  folder: string = '';
  shortFolder: string = '';
}

export class BoardModelRules {
  static place(workspace: string, folder: string): string {
    return workspace.length === 0 ? '' : (folder.length === 0 ? workspace : `${workspace}\n${folder}`);
  }

  static split(place: string): string[] {
    const at = place.indexOf('\n');
    return at < 0 ? [place.trim(), ''] : [place.substring(0, at).trim(), place.substring(at + 1).trim()];
  }

  static places(workspaces: BoardWorkspaceChoice[]): string[] {
    const places: string[] = [];
    for (const workspace of workspaces) {
      if (workspace.label.trim().length === 0) continue;
      const place = BoardModelRules.place(workspace.label, workspace.folder);
      if (places.indexOf(place) < 0) places.push(place);
    }
    return places;
  }

  /** Resolve a saved workspace ID or unique label to the current picker value. */
  static placeNow(place: string, workspaces: BoardWorkspaceChoice[]): string {
    if (place.length === 0 || place.indexOf('\n') >= 0) return place;
    const byID = workspaces.find((workspace: BoardWorkspaceChoice) => workspace.id === place);
    if (byID !== undefined) return BoardModelRules.place(byID.label, byID.folder);
    const named = workspaces.filter((workspace: BoardWorkspaceChoice) => workspace.label === place)
      .map((workspace: BoardWorkspaceChoice) => BoardModelRules.place(workspace.label, workspace.folder));
    const unique = named.filter((value: string, index: number) => named.indexOf(value) === index);
    return unique.length === 1 ? (unique[0] ?? place) : place;
  }

  static placeLabel(place: string, workspaces: BoardWorkspaceChoice[]): string {
    const pair = BoardModelRules.split(BoardModelRules.placeNow(place, workspaces));
    const sameName = workspaces.filter((workspace) => workspace.label === pair[0]);
    const workspace = workspaces.find((item) => BoardModelRules.place(item.label, item.folder) === place);
    return sameName.length > 1 && workspace !== undefined
      ? `${workspace.label} · ${workspace.shortFolder}` : pair[0];
  }

  static fields(place: string): Record<string, Object | null> {
    const pair = BoardModelRules.split(place);
    const fields: Record<string, Object | null> = {};
    fields['workspace'] = pair[0].length > 0 ? pair[0] : null;
    fields['workspaceFolder'] = pair[1].length > 0 ? pair[1] : null;
    return fields;
  }

  private static absoluteFolder(path: string): boolean {
    return path.startsWith('/') || path.startsWith('\\\\') || /^[A-Za-z]:[\\/]/.test(path);
  }

  static effectiveAgent(cardAgent: string, boardAgent: string): string {
    return cardAgent.length > 0 ? cardAgent : boardAgent;
  }

  static inheritedModel(cardAgent: string, board: Board): string {
    return cardAgent.length === 0 || cardAgent === board.agent ? board.model : '';
  }

  static folder(place: string, cwd: string, board: Board, workspaces: BoardWorkspaceChoice[]): string {
    const selected = place.length > 0 ? place : (cwd.length > 0 ? cwd : BoardModelRules.place(board.workspace, board.workspaceFolder));
    if (selected.length === 0) return BoardModelRules.absoluteFolder(board.cwd) ? board.cwd : '';
    const resolved = BoardModelRules.placeNow(selected, workspaces);
    const pair = BoardModelRules.split(resolved);
    const workspace = workspaces.find((item) =>
      (item.label === pair[0] || item.id === pair[0]) && (pair[1].length === 0 || item.folder === pair[1]));
    if (workspace !== undefined) return BoardModelRules.absoluteFolder(workspace.folder) ? workspace.folder : '';
    if (pair[1].length > 0) return BoardModelRules.absoluteFolder(pair[1]) ? pair[1] : '';
    return BoardModelRules.absoluteFolder(resolved) ? resolved : '';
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
  workspace: string = '';
  workspaceFolder: string = '';
  cwd: string = '';
  agent: string = '';
  model: string = '';
  reasoningEffort: string = '';
  chatAgent: string = '';
  attachments: BoardAttachment[] = [];
  issue: BoardIssue | undefined = undefined;
  item: BoardItem | undefined = undefined;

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
    card.workspace = Wire.str(raw, 'workspace')?.trim() ?? '';
    card.workspaceFolder = Wire.str(raw, 'workspaceFolder')?.trim() ?? '';
    card.cwd = Wire.str(raw, 'cwd')?.trim() ?? '';
    card.agent = Wire.str(raw, 'agent')?.trim() ?? '';
    card.model = Wire.str(raw, 'model')?.trim() ?? '';
    card.reasoningEffort = Wire.str(raw, 'reasoningEffort')?.trim() ?? '';
    for (const value of Wire.list(raw, 'attachments')) {
      const attachment = BoardAttachment.from(value);
      if (attachment !== undefined) card.attachments.push(attachment);
    }
    card.issue = BoardIssue.from(Wire.obj(raw, 'issue'));
    card.item = BoardItem.from(Wire.obj(raw, 'item'));
    const chat = Wire.obj(raw, 'chat');
    if (chat !== undefined) {
      card.paneId = Wire.str(chat, 'paneId') ?? '';
      card.chatTitle = Wire.str(chat, 'title')?.trim() ?? '';
      card.chatAgent = Wire.str(chat, 'agent')?.trim() ?? '';
      const status = Wire.str(chat, 'status');
      card.status = status === 'gone' ? 'gone' : AgentStatuses.fromRaw(status);
    }
    // Boards differ from the Agents home: a finished turn is not blocked.
    card.needsYou = Wire.bool(raw, 'needsYou') ?? (card.status === AgentStatus.Blocked);
    return card;
  }

  canAddToProject(board: Board | undefined): boolean {
    return board?.projectSync !== undefined && this.item === undefined;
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

/** The board and card associated with a Herdr pane, when it came from a card. */
export class PaneBoard {
  card: BoardCard;
  board: Board;

  constructor(card: BoardCard, board: Board) {
    this.card = card;
    this.board = board;
  }

  static from(raw: Record<string, Object>): PaneBoard | undefined {
    const card = BoardCard.from(Wire.obj(raw, 'card'));
    const board = Board.from(Wire.obj(raw, 'board'));
    return card === undefined || board === undefined ? undefined : new PaneBoard(card, board);
  }
}

/** Result of Sync from Agents; cards remain added when the follow-up send fails. */
export class BoardGather {
  board: Board | undefined = undefined;
  added: number = 0;
  cards: string[] = [];
  paneID: string = '';
  error: string = '';

  static from(raw: Record<string, Object>): BoardGather {
    const result = new BoardGather();
    result.board = Board.from(Wire.obj(raw, 'board'));
    result.added = Math.max(0, count(Wire.num(raw, 'added')));
    result.cards = Wire.strings(raw, 'cards') ?? [];
    result.paneID = Wire.str(raw, 'paneId')?.trim() ?? '';
    const error = Wire.obj(raw, 'error');
    result.error = error === undefined ? (Wire.str(raw, 'error') ?? '') : (Wire.str(error, 'message') ?? '');
    return result;
  }
}
