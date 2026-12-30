import { common } from '@kit.AbilityKit';
import { resourceText } from '../design/SafeText';
import { fileIo } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { Logger } from './Logger';
import { SharedFile } from './ShareInbox';

class VideoPreset {
  long: number;
  short: number;
  videoBitrate: number;
  audioBitrate: number;

  constructor(long: number, short: number, videoBitrate: number, audioBitrate: number) {
    this.long = long;
    this.short = short;
    this.videoBitrate = videoBitrate;
    this.audioBitrate = audioBitrate;
  }
}

class VideoDimensions {
  width: number;
  height: number;

  constructor(width: number, height: number) {
    this.width = width;
    this.height = height;
  }
}

class VideoBytes {
  data: Uint8Array | undefined;
  size: number;

  constructor(data: Uint8Array | undefined, size: number) {
    this.data = data;
    this.size = size;
  }
}

/** A picked library video encoded to a chat-sized MP4. */
export class ChatVideoPicker {
  static readonly MAX_BYTES: number = 15 * 1024 * 1024;

  private static label(context: common.UIAbilityContext, resource: Resource, fallback: string): string {
    return resourceText(context.resourceManager, resource, fallback);
  }

  static async pick(context: common.UIAbilityContext): Promise<SharedFile | undefined> {
    const picker = new photoAccessHelper.PhotoViewPicker();
    const options = new photoAccessHelper.PhotoSelectOptions();
    options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.VIDEO_TYPE;
    options.maxSelectNumber = 1;
    let result: photoAccessHelper.PhotoSelectResult;
    try {
      result = await picker.select(options);
    } catch (_) {
      return undefined;
    }
    if (result.photoUris.length === 0) {
      return undefined;
    }
    if (!canIUse('SystemCapability.Multimedia.Media.AVTranscoder')) {
      throw new Error(ChatVideoPicker.label(context, $r('app.string.chat_video_convert_unavailable'),
        'Video conversion is not available on this device.'));
    }
    const uri = result.photoUris[0];
    const originalName = ChatVideoPicker.filename(uri);
    const dimensions = await ChatVideoPicker.dimensions(context, uri);
    const presets: VideoPreset[] = [
      new VideoPreset(960, 540, 1500000, 96000),
      new VideoPreset(480, 360, 500000, 64000)
    ];
    let converted: boolean = false;
    for (const preset of presets) {
      const output = `${context.cacheDir}/alma-chat-video-${Date.now()}-${Math.floor(Math.random() * 1000000)}.mp4`;
      try {
        await ChatVideoPicker.transcode(uri, output, dimensions.width, dimensions.height,
          preset.long, preset.short, preset.videoBitrate, preset.audioBitrate);
        const exported = ChatVideoPicker.read(output);
        if (exported.size > 0) {
          converted = true;
        }
        const data = exported.data;
        if (data !== undefined && data.length > 0) {
          const video = new SharedFile();
          video.data = data;
          video.mediaType = 'video/mp4';
          video.filename = `${originalName}.mp4`;
          return video;
        }
      } catch (e) {
        Logger.warn(`video export preset failed: ${JSON.stringify(e)}`);
      } finally {
        try { fileIo.unlinkSync(output); } catch (_e) {}
      }
    }
    if (converted) {
      throw new Error(ChatVideoPicker.label(context, $r('app.string.chat_video_too_large'),
        'This video is too long to send. Try a shorter clip.'));
    }
    throw new Error(ChatVideoPicker.label(context, $r('app.string.chat_video_convert_failed'),
      'This video can\'t be converted.'));
  }

  private static async dimensions(context: common.UIAbilityContext, uri: string): Promise<VideoDimensions> {
    let source: fileIo.File | undefined = undefined;
    let extractor: media.AVMetadataExtractor | undefined = undefined;
    try {
      source = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const size = fileIo.statSync(source.fd).size;
      extractor = await media.createAVMetadataExtractor();
      const metadataSource: media.AVFileDescriptor = { fd: source.fd, offset: 0, length: size };
      extractor.fdSrc = metadataSource;
      const metadata = await extractor.fetchMetadata();
      let width = Number(metadata.videoWidth);
      let height = Number(metadata.videoHeight);
      const rotation = Number(metadata.videoOrientation ?? 0);
      if (rotation % 180 !== 0) {
        const swap = width;
        width = height;
        height = swap;
      }
      if (width <= 0 || height <= 0) {
        throw new Error('Could not read the video dimensions.');
      }
      return new VideoDimensions(width, height);
    } catch (e) {
      Logger.warn(`video metadata read failed: ${JSON.stringify(e)}`);
      throw new Error(ChatVideoPicker.label(context, $r('app.string.chat_video_read_failed'), 'The video couldn\'t be read.'));
    } finally {
      if (extractor !== undefined) {
        await extractor.release().catch(() => {});
      }
      if (source !== undefined) {
        try { fileIo.closeSync(source); } catch (_e) {}
      }
    }
  }

