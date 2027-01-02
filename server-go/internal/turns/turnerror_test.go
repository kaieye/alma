package turns

import (
	"context"
	"strings"
	"testing"
	"time"

	"github.com/yetone/alma/server-go/ai/jsjson"
	"github.com/yetone/alma/server-go/internal/jsonx"
	"github.com/yetone/alma/server-go/internal/nodebridge"
)

func TestSavedTurnError(t *testing.T) {
	now := time.Date(2027, 1, 2, 12, 0, 0, 0, time.UTC)
	quota := "WorkBuddy AI: usage exceeds frequency limit, but don't worry, your usage will reset at 2027-01-03 10:23:02 UTC+8"
	for _, c := range []struct {
		name string
		e    *nodebridge.TurnError
		want string // a part of the JSON; "" = nothing is kept
	}{
		{"none", nil, ""},
		{"stopped", &nodebridge.TurnError{Name: "AbortError", Message: "aborted"}, ""},
		{"nothing known", &nodebridge.TurnError{Message: "Generation failed"}, ""},
		{"a used-up quota", &nodebridge.TurnError{Name: "AI_APICallError", Message: quota, StatusCode: 429}, `"message":"WorkBuddy AI: usage exceeds`},
		{"its status", &nodebridge.TurnError{Message: quota, StatusCode: 429}, `"statusCode":429`},
		{"the provider's own words", &nodebridge.TurnError{Message: "Bad Request", StatusCode: 400, ResponseBody: `{"error":{"message":"model is retired","type":"invalid_request_error"}}`}, `{"message":"model is retired","statusCode":400,"type":"invalid_request_error"}`},
		{"an object as the message", &nodebridge.TurnError{Message: `provider said: {"error":{"message":"no credit left"}}`}, `"message":"no credit left"`},
		{"a cut connection", &nodebridge.TurnError{Name: "TypeError", Message: "terminated"}, "was cut off"},
	} {
		got := savedTurnError(c.e, now)
		if c.want == "" {
			if got != nil {
				t.Errorf("%s: kept %s", c.name, jsonx.Marshal(got))
			}
			continue
		}
		if got == nil || !strings.Contains(string(jsonx.Marshal(got)), c.want) {
			t.Errorf("%s: %s, want %s", c.name, jsonx.Marshal(got), c.want)
		}
	}
	long := savedTurnError(&nodebridge.TurnError{Message: strings.Repeat("额", 5000)}, now)
	if n := len([]rune(long.Val("message").(string))); n != turnErrorCap {
		t.Errorf("a long message keeps %d characters", n)
	}
	key := savedTurnError(&nodebridge.TurnError{Message: "Bad", ResponseBody: `{"error":{"message":"refused"},"api_key":"sk-abcdefghijklmnopqrstuvwxyz0123456789"}`}, now)
	if strings.Contains(string(jsonx.Marshal(key)), "sk-abc") {
		t.Errorf("a key is kept: %s", jsonx.Marshal(key))
	}
}

// A reply the stream ended with an error says so, and why, in its own row.
func TestFinalizeKeepsWhyTheReplyWasCut(t *testing.T) {
	zero, reason := 0.0, "error"
	resp := &nodebridge.TurnFinalizeResponse{PerfOffsetMs: &zero, GenerationRequestedAt: &zero}
	o := &nodebridge.TurnOutcome{TurnEndReason: &reason}
	tr := &turn{}
	v, err := jsjson.Decode([]byte(`{"type":"error","error":{"type":"usage_limit","message":"usage resets at 10:23"}}`))
	if err != nil {
		t.Fatal(err)
	}
	tr.setCaptured(v, false)
	post, err := tr.postGenMetadata(o, resp, finalizeObj(t, `{}`))
	if err != nil {
		t.Fatal(err)
	}
	if got := string(jsonx.Marshal(post)); !strings.Contains(got, `"turnEndReason":"error","turnError":{"message":"usage resets at 10:23"`) {
		t.Fatalf("got %s", got)
	}
	o.TurnEndReason = nil // no reason came with it
	post, _ = tr.postGenMetadata(o, resp, finalizeObj(t, `{}`))
	if got := string(jsonx.Marshal(post)); !strings.Contains(got, `"turnEndReason":"error","turnError":{`) {
		t.Fatalf("no reason: %s", got)
	}
	tr.setCaptured(nil, false)
	post, _ = tr.postGenMetadata(o, resp, finalizeObj(t, `{}`))
	if got := string(jsonx.Marshal(post)); got != `{}` {
		t.Fatalf("a good reply: %s", got)
	}
}

// What a thrown error leaves of a reply is marked the same way, once.
func TestKeepCutReason(t *testing.T) {
	stored := map[string]string{"t--a": `{}`, "t--b": `{"turnEndReason":"abort"}`}
	r := &Runner{}
	r.MessageMetadata = func(_ context.Context, id string, build func(any) (*jsonx.Object, error)) (bool, error) {
		cur, err := jsonx.Parse([]byte(stored[id]))
		if err != nil {
			t.Fatal(err)
		}
		patch, err := build(cur)
		if err != nil {
			return false, err
		}
		stored[id] = string(jsonx.Marshal(patch))
		return true, nil
	}
	tr := &turn{r: r, p: &nodebridge.TurnPrepareResponse{}}
	e := &nodebridge.TurnError{Message: "quota is used up", StatusCode: 429}
	tr.keepCutReason(context.Background(), "t--a", e)
	tr.keepCutReason(context.Background(), "t--b", e)
	if want := `{"turnEndReason":"error","turnError":{"message":"quota is used up","statusCode":429}}`; stored["t--a"] != want {
		t.Errorf("cut: %s", stored["t--a"])
	}
	if stored["t--b"] != `{"turnEndReason":"abort"}` {
		t.Errorf("a stopped reply became a failure: %s", stored["t--b"])
	}
	tr.keepCutReason(context.Background(), "", e) // no row: nothing to mark
}
