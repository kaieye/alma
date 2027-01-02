import { describe, it, expect } from '@ohos/hypium';
import { GitStatus, WorkspaceClient, WorkspaceGitAction, WorkspaceRequestError } from '../../main/ets/core/networking/WorkspaceClient';
import { HostTransport, SocketLike } from '../../main/ets/core/networking/HostTransport';
import { TunnelHttpResponse } from '../../main/ets/core/relay/RelayClient';
import { Wire } from '../../main/ets/core/herdr/HerdrModels';
import { Utf8 } from '../../main/ets/core/markdown/Utf8';
import { WorkspaceFileContent, WorkspaceFilePath, WorkspaceFileTree } from '../../main/ets/core/workspace/WorkspaceFiles';
import { WorkspaceFileTransfer } from '../../main/ets/core/workspace/WorkspaceFileTransfer';
import { FileLineDiff } from '../../main/ets/core/workspace/WorkspaceFileChanges';

class WorkspaceTestTransport implements HostTransport {
  path: string = '';
  method: string = '';
  body: string = '';
  response: TunnelHttpResponse = new TunnelHttpResponse();

  getState(): string { return 'ready'; }
  connect(): Promise<void> { return Promise.resolve(); }
  ready(): Promise<void> { return Promise.resolve(); }
  resumeAfterForeground(awayMs: number): Promise<boolean> { return Promise.resolve(true); }
  close(): void {}

  fetch(method: string, path: string, headers: Map<string, string>, body?: Uint8Array): Promise<TunnelHttpResponse> {
    this.path = path;
    this.method = method;
    this.body = body === undefined ? '' : Utf8.decode(body);
    return Promise.resolve(this.response);
  }

  openWebSocket(path: string): SocketLike {
    throw new Error('The file preview uses HTTP.');
  }
}

class FileWriteFixture {
  type: string = '';
  filePath: string = '';
  content: string = '';
  oldString: string = '';
  newString: string = '';
  previousContent: string = '';
  timestamp: string = '';

  constructor(type: string, filePath: string, timestamp: string) {
    this.type = type;
    this.filePath = filePath;
    this.timestamp = timestamp;
  }
}

