import { describe, it, expect } from '@ohos/hypium';
import { GitStatus, WorkspaceClient, WorkspaceRequestError } from '../../main/ets/core/networking/WorkspaceClient';
import { HostTransport, SocketLike } from '../../main/ets/core/networking/HostTransport';
import { TunnelHttpResponse } from '../../main/ets/core/relay/RelayClient';
import { Wire } from '../../main/ets/core/herdr/HerdrModels';
import { Utf8 } from '../../main/ets/core/markdown/Utf8';
import { WorkspaceFileContent, WorkspaceFilePath, WorkspaceFileTree } from '../../main/ets/core/workspace/WorkspaceFiles';

class WorkspaceTestTransport implements HostTransport {
  path: string = '';
  response: TunnelHttpResponse = new TunnelHttpResponse();

  getState(): string { return 'ready'; }
  connect(): Promise<void> { return Promise.resolve(); }
  ready(): Promise<void> { return Promise.resolve(); }
  close(): void {}

  fetch(method: string, path: string, headers: Map<string, string>, body?: Uint8Array): Promise<TunnelHttpResponse> {
    this.path = path;
    return Promise.resolve(this.response);
  }

  openWebSocket(path: string): SocketLike {
    throw new Error('The file preview uses HTTP.');
  }
}

export default function workspaceModelsTest() {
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
