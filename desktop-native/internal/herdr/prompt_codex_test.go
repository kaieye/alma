package herdr

import (
	"encoding/json"
	"os"
	"reflect"
	"strings"
	"testing"
)

func TestCodexQueuedQuestionsDetection(t *testing.T) {
	single := strings.Join([]string{
		"• Working on deployment…",
		"",
		"• Queued follow-up inputs",
		"  ? 1 question",
		"    ⇧← to answer",
		"",
		"› ",
		"  ? for shortcuts",
	}, "\n")

	if !ScreenDialog(single) {
		t.Fatal("ScreenDialog should detect Codex queued question indicator")
	}
	if InputBoxShows(single) {
		t.Fatal("InputBoxShows should be false while Codex queued question indicator is visible")
	}
	p := ParsePrompt(single)
	if p == nil {
		t.Fatal("ParsePrompt returned nil for Codex queued question")
	}
	if p.Question == nil || *p.Question != "1 question waiting" {
		t.Fatalf("question = %v", p.Question)
	}
	if len(p.Options) != 1 || !reflect.DeepEqual(p.Options[0].Keys, [][]string{{"shift+left"}}) {
		t.Fatalf("options = %+v", p.Options)
	}

	multi := strings.Join([]string{
		"Here are the next steps:",
		"1. Build the project",
		"2. Run the unit tests",
		"",
		"• Queued follow-up inputs",
		"  ? 2 questions",
		"    ⇧← to answer",
		"",
		"› ",
		"  ? for shortcuts",
	}, "\n")
	pm := ParsePrompt(multi)
	if pm == nil || pm.Question == nil || *pm.Question != "2 questions waiting" {
		t.Fatalf("multi prompt = %+v", pm)
	}
	if len(pm.Options) != 1 || !reflect.DeepEqual(pm.Options[0].Keys, [][]string{{"shift+left"}}) {
		t.Fatalf("multi options = %+v", pm.Options)
	}

	// Normal queued follow-up user message (no "? N question" / "⇧← to answer")
	// must NOT be mistaken for a pending question prompt.
	queuedMsg := strings.Join([]string{
		"• Queued follow-up inputs",
		"  fix the lint error next",
		"  ↑ to edit last queued message",
	}, "\n")
	if ParsePrompt(queuedMsg) != nil {
		t.Fatal("normal queued user message falsely parsed as prompt")
	}
}

func TestAlignPromptCodexQueuedMultiQuestion(t *testing.T) {
	screen := strings.Join([]string{
		"• Queued follow-up inputs",
		"  ? 2 questions",
		"    ⇧← to answer",
	}, "\n")
	raw := ParsePrompt(screen)
	if raw == nil {
		t.Fatal("ParsePrompt returned nil")
	}

	q1 := "Which mode do you prefer?"
	q2 := "Enter a verification word."
	call := ToolCall{
		ID:   "call_async_1",
		Name: "ask_user_question",
		Done: false,
		Input: map[string]any{
			"questions": []any{
				map[string]any{
					"question": q1,
					"options":  []any{map[string]any{"label": "Option A"}, map[string]any{"label": "Option B"}},
				},
				map[string]any{
					"question": q2,
					"options":  []any{},
				},
			},
		},
	}

	// Before answering: banner aligns to Q1 (Question 1/2) and previews options + Q2.
	p1 := AlignPrompt(raw, []ToolCall{call})
	if p1.Question == nil || *p1.Question != q1 {
		t.Fatalf("p1 question = %v, want %q", p1.Question, q1)
	}
	if p1.Header == nil || *p1.Header != "Question 1/2" {
		t.Fatalf("p1 header = %v, want Question 1/2", p1.Header)
	}
	if p1.Context == nil || !strings.Contains(strings.Join(p1.Context.Detail, "\n"), "Next: "+q2) {
		t.Fatalf("p1 context = %+v, want Next: %q", p1.Context, q2)
	}

	// After Q1 is answered (partial reply), banner advances to Q2 (Question 2/2).
	call.Result = `Your questions have been answered: "` + q1 + `"="Option A". You can now continue with these answers in mind.`
	p2 := AlignPrompt(raw, []ToolCall{call})
	if p2.Question == nil || *p2.Question != q2 {
		t.Fatalf("p2 question = %v, want %q", p2.Question, q2)
	}
	if p2.Header == nil || *p2.Header != "Question 2/2" {
		t.Fatalf("p2 header = %v, want Question 2/2", p2.Header)
	}
}

