import { util } from '@kit.ArkTS';
import { Board, BoardAttachment, BoardCard, BoardDetail, BoardGather, BoardModelCatalog, BoardProject, PaneBoard } from '../boards/BoardModels';
import { Wire } from '../herdr/HerdrModels';
import { HostTransport } from './HostTransport';
import { TunnelHttpResponse } from '../relay/RelayClient';
import { DeviceHeaders } from '../../features/pairing/DeviceIdentity';

export class BoardsRequestError extends Error {
  readonly status: number;
  readonly code: string | undefined;

  constructor(status: number, message: string, code: string | undefined = undefined) {
    super(message);
    this.status = status;
    this.code = code;
  }

  /** Older hosts have no `/api/boards` route and answer an uncoded 404. */
  isUnsupportedHost(): boolean {
    return this.status === 404 && (this.code === undefined || this.code.trim().length === 0);
  }

  /** Only failures that can clear without changing the requested board retry. */
  isTransient(): boolean {
    return this.status === 408 || this.status === 429 || this.status >= 500;
  }
}

/** REST client for `/api/boards`; scheduling and card state stay server-side. */
export class BoardsClient {
  private readonly transport: HostTransport;
  private readonly device: DeviceHeaders | undefined;

  constructor(transport: HostTransport, device?: DeviceHeaders) {
    this.transport = transport;
    this.device = device;
  }

  private async request(method: string, path: string, body?: Record<string, Object | null>): Promise<Record<string, Object>> {
    const headers = new Map<string, string>();
    headers.set('accept', 'application/json');
    let bytes: Uint8Array | undefined = undefined;
    if (body !== undefined) {
      headers.set('content-type', 'application/json');
      bytes = new util.TextEncoder().encodeInto(JSON.stringify(body));
    }
    this.device?.apply(headers);
    const response = await this.transport.fetch(method, path, headers, bytes);
    const raw = Wire.parseObject(new util.TextDecoder().decodeToString(response.body));
    const error = raw !== undefined ? Wire.obj(raw, 'error') : undefined;
    const message = error !== undefined ? (Wire.str(error, 'message') ?? Wire.str(error, 'code')) : undefined;
    const code = error !== undefined ? Wire.str(error, 'code')?.trim() : undefined;
    if (response.status < 200 || response.status > 299
      || (message !== undefined && (raw === undefined || (Wire.obj(raw, 'card') === undefined && Wire.obj(raw, 'board') === undefined)))) {
      throw new BoardsRequestError(response.status, message ?? `The computer answered with HTTP ${response.status}.`, code);
    }
    if (raw === undefined) {
      throw new Error('The computer returned an invalid boards response.');
    }
    return raw;
  }

  async boards(): Promise<Board[]> {
    return Board.list(await this.request('GET', '/api/boards'));
  }

  async board(id: string): Promise<BoardDetail> {
    const detail = BoardDetail.from(await this.request('GET', `/api/boards/${encodeURIComponent(id)}`));
    if (detail === undefined) {
      throw new Error('Board not found.');
    }
    return detail;
  }

  /** Look up the board card that owns a Herdr pane; older hosts answer 404. */
  async byPane(paneID: string): Promise<PaneBoard | undefined> {
    try {
      return PaneBoard.from(await this.request('GET', `/api/boards/by-pane/${encodeURIComponent(paneID)}`));
    } catch (e) {
      if (e instanceof BoardsRequestError && e.status === 404) return undefined;
      throw new Error(e instanceof Error ? e.message : String(e));
    }
  }

  async createBoard(fields: Record<string, Object | null>): Promise<Board> {
    const board = Board.from(Wire.obj(await this.request('POST', '/api/boards', fields), 'board'));
    if (board === undefined) {
      throw new Error('The computer returned no board.');
    }
    return board;
  }

  async updateBoard(id: string, patch: Record<string, Object | null>): Promise<Board> {
    const board = Board.from(Wire.obj(await this.request('PATCH', `/api/boards/${encodeURIComponent(id)}`, patch), 'board'));
    if (board === undefined) {
      throw new Error('The computer returned no board.');
    }
    return board;
  }

  async projects(id: string): Promise<BoardProject[]> {
    const raw = await this.request('GET', `/api/boards/${encodeURIComponent(id)}/projects`);
    const projects: BoardProject[] = [];
    for (const value of Wire.list(raw, 'projects')) {
      const project = BoardProject.from(value);
      if (project !== undefined) projects.push(project);
    }
    return projects;
  }

