package app

import (
	"strings"
	"testing"
	"time"

	"github.com/egoist/mygo/ui"

	"github.com/yetone/alma/desktop-native/internal/api"
	"github.com/yetone/alma/desktop-native/internal/i18n"
)

func cutWith(t *testing.T, e map[string]any) *api.Message {
	t.Helper()
	meta := map[string]any{"turnEndReason": "error"}
	if e != nil {
		meta["turnError"] = e
	}
	m := makeMsg(t, "b1", []api.Part{{Type: "text", Text: "half an answer"}}, meta)
	return &m
}

// A cut reply says why: "Reply interrupted" alone left people guessing
// whether to wait, change the key or press Retry (GitHub #1816).
func TestCutReason(t *testing.T) {
	now := time.Date(2027, 1, 2, 12, 0, 0, 0, time.Local)
	soon, far := now.Add(3*time.Hour), now.Add(72*time.Hour)
	long := "The model returned an error while it was writing. " + strings.Repeat("Each word of it matters to whoever reads it. ", 8)
	for _, tc := range []struct {
		name                  string
		e                     map[string]any
		title, headline, more string
	}{
		{name: "from before reasons were kept"},
		{name: "the provider's own words", e: map[string]any{"message": "Model is not available in your region"}, headline: "Model is not available in your region"},
		{name: "a known failure", e: map[string]any{"message": "dial tcp 1.2.3.4:443: connect: connection refused"},
			headline: "Could not reach the server (connection refused).", more: "dial tcp 1.2.3.4:443: connect: connection refused"},
		{name: "a limit that ends today", e: map[string]any{"message": "You have hit your 5-hour limit", "statusCode": 429, "resetAt": soon.UTC().Format(time.RFC3339)},
			title: "Usage limit reached · Resets at " + fxSysTime(soon), headline: "You have hit your 5-hour limit"},
		{name: "a limit that ends another day", e: map[string]any{"message": "Weekly limit", "statusCode": 429, "resetAt": far.UTC().Format(time.RFC3339)},
			title: "Usage limit reached · Resets at " + fxSysMonthDay(far) + " " + fxSysTime(far), headline: "Weekly limit"},
		{name: "a limit that is over", e: map[string]any{"message": "Weekly limit", "statusCode": 429, "resetAt": now.Add(-time.Hour).UTC().Format(time.RFC3339)},
			title: "Usage limit reached", headline: "Weekly limit"},
		{name: "a limit without a word", e: map[string]any{"code": "insufficient_quota"}, title: "Usage limit reached"},
	} {
		title, headline, more := cutReason(cutWith(t, tc.e), now)
		if title != tc.title || headline != tc.headline || more != tc.more {
			t.Errorf("%s: %q, %q, %q; want %q, %q, %q", tc.name, title, headline, more, tc.title, tc.headline, tc.more)
		}
	}
	_, headline, more := cutReason(cutWith(t, map[string]any{"message": long}), now)
	if !strings.HasSuffix(headline, "…") || more != strings.TrimSpace(long) {
		t.Errorf("a long one: %q, %q", headline, more)
	}
}

// The common failures read in the person's language: they were English in
// every one.
func TestKnownErrorsAreTranslated(t *testing.T) {
	t.Cleanup(func() { i18n.SetLanguage("en") })
	for _, raw := range []string{"HTTP 429", "overloaded", "unauthorized", "prompt is too long", "timed out", "connection refused", "502 bad gateway"} {
		i18n.SetLanguage("en")
		en := uxKnownErrorHeadline(raw)
		if en == "" {
			t.Fatalf("%q is not known", raw)
		}
		for _, lang := range []string{"zh-CN", "zh-TW", "ja", "ko", "ru", "tr", "vi"} {
			i18n.SetLanguage(lang)
			if got := uxKnownErrorHeadline(raw); got == en || got == "" {
				t.Errorf("%s: %q reads %q", lang, raw, got)
			}
		}
	}
}

// The note under a cut reply, in the whole window: what happened, the
// provider's words, the way on. A reply from before keeps the plain note.
func TestCutReplyShowsWhy(t *testing.T) {
	t.Cleanup(func() { i18n.SetLanguage("en") })
	trace := "upstream connect error: connection refused\n  at dial (net.go:81)\n  at fetch (client.go:42)"
	for _, tc := range []struct {
		name, lang  string
		dark        bool
		e           map[string]any
		want, never []string
	}{
		{name: "limit-light", lang: "en", e: map[string]any{"message": "You have hit your 5-hour limit", "statusCode": 429,
			"resetAt": time.Now().Add(3 * time.Hour).UTC().Format(time.RFC3339)},
			want: []string{"Usage limit reached", "Resets at", "You have hit your 5-hour limit"}, never: []string{"may be incomplete"}},
		{name: "limit-zh-dark", lang: "zh-CN", dark: true, e: map[string]any{"message": "You have hit your 5-hour limit", "statusCode": 429,
			"resetAt": time.Now().Add(3 * time.Hour).UTC().Format(time.RFC3339)},
			want: []string{"已达到用量上限", "You have hit your 5-hour limit"}},
		{name: "refused-zh-light", lang: "zh-CN", e: map[string]any{"message": trace}, want: []string{"连不上服务器", "详情", "选择模型..."}, never: []string{"net.go:81"}},
		{name: "old-light", lang: "en", want: []string{"may be incomplete"}, never: []string{"Details"}},
	} {
		i18n.SetLanguage(tc.lang)
		a, ts := liveApp()
		m := cutWith(t, tc.e)
		ts.data.Messages = []api.Message{mustMsg("u1", "user", "Sum up the three reports", 0), *m}
		tt := ui.NewTester(a.View, 1200, 800)
		tt.SetDark(tc.dark)
		for range 70 {
			tt.Advance(16 * time.Millisecond)
			tt.Frame()
		}
		botIMShot(t, tt, "cut-why-"+tc.name+".png")
		all := strings.Join(tt.Texts(), "\n")
		for _, w := range tc.want {
			if !strings.Contains(all, w) {
				t.Errorf("%s: no %q in %q", tc.name, w, all)
			}
		}
		for _, w := range tc.never {
			if strings.Contains(all, w) {
				t.Errorf("%s: %q shows", tc.name, w)
			}
		}
		if tc.name == "refused-zh-light" {
			tt.Click("详情 ▸")
			for range 30 {
				tt.Advance(16 * time.Millisecond)
				tt.Frame()
			}
			botIMShot(t, tt, "cut-why-"+tc.name+"-open.png")
			if !strings.Contains(strings.Join(tt.Texts(), "\n"), "net.go:81") {
				t.Error("Details does not open the rest")
			}
		}
		a.Close()
	}
}
