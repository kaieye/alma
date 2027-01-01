import { common } from '@kit.AbilityKit';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { systemShare } from '@kit.ShareKit';

/** A file fetched from the paired computer and ready to save or share. */
export class WorkspaceExportFile {
  readonly name: string;
  readonly bytes: Uint8Array;

  constructor(name: string, bytes: Uint8Array) {
    this.name = WorkspaceFileTransfer.safeName(name);
    this.bytes = bytes;
  }
}

/** File copy, save and share operations at the platform seam. */
export class WorkspaceFileTransfer {
  static safeName(value: string): string {
    const normalized = value.replace(/\\/g, '/');
    const name = normalized.substring(normalized.lastIndexOf('/') + 1)
      .replace(/[\u0000-\u001f]/g, '_').trim();
    return name.length > 0 && name !== '.' && name !== '..' ? name : 'file';
  }

  /** Unique names preserve the extension and the source ordering. */
  static uniqueNames(names: string[]): string[] {
    const used = new Set<string>();
    const result: string[] = [];
    for (const raw of names) {
      const name = WorkspaceFileTransfer.safeName(raw);
      const dot = name.lastIndexOf('.');
      const base = dot > 0 ? name.substring(0, dot) : name;
      const suffix = dot > 0 ? name.substring(dot) : '';
      let candidate = name;
      let index = 2;
      while (used.has(candidate.toLocaleLowerCase())) {
        candidate = `${base} ${index}${suffix}`;
        index += 1;
      }
      used.add(candidate.toLocaleLowerCase());
      result.push(candidate);
    }
    return result;
  }

  /** Writes a byte-for-byte copy to the app cache and returns its local path. */
  static cacheFile(context: common.UIAbilityContext, name: string, bytes: Uint8Array): string {
    const directory = `${context.cacheDir}/workspace-preview`;
    try {
      let exists = false;
      try {
        exists = fileIo.accessSync(directory);
      } catch (_) {
        exists = false;
      }
      if (!exists) {
        try {
          fileIo.mkdirSync(directory);
        } catch (_) {
          if (!fileIo.accessSync(directory)) {
            throw new Error('Could not create the workspace preview folder.');
          }
        }
      }
    } catch (_e) {
      throw new Error('Could not create the workspace preview folder.');
    }
    const path = `${directory}/${Date.now()}-${Math.floor(Math.random() * 1000000)}-${WorkspaceFileTransfer.safeName(name)}`;
    WorkspaceFileTransfer.write(path, bytes);
    return path;
  }

  /**
   * Opens HarmonyOS's document save picker and writes the selected workspace
   * files into the returned URIs. Returns false when the user cancels.
   */
  static async save(context: common.UIAbilityContext, files: WorkspaceExportFile[]): Promise<boolean> {
    if (files.length === 0) {
      return false;
    }
    const names = WorkspaceFileTransfer.uniqueNames(files.map((file: WorkspaceExportFile) => file.name));
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = names;
    const destinations = await new picker.DocumentViewPicker(context).save(options);
    if (destinations.length === 0) {
      return false;
    }
    if (destinations.length !== files.length) {
      throw new Error('The file picker returned an unexpected number of files.');
    }
    for (let index = 0; index < files.length; index += 1) {
      WorkspaceFileTransfer.write(destinations[index], files[index].bytes);
    }
    return true;
  }

  /** Copies workspace files as URI records, so another app can paste the files themselves. */
  static async copy(context: common.UIAbilityContext, files: WorkspaceExportFile[]): Promise<void> {
    if (files.length === 0) {
      return;
    }
    const names = WorkspaceFileTransfer.uniqueNames(files.map((file: WorkspaceExportFile) => file.name));
    const paths: string[] = [];
    for (let index = 0; index < files.length; index += 1) {
      paths.push(WorkspaceFileTransfer.cacheFile(context, names[index], files[index].bytes));
    }
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_URI,
      fileUri.getUriFromPath(paths[0]));
    for (let index = 1; index < paths.length; index += 1) {
      data.addRecord(pasteboard.createRecord(pasteboard.MIMETYPE_TEXT_URI,
        fileUri.getUriFromPath(paths[index])));
    }
    try {
      await pasteboard.getSystemPasteboard().setData(data);
    } catch (e) {
      throw new Error(e instanceof Error ? e.message : 'Could not copy the selected files.');
    }
  }

  /** Shares file URIs through HarmonyOS Share Kit. */
  static async share(context: common.UIAbilityContext, files: WorkspaceExportFile[]): Promise<void> {
    if (files.length === 0) {
      return;
    }
    if (!canIUse('SystemCapability.Collaboration.SystemShare')) {
      throw new Error('File sharing is not available on this device.');
    }
    const names = WorkspaceFileTransfer.uniqueNames(files.map((file: WorkspaceExportFile) => file.name));
    const sharedPaths: string[] = [];
    for (let index = 0; index < files.length; index += 1) {
      sharedPaths.push(WorkspaceFileTransfer.cacheFile(context, names[index], files[index].bytes));
    }
    const first = WorkspaceFileTransfer.shareRecord(sharedPaths[0], names[0]);
    const data = new systemShare.SharedData(first);
    for (let index = 1; index < sharedPaths.length; index += 1) {
      try {
        data.addRecord(WorkspaceFileTransfer.shareRecord(sharedPaths[index], names[index]));
      } catch (_) {
        throw new Error('Could not prepare the shared files.');
      }
    }
    try {
      await new systemShare.ShareController(data).show(context, {});
    } catch (e) {
      throw new Error(e instanceof Error ? e.message : 'Could not open sharing.');
    }
  }

  private static shareRecord(path: string, name: string): systemShare.SharedRecord {
    const dot = name.lastIndexOf('.');
    const ext = dot > 0 ? name.substring(dot) : '';
    const type = ext.length > 0
      ? uniformTypeDescriptor.getUniformDataTypeByFilenameExtension(ext, uniformTypeDescriptor.UniformDataType.FILE)
      : uniformTypeDescriptor.UniformDataType.FILE;
    return {
      utd: type,
      uri: fileUri.getUriFromPath(path),
      title: name
    };
  }

  private static write(path: string, bytes: Uint8Array): void {
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(path,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      const buffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
      const written = fileIo.writeSync(file.fd, buffer);
      if (written !== bytes.byteLength) {
        throw new Error('The file could not be written completely.');
      }
    } catch (e) {
      throw new Error(e instanceof Error ? e.message : 'The file could not be written.');
    } finally {
      if (file !== undefined) {
        try { fileIo.closeSync(file.fd); } catch (_) {}
      }
    }
  }
}
