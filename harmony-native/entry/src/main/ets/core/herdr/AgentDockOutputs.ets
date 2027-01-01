// The files a herdr chat made, and the files an agent sends the user with
// `alma send file|photo|widget …` (electron/herdr/send-skill.ts): what its
// calls wrote or edited and what it sent, newest first, each once; and its
// subagents, newest first.
//
// Port of `ios-native/Alma/Agents/AgentDockModel.swift` (HerdrOutputs) +
// `AgentSentFiles.swift` (HerdrSent) and
// `android-native/.../agents/AgentDockModel.kt` + `AgentSentFiles.kt`.
// Pure logic (no ArkUI), so it runs on the host test previewer too.

import { ChatDays } from '../threads/ChatDays';
import { AgentDockChanges, AgentDockPaths } from './AgentDockChanges';
import {
  AgentChatItem,
  AgentChatKind,
  HerdrToolCall,
  Wire
} from './HerdrModels';

/** One file an `alma send` gave the user; a widget's is a page to draw,
 *  titled by the words after its path. Port of `HerdrSent.Sent`. */
export class HerdrSentItem {
  path: string = '';
  widget: boolean = false;
  title: string = '';
}

/**
 * The files a finished, successful shell call sends with
 * `alma send file|photo|widget …`: absolute paths cleaned (`filepath.Clean`)
 * and `~/…` kept as written (the computer expands `~`), in order. Reads a
 * command as SentFiles does on the computer (port of Android's `HerdrSent`).
 */
export class HerdrSent {
  private static readonly KINDS: string[] = [
    'file', 'document', 'doc', 'photo', 'image', 'audio', 'music', 'video', 'widget'
  ];
  private static readonly OPS: string[] = ['&&', '||', ';', '|'];

  /** The files a finished, successful shell call sent, in order. */
  static files(tool: HerdrToolCall | undefined): string[] {
    return HerdrSent.sends(tool).map((sent: HerdrSentItem) => sent.path);
  }

  /** What a finished, successful shell call sent, in order. */
  static sends(tool: HerdrToolCall | undefined): HerdrSentItem[] {
    if (tool === undefined || !tool.done || tool.name !== 'Bash') {
      return [];
    }
    const command = Wire.str(tool.input, 'command');
    const stated = HerdrSent.output(tool.result);
    if (stated.length === 0) {
      return tool.isError || command === undefined ? [] : HerdrSent.parse(command);
    }
    if (!stated.some((sent: HerdrSentItem) => sent.widget)) return stated;
    const named = command === undefined ? [] : HerdrSent.parse(command);
    const askedForWidget = command?.includes('send widget') ?? false;
    for (const sent of stated) {
      if (!sent.widget) continue;
      sent.widget = askedForWidget;
      const title = named.find((entry: HerdrSentItem) => entry.widget && entry.path === sent.path)?.title;
      if (title !== undefined) sent.title = title;
    }
    return stated;
  }

  /** Successful `alma send` output is authoritative, even for a script. */
  private static output(output: string): HerdrSentItem[] {
    if (!output.includes('their Alma chat')) return [];
    const fileEnd = ' to the user: it shows in their Alma chat as a file they can open.';
    const widgetEnd = ' to the user: their Alma chat draws it as a live widget.';
    const out: HerdrSentItem[] = [];
    for (const rawLine of output.split(/\r?\n/)) {
      const line = rawLine.trimEnd();
      const prefix = '✅ Sent ';
      if (!line.startsWith(prefix)) continue;
      const body = line.substring(prefix.length);
      const widget = body.endsWith(widgetEnd);
      if (!widget && !body.endsWith(fileEnd)) continue;
      const path = body.substring(0, body.length - (widget ? widgetEnd.length : fileEnd.length));
      if (!HerdrSent.isAbsolute(path)) continue;
      const sent = new HerdrSentItem();
      sent.path = path.startsWith('/') ? HerdrSent.clean(path) : path;
      sent.widget = widget;
      out.push(sent);
    }
    return out;
  }

  /** What a shell command sends, in order. */
  static parse(cmd: string): HerdrSentItem[] {
    if (cmd.indexOf('send') < 0) {
      return [];
    }
    const words = HerdrSent.shellWords(cmd);
    const ops = HerdrSent.OPS;
    const kinds = HerdrSent.KINDS;
    const out: HerdrSentItem[] = [];
    let i = 0;
    while (i + 2 < words.length) {
      const w = words[i];
      const at = i;
      i++;
      if ((w !== 'alma' && !w.endsWith('/alma')) || words[at + 1] !== 'send') {
        continue;
      }
      // A command, not a word of another's.
      if (at > 0 && ops.indexOf(words[at - 1]) < 0) {
        continue;
      }
      const kind = words[at + 2];
      if (kinds.indexOf(kind) < 0) {
        continue;
      }
      const widget = kind === 'widget';
      let j = at + 3;
      while (j < words.length) {
        const a = words[j];
        if (ops.indexOf(a) >= 0) {
          break;
        }
        if (a === '--chat' || a === '--thread' || a === '--text') {
          j += 2;
          continue;
        }
        if (!HerdrSent.isAbsolute(a)) break;
        const path = a.startsWith('/') ? HerdrSent.clean(a) : a;
        const sent = new HerdrSentItem();
        sent.path = path;
        sent.widget = widget;
        if (widget) {
          const wordsAfter: string[] = [];
          for (let k = j + 1; k < words.length && ops.indexOf(words[k]) < 0; k++) {
            wordsAfter.push(words[k]);
          }
          sent.title = wordsAfter.join(' ');
        }
        out.push(sent);
        break;
      }
    }
    return out;
  }

