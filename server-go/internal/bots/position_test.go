package bots

import (
	"context"
	"database/sql"
	"encoding/json"
	"net/http/httptest"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/yetone/alma/server-go/internal/router"
)

func TestRoutinesThatRunTooOftenAreNoRoutines(t *testing.T) {
	for schedule, want := range map[string]bool{
		"0 9 * * *": true, "30 10 * * 1": true, "0 9,18 * * 1-5": true, "0 0,6,12,18 * * *": true, " 5  9 * * 1,3 ": true,
		"15 9 1 * *": true, "0 */6 * * *": true,
		"* * * * *": false, "*/5 9 * * *": false, "0 * * * *": false, "0 8-12 * * *": false, "0,30 9 * * *": false,
		"0 0 9 * * *": false, "@daily": false, "0 9 * * MON": false, "0 25 * * *": false, "61 9 * * *": false, "0 9 31 2 *": false, "": false,
		"2027-01-04T09:00": false,
	} {
		got := CleanRoutines([]PositionRoutine{{Title: "x", Schedule: schedule, Task: "y"}})
		if (len(got) == 1) != want {
			t.Errorf("%q kept = %v, want %v", schedule, len(got) == 1, want)
		}
	}
	many := []PositionRoutine{{Title: "a", Schedule: "0 9 * * *", Task: "a"}, {Title: " ", Schedule: "0 9 * * *", Task: "b"}, {Title: "c", Schedule: "0 9 * * *"},
		{Title: "d", Schedule: "0 9 * * *", Task: "d"}, {Title: "e", Schedule: "0 9 * * *", Task: "e"}}
	if got := CleanRoutines(many); len(got) != 2 || got[1].Title != "d" {
		t.Errorf("kept %+v", got)
	}
}

// A bot hired before bots had titles gets the position it applied for as its
// title, once; its name stays what the person knows it by.
func TestTitleOfABotHiredBefore(t *testing.T) {
	ctx := context.Background()
	db, dir := openTestDB(t)
	open := func() *Registry { return NewRegistry(func() *sql.DB { return db }, dir) }
	r := open()
	p, err := r.Apply(CreateBotInput{Name: "Magpie QA Engineer"}, "why", BotApplication{Project: "Magpie", Title: "QA Engineer"})
	if err != nil {
		t.Fatal(err)
	}
	_, bot, err := r.DecideProposal(ctx, p.ID, true, CreateBotInput{})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := db.Exec(`ALTER TABLE bots DROP COLUMN title`); err != nil {
		t.Fatal(err)
	}
	r = open()
	got, err := r.GetBot(ctx, bot.ID)
	if err != nil || got.Title != "Magpie QA Engineer" || got.Name != "Magpie QA Engineer" {
		t.Fatalf("after the update: %+v, %v", got, err)
	}
	if OwnTitle(got.Name, got.Title) != "" {
		t.Error("the title says the name again")
	}
	name, none := "Nora Lind", " "
	if got, err = r.UpdateBot(ctx, bot.ID, UpdateBotInput{Name: &name}); err != nil || OwnTitle(got.Name, got.Title) != "Magpie QA Engineer" {
		t.Fatalf("renamed: %+v, %v", got, err)
	}
	if _, err = r.UpdateBot(ctx, bot.ID, UpdateBotInput{Title: &none}); err != nil {
		t.Fatal(err)
	}
	if got, _ = open().GetBot(ctx, bot.ID); got.Title != "" {
		t.Errorf("a cleared title came back: %q", got.Title)
	}
	if s := titled("Nora Lind", "QA Engineer", "Checks releases."); s != "QA Engineer. Checks releases." || strings.Contains(titled("A", "a", "b"), "a.") {
		t.Errorf("titled = %q", s)
	}
}

// Hired over HTTP: the routines the person left on run, the others are made
// switched off, and so are all of them for a client that never showed them.
func TestRoutinesOfAHiredBot(t *testing.T) {
	db, dir := openTestDB(t)
	reg := NewRegistry(func() *sql.DB { return db }, dir)
	type made struct {
		bot, title string
		on         bool
	}
	var got []made
	hold := make(chan struct{})
	close(hold)
	planned := []PositionRoutine{{Title: "plan", Schedule: "0 9 * * *", Task: "x"}}
	r := router.New("")
	Register(r, RoutesDeps{
		Orchestrator: NewOrchestrator(reg),
		AddRoutines: func(_ context.Context, b *BotProfile, rs []PositionRoutine, on func(int) bool) error {
			for i, x := range rs {
				got = append(got, made{b.Name, x.Title, on(i)})
			}
			return nil
		},
		PlanRoutines: func(context.Context, *BotProfile) ([]PositionRoutine, error) { <-hold; return planned, nil },
	})
	post := func(path, body string) map[string]any {
		t.Helper()
		req := httptest.NewRequest("POST", path, strings.NewReader(body))
		rec := httptest.NewRecorder()
		if err := r.Lookup(req).Handler(rec, req, []byte(body), false); err != nil || rec.Code/100 != 2 {
			t.Fatalf("%s: %d %v %s", path, rec.Code, err, rec.Body)
		}
		var out map[string]any
		_ = json.Unmarshal(rec.Body.Bytes(), &out)
		return out
	}
	hire := func(name, extra string) string {
		t.Helper()
		p, err := reg.Apply(CreateBotInput{Name: name, Title: "Magpie QA Engineer"}, "why", BotApplication{Project: "Magpie", Title: "QA Engineer",
			Routines: []PositionRoutine{{Title: "a", Schedule: "0 9 * * *", Task: "a"}, {Title: "b", Schedule: "0 9 * * 1", Task: "b"}}})
		if err != nil {
			t.Fatal(err)
		}
		bot := post("/api/bots/proposals/"+p.ID, `{"decision":"approve"`+extra+`}`)["bot"].(map[string]any)
		if bot["name"] != name || bot["title"] != "Magpie QA Engineer" {
			t.Errorf("hired = %v", bot)
		}
		return bot["id"].(string)
	}
	hire("Nora Lind", `,"routines":[1]`)
	id := hire("Tom Reed", "")
	out := post("/api/bots/"+id+"/plan-routines", "")
	want := []made{{"Nora Lind", "a", false}, {"Nora Lind", "b", true}, {"Tom Reed", "a", false}, {"Tom Reed", "b", false}, {"Tom Reed", "plan", true}}
	if !slices.Equal(got, want) {
		t.Errorf("made %v, want %v", got, want)
	}
	if rs := out["routines"].([]any); len(rs) != 1 {
		t.Errorf("planned = %v", out)
	}
	// Still thinking when the answer is due: asking again is the same plan.
	wait := planWait
	planWait = time.Millisecond
	defer func() { planWait = wait }()
	before := len(got)
	hold = make(chan struct{})
	for range 2 {
		if post("/api/bots/"+id+"/plan-routines", "")["planning"] != true {
			t.Error("answered before it had thought")
		}
	}
	planWait = wait
	time.AfterFunc(20*time.Millisecond, func() { close(hold) })
	if rs, _ := post("/api/bots/"+id+"/plan-routines", "")["routines"].([]any); len(rs) != 1 || len(got) != before+1 {
		t.Errorf("planned %v, made %v", rs, got[before:])
	}
	planned = nil
	if rs := post("/api/bots/"+id+"/plan-routines", "")["routines"].([]any); len(rs) != 0 {
		t.Errorf("planned none = %v", rs)
	}
}
