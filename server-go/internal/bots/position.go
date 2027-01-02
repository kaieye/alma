package bots

import (
	"context"
	"strings"
	"sync"
	"time"

	"github.com/yetone/alma/server-go/internal/cron/croner"
	"github.com/yetone/alma/server-go/internal/lazyre"
)

// PositionRoutine is something a bot does by itself on a schedule, to look
// after what it was hired for.
type PositionRoutine struct {
	Title    string `json:"title"`
	Schedule string `json:"schedule"` // five cron fields, in the person's time
	Task     string `json:"task"`     // all it is told when the time comes
}

const (
	maxPositionRoutines = 2
	maxRunsADay         = 4
)

// plainCron: a minute, and hours, days and months as numbers, lists, ranges
// or steps. Every minute, or every five, is no schedule for a colleague.
var plainCron = lazyre.New(`^[0-5]?\d( [\d*/,-]+){4}$`)

// CleanRoutines keeps the routines that say what to do and when, at most two,
// and none that would run more than four times on any day.
func CleanRoutines(in []PositionRoutine) []PositionRoutine {
	var out []PositionRoutine
	for _, x := range in {
		x.Title = clipBytes(strings.Join(strings.Fields(x.Title), " "), 96)
		x.Task = clipBytes(strings.TrimSpace(x.Task), 1500)
		x.Schedule = strings.Join(strings.Fields(x.Schedule), " ")
		if x.Title == "" || x.Task == "" || !seldom(x.Schedule) {
			continue
		}
		if out = append(out, x); len(out) == maxPositionRoutines {
			break
		}
	}
	return out
}

func seldom(schedule string) bool {
	if !plainCron.MatchString(schedule) {
		return false
	}
	c, err := croner.Parse(schedule, "UTC")
	if err != nil {
		return false
	}
	// The hours of a day are the same on every day it runs at all.
	at, ok := c.Next(time.Date(2026, 12, 31, 23, 59, 59, 0, time.UTC))
	if !ok {
		return false
	}
	day := at.YearDay()
	for range maxRunsADay {
		if at, ok = c.Next(at); !ok || at.YearDay() != day {
			return true
		}
	}
	return false
}

// OwnTitle is the title where it says more than the name does: a bot hired
// before bots had names of their own is called what its position is.
func OwnTitle(name, title string) string {
	if strings.EqualFold(strings.TrimSpace(name), strings.TrimSpace(title)) {
		return ""
	}
	return title
}

// titled is what a bot is there for, its title first.
func titled(name, title, description string) string {
	t := OwnTitle(name, title)
	switch {
	case t == "":
		return description
	case description == "":
		return t
	}
	return t + ". " + description
}

// planWait is how long an answer is held back for a bot that is planning: a
// relay and the clients give up on a request after a minute or so.
var planWait = 45 * time.Second

// routinePlans are the bots planning their routines right now. A plan goes on
// without whoever asked for it, and asking again joins it: two presses, or a
// client that came back, must not make every routine twice.
type routinePlans struct {
	mu  sync.Mutex
	now map[string]*routinePlan
}

type routinePlan struct {
	done     chan struct{}
	routines []PositionRoutine
	err      error
}

func (ps *routinePlans) run(ctx context.Context, bot *BotProfile, deps RoutesDeps) *routinePlan {
	ps.mu.Lock()
	defer ps.mu.Unlock()
	if p := ps.now[bot.ID]; p != nil {
		return p
	}
	p := &routinePlan{done: make(chan struct{}), routines: []PositionRoutine{}}
	if ps.now == nil {
		ps.now = map[string]*routinePlan{}
	}
	ps.now[bot.ID] = p
	ctx = context.WithoutCancel(ctx)
	go func() {
		rs, err := deps.PlanRoutines(ctx, bot)
		if err == nil && len(rs) > 0 {
			p.routines = rs
			err = deps.AddRoutines(ctx, bot, rs, func(int) bool { return true })
		}
		p.err = err
		ps.mu.Lock()
		delete(ps.now, bot.ID)
		ps.mu.Unlock()
		close(p.done)
	}()
	return p
}
