import { describe, expect, it } from '@ohos/hypium';
import {
  HerdrOutputFile,
  HerdrOutputPaths,
  HerdrOutputs,
  HerdrOutputSubagent,
  HerdrSent
} from '../../main/ets/core/herdr/AgentDockOutputs';
import { AgentChatItem, AgentChatKind, HerdrToolCall, Wire } from '../../main/ets/core/herdr/HerdrModels';

function toolOf(id: string, name: string, input: string, done: boolean = true,
  failed: boolean = false): HerdrToolCall {
  const tool = new HerdrToolCall();
  tool.id = id;
  tool.name = name;
  tool.input = Wire.parseObject(input) ?? {};
  tool.done = done;
  tool.isError = failed;
  return tool;
}

function toolItem(id: string, name: string, input: string, time: number = 0, done: boolean = true,
  failed: boolean = false): AgentChatItem {
  const item = new AgentChatItem();
  item.id = id;
  item.kind = AgentChatKind.Tool;
  item.time = time;
  item.tool = toolOf(id, name, input, done, failed);
  return item;
}

function sendItem(id: string, command: string, time: number = 0, failed: boolean = false): AgentChatItem {
  return toolItem(id, 'Bash', JSON.stringify({ command }), time, true, failed);
}

function bashTool(command: string, done: boolean = true, failed: boolean = false): HerdrToolCall {
  return toolOf('t', 'Bash', JSON.stringify({ command }), done, failed);
}

function ms(iso: string): number {
  return Date.parse(iso);
}

function outputFile(path: string, time: number): HerdrOutputFile {
  const f = new HerdrOutputFile();
  f.path = path;
  f.at = time;
  return f;
}

