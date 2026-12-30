import { Wire } from '../herdr/HerdrModels';

/** A node from the project tree used by both mobile WorkspaceSheet pages. */
export class WorkspaceFileNode {
  name: string = '';
  path: string = '';
  isDirectory: boolean = false;
  children: WorkspaceFileNode[] = [];

  static list(raw: Record<string, Object>, key: string, parent: string): WorkspaceFileNode[] {
    const nodes: WorkspaceFileNode[] = [];
    for (const item of Wire.list(raw, key)) {
      const name = Wire.str(item, 'name');
      const path = Wire.str(item, 'path')?.replace(/\\/g, '/');
      const type = Wire.str(item, 'type');
      if (name === undefined || name.length === 0 || path === undefined
        || WorkspaceFilePath.encode(path) === undefined || WorkspaceFilePath.parent(path) !== parent
        || (type !== 'directory' && type !== 'file')) {
        continue;
      }
      const node = new WorkspaceFileNode();
      node.name = name;
      node.path = path;
      node.isDirectory = type === 'directory';
      if (node.isDirectory) {
        node.children = WorkspaceFileNode.list(item, 'children', path);
      }
      nodes.push(node);
    }
    return nodes.sort((a: WorkspaceFileNode, b: WorkspaceFileNode): number => {
      if (a.isDirectory !== b.isDirectory) {
        return a.isDirectory ? -1 : 1;
      }
      return a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: 'base' });
    });
  }
}

export class WorkspaceFileTree {
  workspacePath: string = '';
  entries: WorkspaceFileNode[] = [];
  truncated: boolean = false;

  static from(raw: Record<string, Object> | undefined): WorkspaceFileTree | undefined {
    if (raw === undefined || !Array.isArray(raw['files'])) {
      return undefined;
    }
    const tree = new WorkspaceFileTree();
    tree.workspacePath = Wire.str(raw, 'workspacePath') ?? '';
    tree.entries = WorkspaceFileNode.list(raw, 'files', '');
    tree.truncated = Wire.bool(raw, 'truncated') ?? false;
    return tree;
  }

  childrenAt(path: string): WorkspaceFileNode[] | undefined {
    let children = this.entries;
    let prefix = '';
    if (path.length === 0) {
      return children;
    }
    for (const name of path.split('/')) {
      prefix = prefix.length === 0 ? name : `${prefix}/${name}`;
      const folder = children.find((node: WorkspaceFileNode) => node.isDirectory && node.path === prefix);
      if (folder === undefined) {
        return undefined;
      }
      children = folder.children;
    }
    return children;
  }
}

export class WorkspaceFilePath {
  /** REST wildcard paths encode each segment and preserve the folder separators. */
  static encode(path: string): string | undefined {
    if (path.includes('\\') || path.includes('\u0000')) {
      return undefined;
    }
    const segments = path.split('/');
    if (segments.some((segment: string) => segment.length === 0 || segment === '.' || segment === '..')) {
      return undefined;
    }
    return segments.map((segment: string) => encodeURIComponent(segment)).join('/');
  }

  static parent(path: string): string {
    const slash = path.lastIndexOf('/');
    return slash < 0 ? '' : path.substring(0, slash);
  }

  static basename(path: string): string {
    const clean = path.replace(/\\/g, '/').replace(/\/+$/, '');
    return clean.substring(clean.lastIndexOf('/') + 1);
  }

  static kind(name: string): string {
    const dot = name.lastIndexOf('.');
    const ext = dot > 0 ? name.substring(dot + 1).toLowerCase() : '';
    if (['png', 'jpg', 'jpeg', 'gif', 'webp', 'heic', 'heif', 'bmp', 'tiff', 'tif', 'avif'].includes(ext)) {
      return 'image';
    }
    if (ext === 'pdf') {
      return 'pdf';
    }
    if (['md', 'markdown', 'mdx'].includes(ext)) {
      return 'markdown';
    }
    if (['html', 'htm', 'svg'].includes(ext)) {
      return 'page';
    }
    if (['mp4', 'm4v', 'mov', 'mp3', 'm4a', 'wav', 'aac', 'aif', 'aiff', 'caf', 'flac', 'ogg', 'opus'].includes(ext)) {
      return 'media';
    }
    if (['doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'key', 'pages', 'numbers', 'rtf', 'epub'].includes(ext)) {
      return 'document';
    }
    if ([
      'zip', 'tar', 'gz', 'tgz', 'bz2', 'xz', 'zst', '7z', 'rar', 'jar', 'war',
      'apk', 'aab', 'ipa', 'dmg', 'pkg', 'exe', 'msi', 'deb', 'rpm', 'iso', 'img',
      'bin', 'dat', 'wasm', 'so', 'dylib', 'dll', 'o', 'a', 'class', 'pyc',
      'sqlite', 'sqlite3', 'db', 'parquet', 'npy', 'npz', 'pt', 'onnx', 'safetensors',
      'ttf', 'otf', 'woff', 'woff2', 'webm', 'mkv', 'avi', 'psd', 'sketch', 'fig'
    ].includes(ext)) {
      return 'binary';
    }
    return 'text';
  }
}

/** The text route distinguishes an empty file, a truncated read, and an error. */
export class WorkspaceFileContent {
  content: string = '';
  tooLarge: boolean = false;
  truncated: boolean = false;

  static from(raw: Record<string, Object> | undefined): WorkspaceFileContent | undefined {
    if (raw === undefined) {
      return undefined;
    }
    const content = Wire.str(raw, 'content');
    const tooLarge = Wire.bool(raw, 'tooLarge') ?? false;
    if (content === undefined && !tooLarge) {
      return undefined;
    }
    const file = new WorkspaceFileContent();
    file.content = content ?? '';
    file.tooLarge = tooLarge;
    file.truncated = Wire.bool(raw, 'truncated') ?? false;
    return file;
  }
}
