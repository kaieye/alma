import { describe, it, expect } from '@ohos/hypium';
import { FolderListing, GitStatus, GitChange } from '../../main/ets/core/networking/WorkspaceClient';
import { Wire } from '../../main/ets/core/herdr/HerdrModels';

/**
 * The workspace models: the folder listing and the git status parse from the
 * host's JSON (the shapes `GET /api/fs/browse` and `GET /api/workspaces/:id/
 * git/status` answer).
 */
export default function workspaceModelsTest() {
  describe('FolderListing.from', () => {
    it('reads the folder path, parent and entries', 0, () => {
      const json = '{"path":"/code/alma","parent":"/code","entries":['
        + '{"name":"src","path":"/code/alma/src","isDirectory":true},'
        + '{"name":"README.md","path":"/code/alma/README.md","isDirectory":false}]}';
      const listing = FolderListing.from(Wire.parseObject(json));
      expect(listing !== undefined).assertTrue();
      expect(listing?.path).assertEqual('/code/alma');
      expect(listing?.parent).assertEqual('/code');
      expect(listing?.entries.length).assertEqual(2);
      expect(listing?.entries[0].isDirectory).assertTrue();
      expect(listing?.entries[1].isDirectory).assertFalse();
    });

    it('drops entries without a name and tolerates a missing list', 0, () => {
      const raw = Wire.parseObject('{"path":"/x","entries":[{"path":"/x/a"}]}');
      expect(FolderListing.from(raw)?.entries.length).assertEqual(0);
      expect(FolderListing.from(Wire.parseObject('{}'))?.entries.length).assertEqual(0);
      expect(FolderListing.from(undefined) === undefined).assertTrue();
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
