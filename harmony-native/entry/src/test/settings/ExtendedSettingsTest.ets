import { describe, it, expect } from '@ohos/hypium';
import {
  QuotaLoadResult,
  UsageStatsModel,
  UsageMetricModel,
  SharedPagesSnapshot,
  SharedPageConfigModel
} from '../../main/ets/features/settings/ExtendedSettingsPages';
import { Wire } from '../../main/ets/core/herdr/HerdrModels';

function obj(text: string): Record<string, Object> {
  return Wire.parseObject(text) as Record<string, Object>;
}

function objects(text: string): Object[] {
  const parsed: Object = JSON.parse(text) as Object;
  return Array.isArray(parsed) ? parsed as Object[] : [];
}

/**
 * Wire shapes for Settings → Quota Left, Usage and Shared Web Pages, ported
 * from `ios-native/Alma/Settings/QuotaPage.swift`, `UsagePage.swift` and
 * `Chat/WidgetView.swift` (`CardShareStore`), with Android's twins in
 * `settings/QuotaPage.kt`, `settings/UsagePage.kt` and `chat/WidgetView.kt`.
 */
export default function extendedSettingsTest() {
  describe('Quota Left', () => {
    it('parses accounts and sorts vendors claude, codex, agy, then others', 0, () => {
      const result = QuotaLoadResult.from(obj(`{
        "pending": true,
        "accounts": [
          {"id":"agy-1","provider":"agy","name":"Antigravity","account":"a@example.com","plan":"Pro",
           "windows":[{"name":"5 hours","used":92,"resetsAt":"2026-12-29T12:00:00Z"}]},
          {"id":"codex-1","provider":"codex","name":"Codex","account":"c@example.com",
           "windows":[{"name":"7 days","used":10},{"name":"Monthly","text":"unlimited"}]},
          {"id":"claude-1","provider":"claude","name":"Claude","account":"k@example.com",
           "windows":[{"name":"5 hours","used":40},{"name":"Weekly","used":5}]}
        ]
      }`));
      expect(result.pending).assertTrue();
      expect(result.accounts.length).assertEqual(3);
      expect(result.accounts[0].vendor()).assertEqual('claude');
      expect(result.accounts[1].vendor()).assertEqual('codex');
      expect(result.accounts[2].vendor()).assertEqual('agy');
    });

    it('marks a window low at 10% left and keeps text windows without a bar', 0, () => {
      const window = QuotaLoadResult.from(obj(
        '{"accounts":[{"id":"a","provider":"claude","name":"Claude","windows":[{"name":"5 hours","used":90}]}]}'
      )).accounts[0].windows[0];
      expect(window.left()).assertEqual(10);
      expect(window.figure(false)).assertEqual('10%');
      const text = QuotaLoadResult.from(obj(
        '{"accounts":[{"id":"b","provider":"claude","name":"Claude","windows":[{"name":"Monthly","text":"Pay as you go"}]}]}'
      )).accounts[0].windows[0];
      expect(text.left() === undefined).assertTrue();
      expect(text.figure(false)).assertEqual('Pay as you go');
    });

    it('titles the known window names in Chinese and English', 0, () => {
      const window = QuotaLoadResult.from(obj(
        '{"accounts":[{"id":"a","provider":"claude","name":"Claude","windows":[{"name":"5 hours"}]}]}'
      )).accounts[0].windows[0];
      expect(window.title(false)).assertEqual('5-hour');
      expect(window.title(true)).assertEqual('5 小时');
    });
  });

  describe('Usage', () => {
    it('reads the summary and keeps priced and unpriced shares apart', 0, () => {
      const stats = UsageStatsModel.from(obj(`{
        "summary":{"totalCost":12.5,"totalTokens":1000,"totalInputTokens":600,"totalOutputTokens":400,
                   "totalCachedTokens":200,"totalCacheWriteTokens":50,"messageCount":7,"unknownPricingModelCount":2},
        "pricingReady": false,
        "byProvider":[{"providerId":"anthropic","totalTokens":800,"cost":10,"pricingStatus":"priced"}],
        "byModel":[{"providerId":"anthropic","modelId":"opus","providerName":"Anthropic",
                    "totalTokens":800,"cost":10,"pricingStatus":"unknown"}]
      }`)) as UsageStatsModel;
      expect(stats.cost).assertEqual(12.5);
      expect(stats.tokens).assertEqual(1000);
      expect(stats.input).assertEqual(600);
      expect(stats.messages).assertEqual(7);
      expect(stats.unpriced).assertEqual(2);
      expect(stats.pricesPending).assertTrue();
      expect(stats.providers.length).assertEqual(1);
      expect(stats.models[0].id).assertEqual('anthropic:opus');
      expect(stats.models[0].pricing).assertEqual('unknown');
    });

    it('sorts by the chosen metric, then the other one', 0, () => {
      const stats = UsageStatsModel.from(obj(`{
        "summary":{},
        "byModel":[
          {"providerId":"p","modelId":"cheap","totalTokens":900,"cost":1},
          {"providerId":"p","modelId":"pricey","totalTokens":10,"cost":9},
          {"providerId":"p","modelId":"tie","totalTokens":10,"cost":9}
        ]
      }`)) as UsageStatsModel;
      expect(UsageStatsModel.sorted(stats.models, UsageMetricModel.Cost)[0].id).assertEqual('p:pricey');
      expect(UsageStatsModel.sorted(stats.models, UsageMetricModel.Tokens)[0].id).assertEqual('p:cheap');
    });

    it('returns no stats for a host without the route', 0, () => {
      expect(UsageStatsModel.from(undefined) === undefined).assertTrue();
      expect(UsageStatsModel.from(obj('{}')) === undefined).assertTrue();
    });
  });

  describe('Shared Web Pages', () => {
    it('parses shares and the share-server config', 0, () => {
      const snapshot = SharedPagesSnapshot.from(objects(`[
        {"sourceKey":"s1","cardId":"c1","slug":"abc","shareUrl":"https://share.alma.now/abc","title":"Report",
         "visibility":"passcode","viewCount":12,"publishedHash":"aaa","currentHash":"bbb"}
      ]`), obj('{"shareServerUrl":"https://share.example","defaultShareServerUrl":"https://share.alma.now","hasToken":true}'));
      expect(snapshot.shares.length).assertEqual(1);
      expect(snapshot.shares[0].isProtected()).assertTrue();
      expect(snapshot.shares[0].hasUpdate()).assertTrue();
      expect(snapshot.shares[0].viewCount).assertEqual(12);
      expect(snapshot.config.shareServerUrl).assertEqual('https://share.example');
      expect(snapshot.config.hasToken).assertTrue();
    });

    it('drops a share missing sourceKey, slug or URL', 0, () => {
      const snapshot = SharedPagesSnapshot.from(objects(`[
        {"slug":"no-source","shareUrl":"https://x/y"},
        {"sourceKey":"k","shareUrl":"https://x/y"},
        {"sourceKey":"k","slug":"s"}
      ]`), undefined);
      expect(snapshot.shares.length).assertEqual(0);
    });

    it('keeps the default share server when the host sends none', 0, () => {
      const config = SharedPageConfigModel.from(undefined);
      expect(config.defaultShareServerUrl).assertEqual('https://share.alma.now');
      expect(config.hasToken).assertFalse();
    });
  });
}