export default function workspaceModelsTest() {
  describe('Agent Dock Git', () => {
    it('resolves the pane folder and preserves file and upstream arguments', 0, async () => {
      const transport = new WorkspaceTestTransport();
      const client = new WorkspaceClient(transport);
      transport.response.status = 200;
      transport.response.body = Utf8.encode('{"id":"repo #1","path":"/test/repo"}');
      const workspace = await client.resolveWorkspace('/test/repo/pane');
      expect(workspace.path).assertEqual('/test/repo');
      expect(transport.path).assertEqual('/api/workspaces/resolve-path');
      expect(transport.body).assertEqual('{"path":"/test/repo/pane"}');
      transport.response.body = Utf8.encode('{"success":true}');
      const stage: Record<string, Object> = {};
      stage['paths'] = ['docs/a #.txt'];
      await client.gitAction(workspace.id, WorkspaceGitAction.Stage, stage);
      expect(transport.path).assertEqual('/api/workspaces/repo%20%231/git/stage');
      expect(transport.method).assertEqual('POST');
      expect(transport.body).assertEqual('{"paths":["docs/a #.txt"]}');
      const push: Record<string, Object> = {};
      push['branch'] = 'feature/a';
      push['remote'] = 'origin';
      push['setUpstream'] = true;
      await client.gitAction(workspace.id, WorkspaceGitAction.Push, push);
      expect(transport.body).assertEqual('{"branch":"feature/a","remote":"origin","setUpstream":true}');
    });

    it('does not treat host operation failures as success', 0, async () => {
      const transport = new WorkspaceTestTransport();
      const client = new WorkspaceClient(transport);
      transport.response.status = 200;
      transport.response.body = Utf8.encode('{"success":false,"error":"Nothing is staged"}');
      let message = '';
      try {
        await client.gitAction('repo', WorkspaceGitAction.Commit);
      } catch (error) {
        message = (error as Error).message;
      }
      expect(message).assertEqual('Nothing is staged');
    });
  });

  describe('Thread file changes', () => {
    it('keeps edits and rewrites of one path in order and groups only this thread', 0, async () => {
      const transport = new WorkspaceTestTransport();
      transport.response.status = 200;
      const writes: FileWriteFixture[] = [
        new FileWriteFixture('write', 'C:\\Project\\a.txt', '2026-01-01T01:00:00Z'),
        new FileWriteFixture('edit', 'C:\\Project\\a.txt', '2026-01-01T02:00:00Z'),
        new FileWriteFixture('write', 'C:\\Project\\a.txt', '2026-01-01T03:00:00Z'),
        new FileWriteFixture('write', 'C:\\Project-other\\b.txt', '2026-01-01T04:00:00Z')
      ];
      writes[0].content = 'first\n';
      writes[1].oldString = 'first';
      writes[1].newString = 'second';
      writes[2].previousContent = 'second';
      writes[2].content = 'third';
      writes[3].content = 'later';
      const body: Record<string, Object> = {};
      body['fileWrites'] = writes;
      transport.response.body = Utf8.encode(JSON.stringify(body));
      const groups = await new WorkspaceClient(transport).threadChanges('a/b');
      expect(transport.path).assertEqual('/api/threads/a%2Fb/file-writes');
      expect(groups.length).assertEqual(2);
      expect(groups[0].relativePath('C:/Project')).assertEqual('');
      expect(groups[1].relativePath('c:/project')).assertEqual('a.txt');
      expect(groups[1].writes.length).assertEqual(3);
      expect(groups[1].writes[1].edit).assertTrue();
      expect(groups[1].writes[2].before).assertEqual('second');
      expect(groups[1].added).assertEqual(3);
      expect(groups[1].removed).assertEqual(2);
    });

    it('renders additions and deletions around shared lines with stable line numbers', 0, () => {
      const diff = FileLineDiff.compare('keep\nremoved\nanchor\nend', 'keep\nanchor\ninserted\nend', true);
      expect(diff.added).assertEqual(1);
      expect(diff.removed).assertEqual(1);
      expect(diff.lines.map(item => item.mark).join('')).assertEqual(' --  ');
      expect(diff.lines[2].oldNumber).assertEqual(2);
      expect(diff.lines[2].newNumber).assertEqual(0);
      expect(FileLineDiff.compare('', 'new\n', true).lines[0].newNumber).assertEqual(1);

      const crlf = FileLineDiff.compare('keep\r\nremoved\r\n', 'keep\ninserted\n', true);
      expect(crlf.added).assertEqual(2);
      expect(crlf.removed).assertEqual(2);
    });
  });

  describe('Workspace files', () => {
    it('sorts folders first and resolves nested Windows project paths', 0, () => {
      const json = '{"workspacePath":"C:\\\\code\\\\alma","files":['
        + '{"name":"x10.txt","path":"x10.txt","type":"file"},'
        + '{"name":"x2.txt","path":"x2.txt","type":"file"},'
        + '{"name":"src","path":"src","type":"directory","children":['
        + '{"name":"assets","path":"src\\\\assets","type":"directory","children":['
        + '{"name":"a #.png","path":"src\\\\assets\\\\a #.png","type":"file"}]},'
        + '{"name":"empty","path":"src\\\\empty","type":"directory","children":[]}]}]}';
      const tree = WorkspaceFileTree.from(Wire.parseObject(json));
      expect(WorkspaceFilePath.basename(tree?.workspacePath ?? '')).assertEqual('alma');
      expect(tree?.entries[0].name).assertEqual('src');
      expect(tree?.entries[1].name).assertEqual('x2.txt');
      expect(tree?.childrenAt('src/assets')?.[0].path).assertEqual('src/assets/a #.png');
      expect(tree?.childrenAt('src/empty')?.length).assertEqual(0);
      expect(tree?.childrenAt('src/missing') === undefined).assertTrue();
      expect(WorkspaceFilePath.parent('src/assets')).assertEqual('src');
    });

    it('distinguishes a valid empty tree from a malformed response', 0, () => {
      expect(WorkspaceFileTree.from(Wire.parseObject('{"files":[]}'))?.entries.length).assertEqual(0);
      expect(WorkspaceFileTree.from(Wire.parseObject('{"files":{}}')) === undefined).assertTrue();
      expect(WorkspaceFileTree.from(undefined) === undefined).assertTrue();
    });

    it('preserves empty and truncated text previews', 0, () => {
      const preview = WorkspaceFileContent.from(Wire.parseObject('{"content":"","truncated":true}'));
      expect(preview?.content).assertEqual('');
      expect(preview?.truncated).assertTrue();
      expect(WorkspaceFileContent.from(Wire.parseObject('{}')) === undefined).assertTrue();
      expect(WorkspaceFileContent.from(Wire.parseObject('{"tooLarge":true}'))?.tooLarge).assertTrue();
    });

    it('encodes reserved characters separately from path separators', 0, () => {
      expect(WorkspaceFilePath.encode('src/a #%?.png')).assertEqual('src/a%20%23%25%3F.png');
      expect(WorkspaceFilePath.encode('src/../a.png') === undefined).assertTrue();
      expect(WorkspaceFilePath.encode('/src/a.png') === undefined).assertTrue();
      expect(WorkspaceFilePath.kind('a.PNG')).assertEqual('image');
      expect(WorkspaceFilePath.kind('a.zip')).assertEqual('binary');
    });

    it('keeps exported names local and unique without moving the extension', 0, () => {
      expect(WorkspaceFileTransfer.safeName('../notes.txt')).assertEqual('notes.txt');
      expect(WorkspaceFileTransfer.safeName('')).assertEqual('file');
      expect(WorkspaceFileTransfer.uniqueNames(['Report.pdf', 'report.PDF', 'Draft.txt']))
        .assertDeepEquals(['Report.pdf', 'report 2.PDF', 'Draft.txt']);
    });

    it('reads the tree, text and raw bytes through the paired transport', 0, async () => {
      const transport = new WorkspaceTestTransport();
      const client = new WorkspaceClient(transport);
      transport.response.body = Utf8.encode('{"files":[{"name":"说明.txt","path":"说明.txt","type":"file"}]}');
      const tree = await client.files('p #1', true, true);
      expect(tree.entries[0].name).assertEqual('说明.txt');
      expect(transport.path).assertEqual('/api/workspaces/p%20%231/files?showHiddenFiles=true&refresh=true');
      transport.response.body = Utf8.encode('{"content":"你好 🌱"}');
      const content = await client.fileContent('p #1', 'src/a #.txt');
      expect(content.content).assertEqual('你好 🌱');
      expect(transport.path).assertEqual('/api/workspaces/p%20%231/files/src/a%20%23.txt?maxBytes=400000');
      transport.response.body = new Uint8Array([137, 80, 78, 71]);
      const bytes = await client.fileBytes('p #1', 'src/a #.png');
      expect(bytes[0]).assertEqual(137);
      expect(transport.path).assertEqual('/api/workspaces/p%20%231/files-binary/src/a%20%23.png');
    });

    it('keeps a missing workspace or lost connection distinct from a successful response', 0, async () => {
      const transport = new WorkspaceTestTransport();
      const client = new WorkspaceClient(transport);
      transport.response.body = Utf8.encode('{"error":"找不到项目"}');
      for (const status of [404, 0]) {
        transport.response.status = status;
        let received = -1;
        try {
          await client.files('missing', false);
        } catch (e) {
          if (e instanceof WorkspaceRequestError) {
            received = e.status;
            expect(e.message).assertEqual(status === 404 ? '找不到项目' : 'Could not reach your computer.');
          }
        }
        expect(received).assertEqual(status);
      }
    });
  });

  describe('GitStatus.from', () => {
    it('reads the branch, ahead/behind and the three change lists', 0, () => {
      const json = '{"isGitRepo":true,"branch":"main","upstream":"origin/main",'
        + '"ahead":3,"behind":1,"staged":[{"path":"a.ts","status":"M"}],'
        + '"unstaged":[{"path":"b.ts","status":"M"},{"path":"c.ts","status":"?"}],'
        + '"conflicted":[]}';
      const status = GitStatus.from(Wire.parseObject(json));
      expect(status.isGitRepo).assertTrue();
      expect(status.branch).assertEqual('main');
      expect(status.ahead).assertEqual(3);
      expect(status.behind).assertEqual(1);
      expect(status.staged.length).assertEqual(1);
      expect(status.unstaged.length).assertEqual(2);
      expect(status.staged[0].staged).assertTrue();
      expect(status.unstaged[0].staged).assertFalse();
      expect(status.changes().length).assertEqual(3);
    });

    it('an empty answer is not a repo', 0, () => {
      const status = GitStatus.from(undefined);
      expect(status.isGitRepo).assertFalse();
      expect(status.changes().length).assertEqual(0);
    });
  });
}
