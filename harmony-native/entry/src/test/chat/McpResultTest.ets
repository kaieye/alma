import { describe, it, expect } from '@ohos/hypium';
import { McpResult } from '../../main/ets/core/chat/McpResult';

export default function mcpResultTest() {
  describe('McpResult', () => {
    it('formats MCP text, structured content and media blocks like the phone clients', 0, () => {
      const textResult = JSON.parse('{"content":[{"type":"text","text":"113320 a.txt\\nD:\\\\files\\\\b.txt"}],"structuredContent":{"ok":true,"schema_version":1,"status":"success","summary":"\\n113320 a.txt\\n"}}') as Object;
      expect(McpResult.text(textResult)).assertEqual(
        '113320 a.txt\nD:\\files\\b.txt\n\nok: true\nschema_version: 1\nstatus: success');

      const jsonResult = JSON.parse('{"content":[{"type":"text","text":"{\\"b\\":1,\\"a\\":\\"<x> & y\\"}"}],"structuredContent":{"a":"<x> & y","b":1}}') as Object;
      const formatted = McpResult.text(jsonResult);
      expect(formatted === undefined).assertFalse();
      expect(formatted !== undefined && formatted.indexOf('\n  "a": "<x> & y"') >= 0).assertTrue();
    });

    it('renders media, links and resources and rejects non-MCP shapes', 0, () => {
      const media = JSON.parse('{"content":[{"type":"image","data":"AAAA","mimeType":"image/png"},{"type":"resource_link","uri":"file:///a.md","name":"a"},{"type":"resource","resource":{"uri":"file:///b.md","text":"# B"}}]}') as Object;
      expect(McpResult.text(media)).assertEqual('[image/png]\nfile:///a.md\n# B');
      expect(McpResult.text(JSON.parse('{"path":"/a"}') as Object)).assertUndefined();
      expect(McpResult.text(JSON.parse('{"content":[] ,"path":"/a"}') as Object)).assertUndefined();
      expect(McpResult.text(JSON.parse('{"content":[{"type":"diff","path":"/a"}]}') as Object)).assertUndefined();
      expect(McpResult.text(JSON.parse('{"content":"words"}') as Object)).assertUndefined();
      expect(McpResult.text(JSON.parse('[]') as Object)).assertUndefined();
    });

    it('matches all shared MCP result fixture cases', 0, () => {
      expect(McpResult.text(JSON.parse("{\"content\":[{\"type\":\"text\",\"text\":\"113320 a.txt\\nD:\\\\files\\\\b.txt\"}],\"structuredContent\":{\"ok\":true,\"schema_version\":1,\"status\":\"success\",\"summary\":\"\\n113320 a.txt\\n\"}}") as Object)).assertEqual("113320 a.txt\nD:\\files\\b.txt\n\nok: true\nschema_version: 1\nstatus: success");
      expect(McpResult.text(JSON.parse("{\"content\":[{\"type\":\"text\",\"text\":\"one\\n\"},{\"type\":\"text\",\"text\":\"two\"}],\"isError\":false}") as Object)).assertEqual("one\ntwo");
      const sharedJson = McpResult.text(JSON.parse("{\"content\":[{\"type\":\"text\",\"text\":\"{\\\"b\\\":1,\\\"a\\\":\\\"<x> & y\\\"}\"}],\"structuredContent\":{\"a\":\"<x> & y\",\"b\":1}}") as Object);
      expect(sharedJson !== undefined).assertTrue();
      expect(JSON.stringify(JSON.parse(sharedJson ?? '{}'), undefined) === JSON.stringify(JSON.parse('{"a":"<x> & y","b":1}'), undefined)).assertTrue();
      expect(McpResult.text(JSON.parse("{\"content\":[],\"structuredContent\":{\"count\":2,\"rows\":[{\"id\":1}],\"note\":\"first\\nsecond\",\"none\":null}}") as Object)).assertEqual("count: 2\nnote:\nfirst\nsecond\nrows: [{\"id\":1}]");
      expect(McpResult.text(JSON.parse("[{\"type\":\"text\",\"text\":\"hello\"}]") as Object)).assertEqual("hello");
      expect(McpResult.text(JSON.parse("{\"content\":[{\"type\":\"image\",\"data\":\"AAAA\",\"mimeType\":\"image/png\"},{\"type\":\"resource_link\",\"uri\":\"file:///a.md\",\"name\":\"a\"},{\"type\":\"resource\",\"resource\":{\"uri\":\"file:///b.md\",\"text\":\"# B\"}}]}") as Object)).assertEqual("[image/png]\nfile:///a.md\n# B");
      expect(McpResult.text(JSON.parse("{\"content\":[]}") as Object)).assertEqual("");
      expect(McpResult.text(JSON.parse("{\"content\":[{\"type\":\"text\",\"text\":\"x\"}],\"path\":\"/a\"}") as Object)).assertEqual(undefined);
      expect(McpResult.text(JSON.parse("{\"content\":[{\"type\":\"diff\",\"path\":\"/a\"}]}") as Object)).assertEqual(undefined);
      expect(McpResult.text(JSON.parse("{\"content\":\"words\"}") as Object)).assertEqual(undefined);
      expect(McpResult.text(JSON.parse("[{\"id\":1}]") as Object)).assertEqual(undefined);
      expect(McpResult.text(JSON.parse("\"words\"") as Object)).assertEqual(undefined);
    });
  });
}
