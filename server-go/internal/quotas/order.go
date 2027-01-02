package quotas

import (
	"encoding/json"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"slices"

	"github.com/yetone/alma/server-go/internal/httpx"
)

// The order a person puts the accounts in (GitHub: #1339). It is the
// computer's, as the bots' is: its sidebar and every phone show the same.

// order is the ids as arranged; empty while nobody has.
func (s *Service) order() []string {
	s.orderMu.Lock()
	defer s.orderMu.Unlock()
	return slices.Clone(s.readOrder())
}

func (s *Service) readOrder() []string {
	if s.ordered == nil {
		ids := []string{}
		if b, err := os.ReadFile(s.OrderFile); err == nil {
			_ = json.Unmarshal(b, &ids)
		}
		s.ordered = append([]string{}, ids...)
	}
	return s.ordered
}

// arrange keeps ids as the order; none of them forgets it.
func (s *Service) arrange(ids []string) error {
	s.orderMu.Lock()
	defer s.orderMu.Unlock()
	next := []string{}
	if len(ids) > 0 {
		next = mergeOrder(s.readOrder(), ids)
	}
	b, err := json.Marshal(next)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(s.OrderFile), 0o755); err != nil {
		return err
	}
	tmp := s.OrderFile + ".tmp"
	if err := os.WriteFile(tmp, b, 0o600); err != nil {
		return err
	}
	if err := os.Rename(tmp, s.OrderFile); err != nil {
		return err
	}
	s.ordered = next
	return nil
}

// mergeOrder puts ids in the places they had in was, in their new order.
// The others stay where they are: an account of a computer that is asleep
// now is not in the list a person arranges, and keeps its place.
func mergeOrder(was, ids []string) []string {
	seen := map[string]bool{}
	ids = slices.DeleteFunc(slices.Clone(ids), func(id string) bool {
		dup := id == "" || seen[id]
		seen[id] = true
		return dup
	})
	left := slices.Clone(ids)
	out := make([]string, 0, len(was)+len(ids))
	for _, id := range was {
		if slices.Contains(ids, id) {
			id, left = left[0], left[1:]
		}
		out = append(out, id)
	}
	return append(out, left...)
}

// inOrder puts the accounts arranged first, in that order. One that signed
// in since comes after them.
func inOrder(all []Account, ids []string) []Account {
	if len(ids) == 0 {
		return all
	}
	at := make(map[string]int, len(ids))
	for i, id := range ids {
		at[id] = i
	}
	place := func(a Account) int {
		if i, ok := at[a.id()]; ok {
			return i
		}
		return len(ids)
	}
	out := slices.Clone(all)
	slices.SortStableFunc(out, func(a, b Account) int { return place(a) - place(b) })
	return out
}

// serveOrder is PUT /api/quotas/order {ids}; no ids goes back to the order
// the clients make themselves.
func (s *Service) serveOrder(w http.ResponseWriter, r *http.Request, body []byte, _ bool) error {
	var in struct {
		IDs *[]string `json:"ids"`
	}
	if err := json.Unmarshal(body, &in); err != nil || in.IDs == nil || len(*in.IDs) > 500 {
		httpx.JSON(w, r, http.StatusBadRequest, map[string]any{"error": "ids must be a list of account ids"})
		return nil
	}
	if err := s.arrange(*in.IDs); err != nil {
		log.Printf("[quotas] keeping the order failed: %v", err)
		httpx.JSON(w, r, http.StatusInternalServerError, map[string]any{"error": "The order could not be saved"})
		return nil
	}
	httpx.JSON(w, r, http.StatusOK, map[string]any{"success": true})
	return nil
}
