import { describe, it, expect } from '@ohos/hypium';
import { threadLinkId, composeLinkText } from '../../main/ets/platform/DeepLink';

/**
 * System-entry links besides pairing: `alma://thread/<id>` opens a
 * conversation, `alma://compose?text=…` starts a new chat with a draft (the
 * Android intent and the iOS `alma://thread` / `alma://share` handling).
 */
export default function deepLinkParseTest() {
  describe('threadLinkId', () => {
    it('reads a thread link and percent-decodes the id', 0, () => {
      expect(threadLinkId('alma://thread/t1')).assertEqual('t1');
      expect(threadLinkId('alma://thread/my%2Fthread')).assertEqual('my/thread');
      expect(threadLinkId('alma:thread/t1')).assertEqual('t1');
    });

    it('rejects other routes and non-alma schemes', 0, () => {
      expect(threadLinkId('alma://connect?u=https%3A%2F%2Fx') === undefined).assertTrue();
      expect(threadLinkId('alma://thread') === undefined).assertTrue();
      expect(threadLinkId('https://thread/t1') === undefined).assertTrue();
      expect(threadLinkId('') === undefined).assertTrue();
      expect(threadLinkId(undefined) === undefined).assertTrue();
    });
  });

  describe('composeLinkText', () => {
    it('reads the prefilled text', 0, () => {
      expect(composeLinkText('alma://compose?text=hello+world')).assertEqual('hello world');
      expect(composeLinkText('alma://compose?text=caf%C3%A9')).assertEqual('café');
      expect(composeLinkText('alma://compose')).assertEqual('');
    });

    it('ignores another route', 0, () => {
      expect(composeLinkText('alma://thread/t1') === undefined).assertTrue();
      expect(composeLinkText('https://compose?text=x') === undefined).assertTrue();
    });
  });
}
