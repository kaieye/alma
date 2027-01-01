import { describe, it, expect } from '@ohos/hypium';
import { Board, BoardCard, BoardDetail, boardColumn, foldBoardContext, movePatch, parallelPatch } from '../../main/ets/core/boards/BoardModels';
import { Wire } from '../../main/ets/core/herdr/HerdrModels';

function obj(text: string): Record<string, Object> {
  return Wire.parseObject(text) as Record<string, Object>;
}

export default function boardsTest() {
  describe('Boards', () => {
    it('parses a board with counts and auto-run', 0, () => {
      const board = Board.from(obj('{"id":"b_k3x9q2","name":"Alma 0.5","parallel":2,"counts":{"todo":3,"doing":2,"review":1,"done":7,"needsYou":1}}'));
      expect(board !== undefined).assertTrue();
      if (board !== undefined) {
        expect(board.id).assertEqual('b_k3x9q2');
        expect(board.name).assertEqual('Alma 0.5');
        expect(board.parallel).assertEqual(2);
        expect(board.counts.todo).assertEqual(3);
        expect(board.counts.needsYou).assertEqual(1);
      }
    });

    it('rejects board rows without an id and defaults an empty name', 0, () => {
      expect(Board.from(obj('{"name":"missing id"}')) === undefined).assertTrue();
      const board = Board.from(obj('{"id":"b1","name":"  "}'));
      expect(board?.name).assertEqual('b1');
    });

    it('filters malformed rows from board lists', 0, () => {
      const list = Board.list(obj('{"boards":[{"id":"b1"},{"name":"no id"},7]}'));
      expect(list.length).assertEqual(1);
      expect(list[0].id).assertEqual('b1');
    });

    it('parses a realistic card, chat, status and needsYou flag', 0, () => {
      const card = BoardCard.from(obj('{"id":"c_7hd2ma","boardId":"b_k3x9q2","title":"Fix login timeout","body":"Increase it","column":"doing","order":3,"chat":{"paneId":"w2:p31","status":"working","title":"Raising timeout"},"needsYou":false,"lastReply":"Done soon","error":null}'));
      expect(card !== undefined).assertTrue();
      if (card !== undefined) {
        expect(card.id).assertEqual('c_7hd2ma');
        expect(card.column).assertEqual('doing');
        expect(card.order).assertEqual(3);
        expect(card.paneId).assertEqual('w2:p31');
        expect(card.status).assertEqual('working');
        expect(card.statusLabel()).assertEqual('Working');
        expect(card.needsYou).assertFalse();
      }
    });

    it('defaults absent fields and maps unknown columns to To do', 0, () => {
      const card = BoardCard.from(obj('{"id":"c1","column":"future"}'));
      expect(card?.column).assertEqual('todo');
      expect(card?.title).assertEqual('');
      expect(card?.status).assertEqual('');
    });

    it('derives needsYou from blocked chat when absent', 0, () => {
      const card = BoardCard.from(obj('{"id":"c1","chat":{"paneId":"p1","status":"blocked"}}'));
      expect(card?.needsYou).assertTrue();
      expect(card?.statusLabel()).assertEqual('Needs you');
    });

    it('keeps an explicit needsYou false even when chat is blocked', 0, () => {
      const card = BoardCard.from(obj('{"id":"c1","needsYou":false,"chat":{"status":"blocked"}}'));
      expect(card?.needsYou).assertFalse();
      expect(card?.statusLabel()).assertEqual('Needs input');
    });

    it('derives gone and error card labels', 0, () => {
      const gone = BoardCard.from(obj('{"id":"c1","chat":{"paneId":"p1","status":"gone"}}'));
      const failed = BoardCard.from(obj('{"id":"c2","error":"Could not start"}'));
      expect(gone?.statusLabel()).assertEqual('Chat closed');
      expect(gone?.hasLiveChat()).assertFalse();
      expect(failed?.statusLabel()).assertEqual('Error');
    });

    it('only opens a board chat while its pane is still live', 0, () => {
      const live = BoardCard.from(obj('{"id":"c1","chat":{"paneId":"w2:p31","status":"working"}}'));
      const closed = BoardCard.from(obj('{"id":"c2","chat":{"paneId":"w2:p32","status":"gone"}}'));
      const noPane = BoardCard.from(obj('{"id":"c3","chat":{"status":"working"}}'));
      expect(live?.hasLiveChat()).assertTrue();
      expect(closed?.hasLiveChat()).assertFalse();
      expect(noPane?.hasLiveChat()).assertFalse();
    });

    it('folds the board context marker from task text', 0, () => {
      expect(foldBoardContext('Do the work\n\n---\n[Board context]\nBoard: X')).assertEqual('Do the work');
    });

    it('preserves text that has no board context marker', 0, () => {
      expect(foldBoardContext('plain task\nwith details')).assertEqual('plain task\nwith details');
    });

    it('turns auto-run off with parallel zero', 0, () => {
      expect(parallelPatch(false, 7)['parallel']).assertEqual(0);
    });

    it('restores the previous nonzero parallel count or defaults to five', 0, () => {
      expect(parallelPatch(true, 3)['parallel']).assertEqual(3);
      expect(parallelPatch(true, 0)['parallel']).assertEqual(5);
    });

    it('caps the requested parallel count at twenty', 0, () => {
      expect(parallelPatch(true, 25)['parallel']).assertEqual(20);
    });

    it('creates move patches with optional index and a safe column', 0, () => {
      const at = movePatch('review', 2);
      expect(at['column']).assertEqual('review');
      expect(at['index']).assertEqual(2);
      const bottom = movePatch('unknown');
      expect(bottom['column']).assertEqual('todo');
      expect(bottom['index'] === undefined).assertTrue();
      expect(boardColumn('done').title).assertEqual('Done');
    });

    it('parses details and sorts cards within a lane by order', 0, () => {
      const detail = BoardDetail.from(obj('{"board":{"id":"b1"},"cards":[{"id":"c2","column":"doing","order":2},{"id":"c1","column":"doing","order":0},{"id":"c3","column":"done"}]}'));
      expect(detail !== undefined).assertTrue();
      if (detail !== undefined) {
        expect(detail.lane('doing').length).assertEqual(2);
        expect(detail.lane('doing')[0].id).assertEqual('c1');
      }
    });
  });
}
