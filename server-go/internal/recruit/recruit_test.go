package recruit

import (
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/yetone/alma/server-go/internal/bots"
	"github.com/yetone/alma/server-go/internal/store"
)

var t0 = time.Date(2027, 1, 2, 10, 0, 0, 0, time.UTC)

type rig struct {
	*Service
	reg     *bots.Registry
	now     time.Time
	on      bool
	work    []Session
	reply   string
	err     error
	prompts []string
}

func newRig(t *testing.T) *rig {
	t.Helper()
	dir := t.TempDir()
	db, err := store.Open(filepath.Join(dir, "a.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	if _, err := db.Exec(`
		CREATE TABLE IF NOT EXISTS workspaces (id TEXT PRIMARY KEY, name TEXT NOT NULL DEFAULT '');
		CREATE TABLE IF NOT EXISTS chat_threads (id TEXT PRIMARY KEY, title TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
	`); err != nil {
		t.Fatal(err)
	}
	reg := bots.NewRegistry(func() *sql.DB { return db }, dir)
	reg.SetUILanguage(func(context.Context) string { return "zh" })
	r := &rig{reg: reg, now: t0, on: true}
	r.Service = &Service{
		Bots:    func() *bots.Registry { return reg },
		Enabled: func() bool { return r.on },
		Collect: func(context.Context) ([]Session, error) { return r.work, nil },
		Generate: func(_ context.Context, system, prompt string) (string, error) {
			r.prompts = append(r.prompts, prompt)
			return r.reply, r.err
		},
		Language:  func(context.Context) string { return "zh" },
		StateFile: filepath.Join(dir, "recruiting.json"),
		Now:       func() time.Time { return r.now },
	}
	return r
}

// sessions adds n sessions in a project, one an hour up to now.
func (r *rig) sessions(n int, name, path, title string) {
	for i := range n {
		r.work = append(r.work, Session{ID: fmt.Sprint(name, len(r.work)), Project: name, Path: path, Agent: "claude",
			Title: fmt.Sprintf("%s %d", title, i), At: r.now.Add(-time.Duration(i) * time.Hour)})
	}
}

func say(as ...answer) string {
	b, _ := json.Marshal(map[string]any{"applications": as})
	return "```json\n" + string(b) + "\n```"
}

var designer = answer{Project: 1, Position: "designer", Name: "沈知远", Title: "设计师",
	Routines: []bots.PositionRoutine{
		{Title: "盯着界面", Schedule: "*/5 * * * *", Task: "看一眼。"}, // far too often
		{Title: "每周走查", Schedule: "30 10 * * 1", Task: "看看上周改了哪些界面，只说不改。"},
	},
	Reason: "这周有六次会话都在改间距和配色。",
	About:  "负责 Magpie 的界面和交互。", Duties: []string{"- 先出布局再动代码", "统一间距和配色"}, Hello: "要不要我先看看设置页？"}

func TestABotAppliesAndIsHired(t *testing.T) {
	r, ctx := newRig(t), context.Background()
	r.sessions(6, "Magpie", "/w/magpie", "调整间距")
	r.reply = say(designer)
	r.tick(ctx)
	ps := r.reg.ListProposals(true)
	if len(ps) != 1 {
		t.Fatalf("applications = %+v, outcome %q", ps, r.state().Outcome)
	}
	p := ps[0]
	if p.Input.Name != "沈知远" || p.Input.Title != "Magpie 设计师" || p.Application == nil || p.Application.Role != "designer" || p.Application.Project != "Magpie" || p.Reason != designer.Reason {
		t.Fatalf("application = %+v %+v", p, p.Application)
	}
	if rs := p.Application.Routines; len(rs) != 1 || rs[0].Schedule != "30 10 * * 1" {
		t.Errorf("routines = %+v", rs)
	}
	for _, want := range []string{"# 沈知远\n", "## 我是谁\nMagpie 设计师\n\n负责 Magpie", "## 我的职责\n- 先出布局再动代码\n- 统一间距和配色\n- 项目文件夹：/w/magpie\n", "## Evolved Traits"} {
		if !strings.Contains(p.Input.Soul, want) {
			t.Errorf("SOUL.md has no %q:\n%s", want, p.Input.Soul)
		}
	}
	if have, _ := r.reg.ListBots(ctx, true); len(have) > 1 {
		t.Fatalf("a bot was made before the yes: %+v", have)
	}
	_, bot, err := r.reg.DecideProposal(ctx, p.ID, true, bots.CreateBotInput{Name: "小麦"})
	if err != nil {
		t.Fatal(err)
	}
	if bot.Name != "小麦" || bot.Title != "Magpie 设计师" || bot.Slug != "magpie-designer" || !strings.HasPrefix(r.reg.ReadSoul(bot), "# 小麦\n") {
		t.Errorf("hired = %+v", bot)
	}
	if _, _, err := r.reg.DecideProposal(ctx, p.ID, true, bots.CreateBotInput{}); err == nil {
		t.Error("a second yes made a second bot")
	}
}

func TestANoIsForGoodAndCanBeTakenBack(t *testing.T) {
	r, ctx := newRig(t), context.Background()
	r.sessions(6, "Magpie", "/w/magpie", "调整间距")
	r.reply = say(designer)
	r.tick(ctx)
	id := r.reg.ListProposals(true)[0].ID
	if _, _, err := r.reg.DecideProposal(ctx, id, false, bots.CreateBotInput{}); err != nil {
		t.Fatal(err)
	}
	// Three days on, plenty of new work, the same answer from the model.
	r.now = r.now.Add(72 * time.Hour)
	r.sessions(8, "Magpie", "/w/magpie", "调整配色")
	r.tick(ctx)
	if len(r.prompts) != 2 || !strings.Contains(r.prompts[1], "Magpie: 设计师 (designer)") {
		t.Fatalf("the model wasn't told the position is settled: %q", r.prompts[len(r.prompts)-1])
	}
	if ps := r.reg.ListProposals(true); len(ps) != 0 {
		t.Fatalf("asked again after a no: %+v", ps)
	}
	if _, err := r.reg.ReopenProposal(id); err != nil {
		t.Fatal(err)
	}
	if ps := r.reg.ListProposals(true); len(ps) != 1 {
		t.Fatalf("the no wasn't taken back: %+v", ps)
	}
}

func TestWhenItLooks(t *testing.T) {
	ctx := context.Background()
	t.Run("switched off", func(t *testing.T) {
		r := newRig(t)
		r.on = false
		r.sessions(9, "Magpie", "/w/magpie", "x")
		if r.tick(ctx); len(r.prompts) != 0 {
			t.Error("asked the model")
		}
	})
	t.Run("too little work", func(t *testing.T) {
		r := newRig(t)
		r.sessions(3, "Magpie", "/w/magpie", "x")
		if r.tick(ctx); len(r.prompts) != 0 {
			t.Error("asked the model")
		}
	})
	t.Run("old work", func(t *testing.T) {
		r := newRig(t)
		r.now = t0.Add(-20 * 24 * time.Hour)
		r.sessions(9, "Magpie", "/w/magpie", "x")
		r.now = t0
		if r.tick(ctx); len(r.prompts) != 0 {
			t.Error("asked the model")
		}
	})
	t.Run("once a day, and only after new work", func(t *testing.T) {
		r := newRig(t)
		r.sessions(9, "Magpie", "/w/magpie", "x")
		r.reply = say()
		r.tick(ctx)
		r.now = t0.Add(5 * time.Hour)
		r.sessions(5, "Magpie", "/w/magpie", "y")
		r.tick(ctx)
		if len(r.prompts) != 1 {
			t.Fatalf("looked %d times in five hours", len(r.prompts))
		}
		r.now = t0.Add(25 * time.Hour)
		r.work = r.work[:9]
		r.tick(ctx)
		if len(r.prompts) != 1 {
			t.Fatal("looked again with nothing new")
		}
		r.now = t0.Add(29 * time.Hour)
		r.sessions(5, "Magpie", "/w/magpie", "z")
		if r.tick(ctx); len(r.prompts) != 2 {
			t.Fatalf("looked %d times", len(r.prompts))
		}
	})
	t.Run("three wait for an answer", func(t *testing.T) {
		r := newRig(t)
		r.sessions(9, "Magpie", "/w/magpie", "x")
		for _, role := range []string{"qa", "devops", "writer"} {
			if _, err := r.reg.Apply(bots.CreateBotInput{Name: role}, "r", bots.BotApplication{Role: role, Title: role}); err != nil {
				t.Fatal(err)
			}
		}
		if r.tick(ctx); len(r.prompts) != 0 {
			t.Error("asked the model")
		}
	})
	t.Run("no model, then a broken answer", func(t *testing.T) {
		r := newRig(t)
		r.sessions(9, "Magpie", "/w/magpie", "x")
		r.err = ErrNoModel
		if r.tick(ctx); r.state().Outcome != "no_model" {
			t.Errorf("outcome %q", r.state().Outcome)
		}
		r.err, r.reply = nil, "I can't say."
		if r.look(ctx, true); r.state().Outcome != "failed" {
			t.Errorf("outcome %q", r.state().Outcome)
		}
	})
}

func TestBadAnswersApplyForNothing(t *testing.T) {
	r, ctx := newRig(t), context.Background()
	r.sessions(6, "Magpie", "/w/magpie", "x")
	wrong, nowhere, silent := designer, designer, designer
	wrong.Position, nowhere.Project, silent.Reason = "ceo", 7, " "
	r.reply = say(wrong, nowhere, silent)
	r.tick(ctx)
	if ps := r.reg.ListProposals(true); len(ps) != 0 || r.state().Outcome != "none" {
		t.Fatalf("applications = %+v, outcome %q", ps, r.state().Outcome)
	}
	qa, ops := designer, designer
	qa.Position, qa.Title, ops.Position, ops.Title = "qa", "测试", "devops", "运维"
	r.reply = say(designer, designer, qa, ops)
	r.look(ctx, true)
	if ps := r.reg.ListProposals(true); len(ps) != maxPerLook {
		t.Fatalf("%d applied at once", len(ps))
	}
}

// A colleague has a person's name; the position is what it is called where the
// model gave none that will do.
func TestAnApplicantsOwnName(t *testing.T) {
	taken := []string{"Alma", "沈知远"}
	for in, want := range map[string]string{
		" 周  明 ": "周 明", "Mary-Anne O’Neil Jr.": "Mary-Anne O’Neil Jr.", "김서연": "김서연",
		"": "", "沈知远": "", "alma": "", "设计师小王": "", "Bot 9000": "", "@mia": "", "...": "", strings.Repeat("长", 41): "",
	} {
		if got := ownName(in, "设计师", taken); got != want {
			t.Errorf("ownName(%q) = %q, want %q", in, got, want)
		}
	}
	r, ctx := newRig(t), context.Background()
	r.sessions(6, "Magpie", "/w/magpie", "x")
	qa := designer
	qa.Position, qa.Title = "qa", "测试"
	r.reply = say(designer, qa) // both are called the same
	r.tick(ctx)
	ps := r.reg.ListProposals(true)
	if len(ps) != 2 || ps[0].Input.Name != "沈知远" || ps[1].Input.Name != "Magpie 测试" || ps[1].Input.Title != "Magpie 测试" {
		t.Fatalf("applications = %+v", ps)
	}
	if strings.Contains(ps[1].Input.Soul, "## 我是谁\nMagpie 测试") {
		t.Errorf("says its name twice:\n%s", ps[1].Input.Soul)
	}
	r.look(ctx, true)
	if !strings.Contains(r.prompts[1], "<names-taken>Alma, 沈知远, Magpie 测试</names-taken>") {
		t.Errorf("asked:\n%s", r.prompts[1])
	}
}

func TestABotPlansItsOwnRoutines(t *testing.T) {
	r, ctx := newRig(t), context.Background()
	id := "ws1"
	r.Workspaces = func(context.Context) map[string]Workspace {
		return map[string]Workspace{"/w/magpie": {ID: id, Name: "Magpie"}}
	}
	if _, err := r.reg.ListBots(ctx, true); err != nil {
		t.Fatal(err)
	}
	bot := &bots.BotProfile{Name: "小麦", Title: "Magpie 测试", Description: "盯着回归。", WorkspaceID: &id}
	r.reply = "{\"routines\":[{\"title\":\"每天回归\",\"schedule\":\"0 10 * * 1-5\",\"task\":\"看看昨天改了什么。\"}]}"
	rs, err := r.PlanRoutines(ctx, bot)
	if err != nil || len(rs) != 1 || rs[0].Title != "每天回归" {
		t.Fatalf("routines = %+v, %v", rs, err)
	}
	for _, want := range []string{"Name: 小麦\n", "Position: Magpie 测试\n", "盯着回归。", "Project: Magpie, in /w/magpie"} {
		if !strings.Contains(r.prompts[0], want) {
			t.Errorf("not told %q:\n%s", want, r.prompts[0])
		}
	}
	r.err = ErrNoModel
	if _, err := r.PlanRoutines(ctx, bot); err != ErrNoModel {
		t.Errorf("err = %v", err)
	}
}

// Work in a worktree, and in a folder below the repository, is the project's.
func TestWorktreesAreTheirProject(t *testing.T) {
	dir := t.TempDir()
	repo, wt := filepath.Join(dir, "magpie"), filepath.Join(dir, "wt", "magpie-fix")
	for _, d := range []string{filepath.Join(repo, ".git", "worktrees", "magpie-fix"), filepath.Join(repo, "web"), wt} {
		if err := os.MkdirAll(d, 0o755); err != nil {
			t.Fatal(err)
		}
	}
	git := "gitdir: " + filepath.ToSlash(filepath.Join(repo, ".git", "worktrees", "magpie-fix")) + "\n"
	if err := os.WriteFile(filepath.Join(wt, ".git"), []byte(git), 0o644); err != nil {
		t.Fatal(err)
	}
	r := newRig(t)
	r.sessions(2, "magpie-fix", wt, "a")
	r.sessions(1, "web", filepath.Join(repo, "web"), "b")
	r.sessions(1, "magpie", repo, "c")
	ps := projects(r.work, map[string]Workspace{repo: {ID: "ws1", Name: "Magpie"}}, t0.Add(-window), 1)
	if len(ps) != 1 || ps[0].name != "Magpie" || ps[0].workspaceID != "ws1" || len(ps[0].sessions) != 4 {
		t.Fatalf("projects = %+v", ps)
	}
	home, _ := os.UserHomeDir()
	if got := root(home); got != "" {
		t.Errorf("the home folder is the project %q", got)
	}
}

func TestHandle(t *testing.T) {
	for in, want := range map[string]string{"Magpie": "magpie-qa", "喜鹊": "qa", "My App 2": "my-app-2-qa"} {
		if got := handle(in, "qa"); got != want {
			t.Errorf("handle(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestTheWholeTimeIsRead(t *testing.T) {
	now := time.Now()
	var all []Session
	for i := range 200 {
		all = append(all, Session{ID: fmt.Sprint(i), Title: fmt.Sprint("chat ", i), At: now.Add(-time.Duration(i) * time.Hour)})
	}
	got := spread(all, maxLines)
	if len(got) != maxLines || got[0].ID != "0" || got[maxLines/2-1].ID != fmt.Sprint(maxLines/2-1) || got[len(got)-1].At.After(now.Add(-180*time.Hour)) {
		t.Errorf("read %d, the last %v", len(got), got[len(got)-1].ID)
	}
	ask := prompt(projects(all, nil, now.Add(-window), minSessions), nil, nil, nil, now)
	if !strings.Contains(ask, `sessions-in-14-days="200" shown="40"`) {
		t.Errorf("asked:\n%.300s", ask)
	}
}

// A routine that runs every hour would push everything else out of what is
// read, and its runs are no new work.
func TestARoutineIsOneThing(t *testing.T) {
	now := time.Now()
	var all []Session
	for i := range 90 {
		all = append(all, Session{ID: fmt.Sprint("r", i), Title: "看邮件", Ask: "读收件箱", At: now.Add(-time.Duration(i) * time.Minute), Routine: true, Times: 1})
	}
	for i := range 4 {
		all = append(all, Session{ID: fmt.Sprint("c", i), Title: fmt.Sprint("改间距 ", i), At: now.Add(-time.Duration(i+2) * time.Hour)})
	}
	ps := projects(all, nil, now.Add(-window), minSessions)
	if len(ps) != 1 || len(ps[0].sessions) != 5 {
		t.Fatalf("projects = %+v", ps)
	}
	ask := prompt(ps, nil, nil, nil, now)
	if strings.Count(ask, "看邮件") != 1 || !strings.Contains(ask, "[routine ×90, 0d ago] 看邮件") || !strings.Contains(ask, "改间距 3") {
		t.Errorf("asked:\n%s", ask)
	}
	if ps := projects(all[:90], nil, now.Add(-window), minSessions); len(ps) != 0 {
		t.Errorf("a routine alone is a project: %+v", ps)
	}
}
