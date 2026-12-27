import { util } from '@kit.ArkTS';
import { HostTransport } from './HostTransport';
import { TunnelHttpResponse } from '../relay/RelayClient';
import { Wire } from '../herdr/HerdrModels';
import { DeviceHeaders } from '../../features/pairing/DeviceIdentity';

/** One file in a folder listing (`GET /api/fs/browse`). */
export class FolderEntry {
  name: string = '';
  path: string = '';
  isDirectory: boolean = false;
}

/** One folder and its entries. */
export class FolderListing {
  path: string = '';
  parent: string | undefined = undefined;
  entries: FolderEntry[] = [];

  static from(raw: Record<string, Object> | undefined): FolderListing | undefined {
    if (raw === undefined) {
      return undefined;
    }
    const listing = new FolderListing();
    listing.path = Wire.str(raw, 'path') ?? '';
    listing.parent = Wire.str(raw, 'parent');
    for (const entry of Wire.list(raw, 'entries')) {
      const name = Wire.str(entry, 'name');
      if (name === undefined || name.length === 0) {
        continue;
      }
      const row = new FolderEntry();
      row.name = name;
      row.path = Wire.str(entry, 'path') ?? '';
      row.isDirectory = Wire.bool(entry, 'isDirectory') ?? false;
      listing.entries.push(row);
    }
    return listing;
  }
}

/** One changed path in a workspace (`GET /api/workspaces/:id/git/status`). */
export class GitChange {
  path: string = '';
  /** `status` on the wire: M, A, D, R, ? … */
  status: string = '';
  staged: boolean = false;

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
 * Port of the routes `android-native/.../artifacts/ArtifactAPI.kt` and
 * `GitAPI.kt` use (`GET /api/fs/browse`, `GET /api/files-abs`,
 * `GET /api/workspaces/:id/git/status|diff`), over the same `HostTransport`
 * as the rest of this client.
 */
export class WorkspaceClient {
  private readonly transport: HostTransport;
  private readonly device: DeviceHeaders | undefined;

  constructor(transport: HostTransport, device?: DeviceHeaders) {
    this.transport = transport;
    this.device = device;
  }

  private headers(json: boolean): Map<string, string> {
    const headers = new Map<string, string>();
    headers.set('accept', 'application/json');
    if (json) {
      headers.set('content-type', 'application/json');
    }
    this.device?.apply(headers);
    return headers;
  }

  private async getText(path: string): Promise<string | undefined> {
    const response: TunnelHttpResponse = await this.transport.fetch('GET', path, this.headers(false));
    if (response.status < 200 || response.status > 299) {
      return undefined;
    }
    try {
      return new util.TextDecoder().decodeToString(response.body);
    } catch (e) {
      return undefined;
    }
  }

  private static query(params: string[]): string {
    return params.length > 0 ? `?${params.join('&')}` : '';
  }

  /** `GET /api/fs/browse` — one folder and its entries. */
  async browse(path: string, showHidden: boolean = false): Promise<FolderListing | undefined> {
    const query = WorkspaceClient.query([
      `path=${encodeURIComponent(path)}`,
      `showHidden=${showHidden ? 'true' : 'false'}`
    ]);
    const text = await this.getText(`/api/fs/browse${query}`);
    if (text === undefined) {
      return undefined;
    }
    return FolderListing.from(Wire.parseObject(text));
  }

  /** `GET /api/files-abs` — one text file's contents. */
  async readFile(path: string, maxBytes: number = 400000): Promise<string | undefined> {
    const query = WorkspaceClient.query([
      `path=${encodeURIComponent(path)}`,
      `maxBytes=${maxBytes}`
    ]);
    const text = await this.getText(`/api/files-abs${query}`);
    if (text === undefined) {
      return undefined;
    }
    const parsed = Wire.parseObject(text);
    if (parsed === undefined) {
      return undefined;
    }
    return Wire.str(parsed, 'content');
  }

  /** `GET /api/workspaces/:id/git/status` — the project's git state. */
  async gitStatus(workspaceId: string): Promise<GitStatus> {
    const text = await this.getText(`/api/workspaces/${encodeURIComponent(workspaceId)}/git/status`);
    if (text === undefined) {
      return new GitStatus();
    }
    return GitStatus.from(Wire.parseObject(text));
  }

  /** `GET /api/workspaces/:id/git/diff` — one path's diff (unified text). */
  async diff(workspaceId: string, path: string, staged: boolean = false): Promise<string> {
    const query = WorkspaceClient.query([
      `path=${encodeURIComponent(path)}`,
      `staged=${staged ? 'true' : 'false'}`
    ]);
    const text = await this.getText(`/api/workspaces/${encodeURIComponent(workspaceId)}/git/diff${query}`);
    if (text === undefined) {
      return '';
    }
    const parsed = Wire.parseObject(text);
    if (parsed === undefined) {
      return text;
    }
    return Wire.str(parsed, 'diff') ?? '';
  }
}
