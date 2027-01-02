package server

import (
	"context"
	"database/sql"
	"errors"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/yetone/alma/server-go/internal/legion"
	"github.com/yetone/alma/server-go/internal/modelcaps"
	"github.com/yetone/alma/server-go/internal/store"
)

// A Codex chat through a gateway names the gateway's own models
// ("group/auto-gpt-6-astra"). They were worth $0.00, so a squad's budget
// never ran out (GitHub: alma-releases#1201).
func TestAgentPricingOfGatewayModels(t *testing.T) {
	db, err := store.Open(filepath.Join(t.TempDir(), store.DBFile))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	now := time.Now().UTC().Format("2006-01-02T15:04:05.000Z")
	for _, q := range []string{
		`CREATE TABLE model_capabilities_cache (id TEXT PRIMARY KEY, capabilities TEXT NOT NULL, fetched_at TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL)`,
		`CREATE TABLE providers (id TEXT PRIMARY KEY, type TEXT, enabled INTEGER, available_models TEXT)`,
		`INSERT INTO model_capabilities_cache VALUES ('zz-plain', '{"pricing":{"input":1,"output":2}}', '` + now + `', '', '')`,
		`INSERT INTO providers VALUES ('a', 'openai', 1, '[{"id":"group/mine"},{"id":"zz-other"}]')`,
		`INSERT INTO providers VALUES ('gate', 'custom', 1, '[{"id":"group/mine","capabilities":{"pricing":{"input":10,"output":50,"cacheRead":1}}},{"id":"group/own","capabilities":{"pricing":{"input":3}},"capabilityOverrides":{"pricing":{"input":4}}}]')`,
	} {
		if _, err := db.Exec(q); err != nil {
			t.Fatal(err)
		}
	}
	caps := &modelcaps.Catalog{DB: func() *sql.DB { return db }, Fetch: func(context.Context, string, [][2]string) (any, error) {
		return nil, errors.New("offline")
	}}
	ctx := context.Background()
	caps.Ensure(ctx)
	s := &Server{db: db, Caps: caps}
	price := s.agentPricing(ctx)
	for model, in := range map[string]float64{
		"zz-plain":            1,  // as before
		"group/mine":          10, // the provider that knows its price, not the one that only lists it
		"group/own":           4,  // the price the person typed
		"auto/zz-plain":       1,  // in no list: the model the name ends in
		"group/auto-zz-plain": 1,
		"group/nobody-knows":  -1,
		"":                    -1,
	} {
		p := price(model)
		if got := func() float64 {
			if p == nil {
				return -1
			}
			return p.Input
		}(); got != in {
			t.Errorf("%q costs %v a million, want %v", model, got, in)
		}
	}

	file := filepath.Join(t.TempDir(), "rollout.jsonl")
	if err := os.WriteFile(file, []byte(`{"timestamp":"2027-01-02T10:00:00.000Z","type":"turn_context","payload":{"model":"group/mine"}}
{"timestamp":"2027-01-02T10:00:05.000Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":100000,"cached_input_tokens":0,"output_tokens":10000}}}}
`), 0o600); err != nil {
		t.Fatal(err)
	}
	if f, ok := legion.SessionCost(file, 0, price); !ok || f != 1.5 {
		t.Errorf("the chat cost %v %v, want 1.5", f, ok)
	}
}
