import { HostTransport } from './HostTransport';
import { TunnelHttpResponse } from '../relay/RelayClient';
import { Wire } from '../herdr/HerdrModels';
import { Utf8 } from '../markdown/Utf8';
import { WorkspaceFileTree, WorkspaceFileContent, WorkspaceFilePath } from '../workspace/WorkspaceFiles';
import { WorkspaceChangeGroup } from '../workspace/WorkspaceFileChanges';
import { DeviceHeaders } from '../../features/pairing/DeviceIdentity';
import { Workspace } from './AlmaApi';

export class WorkspaceRequestError extends Error {
  readonly status: number;

  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

/** One changed path in a workspace (`GET /api/workspaces/:id/git/status`). */
export class GitChange {
  path: string = '';
  /** New hosts send descriptive status names. Older hosts send porcelain letters. */
  status: string = '';
  staged: boolean = false;

  letter(): string {
    switch (this.status) {
      case 'modified': return 'M';
      case 'added': return 'A';
      case 'deleted': return 'D';
      case 'renamed': return 'R';
      case 'copied': return 'C';
      case 'untracked': return '?';
      case 'conflicted': return 'U';
      default: return this.status || '?';
    }
  }

  isUntracked(): boolean {
    return this.status === 'untracked' || this.status === '?' || this.status === '??';
  }

  static from(raw: Record<string, Object> | undefined, staged: boolean): GitChange | undefined {
    if (raw === undefined) {
      return undefined;
    }
    const path = Wire.str(raw, 'path');
    if (path === undefined || path.length === 0) {
      return undefined;
    }
    const change = new GitChange();
    change.path = path;
    change.status = Wire.str(raw, 'status') ?? '';
    change.staged = staged;
    return change;
  }
}

export class WorkspaceCommit {
  hash: string = '';
  shortHash: string = '';
  subject: string = '';
  date: string = '';

  static from(raw: Record<string, Object>): WorkspaceCommit | undefined {
    const hash = Wire.str(raw, 'hash');
    if (!hash) {
      return undefined;
    }
    const commit = new WorkspaceCommit();
    commit.hash = hash;
    commit.shortHash = Wire.str(raw, 'shortHash') || hash.substring(0, 7);
    commit.subject = (Wire.str(raw, 'message') ?? '').split('\n')[0];
    commit.date = Wire.str(raw, 'date') ?? '';
    return commit;
  }
}

export enum WorkspaceGitAction {
  Stage = 'stage',
  Unstage = 'unstage',
  StageAll = 'stage-all',
  UnstageAll = 'unstage-all',
  Discard = 'discard',
  Commit = 'commit',
  GenerateMessage = 'generate-commit-message',
  Push = 'push',
  Pull = 'pull',
  Fetch = 'fetch'
}

/** A workspace's git state, as Android's `GitStatus`. */
export class GitStatus {
  isGitRepo: boolean = false;
  branch: string = '';
  upstream: string = '';
  ahead: number = 0;
  behind: number = 0;
  staged: GitChange[] = [];
  unstaged: GitChange[] = [];
  conflicted: GitChange[] = [];

  static from(raw: Record<string, Object> | undefined): GitStatus {
    const status = new GitStatus();
    if (raw === undefined) {
      return status;
    }
    status.isGitRepo = Wire.bool(raw, 'isGitRepo') ?? false;
    status.branch = Wire.str(raw, 'branch') ?? '';
    status.upstream = Wire.str(raw, 'upstream') ?? '';
    status.ahead = Wire.num(raw, 'ahead') ?? 0;
    status.behind = Wire.num(raw, 'behind') ?? 0;
    for (const entry of Wire.list(raw, 'staged')) {
      const change = GitChange.from(entry, true);
      if (change !== undefined) {
        status.staged.push(change);
      }
    }
    for (const entry of Wire.list(raw, 'unstaged')) {
      const change = GitChange.from(entry, false);
      if (change !== undefined) {
        status.unstaged.push(change);
      }
    }
    for (const entry of Wire.list(raw, 'conflicted')) {
      const change = GitChange.from(entry, false);
      if (change !== undefined) {
        status.conflicted.push(change);
      }
    }
    return status;
  }