  async gather(id: string): Promise<BoardGather> {
    return BoardGather.from(await this.request('POST', `/api/boards/${encodeURIComponent(id)}/gather`, {}));
  }

  /** Pull open issues into the board when it is opened, like the mobile clients. */
  async syncIssues(id: string): Promise<Board> {
    const board = Board.from(Wire.obj(await this.request('POST', `/api/boards/${encodeURIComponent(id)}/issues/sync`, {}), 'board'));
    if (board === undefined) throw new Error('The computer returned no board.');
    return board;
  }

  /** Pull the linked project state into the board when it is opened. */
  async syncProject(id: string): Promise<Board> {
    const board = Board.from(Wire.obj(await this.request('POST', `/api/boards/${encodeURIComponent(id)}/project/sync`, {}), 'board'));
    if (board === undefined) throw new Error('The computer returned no board.');
    return board;
  }

  async deleteBoard(id: string): Promise<void> {
    await this.request('DELETE', `/api/boards/${encodeURIComponent(id)}`);
  }

  async createCard(boardId: string, fields: Record<string, Object | null>): Promise<BoardCard> {
    return this.card(await this.request('POST', `/api/boards/${encodeURIComponent(boardId)}/cards`, fields));
  }

  async updateCard(cardId: string, patch: Record<string, Object | null>): Promise<BoardCard> {
    return this.card(await this.request('PATCH', `/api/boards/cards/${encodeURIComponent(cardId)}`, patch));
  }

  /** Same catalog as Android/iOS card forms, resolved for the card's start folder. */
  async models(agent: string, cwd: string = ''): Promise<BoardModelCatalog | undefined> {
    const path = `/api/herdr/models?agent=${encodeURIComponent(agent)}`
      + (cwd.length === 0 ? '' : `&cwd=${encodeURIComponent(cwd)}`);
    try {
      const raw = await this.request('GET', path);
      return BoardModelCatalog.from(raw);
    } catch (e) {
      return undefined;
    }
  }

  async deleteCard(cardId: string): Promise<void> {
    await this.request('DELETE', `/api/boards/cards/${encodeURIComponent(cardId)}`);
  }

  async runCard(cardId: string): Promise<BoardCard> {
    const body: Record<string, Object> = {};
    return this.card(await this.request('POST', `/api/boards/cards/${encodeURIComponent(cardId)}/run`, body));
  }

  async sendCard(cardId: string, text: string): Promise<BoardCard> {
    const body: Record<string, Object> = {};
    body['text'] = text;
    return this.card(await this.request('POST', `/api/boards/cards/${encodeURIComponent(cardId)}/send`, body));
  }

  /** Create an issue from the card title/body in the board's configured repo. */
  async createIssue(cardId: string): Promise<BoardCard> {
    return this.card(await this.request('POST', `/api/boards/cards/${encodeURIComponent(cardId)}/issue`, {}));
  }

  /** Add the card to the board's linked project at the status matching its column. */
  async addToProject(cardId: string): Promise<BoardCard> {
    return this.card(await this.request('POST', `/api/boards/cards/${encodeURIComponent(cardId)}/item`, {}));
  }

  /** Fetch attachment bytes; `thumb` asks the host for its bounded JPEG preview. */
  async attachment(cardId: string, attachmentId: string, thumb?: number): Promise<Uint8Array> {
    const headers = new Map<string, string>();
    headers.set('accept', '*/*');
    this.device?.apply(headers);
    const response = await this.transport.fetch('GET', BoardAttachment.route(cardId, attachmentId, thumb), headers);
    if (response.status < 200 || response.status > 299) {
      throw new Error(`The computer answered with HTTP ${response.status}.`);
    }
    return response.body;
  }

  private card(raw: Record<string, Object>): BoardCard {
    const card = BoardCard.from(Wire.obj(raw, 'card'));
    if (card === undefined) {
      const error = Wire.obj(raw, 'error');
      throw new Error(error !== undefined ? (Wire.str(error, 'message') ?? 'The card could not be loaded.') : 'The computer returned no card.');
    }
    const error = Wire.obj(raw, 'error');
    if (error !== undefined) {
      card.error = Wire.str(error, 'message') ?? Wire.str(error, 'code') ?? card.error;
    }
    return card;
  }
}
