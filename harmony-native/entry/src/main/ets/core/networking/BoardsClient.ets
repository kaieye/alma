import { util } from '@kit.ArkTS';
import { Board, BoardCard, BoardDetail } from '../boards/BoardModels';
import { Wire } from '../herdr/HerdrModels';
import { HostTransport } from './HostTransport';
import { TunnelHttpResponse } from '../relay/RelayClient';
import { DeviceHeaders } from '../../features/pairing/DeviceIdentity';

/** REST client for `/api/boards`; scheduling and card state stay server-side. */
export class BoardsClient {
  private readonly transport: HostTransport;
  private readonly device: DeviceHeaders | undefined;

  constructor(transport: HostTransport, device?: DeviceHeaders) {
    this.transport = transport;
    this.device = device;
  }

  private async request(method: string, path: string, body?: Record<string, Object>): Promise<Record<string, Object>> {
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
    if (response.status < 200 || response.status > 299
      || (message !== undefined && (raw === undefined || Wire.obj(raw, 'card') === undefined))) {
      throw new Error(message ?? `The computer answered with HTTP ${response.status}.`);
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

  async createBoard(name: string): Promise<Board> {
    const body: Record<string, Object> = {};
    body['name'] = name;
    const board = Board.from(Wire.obj(await this.request('POST', '/api/boards', body), 'board'));
    if (board === undefined) {
      throw new Error('The computer returned no board.');
    }
    return board;
  }

  async updateBoard(id: string, patch: Record<string, Object>): Promise<Board> {
    const board = Board.from(Wire.obj(await this.request('PATCH', `/api/boards/${encodeURIComponent(id)}`, patch), 'board'));
    if (board === undefined) {
      throw new Error('The computer returned no board.');
    }
    return board;
  }

  async deleteBoard(id: string): Promise<void> {
    await this.request('DELETE', `/api/boards/${encodeURIComponent(id)}`);
  }

  async createCard(boardId: string, input: { title: string; column: string }): Promise<BoardCard> {
    const body: Record<string, Object> = {};
    body['title'] = input.title;
    body['column'] = input.column;
    return this.card(await this.request('POST', `/api/boards/${encodeURIComponent(boardId)}/cards`, body));
  }

  async updateCard(cardId: string, patch: Record<string, Object>): Promise<BoardCard> {
    return this.card(await this.request('PATCH', `/api/boards/cards/${encodeURIComponent(cardId)}`, patch));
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