  /** Every changed path, staged first (the Changes list's rows). */
  changes(): GitChange[] {
    return this.staged.concat(this.unstaged).concat(this.conflicted);
  }
}

/**
 * The workspace surface of one chat's project: the folder listing, file
 * contents, and the project's git status and diffs.
 *
 * Project-relative routes from the iOS and Android ArtifactAPI, over the
 * same paired HostTransport as the rest of this client.
 */
export class WorkspaceClient {
  private readonly transport: HostTransport;
  private readonly device: DeviceHeaders | undefined;

  constructor(transport: HostTransport, device?: DeviceHeaders) {
    this.transport = transport;
    this.device = device;
  }

  private headers(accept: string = 'application/json'): Map<string, string> {
    const headers = new Map<string, string>();
    headers.set('accept', accept);
    this.device?.apply(headers);
    return headers;
  }

  private static query(params: string[]): string {
    return params.length > 0 ? `?${params.join('&')}` : '';
  }

  private async request(path: string, accept: string = 'application/json',
    payload?: Record<string, Object>): Promise<Uint8Array> {
    const headers = this.headers(accept);
    if (payload !== undefined) {
      headers.set('content-type', 'application/json');
    }
    const response: TunnelHttpResponse = payload === undefined
      ? await this.transport.fetch('GET', path, headers)
      : await this.transport.fetch('POST', path, headers, Utf8.encode(JSON.stringify(payload)));
    if (response.status < 200 || response.status > 299) {
      if (response.status === 0) {
        throw new WorkspaceRequestError(0, 'Could not reach your computer.');
      }
      const raw = Wire.parseObject(Utf8.decode(response.body));
      const detail = raw !== undefined ? Wire.str(raw, 'error') : undefined;
      throw new WorkspaceRequestError(response.status, detail ?? `The computer returned HTTP ${response.status}.`);
    }
    return response.body;
  }

  async files(workspaceId: string, showHidden: boolean, refresh: boolean = false): Promise<WorkspaceFileTree> {
    const query = `?showHiddenFiles=${showHidden}${refresh ? '&refresh=true' : ''}`;
    const bytes = await this.request(`/api/workspaces/${encodeURIComponent(workspaceId)}/files${query}`);
    const tree = WorkspaceFileTree.from(Wire.parseObject(Utf8.decode(bytes)));
    if (tree === undefined) {
      throw new Error('The computer returned an invalid file list.');
    }
    return tree;
  }

  private fileRoute(workspaceId: string, path: string, route: string): string {
    const encoded = WorkspaceFilePath.encode(path);
    if (encoded === undefined) {
      throw new Error('Invalid project file path.');
    }
    return `/api/workspaces/${encodeURIComponent(workspaceId)}/${route}/${encoded}`;
  }

  async fileContent(workspaceId: string, path: string): Promise<WorkspaceFileContent> {
    const bytes = await this.request(`${this.fileRoute(workspaceId, path, 'files')}?maxBytes=400000`);
    const preview = WorkspaceFileContent.from(Wire.parseObject(Utf8.decode(bytes)));
    if (preview === undefined) {
      throw new Error('The computer returned an invalid file preview.');
    }
    return preview;
  }

  fileBytes(workspaceId: string, path: string): Promise<Uint8Array> {
    return this.request(this.fileRoute(workspaceId, path, 'files-binary'), 'application/octet-stream');
  }

  async threadChanges(threadId: string): Promise<WorkspaceChangeGroup[]> {
    const bytes = await this.request(`/api/threads/${encodeURIComponent(threadId)}/file-writes`);
    const payload = Wire.parseObject(Utf8.decode(bytes));
    if (payload === undefined || !Array.isArray(payload['fileWrites'])) {
      throw new Error('The computer returned an invalid file change history.');
    }
    return WorkspaceChangeGroup.group(Wire.list(payload, 'fileWrites'));
  }

