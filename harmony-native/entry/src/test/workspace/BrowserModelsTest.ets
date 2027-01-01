import { describe, it, expect } from '@ohos/hypium';
import { Wire } from '../../main/ets/core/herdr/HerdrModels';
import { BrowserHistory, BrowserTab, BrowserVisit, BrowserZoom } from '../../main/ets/core/workspace/BrowserModels';
import { ScreenHeartbeat } from '../../main/ets/core/workspace/ScreenHeartbeat';
import { WorkspaceFrame, WorkspacePoint, WorkspaceViewport } from '../../main/ets/core/workspace/WorkspaceFrame';

function object(value: string): Record<string, Object> {
  return Wire.parseObject(value) as Record<string, Object>;
}

export default function browserModelsTest() {
  describe('Workspace screen', () => {
    it('decodes the binary JPEG header without taking bytes from the image', 0, () => {
      const bytes = new Uint8Array([1, 0, 0, 1, 5, 7, 128, 4, 56, 255, 216, 255]);
      const frame = WorkspaceFrame.fromBinary(bytes.buffer as ArrayBuffer);
      expect(frame?.sequence).assertEqual(261);
      expect(frame?.width).assertEqual(1920);
      expect(frame?.height).assertEqual(1080);
      expect(frame?.bytes?.[0]).assertEqual(255);
      bytes[0] = 2;
      expect(WorkspaceFrame.fromBinary(bytes.buffer as ArrayBuffer) === undefined).assertTrue();
    });

    it('maps a screen tap to fractional coordinates and excludes letterbox bars', 0, () => {
      const point = WorkspaceViewport.fraction(300, 275, 400, 600, 1920, 960);
      expect(point?.x).assertEqual(0.75);
      expect(point?.y).assertEqual(0.375);
      expect(WorkspaceViewport.fraction(300, 190, 400, 600, 1920, 960) === undefined).assertTrue();
    });

    it('marks stalled frames and missing pulses while allowing an idle screen', 0, () => {
      const watch = new ScreenHeartbeat();
      watch.drew(1, 900);
      watch.pulse(1, 1000);
      watch.pulse(1, 4000);
      expect(watch.frozenFor(4200)).assertEqual(0);
      watch.pulse(2, 5000);
      watch.pulse(3, 6500);
      expect(watch.frozenFor(7000)).assertEqual(2000);
      watch.drew(2, 7100);
      expect(watch.frozenFor(9150)).assertEqual(2050);
      watch.drew(3, 9200);
      expect(watch.frozenFor(9999)).assertEqual(0);
      expect(watch.frozenFor(10000)).assertEqual(3500);
      watch.reset();
      expect(watch.frozenFor(15000)).assertEqual(0);
    });
  });

  describe('Workspace browser', () => {
    it('keeps the page point under a pinch and clamps panning to the viewport', 0, () => {
      const anchor = new WorkspacePoint();
      anchor.x = 120;
      anchor.y = 200;
      const zoom = new BrowserZoom().pinch(anchor, anchor, 2, 400, 600);
      expect(zoom.local(120, 200).x).assertEqual(120);
      expect(zoom.local(120, 200).y).assertEqual(200);
      const edge = zoom.pan(500, -1000, 400, 600);
      expect(edge.x).assertEqual(0);
      expect(edge.y).assertEqual(-600);
      expect(new BrowserZoom().pinch(anchor, anchor, 8, 400, 600).scale).assertEqual(4);
      expect(zoom.pinch(anchor, anchor, 0.2, 400, 600).x).assertEqual(0);
    });

    it('keeps unique recent pages and preserves the last known title', 0, () => {
      let history: BrowserVisit[] = [];
      history = BrowserHistory.note(history, 'https://one.test/', 'First page');
      history = BrowserHistory.note(history, 'https://two.test/', 'Second page');
      history = BrowserHistory.note(history, 'https://one.test/', '');
      history = BrowserHistory.note(history, 'about:blank', 'Blank');
      expect(history.length).assertEqual(2);
      expect(history[0].title).assertEqual('First page');
      expect(BrowserHistory.decode(JSON.stringify(history))[1].url).assertEqual('https://two.test/');
    });

    it('ranks history address prefixes before title and address matches', 0, () => {
      const history = [
        new BrowserVisit('https://archive.test/f', 'Example'),
        new BrowserVisit('https://www.example.test/docs', 'Docs'),
        new BrowserVisit('https://example.test/', 'Home')
      ];
      const matches = BrowserHistory.matches(history, 'example', '');
      expect(matches[0].title).assertEqual('Docs');
      expect(matches[2].title).assertEqual('Example');
      expect(BrowserHistory.matches(history, 'https://example.test/', 'https://example.test/').length).assertEqual(2);
    });

    it('maps a tap into the host viewport and rejects the letterbox bars', 0, () => {
      const landscape = WorkspaceViewport.point(200, 300, 400, 600, 800, 400);
      expect(landscape?.x).assertEqual(400);
      expect(landscape?.y).assertEqual(200);
      expect(WorkspaceViewport.point(200, 199, 400, 600, 800, 400) === undefined).assertTrue();
      expect(WorkspaceViewport.point(399.9, 399.9, 400, 600, 800, 400)?.x).assertEqual(799);
      expect(WorkspaceViewport.point(20, 100, 600, 400, 300, 400) === undefined).assertTrue();
    });

    it('requires a frame payload and a valid CSS size', 0, () => {
      const frame = WorkspaceFrame.fromJson(object('{"data":"/9j/","width":1024,"height":768,"seq":11}'));
      expect(frame?.width).assertEqual(1024);
      expect(frame?.sequence).assertEqual(11);
      expect(WorkspaceFrame.fromJson(object('{"data":"/9j/","width":0,"height":768}')) === undefined).assertTrue();
    });

    it('keeps remote tab identity, address, and agent status', 0, () => {
      const tab = BrowserTab.from(object('{"id":"tab","url":"https://example.test/","title":"Example","agent":true}'));
      expect(tab?.id).assertEqual('tab');
      expect(tab?.label()).assertEqual('Example');
      expect(tab?.agent).assertTrue();
      expect(BrowserTab.from(object('{"id":"blank"}'))?.label()).assertEqual('New Tab');
    });
  });
}
