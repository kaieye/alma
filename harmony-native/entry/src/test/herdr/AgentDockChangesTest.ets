import { describe, expect, it } from '@ohos/hypium';
import { AgentDockChanges, AgentDockLiveTools } from '../../main/ets/core/herdr/AgentDockChanges';
import { ChatPageMerge } from '../../main/ets/core/herdr/HerdrModel';
import { AgentChatItem, HerdrToolCall, Wire } from '../../main/ets/core/herdr/HerdrModels';

function toolItem(id: string, name: string, input: string, done: boolean = true, failed: boolean = false): AgentChatItem {
  const item = new AgentChatItem();
  item.id = id;
  item.kind = 'tool';
  const tool = new HerdrToolCall();
  tool.id = id;
  tool.name = name;
  tool.input = Wire.parseObject(input) ?? {};
  tool.done = done;
  tool.isError = failed;
  item.tool = tool;
  return item;
}

export default function agentDockChangesTest(): void {
  describe('Agent Dock Changes', () => {
    it('keeps writes and edits in transcript order across path forms', 0, () => {
      const items = [
        toolItem('1', 'Write', '{"file_path":"./notes.txt","content":"one\\ntwo\\n"}'),
        toolItem('2', 'Edit', '{"file_path":"/Users/me/repo/notes.txt","old_string":"two","new_string":"updated"}'),
        toolItem('3', 'Write', '{"file_path":"~/repo/notes.txt","content":"one\\nfinal\\n"}')
      ];
      const files = AgentDockChanges.collect(items, '/Users/me/repo');
      expect(files.length).assertEqual(1);
      expect(files[0].relativePath('/Users/me/repo')).assertEqual('notes.txt');
      expect(files[0].writes.map((write) => write.action).join(',')).assertEqual('Wrote,Edited,Rewrote');
      expect(files[0].writes[2].before).assertEqual('one\nupdated\n');
      expect(files[0].added).assertEqual(4);
      expect(files[0].removed).assertEqual(2);
    });

    it('keeps each successful patch hunk and MultiEdit operation', 0, () => {
      const items = [
        toolItem('1', 'MultiEdit', '{"file_path":"notes.txt","edits":[{"old_string":"a","new_string":"b"},' +
          '{"file_path":"/tmp/out.txt","old_string":"c","new_string":"d"}]}'),
        toolItem('2', 'apply_patch', '{"patch":"*** Begin Patch\\n*** Update File: notes.txt\\n@@\\n-b\\n+c\\n@@\\n-d\\n+e\\n' +
          '*** Add File: new.txt\\n+\\n*** Delete File: /tmp/deleted.txt\\n*** End Patch\\n"}'),
        toolItem('3', 'Write', '{"file_path":"failed.txt","content":"x"}', true, true)
      ];
      const files = AgentDockChanges.collect(items, '/home/me/repo');
      expect(files.length).assertEqual(4);
      expect(files[0].writes.length).assertEqual(3);
      expect(files[0].writes[2].after).assertEqual('e\n');
      expect(files[1].relativePath('/home/me/repo')).assertEqual('');
      expect(files[2].writes[0].after).assertEqual('\n');
      expect(files[3].writes[0].action).assertEqual('Deleted');
    });

    it('overlays a settled live tool and ignores text-only changes', 0, () => {
      const pending = toolItem('1', 'Write', '{"file_path":"notes.txt","content":"line"}', false);
      const settled = toolItem('1', 'Write', '{"file_path":"notes.txt","content":"line"}');
      const live = new AgentDockLiveTools();
      let changes = 0;
      live.onChange = () => { changes++; };
      live.update([settled]);
      const message = new AgentChatItem();
      message.kind = 'assistant';
      live.update([settled, message]);
      expect(changes).assertEqual(1);
      expect(AgentDockChanges.collect(ChatPageMerge.upsert([pending], live.items), '/repo')[0].added).assertEqual(1);
    });
  });
}