  async startStaticPreview(workspaceId: string, path: string): Promise<string> {
    if (WorkspaceFilePath.encode(path) === undefined) {
      throw new Error('Invalid project file path.');
    }
    const payload: Record<string, Object> = {};
    payload['staticOnly'] = true;
    payload['entryFile'] = path;
    const headers = this.headers();
    headers.set('content-type', 'application/json');
    const route = `/api/workspaces/${encodeURIComponent(workspaceId)}/preview/start`;
    const response = await this.transport.fetch('POST', route, headers, Utf8.encode(JSON.stringify(payload)));
    const parsed = Wire.parseObject(Utf8.decode(response.body));
    const url = parsed !== undefined ? Wire.str(parsed, 'url') : undefined;
    if (response.status >= 200 && response.status < 300 && url !== undefined && /^https?:\/\//i.test(url)) {
      return url;
    }
    const detail = parsed !== undefined ? (Wire.str(parsed, 'lastError') ?? Wire.str(parsed, 'error')) : undefined;
    throw new WorkspaceRequestError(response.status, detail ?? 'Could not start a project preview on your computer.');
  }

  /** `GET /api/workspaces/:id/git/status` — the project's git state. */
  async gitStatus(workspaceId: string): Promise<GitStatus> {
    const raw = Wire.parseObject(Utf8.decode(await this.request(this.gitRoute(workspaceId, 'status'))));
    if (raw === undefined || Wire.bool(raw, 'isGitRepo') === undefined) {
      throw new Error('The computer returned invalid Git status.');
    }
    return GitStatus.from(raw);
  }

  /** `GET /api/workspaces/:id/git/diff` — one path's diff (unified text). */
  async diff(workspaceId: string, path: string, staged: boolean = false): Promise<string> {
    const query = WorkspaceClient.query([
      `path=${encodeURIComponent(path)}`,
      `staged=${staged ? 'true' : 'false'}`
    ]);
    const text = Utf8.decode(await this.request(this.gitRoute(workspaceId, 'diff') + query));
    const parsed = Wire.parseObject(text);
    if (parsed === undefined) {
      return text;
    }
    return Wire.str(parsed, 'diff') ?? '';
  }

  async resolveWorkspace(folder: string): Promise<Workspace> {
    const body: Record<string, Object> = {};
    body['path'] = folder;
    const raw = Wire.parseObject(Utf8.decode(await this.request('/api/workspaces/resolve-path', 'application/json', body)));
    if (raw === undefined || !Wire.str(raw, 'id')) {
      throw new Error('The computer returned an invalid workspace.');
    }
    const workspace = new Workspace();
    workspace.id = Wire.str(raw, 'id') ?? '';
    workspace.path = Wire.str(raw, 'path') ?? folder;
    workspace.name = Wire.str(raw, 'name') ?? '';
    return workspace;
  }

  async gitLog(workspaceId: string): Promise<WorkspaceCommit[]> {
    const raw = Wire.parseObject(Utf8.decode(await this.request(this.gitRoute(workspaceId, 'log') + '?limit=10')));
    if (raw === undefined || !Array.isArray(raw['commits'])) {
      throw new Error('The computer returned an invalid commit log.');
    }
    const commits: WorkspaceCommit[] = [];
    for (const row of Wire.list(raw, 'commits')) {
      const commit = WorkspaceCommit.from(row);
      if (commit !== undefined) {
        commits.push(commit);
      }
    }
    return commits;
  }

  async gitRemotes(workspaceId: string): Promise<string[]> {
    const raw = Wire.parseObject(Utf8.decode(await this.request(this.gitRoute(workspaceId, 'remotes'))));
    if (raw === undefined || !Array.isArray(raw['remotes'])) {
      throw new Error('The computer returned an invalid Git remote list.');
    }
    return Wire.list(raw, 'remotes').map((row: Record<string, Object>) => Wire.str(row, 'name') ?? '')
      .filter((name: string) => name.length > 0);
  }

  async gitAction(workspaceId: string, action: WorkspaceGitAction,
    body: Record<string, Object> = {}): Promise<string> {
    const bytes = await this.request(this.gitRoute(workspaceId, action), 'application/json', body);
    const result = Wire.parseObject(Utf8.decode(bytes));
    if (result === undefined) {
      throw new Error('The computer returned an invalid Git response. Refresh and check the result.');
    }
    if (Wire.bool(result, 'success') === false) {
      throw new Error(Wire.str(result, 'error') || 'Git could not complete the operation.');
    }
    return Wire.str(result, 'message') ?? '';
  }

  private gitRoute(workspaceId: string, route: string): string {
    return `/api/workspaces/${encodeURIComponent(workspaceId)}/git/${route}`;
  }
}
