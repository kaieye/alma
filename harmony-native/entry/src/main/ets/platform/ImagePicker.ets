import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { camera, cameraPicker } from '@kit.CameraKit';
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { Logger } from './Logger';

/**
 * One image picked from the system photo picker, held in memory until it is
 * uploaded to the host (`POST /api/attachments/image`).
 */
export class PickedImage {
  data: Uint8Array = new Uint8Array(0);
  mediaType: string = 'image/jpeg';
  filename: string = '';
}

/**
 * The system image picker: HarmonyOS's PhotoViewPicker (`@kit.MediaLibraryKit`),
 * the equivalent of Android's `PickVisualMedia` and iOS's `PHPickerViewController`.
 *
 * The picker needs no storage permission of its own: the returned URIs grant
 * temporary read access, so the bytes are read through `fileIo` straight away.
 * Port of the image pick path in `android-native/.../chat/ChatView.kt` and
 * `ios-native/Alma/Chat/ChatView.swift` (pick, then `uploadImage`).
 */
export class ImagePicker {
  /** Lets the user pick one image; undefined when they cancel or it fails. */
  static async pick(): Promise<PickedImage | undefined> {
    try {
      const picker = new photoAccessHelper.PhotoViewPicker();
      const options = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = 1;
      const result = await picker.select(options);
      if (result.photoUris.length === 0) {
        return undefined;
      }
      const uri = result.photoUris[0];
      const filename = ImagePicker.filenameOf(uri);
      const data = ImagePicker.readBytes(uri);
      if (data.length === 0) {
        return undefined;
      }
      const picked = new PickedImage();
      picked.data = data;
      picked.filename = filename;
      picked.mediaType = ImagePicker.mediaTypeOf(filename);
      return picked;
    } catch (e) {
      Logger.warn(`image picker failed: ${JSON.stringify(e)}`);
      return undefined;
    }
  }

  /** Takes a photo in Harmony's system camera picker and snapshots its URI. */
  static async capture(context: common.Context): Promise<PickedImage | undefined> {
    try {
      const profile: cameraPicker.PickerProfile = {
        cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK
      };
      const result = await cameraPicker.pick(context,
        [cameraPicker.PickerMediaType.PHOTO], profile);
      if (result.resultCode !== 0 || result.resultUri.length === 0) {
        return undefined;
      }
      const filename = ImagePicker.filenameOf(result.resultUri);
      const data = ImagePicker.readBytes(result.resultUri);
      if (data.length === 0) {
        return undefined;
      }
      const picked = new PickedImage();
      picked.data = data;
      const ext = filename.substring(filename.lastIndexOf('.') + 1).toLowerCase();
      const supported = ['jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic', 'heif'];
      picked.filename = supported.indexOf(ext) >= 0 ? filename : 'photo.jpg';
      picked.mediaType = ImagePicker.mediaTypeOf(picked.filename);
      return picked;
    } catch (e) {
      Logger.warn(`camera capture failed: ${JSON.stringify(e)}`);
      return undefined;
    }
  }

  /** Reads the whole file behind a picker URI. */
  private static readBytes(uri: string): Uint8Array {
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const stat = fileIo.statSync(file.fd);
      const size = stat.size;
      if (size <= 0) {
        return new Uint8Array(0);
      }
      const buffer = new ArrayBuffer(size);
      const read = fileIo.readSync(file.fd, buffer);
      return new Uint8Array(buffer, 0, read);
    } catch (e) {
      Logger.warn(`could not read picked image: ${JSON.stringify(e)}`);
      return new Uint8Array(0);
    } finally {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (e) {
          // already closed
        }
      }
    }
  }

  /** The file name behind a picker URI (the last path segment, decoded). */
  private static filenameOf(uri: string): string {
    const withoutQuery = uri.split('?')[0];
    const segment = withoutQuery.substring(withoutQuery.lastIndexOf('/') + 1);
    if (segment.length === 0) {
      return 'image.jpg';
    }
    try {
      return decodeURIComponent(segment);
    } catch (e) {
      return segment;
    }
  }

  /** The media type from the file name's extension, defaulting to JPEG. */
  private static mediaTypeOf(filename: string): string {
    const dot = filename.lastIndexOf('.');
    const ext = dot >= 0 ? filename.substring(dot + 1).toLowerCase() : '';
    switch (ext) {
      case 'png':
        return 'image/png';
      case 'gif':
        return 'image/gif';
      case 'webp':
        return 'image/webp';
      case 'bmp':
        return 'image/bmp';
      case 'heic':
        return 'image/heic';
      case 'heif':
        return 'image/heif';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      default:
        return 'image/jpeg';
    }
  }
}
