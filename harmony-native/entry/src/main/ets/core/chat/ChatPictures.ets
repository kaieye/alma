import { MessageAttachment } from '../networking/AlmaApi';

/** One picture in a chat, including the host's joined view of a split tall image. */
export class ChatPicture {
  readonly url: string;
  readonly filename: string;
  readonly mediaType: string;
  readonly parts: string[];
  readonly firstIndex: number;

  constructor(url: string, filename: string, mediaType: string, parts: string[] = [], firstIndex: number = -1) {
    this.url = url;
    this.filename = filename;
    this.mediaType = mediaType;
    this.parts = parts;
    this.firstIndex = firstIndex;
  }
}

class SplitPictureName {
  base: string;
  index: number;
  count: number;

  constructor(base: string, index: number, count: number) {
    this.base = base;
    this.index = index;
    this.count = count;
  }
}

/**
 * A tall screenshot may arrive as 2–8 overlapping "name (i of n).jpg/png"
 * gallery-cache files. Match the iOS and Android clients: show one joined
 * picture when all adjacent parts agree, and keep each file when the set is
 * incomplete or is not a host gallery-cache URL.
 */
export class ChatPictures {
  private static readonly CACHE: string = '/api/gallery/cache/';

  static all(files: MessageAttachment[]): ChatPicture[] {
    const result: ChatPicture[] = [];
    let index = 0;
    while (index < files.length) {
      const picture = ChatPictures.at(files, index);
      if (picture === undefined) {
        index += 1;
        continue;
      }
      if (picture.firstIndex < 0 || picture.firstIndex === index) {
        result.push(picture);
      }
      index += picture.parts.length > 0 && picture.firstIndex === index ? picture.parts.length : 1;
    }
    return result;
  }

  /** Picture represented by files[index], even if it is a later split part. */
  static at(files: MessageAttachment[], index: number): ChatPicture | undefined {
    const own = files[index];
    if (own === undefined || !own.mediaType.startsWith('image/')) {
      return undefined;
    }
    const name = ChatPictures.cutName(own.filename);
    if (name === undefined) {
      return new ChatPicture(own.url, own.filename, own.mediaType);
    }
    const firstIndex = index - name.index + 1;
    if (name.count < 2 || name.count > 8 || firstIndex < 0 || firstIndex + name.count > files.length) {
      return new ChatPicture(own.url, own.filename, own.mediaType);
    }

    const urls: string[] = [];
    for (let partIndex = 0; partIndex < name.count; partIndex += 1) {
      const part = files[firstIndex + partIndex];
      const partName = part === undefined ? undefined : ChatPictures.cutName(part.filename);
      if (part === undefined || !part.mediaType.startsWith('image/') || partName === undefined ||
        partName.base !== name.base || partName.index !== partIndex + 1 || partName.count !== name.count ||
        part.url.length === 0) {
        return new ChatPicture(own.url, own.filename, own.mediaType);
      }
      urls.push(part.url);
    }

    const cacheAt = urls[0].indexOf(ChatPictures.CACHE);
    if (cacheAt < 0) {
      return new ChatPicture(own.url, own.filename, own.mediaType);
    }
    const prefix = urls[0].substring(0, cacheAt + ChatPictures.CACHE.length);
    const stored: string[] = [];
    for (const url of urls) {
      if (!url.startsWith(prefix)) {
        return new ChatPicture(own.url, own.filename, own.mediaType);
      }
      const path = url.substring(prefix.length);
      if (path.length === 0 || /[\/?#%,]/.test(path)) {
        return new ChatPicture(own.url, own.filename, own.mediaType);
      }
      stored.push(path);
    }
    const first = files[firstIndex];
    return new ChatPicture(`${prefix}joined/${stored.join(',')}`, first.filename, first.mediaType, urls, firstIndex);
  }

  private static cutName(value: string): SplitPictureName | undefined {
    const match = /^(.*) \((\d+) of (\d+)\)\.(?:jpg|png)$/i.exec(value);
    if (match === null) {
      return undefined;
    }
    const index = Number(match[2]);
    const count = Number(match[3]);
    if (!Number.isInteger(index) || !Number.isInteger(count) || index < 1 || index > count) {
      return undefined;
    }
    return new SplitPictureName(match[1], index, count);
  }
}
