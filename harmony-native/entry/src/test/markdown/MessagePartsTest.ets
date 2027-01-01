import { describe, it, expect } from '@ohos/hypium';
import { ChatMessageDto, ToolCallPart, MessageAttachment, formatToolPayload, UploadedImage } from '../../main/ets/core/networking/AlmaApi';

/** Builds the wire row shape `ChatMessageDto.from` reads. */
function row(parts: Record<string, Object>[]): Record<string, Object> {
  const message: Record<string, Object> = {};
  message['role'] = 'assistant';
  message['parts'] = parts;
  const raw: Record<string, Object> = {};
  raw['id'] = 'm1';
  raw['threadId'] = 't1';
  raw['message'] = message;
  return raw;
}

/**
 * Tool parts and attachments on a message: the parser carries name, state,
 * input and output text for the expandable tool-call card, and file parts
 * for previews/chips.
 */
export default function messagePartsTest() {
  describe('MessageParts', () => {
    it('parses a dynamic-tool part with input and output', 0, () => {
      const input: Record<string, Object> = {};
      input['command'] = 'ls -la';
      const output: Record<string, Object> = {};
      output['stdout'] = 'a.txt';
      const parts: Record<string, Object>[] = [];
      const part: Record<string, Object> = {};
      part['type'] = 'dynamic-tool';
      part['toolName'] = 'Bash';
      part['state'] = 'output-available';
      part['input'] = input;
      part['output'] = output;
      parts.push(part);
      const dto = ChatMessageDto.from(row(parts));
      expect(dto !== undefined).assertTrue();
      if (dto === undefined) {
        return;
      }
      expect(dto.hasTool).assertTrue();
      expect(dto.toolName).assertEqual('Bash');
      expect(dto.tools.length).assertEqual(1);
      const tool: ToolCallPart = dto.tools[0];
      expect(tool.toolName).assertEqual('Bash');
      expect(tool.state).assertEqual('output-available');
      expect(tool.inputText.indexOf('ls -la') >= 0).assertTrue();
      expect(tool.outputText.indexOf('a.txt') >= 0).assertTrue();
    });

    it('parses a tool-<name> part and its result alias', 0, () => {
      const parts: Record<string, Object>[] = [];
      const part: Record<string, Object> = {};
      part['type'] = 'tool-Read';
      part['state'] = 'output-error';
      part['result'] = 'file missing';
      part['errorText'] = 'ENOENT';
      parts.push(part);
      const dto = ChatMessageDto.from(row(parts));
      expect(dto !== undefined).assertTrue();
      if (dto === undefined) {
        return;
      }
      expect(dto.tools.length).assertEqual(1);
      expect(dto.tools[0].toolName).assertEqual('Read');
      expect(dto.tools[0].outputText).assertEqual('file missing');
      expect(dto.tools[0].errorText).assertEqual('ENOENT');
    });

    it('keeps a string input as-is and formats objects as JSON', 0, () => {
      expect(formatToolPayload('plain text')).assertEqual('plain text');
      const obj: Record<string, Object> = {};
      obj['a'] = 1;
      const formatted = formatToolPayload(obj);
      expect(formatted.indexOf('"a"') >= 0).assertTrue();
      expect(formatToolPayload(undefined)).assertEqual('');
    });

    it('parses a file attachment part', 0, () => {
      const parts: Record<string, Object>[] = [];
      const part: Record<string, Object> = {};
      part['type'] = 'file';
      part['mediaType'] = 'image/png';
      part['url'] = 'http://localhost:23001/api/gallery/cache/upload-x.png';
      part['filename'] = 'shot.png';
      parts.push(part);
      const dto = ChatMessageDto.from(row(parts));
      expect(dto !== undefined).assertTrue();
      if (dto === undefined) {
        return;
      }
      expect(dto.attachments.length).assertEqual(1);
      const attachment: MessageAttachment = dto.attachments[0];
      expect(attachment.mediaType).assertEqual('image/png');
      expect(attachment.url).assertEqual('http://localhost:23001/api/gallery/cache/upload-x.png');
      expect(attachment.filename).assertEqual('shot.png');
    });

    it('gives every tool part its own card and joins the text parts', 0, () => {
      const parts: Record<string, Object>[] = [];
      const first: Record<string, Object> = {};
      first['type'] = 'tool-Grep';
      first['state'] = 'output-available';
      first['input'] = '{"pattern":"x"}';
      parts.push(first);
      const text: Record<string, Object> = {};
      text['type'] = 'text';
      text['text'] = 'The answer is 42.';
      parts.push(text);
      const second: Record<string, Object> = {};
      second['type'] = 'tool-Bash';
      second['state'] = 'input-available';
      parts.push(second);
      const dto = ChatMessageDto.from(row(parts));
      expect(dto !== undefined).assertTrue();
      if (dto === undefined) {
        return;
      }
      expect(dto.tools.length).assertEqual(2);
      expect(dto.tools[0].inputText).assertEqual('{"pattern":"x"}');
      expect(dto.tools[1].toolName).assertEqual('Bash');
      expect(dto.tools[1].outputText).assertEqual('');
      expect(dto.text).assertEqual('The answer is 42.');
    });

    it('UploadedImage carries url, filename, mediaType and filePath', 0, () => {
      const uploaded = new UploadedImage();
      uploaded.url = 'http://localhost:23001/api/gallery/cache/upload-abc.jpg';
      uploaded.filename = 'upload-abc.jpg';
      uploaded.mediaType = 'image/jpeg';
      uploaded.filePath = '/Users/me/gallery_cache/upload-abc.jpg';
      expect(uploaded.url.endsWith('.jpg')).assertTrue();
      expect(uploaded.filePath !== undefined).assertTrue();
    });
  });
}
