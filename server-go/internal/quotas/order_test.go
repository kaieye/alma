package quotas

import (
	"bytes"
	"encoding/json"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/yetone/alma/server-go/internal/router"
)

// A person puts the accounts in an order, and every client reads that order
// from the computer (GitHub: #1339).
func TestAccountsKeepTheOrderAPersonGaveThem(t *testing.T) {
	file := filepath.Join(t.TempDir(), "data", "quota-order.json")
	shown := []string{"Ada", "Bea", "Cid", "Dov"}
	rig := func(file string) *router.Registry {
		s := &Service{OrderFile: file, Sources: []Source{fixed("m", 0, func() ([]Account, bool) {
			var out []Account
			for _, n := range shown {
				out = append(out, Account{Provider: "claude", Name: n, Windows: []Window{{Name: "5 hours", Used: 1}}})
			}
			return out, true
		})}}
		now := time.Now()
		s.Now = func() time.Time { now = now.Add(time.Hour); return now } // every answer reads anew
		r := router.New("")
		s.Register(r)
		return r
	}
	r := rig(file)
	do := func(method, path, body string) *httptest.ResponseRecorder {
		t.Helper()
		req := httptest.NewRequest(method, path, bytes.NewReader([]byte(body)))
		rt := r.Lookup(req)
		if rt == nil {
			return nil
		}
		rec := httptest.NewRecorder()
		if err := rt.Handler(rec, req, []byte(body), false); err != nil {
			t.Fatal(err)
		}
		return rec
	}
	ids := map[string]string{}
	list := func(want string, arranged bool) {
		t.Helper()
		var got struct {
			Accounts []struct{ ID, Name string }
			Arranged *bool
		}
		if err := json.Unmarshal(do("GET", "/api/quotas", "").Body.Bytes(), &got); err != nil {
			t.Fatal(err)
		}
		var have []string
		for _, a := range got.Accounts {
			have, ids[a.Name] = append(have, a.Name), a.ID
		}
		if s := strings.Join(have, " "); s != want {
			t.Errorf("order = %q, want %q", s, want)
		}
		if got.Arranged == nil || *got.Arranged != arranged {
			t.Errorf("arranged = %v, want %v", got.Arranged, arranged)
		}
	}
	order := func(names ...string) {
		t.Helper()
		in := []string{}
		for _, n := range names {
			if id := ids[n]; id != "" {
				n = id
			}
			in = append(in, n)
		}
		b, _ := json.Marshal(map[string]any{"ids": in})
		if rec := do("PUT", "/api/quotas/order", string(b)); rec.Code != 200 {
			t.Fatalf("order: %d %s", rec.Code, rec.Body)
		}
	}

	list("Ada Bea Cid Dov", false)
	order("Dov", "Ada", "Bea", "Cid")
	list("Dov Ada Bea Cid", true)

	// An account that is away keeps its place among those moved meanwhile.
	shown = []string{"Bea", "Cid", "Dov"}
	list("Dov Bea Cid", true)
	order("Cid", "Dov", "Bea")
	shown = []string{"Ada", "Bea", "Cid", "Dov", "Eve"}
	list("Cid Ada Dov Bea Eve", true) // and one signed in since comes last

	// Repeated and empty ids change nothing.
	order("Eve", "", "Eve", "Cid")
	list("Eve Ada Dov Bea Cid", true)

	// It is there after a restart.
	r = rig(file)
	list("Eve Ada Dov Bea Cid", true)

	for _, bad := range []string{`{}`, `{"ids":null}`, `{"ids":"a"}`, `[]`, ``} {
		if rec := do("PUT", "/api/quotas/order", bad); rec.Code != 400 {
			t.Errorf("%q: %d, want 400", bad, rec.Code)
		}
	}
	list("Eve Ada Dov Bea Cid", true)
	order()
	list("Ada Bea Cid Dov Eve", false)

	// A file nobody can read is no order.
	if err := os.WriteFile(file, []byte("{"), 0o600); err != nil {
		t.Fatal(err)
	}
	r = rig(file)
	list("Ada Bea Cid Dov Eve", false)

	// Nowhere to keep it: the clients are not told they may arrange.
	r = rig("")
	if rec := do("GET", "/api/quotas", ""); strings.Contains(rec.Body.String(), "arranged") {
		t.Errorf("no file: %s", rec.Body)
	}
	if rec := do("PUT", "/api/quotas/order", `{"ids":[]}`); rec != nil {
		t.Errorf("no file: the order was taken: %d", rec.Code)
	}
}