  /** filepath.Clean for an absolute path. */
  static clean(p: string): string {
    const out: string[] = [];
    for (const seg of p.split('/')) {
      if (seg.length === 0 || seg === '.') {
        continue;
      }
      if (seg === '..') {
        if (out.length > 0) {
          out.pop();
        }
        continue;
      }
      out.push(seg);
    }
    return '/' + out.join('/');
  }

  /** Splits a command line as a shell would its words: quotes and
   *  backslashes, with && || ; | and newlines words of their own. */
  static shellWords(s: string): string[] {
    const words: string[] = [];
    let b = '';
    let inWord = false;
    const flush = (): void => {
      if (inWord) {
        words.push(b);
        b = '';
        inWord = false;
      }
    };
    const escapable = '"\\$`';
    let i = 0;
    while (i < s.length) {
      const r = s.charAt(i);
      if (r === '\'') {
        inWord = true;
        i++;
        while (i < s.length && s.charAt(i) !== '\'') {
          b += s.charAt(i);
          i++;
        }
      } else if (r === '"') {
        inWord = true;
        i++;
        while (i < s.length && s.charAt(i) !== '"') {
          if (s.charAt(i) === '\\' && i + 1 < s.length && escapable.indexOf(s.charAt(i + 1)) >= 0) {
            i++;
          }
          b += s.charAt(i);
          i++;
        }
      } else if (r === '\\' && i + 1 < s.length) {
        i++;
        if (s.charAt(i) !== '\n') {
          inWord = true;
          b += s.charAt(i);
        }
      } else if (r === ' ' || r === '\t') {
        flush();
      } else if (r === '\n' || r === ';') {
        flush();
        words.push(';');
      } else if (r === '&' || r === '|') {
        flush();
        if (i + 1 < s.length && s.charAt(i + 1) === r) {
          words.push(r + r);
          i++;
        } else {
          words.push(r);
        }
      } else {
        inWord = true;
        b += r;
      }
      i++;
    }
    flush();
    return words;
  }

  /** The file's name, whichever separator the computer uses. */
  static fileName(path: string): string {
    const parts = path.split(/[\/\\]/);
    while (parts.length > 0 && parts[parts.length - 1].length === 0) {
      parts.pop();
    }
    const base = parts.length > 0 ? parts[parts.length - 1] : '';
    if (base.length === 0 || base === '.' || base === '..') {
      return 'file';
    }
    return base;
  }

  /** Absolute paths accepted by `alma send` on the computer running the pane. */
  static isAbsolute(path: string): boolean {
    if (path.startsWith('/') || path.startsWith('~/')) return true;
    return /^[A-Za-z]:[\\/]/.test(path);
  }

  static isImage(path: string): boolean {
    const dot = HerdrSent.fileName(path).lastIndexOf('.');
    const ext = dot < 0 ? '' : HerdrSent.fileName(path).substring(dot + 1).toLowerCase();
    return ['png', 'jpg', 'jpeg', 'gif', 'webp', 'heic'].includes(ext);
  }

  static isVideo(path: string): boolean {
    const dot = HerdrSent.fileName(path).lastIndexOf('.');
    const ext = dot < 0 ? '' : HerdrSent.fileName(path).substring(dot + 1).toLowerCase();
    return ['mp4', 'm4v', 'mov', 'webm', 'mkv', 'avi'].includes(ext);
  }

  /** The route that serves a file this pane's agent sent:
   *  `/api/herdr/sent?pane=&path=` (spaces as %20, `/` kept, as URLComponents). */
  static url(pane: string, path: string): string {
    return '/api/herdr/sent?pane=' + HerdrSent.queryEncode(pane) + '&path=' + HerdrSent.queryEncode(path);
  }

  private static queryEncode(s: string): string {
    return encodeURIComponent(s).replace(/%2F/g, '/').replace(/%3A/g, ':');
  }
}

/** Path helpers for the Outputs list, matching `AgentDockPaths` on iOS/Android
 *  (the Harmony copy lives here so the unchanged AgentDockChanges.ets stays
 *  as it is). */
export class HerdrOutputPaths {
  /** `p` relative to `root` when inside it ("" for root itself), else `p`. */
  static relative(p: string, root: string): string {
    if (root.length === 0) {
      return p;
    }
    const r = root.replace(/\/+$/, '');
    if (p === r) {
      return '';
    }
    if (p.startsWith(r + '/')) {
      return p.substring(r.length + 1);
    }
    return p;
  }

  /** Whether `p` (already resolved) is inside `root`. */
  static inside(p: string, root: string): boolean {
    return root.length > 0 && HerdrOutputPaths.relative(p, root) !== p;
  }