export default function agentDockOutputsTest(): void {
  describe('Agent Dock Outputs', () => {
    it('collects written and edited files once, newest first, with counts', 0, () => {
      const items = [
        toolItem('a', 'Write', '{"file_path":"src/a.ts","content":"x\\ny"}', ms('2026-11-29T10:00:00Z')),
        sendItem('b', 'alma send file /tmp/report.pdf', ms('2026-11-30T09:00:00Z')),
        toolItem('c', 'Task', '{"description":"Review the diff","subagent_type":"reviewer","prompt":"…"}',
          ms('2026-11-30T10:00:00Z'), false),
        toolItem('d', 'Edit', '{"file_path":"/r/src/a.ts","old_string":"x","new_string":"z"}',
          ms('2026-12-01T08:00:00Z')),
        toolItem('e', 'Edit', '{"file_path":"/r/failed","old_string":"a","new_string":"b"}',
          ms('2026-12-01T08:00:00Z'), true, true),
        toolItem('f', 'Agent', '{"prompt":"x"}', ms('2026-11-28T08:00:00Z'), true, true)
      ];
      const out = new HerdrOutputs(items, '/r');
      // a.ts written then edited: once, at its last edit, with both counted.
      expect(out.files.map((f: HerdrOutputFile) => f.path).join(',')).assertEqual('/r/src/a.ts,/tmp/report.pdf');
      expect(out.files[0].added).assertEqual(3);
      expect(out.files[0].removed).assertEqual(1);
      expect(out.files[0].changed).assertEqual(true);
      expect(out.files[0].sent).assertEqual(false);
      expect(out.files[1].sent).assertEqual(true);
      expect(out.files[1].changed).assertEqual(false);
      expect(out.files[1].name()).assertEqual('report.pdf');
      // Subagents newest first, titled by their description.
      expect(out.subagents.map((s: HerdrOutputSubagent) => s.id).join(',')).assertEqual('f,c');
      expect(out.subagents[1].title).assertEqual('Review the diff');
      expect(out.subagents[1].kind).assertEqual('reviewer');
      expect(out.subagents[1].running).assertEqual(true);
      expect(out.subagents[0].failed).assertEqual(true);
      expect(out.subagents[0].title).assertEqual('Subagent');
    });

    it('resolves relative, ./-relative, absolute and ~/ paths against cwd', 0, () => {
      const items = [
        toolItem('1', 'Write', '{"file_path":"./out/a.txt","content":"x\\ny\\n"}', 1000),
        toolItem('2', 'Write', '{"file_path":"~/alma/out/a.txt","content":"x"}', 2000),
        toolItem('3', 'Edit', '{"file_path":"/Users/me/alma/out/b.txt","old_string":"a","new_string":"b"}', 3000),
        sendItem('4', 'alma send photo ~/Downloads/r.pdf', 4000)
      ];
      const out = new HerdrOutputs(items, '/Users/me/alma');
      expect(out.files.map((f: HerdrOutputFile) => f.path).join(',')).assertEqual(
        '/Users/me/Downloads/r.pdf,/Users/me/alma/out/b.txt,/Users/me/alma/out/a.txt');
      // The same resolved path written twice is one row with the latest time.
      expect(out.files[2].at).assertEqual(2000);
      expect(HerdrOutputPaths.relative('/Users/me/alma/out/a.txt', '/Users/me/alma')).assertEqual('out/a.txt');
      expect(HerdrOutputPaths.relative('/Users/me/almanac/a', '/Users/me/alma')).assertEqual('/Users/me/almanac/a');
      expect(HerdrOutputPaths.inside('/Users/me/alma/a', '/Users/me/alma')).assertEqual(true);
      expect(HerdrOutputPaths.inside('/Users/me/almanac/a', '/Users/me/alma')).assertEqual(false);
      expect(HerdrOutputPaths.parent('/Users/me/a')).assertEqual('/Users/me');
      expect(HerdrOutputPaths.parent('/a')).assertEqual('/');
      expect(HerdrOutputPaths.parent('a')).assertEqual('');
    });

    it('parses alma send commands with quotes, ~/, --chat and widget titles', 0, () => {
      const cases: string[] = [
        'cd /x && alma send file "/Users/me/out/报告 (v2).pdf" "the report"',
        'alma send file --chat c1 /tmp/a.pdf',
        'alma send file /tmp/a.pdf; /opt/bin/alma send video /tmp//b/../c.mp4',
        "alma send image /tmp/a\\ b.png\nalma send doc --text 'hi there' /tmp/d.docx",
        'alma send file "/tmp/q\\"uote.pdf"',
        'git log | alma send file /tmp/log.txt',
        '~/.local/bin/alma send file ~/Downloads/r.pdf'
      ];
      const want: string[] = [
        '/Users/me/out/报告 (v2).pdf',
        '/tmp/a.pdf',
        '/tmp/a.pdf,/tmp/c.mp4',
        '/tmp/a b.png,/tmp/d.docx',
        '/tmp/q"uote.pdf',
        '/tmp/log.txt',
        '~/Downloads/r.pdf'
      ];
      for (let i = 0; i < cases.length; i++) {
        expect(HerdrSent.files(bashTool(cases[i])).join(',')).assertEqual(want[i]);
      }
      // Not a send: relative paths, echo, other subcommands, xalma, no args.
      for (const cmd of [
        'alma send file relative.pdf',
        'echo alma send file /tmp/a.pdf',
        'alma send text hello',
        'xalma send file /tmp/a.pdf',
        'alma send file',
        'alma send file && ls /tmp'
      ]) {
        expect(HerdrSent.files(bashTool(cmd)).length).assertEqual(0);
      }
      // A widget's title is the words after its path, up to the next op.
      const widget = HerdrSent.sends(bashTool(
        'alma send widget "/tmp/w/sales.html" Q3 sales && alma send file /tmp/r.pdf'));
      expect(widget.length).assertEqual(2);
      expect(widget[0].path).assertEqual('/tmp/w/sales.html');
      expect(widget[0].widget).assertEqual(true);
      expect(widget[0].title).assertEqual('Q3 sales');
      expect(widget[1].path).assertEqual('/tmp/r.pdf');
      expect(widget[1].widget).assertEqual(false);
      expect(widget[1].title).assertEqual('');
      expect(HerdrSent.files(bashTool("alma send widget '/tmp/w/chart.html'")).join(',')).assertEqual('/tmp/w/chart.html');
    });

    it('only counts finished, successful Bash calls, and builds the sent route', 0, () => {
      const cmd = 'alma send file /tmp/a.pdf';
      expect(HerdrSent.files(bashTool(cmd)).join(',')).assertEqual('/tmp/a.pdf');
      expect(HerdrSent.files(bashTool(cmd, false, false)).length).assertEqual(0);
      expect(HerdrSent.files(bashTool(cmd, true, true)).length).assertEqual(0);
      expect(HerdrSent.files(toolOf('t', 'Read', JSON.stringify({ command: cmd }))).length).assertEqual(0);
      // A failed send sent nothing.
      const out = new HerdrOutputs([sendItem('f', 'alma send file /tmp/no.pdf', 1000, true)], '/r');
      expect(out.files.length).assertEqual(0);
      expect(HerdrSent.url('p 1', '/Users/me/a b.pdf')).assertEqual('/api/herdr/sent?pane=p%201&path=/Users/me/a%20b.pdf');
      expect(HerdrSent.url('p1', '~/Downloads/r.pdf')).assertEqual('/api/herdr/sent?pane=p1&path=~/Downloads/r.pdf');
      // `+` is %2B, spaces %20, `/` and `~` kept (sets/URLComponents alike).
      expect(HerdrSent.url('p1', '~/out/C++ & co=1.pdf')).assertEqual(
        '/api/herdr/sent?pane=p1&path=~/out/C%2B%2B%20%26%20co%3D1.pdf');
      expect(HerdrSent.fileName('/Users/me/out/报告 (v2).pdf')).assertEqual('报告 (v2).pdf');
      expect(HerdrSent.fileName('C:\\Users\\me\\r.pdf')).assertEqual('r.pdf');
      expect(HerdrSent.fileName('/tmp/dir/')).assertEqual('dir');
    });

    it('splits shell words and cleans absolute paths', 0, () => {
      // The ops are words of their own; joining with `|` doubles the `||` op.
      expect(HerdrSent.shellWords('a&&"b c"|d;e || f & g').join('|')).assertEqual('a|&&|b c|||d|;|e||||f|&|g');
      expect(HerdrSent.shellWords('one \\\ntwo').join(',')).assertEqual('one,two');
      expect(HerdrSent.shellWords("'a\\b' \"c\\$d\"").join(',')).assertEqual('a\\b,c$d');
      expect(HerdrSent.clean('/tmp//b/../c.mp4')).assertEqual('/tmp/c.mp4');
      expect(HerdrSent.clean('/tmp/../..')).assertEqual('/');
    });

    it('groups files by local day, newest day first, no-time last', 0, () => {
      const files = [
        outputFile('/a', ms('2026-12-01T09:00:00Z')),
        outputFile('/b', 0),
        outputFile('/c', ms('2026-11-30T23:00:00Z')),
        outputFile('/d', ms('2026-12-01T01:00:00Z'))
      ];
      // UTC: the day boundary is midnight UTC.
      const days = HerdrOutputs.days(files, 0);
      expect(days.length).assertEqual(3);
      expect(days[0].files.map((f: HerdrOutputFile) => f.path).join(',')).assertEqual('/a,/d');
      expect(days[1].files.map((f: HerdrOutputFile) => f.path).join(',')).assertEqual('/c');
      expect(days[2].files.map((f: HerdrOutputFile) => f.path).join(',')).assertEqual('/b');
      expect(days[2].day).assertEqual(0);
      expect(days[0].day).assertEqual(ms('2026-12-01T00:00:00Z'));
      expect(days[1].day).assertEqual(ms('2026-11-30T00:00:00Z'));
      // An empty list stays empty.
      expect(HerdrOutputs.days([], 0).length).assertEqual(0);
    });
  });
}
