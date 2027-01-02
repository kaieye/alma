package app

// The accounts in the order a person puts them (GitHub: #1339): a block in
// the panel is dragged to its place, as a bot's row is (bots_order.go). The
// order is the computer's, so the foot and the phones follow it too.

import (
	"context"
	"slices"

	"github.com/egoist/mygo/ui"
	"github.com/yetone/alma/desktop-native/internal/api"
	"github.com/yetone/alma/desktop-native/internal/i18n"
)

// quotaDrag is an account dragged to its place (its id).
type quotaDrag struct{ id string }

type quotaOrdering struct {
	arranged *bool // the computer's word: a person's order, nil when it can't keep one
	send     func(ctx context.Context, ids []string) error
	// turn counts the orders made here: an answer asked for before one of
	// them has the accounts as they were.
	turn int
	// While a block drags: it, the order at the start and now, and the one
	// last swapped with, held while the pointer stays on it so that two
	// don't change places every frame.
	dragged        string
	initial, local []string
	over           string
	sawOver        bool
}

// list is the accounts as shown.
func (f *quotaFrom) list() []*api.QuotaAccount {
	o := &f.order
	if o.arranged == nil || !*o.arranged {
		return quotaInOrder(quotaOrder(f.accounts), o.local)
	}
	all := make([]*api.QuotaAccount, len(f.accounts))
	for i := range f.accounts {
		all[i] = &f.accounts[i]
	}
	return quotaInOrder(all, o.local)
}

// quotaInOrder puts the accounts named first, in that order.
func quotaInOrder(all []*api.QuotaAccount, ids []string) []*api.QuotaAccount {
	if len(ids) == 0 {
		return all
	}
	place := func(q *api.QuotaAccount) int {
		if i := slices.Index(ids, q.ID); i >= 0 {
			return i
		}
		return len(ids)
	}
	out := slices.Clone(all)
	slices.SortStableFunc(out, func(x, y *api.QuotaAccount) int { return place(x) - place(y) })
	return out
}

// quotaRowDrag makes an account's block a source and a target of the
// reorder, with the way back in its menu once there is an order.
func (a *App) quotaRowDrag(row ui.Element, f *quotaFrom, q *api.QuotaAccount, listed []*api.QuotaAccount) {
	o := &f.order
	if o.arranged == nil {
		return
	}
	if *o.arranged {
		row.ContextMenu(func(m *ui.Menu) {
			if m.Item(i18n.T("bots.sidebar.resetOrder", "Restore Default Order")).Chosen() {
				a.quotaSaveOrder(f, nil)
			}
		})
	}
	if len(listed) < 2 {
		return
	}
	row.Drag(quotaDrag{q.ID})
	if row.Dragging() && o.dragged == "" {
		ids := make([]string, len(listed))
		for i, l := range listed {
			ids[i] = l.ID
		}
		o.dragged, o.initial, o.local = q.ID, ids, slices.Clone(ids)
	}
	z5ProjDragOpacity(row, o.dragged == q.ID)
	if _, ok := ui.Drop[quotaDrag](row); ok {
		a.quotaDragEnd(f)
		return
	}
	d, ok := ui.DragOver[quotaDrag](row)
	if !ok || d.id != o.dragged || d.id == q.ID {
		return
	}
	o.sawOver = true
	if o.over == q.ID {
		return
	}
	o.over = q.ID
	from, to := slices.Index(o.local, d.id), slices.Index(o.local, q.ID)
	if from < 0 || to < 0 {
		return
	}
	o.local = slices.Insert(slices.Delete(slices.Clone(o.local), from, from+1), to, d.id)
	a.redrawAll()
}

// quotaDragTick ends a reorder whose drag ended off every block, or with
// the panel closed: the order it reached is kept.
func (a *App) quotaDragTick(c *ui.Context, f *quotaFrom) {
	o := &f.order
	if o.dragged == "" {
		return
	}
	if _, ok := ui.DraggedValue[quotaDrag](c); !ok {
		a.quotaDragEnd(f)
		return
	}
	if !o.sawOver { // off the one it swapped with: back onto it swaps again
		o.over = ""
	}
	o.sawOver = false
}

func (a *App) quotaDragEnd(f *quotaFrom) {
	o := &f.order
	if o.dragged == "" {
		return
	}
	was, now := o.initial, o.local
	o.dragged, o.initial, o.local, o.over, o.sawOver = "", nil, nil, "", false
	if !slices.Equal(was, now) {
		a.quotaSaveOrder(f, now)
	}
}

// quotaSaveOrder shows the order at once and has the computer keep it. No
// ids: back to each vendor's together.
func (a *App) quotaSaveOrder(f *quotaFrom, ids []string) {
	o := &f.order
	if o.send == nil {
		return
	}
	arranged := len(ids) > 0
	list := quotaInOrder(f.list(), ids)
	accounts := make([]api.QuotaAccount, len(list))
	for i, q := range list {
		accounts[i] = *q
	}
	o.turn++
	f.accounts, o.arranged = accounts, &arranged
	a.redrawAll()
	send, ctx := o.send, a.ctx
	if ctx == nil {
		ctx = context.Background()
	}
	go func() {
		err := send(ctx, ids)
		a.update(func() {
			o.turn++
			if err != nil {
				a.showError(d6ErrText(err))
			}
			a.quotaFetch(f, false)
		})
	}()
}
