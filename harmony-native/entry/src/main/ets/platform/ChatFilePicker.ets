import { common } from '@kit.AbilityKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { Logger } from './Logger';
import { ShareInbox, SharedFile } from './ShareInbox';

/** Opens the Harmony document picker and snapshots its temporary URI grants. */
export class ChatFilePicker {
  static async pick(context: common.UIAbilityContext): Promise<SharedFile[]> {
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = ShareInbox.MAX_FILES;
    const uris = await new picker.DocumentViewPicker(context).select(options);
    const files: SharedFile[] = [];
    for (const uri of uris) {
      if (files.length >= ShareInbox.MAX_FILES) {
        break;
      }
      const file = ChatFilePicker.read(uri);
      if (file !== undefined) {
        files.push(file);
      }
    }
    return files;
  }

  private static read(uri: string): SharedFile | undefined {
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const size = fileIo.statSync(file.fd).size;
      if (size <= 0 || size > ShareInbox.MAX_FILE_BYTES) {
        Logger.warn(`skipped chat attachment outside size limit: ${size}`);
        return undefined;
      }
      const buffer = new ArrayBuffer(size);
      const count = fileIo.readSync(file.fd, buffer);
      if (count <= 0) {
        return undefined;
      }
      const name = ChatFilePicker.filename(uri);
      const result = new SharedFile();
      result.data = new Uint8Array(buffer, 0, count);
      result.filename = name;
      result.mediaType = ChatFilePicker.mediaType(name);
      return result;
    } catch (e) {
      Logger.warn(`could not read selected chat attachment: ${JSON.stringify(e)}`);
      return undefined;
    } finally {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (_e) {
          // A failed read may already have closed it.
        }
      }
    }
  }

  private static filename(uri: string): string {
    const withoutQuery = uri.split('?')[0];
    const segment = withoutQuery.substring(withoutQuery.lastIndexOf('/') + 1);
    try {
      return decodeURIComponent(segment) || 'attachment';
    } catch (_e) {
      return segment || 'attachment';
    }
  }

  private static mediaType(filename: string): string {
    const dot = filename.lastIndexOf('.');
    const ext = dot > 0 ? filename.substring(dot + 1).toLowerCase() : '';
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
      default: return 'application/octet-stream';
    }
  }
}
