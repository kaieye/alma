import { Want } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { systemShare } from '@kit.ShareKit';
import { Logger } from './Logger';
import { BotsBase64 } from '../core/networking/BotsClient';

/** Why a shared file has metadata but no bytes available for its composer. */
export type SharedFileError = 'share_file_too_large';

/** One file carried by the Harmony system share target. */
export class SharedFile {
  data: Uint8Array = new Uint8Array(0);
  mediaType: string = 'application/octet-stream';
  filename: string = 'shared-file';
  /** Original size, including when the file is too large to carry. */
  sizeBytes: number = 0;
  /** Set on a visible placeholder when ShareInbox could not carry the file. */
  errorCode: SharedFileError | undefined = undefined;
}

/** Text and files waiting for the app shell to open a composer. */
export class IncomingShare {
  readonly id: string;
  readonly at: number;
  /** Filled by the shell after the reader chooses a destination chat. */
  targetThreadId: string = '';
  text: string = '';
  files: SharedFile[] = [];

  constructor(at: number = Date.now()) {
    this.at = at;
    this.id = `${at}-${Math.floor(Math.random() * 1000000)}`;
  }

  expired(now: number = Date.now()): boolean {
    return now - this.at > ShareInbox.LIFETIME_MS;
  }
}

/** The data URL shape the iOS and Android composers send as file parts. */
export function sharedFileDataUrl(file: SharedFile): string {
  return `data:${file.mediaType};base64,${BotsBase64.encode(file.data)}`;
}

/** Reads a Share Kit Want before its temporary URI permission expires. */
export class ShareInbox {
  static readonly MAX_FILES: number = 10;
  static readonly MAX_FILE_BYTES: number = 20 * 1024 * 1024;
  /** Android `SharedText` drops an unplaced share after ten minutes. */
  static readonly LIFETIME_MS: number = 10 * 60 * 1000;
  private static pending: IncomingShare | undefined = undefined;
  private static listeners: Array<(share: IncomingShare) => void> = [];

  static async accept(want: Want): Promise<void> {
    try {
      const shared = await systemShare.getSharedData(want);
      const result = new IncomingShare();
      const seenText: Set<string> = new Set<string>();
      const seenFiles: Set<string> = new Set<string>();
      for (const record of shared.getRecords()) {
        const utd = record.utd.toLowerCase();
        const content = record.content?.trim() ?? '';
        if (content.length > 0 && (utd.indexOf('text') >= 0 || utd.indexOf('hyperlink') >= 0 || utd.indexOf('html') >= 0)) {
          const text = utd.indexOf('html') >= 0 ? ShareInbox.htmlText(content) : content;
          if (text.length > 0 && !seenText.has(text)) {
            seenText.add(text);
            result.text = result.text.length > 0 ? `${result.text}\n${text}` : text;
          }
        }
        const uri = record.uri?.trim() ?? '';
        if (uri.length === 0 || seenFiles.has(uri) || result.files.length >= ShareInbox.MAX_FILES) {
          continue;
        }
        seenFiles.add(uri);
        const file = ShareInbox.readFile(uri, record.title ?? '', utd);
        if (file !== undefined) {
          result.files.push(file);
        }
      }
      if (result.text.length === 0 && result.files.length === 0) {
        Logger.warn('share contained no readable text or files');
        return;
      }
      ShareInbox.pending = result;
      for (const listener of ShareInbox.listeners) {
        listener(result);
      }
    } catch (e) {
      Logger.warn(`could not read shared content: ${JSON.stringify(e)}`);
    }
  }

  static take(now: number = Date.now()): IncomingShare | undefined {
    const share = ShareInbox.pending;
    ShareInbox.pending = undefined;
    return share !== undefined && !share.expired(now) ? share : undefined;
  }

  static onShare(listener: (share: IncomingShare) => void): () => void {
    ShareInbox.listeners.push(listener);
    return () => {
      const at = ShareInbox.listeners.indexOf(listener);
      if (at >= 0) {
        ShareInbox.listeners.splice(at, 1);
      }
    };
  }

  private static readFile(uri: string, title: string, utd: string): SharedFile | undefined {
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const size = fileIo.statSync(file.fd).size;
      if (size <= 0) {
        Logger.warn(`skipped shared file outside size limit: ${size}`);
        return undefined;
      }
      const filename = ShareInbox.filename(uri, title);
      const mediaType = ShareInbox.mediaType(filename, utd);
      if (size > ShareInbox.MAX_FILE_BYTES) {
        Logger.warn(`shared file is too large to carry: ${size}`);
        const placeholder = new SharedFile();
        placeholder.filename = filename;
        placeholder.mediaType = mediaType;
        placeholder.sizeBytes = size;
        placeholder.errorCode = 'share_file_too_large';
        return placeholder;
      }
      const buffer = new ArrayBuffer(size);
      const read = fileIo.readSync(file.fd, buffer);
      if (read <= 0) {
        return undefined;
      }
      const shared = new SharedFile();
      shared.data = new Uint8Array(buffer, 0, read);
      shared.filename = filename;
      shared.mediaType = mediaType;
      shared.sizeBytes = size;
      return shared;
    } catch (e) {
      Logger.warn(`could not read shared file: ${JSON.stringify(e)}`);
      return undefined;
    } finally {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (e) {
          // A failed read may already have closed it.
        }
      }
    }
  }

  private static filename(uri: string, title: string): string {
    const label = title.trim();
    if (label.length > 0) {
      return label.replace(/[\\/]/g, '_');
    }
    const withoutQuery = uri.split('?')[0];
    const segment = withoutQuery.substring(withoutQuery.lastIndexOf('/') + 1);
    try {
      return decodeURIComponent(segment) || 'shared-file';
    } catch (e) {
      return segment || 'shared-file';
    }
  }

  private static mediaType(filename: string, utd: string): string {
    const ext = filename.substring(filename.lastIndexOf('.') + 1).toLowerCase();
    switch (ext) {
      case 'jpg':
      case 'jpeg': return 'image/jpeg';
      case 'png': return 'image/png';
      case 'gif': return 'image/gif';
      case 'webp': return 'image/webp';
      case 'heic': return 'image/heic';
      case 'pdf': return 'application/pdf';
      case 'txt': return 'text/plain';
      case 'md': return 'text/markdown';
      case 'json': return 'application/json';
      case 'zip': return 'application/zip';
      case 'mp3': return 'audio/mpeg';
      case 'm4a': return 'audio/mp4';
      case 'wav': return 'audio/wav';
      case 'mp4': return 'video/mp4';
      case 'mov': return 'video/quicktime';
    }
    if (utd.indexOf('image') >= 0) {
      return 'image/*';
    }
    if (utd.indexOf('text') >= 0) {
      return 'text/plain';
    }
    return 'application/octet-stream';
  }

  private static htmlText(html: string): string {
    return html.replace(/<script[\s\S]*?<\/script>/gi, ' ')
      .replace(/<style[\s\S]*?<\/style>/gi, ' ')
      .replace(/<br\s*\/?\s*>/gi, '\n')
      .replace(/<\/p\s*>/gi, '\n')
      .replace(/<[^>]+>/g, ' ')
      .replace(/&nbsp;/gi, ' ')
      .replace(/&amp;/gi, '&')
      .replace(/&lt;/gi, '<')
      .replace(/&gt;/gi, '>')
      .replace(/&quot;/gi, '"')
      .replace(/&#39;/gi, "'")
      .replace(/[ \t]+/g, ' ')
      .trim();
  }
}