  private static async transcode(uri: string, output: string, sourceWidth: number, sourceHeight: number,
    maxLong: number, maxShort: number, videoBitrate: number, audioBitrate: number): Promise<void> {
    let source: fileIo.File | undefined = undefined;
    let destination: fileIo.File | undefined = undefined;
    let transcoder: media.AVTranscoder | undefined = undefined;
    try {
      try {
        source = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      } catch (_) {
        throw new Error('Could not open the selected video.');
      }
      let sourceSize = 0;
      try {
        sourceSize = fileIo.statSync(source.fd).size;
      } catch (_) {
        throw new Error('Could not inspect the selected video.');
      }
      try {
        destination = fileIo.openSync(output,
          fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      } catch (_) {
        throw new Error('Could not prepare the converted video.');
      }
      try {
        transcoder = await media.createAVTranscoder();
      } catch (_) {
        throw new Error('Video conversion is not available on this device.');
      }
      const transcoderSource: media.AVFileDescriptor = { fd: source.fd, offset: 0, length: sourceSize };
      transcoder.fdSrc = transcoderSource;
      transcoder.fdDst = destination.fd;
      const longSide = sourceWidth >= sourceHeight ? sourceWidth : sourceHeight;
      const shortSide = sourceWidth >= sourceHeight ? sourceHeight : sourceWidth;
      const scale = Math.min(1, Math.min(maxLong / longSide, maxShort / shortSide));
      const targetWidth = Math.max(2, Math.floor(sourceWidth * scale / 2) * 2);
      const targetHeight = Math.max(2, Math.floor(sourceHeight * scale / 2) * 2);
      const config: media.AVTranscoderConfig = {
        audioBitrate: audioBitrate,
        audioCodec: media.CodecMimeType.AUDIO_AAC,
        fileFormat: media.ContainerFormatType.CFT_MPEG_4,
        videoBitrate: videoBitrate,
        videoCodec: media.CodecMimeType.VIDEO_AVC
      };
      if (targetWidth >= 240 && targetHeight >= 240) {
        config.videoFrameWidth = targetWidth;
        config.videoFrameHeight = targetHeight;
      }
      const completed = new Promise<void>((resolve, reject) => {
        transcoder?.on('complete', () => { resolve(); });
        transcoder?.on('error', (error: Object) => { reject(error); });
      });
      try {
        await transcoder.prepare(config);
        await transcoder.start();
      } catch (_) {
        throw new Error('Could not convert the selected video.');
      }
      await completed;
    } finally {
      if (transcoder !== undefined) {
        await transcoder.release().catch(() => {});
      }
      if (destination !== undefined) {
        try { fileIo.closeSync(destination); } catch (_e) {}
      }
      if (source !== undefined) {
        try { fileIo.closeSync(source); } catch (_e) {}
      }
    }
  }

  private static read(path: string): VideoBytes {
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      const size = fileIo.statSync(file.fd).size;
      if (size <= 0 || size > ChatVideoPicker.MAX_BYTES) {
        return new VideoBytes(undefined, size);
      }
      const buffer = new ArrayBuffer(size);
      const count = fileIo.readSync(file.fd, buffer);
      return new VideoBytes(count > 0 ? new Uint8Array(buffer, 0, count) : undefined, size);
    } catch (e) {
      Logger.warn(`video transcode output read failed: ${JSON.stringify(e)}`);
      return new VideoBytes(undefined, 0);
    } finally {
      if (file !== undefined) {
        try { fileIo.closeSync(file); } catch (_e) {}
      }
    }
  }

  private static filename(uri: string): string {
    const path = uri.split('?')[0];
    const segment = path.substring(path.lastIndexOf('/') + 1);
    let decoded = segment;
    try { decoded = decodeURIComponent(segment); } catch (_e) {}
    const dot = decoded.lastIndexOf('.');
    const base = dot > 0 ? decoded.substring(0, dot) : decoded;
    return base.length > 0 ? base : 'video';
  }
}
