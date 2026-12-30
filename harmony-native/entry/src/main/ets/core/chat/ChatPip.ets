import { image } from '@kit.ImageKit';
import { ChatMessageDto, ToolCallPart } from '../networking/AlmaApi';

/** A host-owned picture and connection state for one live workspace surface. */
export class ChatPipPreview {
  readonly frame: image.PixelMap | undefined;
  readonly frameWidth: number;
  readonly frameHeight: number;
  readonly connected: boolean;
  readonly bound: boolean;
  readonly failed: boolean;

  constructor(frame: image.PixelMap | undefined, frameWidth: number, frameHeight: number,
    connected: boolean, bound: boolean, failed: boolean) {
    this.frame = frame;
    this.frameWidth = frameWidth;
    this.frameHeight = frameHeight;
    this.connected = connected;
    this.bound = bound;
    this.failed = failed;
  }
}

/** Identifies the newest screen or browser operation in the live assistant turn. */
export class ChatPipActivity {
  readonly screen: boolean;
  readonly browser: boolean;

  constructor(screen: boolean, browser: boolean) {
    this.screen = screen;
    this.browser = browser;
  }

  static latest(messages: ChatMessageDto[], generating: boolean): ChatPipActivity {
    if (!generating || messages.length === 0) return new ChatPipActivity(false, false);
    const message = messages[messages.length - 1];
    if (message.role !== 'assistant' || message.tools.length === 0) return new ChatPipActivity(false, false);
    const tool = message.tools[message.tools.length - 1];
    const command = ChatPipActivity.command(tool);
    const screen = tool.toolName.startsWith('computer-use__') || (tool.toolName === 'Bash' &&
      (command.includes('alma cu ') || command.includes('alma computer-use ')));
    const browser = (tool.toolName.startsWith('Browser') && tool.toolName !== 'BrowserClose') ||
      (tool.toolName === 'Bash' && command.includes('alma iab ') && !command.includes('alma iab pip '));
    return new ChatPipActivity(screen, browser);
  }

  private static command(tool: ToolCallPart): string {
    const data = tool.inputData;
    if (data === undefined || data === null || typeof data !== 'object' || Array.isArray(data)) return '';
    const command = (data as Record<string, Object>)['command'];
    return typeof command === 'string' ? command as string : '';
  }
}
