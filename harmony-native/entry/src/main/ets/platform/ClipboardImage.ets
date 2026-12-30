import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { PickedImage } from './ImagePicker';

interface ClipboardPermissionResult {
  authResults: number[];
}

/** Reads the image record the user explicitly chose to paste from the system clipboard. */
export class ClipboardImage {
  static async read(context: common.Context): Promise<PickedImage | undefined> {
    const systemPasteboard = pasteboard.getSystemPasteboard();
    let mimeTypes: string[] = [];
    try {
      mimeTypes = await systemPasteboard.getMimeTypes();
    } catch (_) {
      mimeTypes = [pasteboard.MIMETYPE_PIXELMAP];
    }
    if (!mimeTypes.includes(pasteboard.MIMETYPE_PIXELMAP)) {
      return undefined;
    }

    const access = abilityAccessCtrl.createAtManager();
    try {
      const permission = await access.requestPermissionsFromUser(context,
        ['ohos.permission.READ_PASTEBOARD'] as Array<Permissions>);
      if (permission.authResults.length > 0 && permission.authResults[0] !== 0) {
        throw new Error('Pasteboard access was denied');
      }
    } catch (_) {
      throw new Error('Pasteboard access was denied');
    }

    let contents: pasteboard.PasteData;
    try {
      contents = await systemPasteboard.getData();
    } catch (_) {
      return undefined;
    }
    for (let index = 0; index < contents.getRecordCount(); index++) {
      let record: pasteboard.PasteDataRecord;
      try {
        record = contents.getRecord(index);
      } catch (_) {
        continue;
      }
      if (record.mimeType !== pasteboard.MIMETYPE_PIXELMAP || record.pixelMap === undefined) {
        continue;
      }

      const packer = image.createImagePacker();
      try {
        let packed: ArrayBuffer;
        try {
          packed = await packer.packToData(record.pixelMap, {
            format: 'image/jpeg',
            quality: 90
          });
        } catch (_) {
          return undefined;
        }
        if (packed.byteLength === 0) {
          continue;
        }
        const picked = new PickedImage();
        picked.data = new Uint8Array(packed);
        picked.mediaType = 'image/jpeg';
        picked.filename = 'clipboard.jpg';
        return picked;
      } finally {
        try {
          await packer.release();
        } catch (e) {
          // The packed bytes are already owned by the composer.
        }
      }
    }
    return undefined;
  }
}