  static parent(p: string): string {
    const at = p.lastIndexOf('/');
    if (at < 0) {
      return '';
    }
    const head = p.substring(0, at);
    return head.length === 0 ? '/' : head;
  }
}

/** One file of the Outputs list. */
export class HerdrOutputFile {
  /** On the computer, resolved against the chat's folder. */
  path: string = '';
  /** When it was last touched (epoch ms); 0 when the transcript didn't say. */
  at: number = 0;
  added: number = 0;
  removed: number = 0;
  /** Sent with `alma send` (served by /api/herdr/sent). */
  sent: boolean = false;
  /** Written or edited by a call (its diffs are in Changes). */
  changed: boolean = false;

  name(): string {
    return HerdrSent.fileName(this.path);
  }
}

/** One subagent call (Agent / Task) of the chat. */
export class HerdrOutputSubagent {
  tool: HerdrToolCall = new HerdrToolCall();
  id: string = '';
  title: string = '';
  kind: string = '';
  at: number = 0;
  running: boolean = false;
  failed: boolean = false;
}

/** One day of the Outputs list: local midnight (epoch ms), or 0 for files
 *  with no time ("Earlier"). */
export class HerdrOutputDay {
  day: number = 0;
  files: HerdrOutputFile[] = [];
}

/**
 * The files a chat made: what its calls wrote or edited and what it sent with
 * `alma send`, newest first, each once; and its subagents, newest first.
 * Port of iOS's `HerdrOutputs` and Android's `HerdrOutputs`.
 */
export class HerdrOutputs {
  files: HerdrOutputFile[] = [];
  subagents: HerdrOutputSubagent[] = [];

  constructor(items: AgentChatItem[], cwd: string) {
    this.collect(items, cwd);
  }

  static isSubagent(tool: HerdrToolCall): boolean {
    return tool.name === 'Agent' || tool.name === 'Task';
  }

  private collect(items: AgentChatItem[], cwd: string): void {
    const made: HerdrOutputFile[] = [];
    const subs: HerdrOutputSubagent[] = [];
    const at = new Map<string, number>();
    const slot = (raw: string): HerdrOutputFile => {
      const key = AgentDockPaths.resolve(raw, cwd);
      const known = at.get(key);
      if (known !== undefined) {
        return made[known];
      }
      const file = new HerdrOutputFile();
      file.path = key;
      made.push(file);
      at.set(key, made.length - 1);
      return file;
    };
    for (const item of items) {
      const tool = item.tool;
      if (item.kind !== AgentChatKind.Tool || tool === undefined) {
        continue;
      }
      for (const path of HerdrSent.files(tool)) {
        const file = slot(path);
        file.sent = true;
        if (file.at === 0) {
          file.at = item.time;
        }
      }
      if (HerdrOutputs.isSubagent(tool)) {
        const sub = new HerdrOutputSubagent();
        sub.tool = tool;
        sub.id = tool.id;
        const description = Wire.str(tool.input, 'description');
        sub.title = description !== undefined ? description
          : (tool.summary.length > 0 ? tool.summary : 'Subagent');
        sub.kind = Wire.str(tool.input, 'subagent_type') ?? '';
        sub.at = item.time;
        sub.running = !tool.done;
        sub.failed = tool.isError;
        subs.push(sub);
        continue;
      }
      for (const group of AgentDockChanges.collect([item], cwd)) {
        const file = slot(group.path);
        file.added += group.added;
        file.removed += group.removed;
        file.changed = true;
        // A later call moves the file up.
        if (item.time > 0) {
          file.at = item.time;
        }
      }
    }
    // Newest first; the order made breaks ties (the later one first).
    const order: number[] = [];
    for (let i = 0; i < made.length; i++) {
      order.push(i);
    }
    order.sort((a: number, b: number) => {
      const ta = made[a].at;
      const tb = made[b].at;
      if (ta !== tb) {
        return tb - ta;
      }
      return b - a;
    });
    const sorted: HerdrOutputFile[] = [];
    for (const i of order) {
      sorted.push(made[i]);
    }
    this.files = sorted;
    this.subagents = subs.reverse();
  }

  /** The files by the day they were last touched, newest day first; files
   *  with no time go last, under a day of 0. `offsetMin` is the local UTC
   *  offset in minutes east of UTC (defaults to the device's), for tests. */
  static days(files: HerdrOutputFile[], offsetMin?: number): HerdrOutputDay[] {
    const out: HerdrOutputDay[] = [];
    const at = new Map<number, number>();
    for (const f of files) {
      const day = f.at > 0 ? ChatDays.startOfDay(ChatDays.dayNumber(f.at, offsetMin), offsetMin) : 0;
      const known = at.get(day);
      if (known !== undefined) {
        out[known].files.push(f);
        continue;
      }
      const group = new HerdrOutputDay();
      group.day = day;
      group.files.push(f);
      at.set(day, out.length);
      out.push(group);
    }
    out.sort((a: HerdrOutputDay, b: HerdrOutputDay) => b.day - a.day);
    return out;
  }
}
