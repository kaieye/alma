import { describe, expect, it } from '@ohos/hypium';
import { ComposerMarks, ReplyTo, Cite, replyExcerpt, selectedPassage, EXCERPT_MAX } from '../../main/ets/core/chat/MessageReply';

/**
 * Replies, quotes and edits: the client half of `shared/lib/messageReply.ts`.
 *
 * The cases follow that contract (`buildReplyTo`, `normalizeReplyTo`,
 * `replyExcerpt`) and the two phone models' composer marks
 * (`ios-native/Alma/Chat/ThreadModel.swift:1335`, `android…ThreadModel.kt:1290`).
 */
export default function messageReplyTest() {
  describe('ReplyTo', () => {
    it('points at a stored message and trims its excerpt to one line', 0, () => {
      const reply = ReplyTo.build('m1', 't1', 'assistant', 'Here\nis   the\ntext');
      expect(reply !== undefined).assertTrue();
      expect(reply?.messageId).assertEqual('m1');
      expect(reply?.threadId).assertEqual('t1');
      expect(reply?.role).assertEqual('assistant');
      expect(reply?.excerpt).assertEqual('Here is the text');
    });

    it('refuses an optimistic bubble, whose id the server replaces', 0, () => {
      expect(ReplyTo.build('optimistic-1', 't1', 'user', 'hello') === undefined).assertTrue();
      expect(ReplyTo.build('', 't1', 'user', 'hello') === undefined).assertTrue();
      expect(ReplyTo.build('m1', 't1', 'system', 'hello') === undefined).assertTrue();
    });

    it('caps a long excerpt at the shared limit', 0, () => {
      const long = 'x'.repeat(EXCERPT_MAX + 40);
      const reply = ReplyTo.build('m1', 't1', 'user', long);
      expect(reply?.excerpt.length).assertEqual(EXCERPT_MAX);
      expect(reply?.excerpt.endsWith('…')).assertTrue();
    });

    it('reads a stored replyTo, dropping a malformed one', 0, () => {
      const raw: Record<string, Object> = {};
      raw['messageId'] = 'm2';
      raw['threadId'] = 't1';
      raw['role'] = 'user';
      raw['excerpt'] = 'quoted';
      const reply = ReplyTo.from(raw);
      expect(reply?.messageId).assertEqual('m2');
      expect(reply?.role).assertEqual('user');

      const bad: Record<string, Object> = {};
      bad['messageId'] = 'optimistic-9';
      expect(ReplyTo.from(bad) === undefined).assertTrue();
      expect(ReplyTo.from(undefined) === undefined).assertTrue();
    });

    it('defaults an unknown role to assistant, as the shared normalizer does', 0, () => {
      const raw: Record<string, Object> = {};
      raw['messageId'] = 'm3';
      raw['role'] = 'something-else';
      expect(ReplyTo.from(raw)?.role).assertEqual('assistant');
    });

    it('writes the wire shape both phone sockets send', 0, () => {
      const reply = ReplyTo.build('m1', 't1', 'user', 'hi');
      expect(reply?.json()['messageId']).assertEqual('m1');
      expect(reply?.json()['threadId']).assertEqual('t1');
      expect(reply?.json()['role']).assertEqual('user');
      expect(reply?.json()['excerpt']).assertEqual('hi');
    });
  });

  describe('Cite', () => {
    it('quotes a selected passage of a stored message', 0, () => {
      const cite = Cite.build('m1', 't1', 'the  selected   words');
      expect(cite?.text).assertEqual('the selected words');
      expect(cite?.messageId).assertEqual('m1');
    });

    it('refuses an empty passage or an optimistic id', 0, () => {
      expect(Cite.build('m1', 't1', '   ') === undefined).assertTrue();
      expect(Cite.build('optimistic-2', 't1', 'words') === undefined).assertTrue();
    });

    it('keeps only a non-empty note on the wire', 0, () => {
      const cite = Cite.build('m1', 't1', 'words');
      expect(cite?.json()['note'] === undefined).assertTrue();
      if (cite !== undefined) {
        cite.note = 'a note';
        expect(cite.json()['note']).assertEqual('a note');
      }
    });
  });

  describe('ComposerMarks', () => {
    it('starts a reply and hands it to the send once', 0, () => {
      const marks = new ComposerMarks();
      expect(marks.beginReply('m1', 't1', 'assistant', 'answer')).assertTrue();
      expect(marks.replying?.messageId).assertEqual('m1');
      expect(marks.takeReply()?.messageId).assertEqual('m1');
      expect(marks.replying === undefined).assertTrue();
      expect(marks.takeReply() === undefined).assertTrue();
    });

    it('refuses a reply to an optimistic bubble', 0, () => {
      const marks = new ComposerMarks();
      expect(marks.beginReply('optimistic-3', 't1', 'user', 'hi')).assertFalse();
      expect(marks.replying === undefined).assertTrue();
    });

    it('an edit owns the field: no reply can start while one is open', 0, () => {
      const marks = new ComposerMarks();
      const kept = ReplyTo.build('m1', 't1', 'user', 'earlier reply');
      marks.beginEdit('m2', 'the text', kept);
      expect(marks.isEditing()).assertTrue();
      expect(marks.beginReply('m3', 't1', 'assistant', 'later')).assertFalse();
      expect(marks.replying === undefined).assertTrue();
      expect(marks.editingReply?.messageId).assertEqual('m1');
    });

    it('dropping a reply leaves an edit alone', 0, () => {
      const marks = new ComposerMarks();
      marks.beginEdit('m2', 'text', undefined);
      marks.cancelReply();
      expect(marks.isEditing()).assertTrue();
      expect(marks.editingId).assertEqual('m2');
    });

    it('a cancelled edit leaves no marks and a fresh reply works', 0, () => {
      const marks = new ComposerMarks();
      marks.beginEdit('m2', 'text', undefined);
      marks.cancelEdit();
      expect(marks.isEditing()).assertFalse();
      expect(marks.beginReply('m3', 't1', 'user', 'hi')).assertTrue();
    });

    it('a quote is a reply carrying the passage', 0, () => {
      const marks = new ComposerMarks();
      expect(marks.beginQuote('m1', 't1', 'assistant', 'whole answer', 'part of it')).assertTrue();
      expect(marks.replying?.messageId).assertEqual('m1');
      expect(marks.replying?.cite?.text).assertEqual('part of it');
    });
  });

  describe('replyExcerpt', () => {
    it('collapses whitespace, as the shared builder does', 0, () => {
      expect(replyExcerpt('  a \n b\t\tc  ')).assertEqual('a b c');
      expect(replyExcerpt('')).assertEqual('');
    });
  });

  describe('selectedPassage', () => {
    it('uses ArkUI UTF-16 selection offsets, including a surrogate pair', 0, () => {
      expect(selectedPassage('A😀BC', 1, 3)).assertEqual('😀');
      expect(selectedPassage('A😀BC', 3, 1)).assertEqual('😀');
    });

    it('clamps a stale range and trims whitespace-only selections', 0, () => {
      expect(selectedPassage('hello', -5, 50)).assertEqual('hello');
      expect(selectedPassage('hello', 4, 2)).assertEqual('ll');
      expect(selectedPassage(' hello ', 0, 1)).assertEqual('');
      expect(selectedPassage('hello', Number.NaN, 2)).assertEqual('');
    });
  });
}
