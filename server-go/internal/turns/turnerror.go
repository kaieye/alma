package turns

// Why a reply was cut off, kept with the reply. generation_error is sent
// once: after a restart, or on a phone that was asleep, a cut reply only said
// that it was cut, and the reason ("usage resets at 10:23") had to be read
// out of the database by hand (#1816). metadata.turnError is the same public
// error, without the response body: {message, statusCode?, type?, code?,
// resetAt?}. Go only: Node's copy of these paths is switched off.

import (
	"context"
	"errors"
	"log"
	"strings"
	"time"

	"github.com/yetone/alma/server-go/internal/jsonx"
	"github.com/yetone/alma/server-go/internal/nodebridge"
)

// turnErrorCap is the most of a provider's message a reply keeps.
const turnErrorCap = 500

// savedTurnError is metadata.turnError for e, or nil when it has nothing to
// say beyond "it failed".
func savedTurnError(e *nodebridge.TurnError, now time.Time) *jsonx.Object {
	if e == nil || e.Name == "AbortError" {
		return nil
	}
	pub := publicGenerationError(e, now)
	msg, _ := pub.Val("message").(string)
	switch msg = strings.TrimSpace(msg); {
	case e.Message == "STREAM_INACTIVITY_TIMEOUT":
		msg = "Stream timed out (" + describeStreamTimeout(e) + ")"
	case msg == "terminated":
		msg = "The connection to the model provider was cut off"
	case msg == "Generation failed":
		msg = ""
	default:
		// A provider's error object handed over as the message.
		if i := strings.IndexByte(msg, '{'); i >= 0 {
			if v, err := jsonx.Parse([]byte(msg[i:])); err == nil {
				if pe := parseProviderError(v, 0); pe.hasMsg && strings.TrimSpace(pe.message) != "" {
					msg = strings.TrimSpace(pe.message)
				}
			}
		}
	}
	if msg == "" {
		return nil
	}
	if r := []rune(msg); len(r) > turnErrorCap {
		msg = strings.TrimSpace(string(r[:turnErrorCap-1])) + "…"
	}
	o := jsonx.NewObject()
	o.Set("message", msg)
	for _, k := range []string{"statusCode", "type", "code", "resetAt"} {
		if v, ok := pub.Get(k); ok {
			o.Set(k, v)
		}
	}
	return o
}

// streamTurnError is savedTurnError of the error the stream ended on, if any.
func (t *turn) streamTurnError() *jsonx.Object {
	t.mu.Lock()
	captured := t.captured
	t.mu.Unlock()
	if captured == nil {
		return nil
	}
	return savedTurnError(capturedTurnError(captured), time.Now())
}

var errCutKnown = errors.New("the reply already says how it ended")

// keepCutReason marks the part of the reply a thrown error (a timeout, a
// refused step) left behind as cut, with why. The row may be gone, or never
// have been written: then there is nothing to mark.
func (t *turn) keepCutReason(ctx context.Context, rowID string, e *nodebridge.TurnError) {
	if t.r.MessageMetadata == nil || rowID == "" || e == nil || e.Name == "AbortError" {
		return
	}
	_, err := t.r.MessageMetadata(ctx, rowID, func(current any) (*jsonx.Object, error) {
		if cur, ok := jsonx.AsObject(current); ok && jsonx.Truthy(cur.Val("turnEndReason")) {
			return nil, errCutKnown
		}
		patch := jsonx.NewObject()
		patch.Set("turnEndReason", "error")
		if why := savedTurnError(e, time.Now()); why != nil {
			patch.Set("turnError", why)
		}
		return patch, nil
	})
	if err != nil && !errors.Is(err, errCutKnown) {
		log.Printf("[local-finish] turn %s: why the reply was cut is not kept: %v", t.p.TurnID, err)
	}
}