// codexPanelCase is a screen of testdata/codex-question-panels.json and what
// every client reads off it (server-go, shared/lib, iOS and Android too).
type codexPanelCase struct {
	Name     string   `json:"name"`
	Screen   []string `json:"screen"`
	Question string   `json:"question"`
	Header   string   `json:"header"`
	Options  []struct {
		Number string     `json:"number"`
		Label  string     `json:"label"`
		Keys   [][]string `json:"keys"`
		Erase  int        `json:"erase"` // -1: the choice takes no words
	} `json:"options"`
	Cursor int    `json:"cursor"`
	Hints  string `json:"hints"`
}

func codexPanelCases(t *testing.T) []codexPanelCase {
	t.Helper()
	raw, err := os.ReadFile("testdata/codex-question-panels.json")
	if err != nil {
		t.Fatal(err)
	}
	var cases []codexPanelCase
	if err := json.Unmarshal(raw, &cases); err != nil {
		t.Fatal(err)
	}
	return cases
}

// The question Codex opens in the input box's place is a card: its choices,
// and a field for the user's own words (X: @Puremilk_chun).
func TestCodexQuestionPanel(t *testing.T) {
	for _, c := range codexPanelCases(t) {
		t.Run(c.Name, func(t *testing.T) {
			screen := strings.Join(c.Screen, "\n")
			if !ScreenDialog(screen) || InputBoxShows(screen) {
				t.Fatalf("dialog = %v, input box = %v", ScreenDialog(screen), InputBoxShows(screen))
			}
			p := ParsePrompt(screen)
			if p == nil || p.Question == nil {
				t.Fatalf("prompt = %+v", p)
			}
			header := ""
			if p.Header != nil {
				header = *p.Header
			}
			if *p.Question != c.Question || header != c.Header || p.Cursor != c.Cursor || *p.Hints != c.Hints {
				t.Errorf("question %q header %q cursor %d hints %q", *p.Question, header, p.Cursor, *p.Hints)
			}
			if len(p.Options) != len(c.Options) {
				t.Fatalf("options = %+v", p.Options)
			}
			for i, want := range c.Options {
				o := p.Options[i]
				erase := -1
				if o.Write != nil {
					erase = o.Write.Erase
					if !reflect.DeepEqual(o.Write.Done, [][]string{{"enter"}}) {
						t.Errorf("done = %v", o.Write.Done)
					}
				}
				if o.Number != want.Number || o.Label != want.Label || erase != want.Erase || o.Selected != (i == c.Cursor) ||
					len(o.Keys) != len(want.Keys) || len(o.Keys) > 0 && !reflect.DeepEqual(o.Keys, want.Keys) {
					t.Errorf("option %d = %+v, erase %d", i, o, erase)
				}
				if p.IsFreeText(i) != (want.Erase >= 0) {
					t.Errorf("option %d: free text = %v", i, p.IsFreeText(i))
				}
			}
		})
	}
}

// The tool call puts the open question in the agent's words and leaves the
// row for the user's own, and which question it is.
func TestAlignPromptCodexPanel(t *testing.T) {
	choice := func(l string) any { return map[string]any{"label": l, "description": "What " + l + " does"} }
	calls := []ToolCall{{ID: "c1", Name: "ask_user_question", Input: map[string]any{"questions": []any{
		map[string]any{"header": "Mode", "question": "Which mode do you prefer?", "options": []any{choice("Option A"), choice("Option B")}},
		map[string]any{"question": "What should the branch be called?", "options": []any{}},
	}}}}
	cases := codexPanelCases(t)
	p := AlignPrompt(ParsePrompt(strings.Join(cases[0].Screen, "\n")), calls)
	if p.Header == nil || *p.Header != "Mode · Question 1/2" || p.Options[0].Detail != "What Option A does" {
		t.Errorf("aligned = %+v", p)
	}
	if o := p.Options[2]; o.Label != "Type something" || !p.IsFreeText(2) || !reflect.DeepEqual(o.Keys, [][]string{{"down", "down"}}) {
		t.Errorf("own words = %+v", o)
	}
	p = AlignPrompt(ParsePrompt(strings.Join(cases[3].Screen, "\n")), calls)
	if *p.Question != "What should the branch be called?" || *p.Header != "Question 2/2" || len(p.Options) != 1 || !p.IsFreeText(0) {
		t.Errorf("the field = %+v", p)
	}
}

// A reply that talks about the keys, and the input box back after the last
// answer, are no question.
func TestCodexQuestionPanelGone(t *testing.T) {
	for _, screen := range []string{
		"• Press ctrl+] skip to leave a question.\n\n› \n  ? for shortcuts",
		"• Queued follow-up inputs\n\n  enter submit   ⌃] skip",
		"• Queued follow-up inputs\n  Type your answer\n\n  enter submit   ⌃] skip\n\none\ntwo\nthree\nfour",
	} {
		if p := ParsePrompt(screen); p != nil {
			t.Errorf("%q: %+v", screen, p)
		}
	}
}
