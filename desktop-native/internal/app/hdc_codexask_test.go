package app

import (
	"encoding/json"
	"image/png"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/egoist/mygo/ui"
	"github.com/yetone/alma/desktop-native/internal/herdr"
	"github.com/yetone/alma/desktop-native/internal/i18n"
	"github.com/yetone/alma/desktop-native/internal/theme"
)

// The card over a question Codex keeps in its queue, before and after its
// panel opened: every choice and the row for the user's own words, with what
// the card says of its own in the app's language. ALMA_CODEXASK_SHOTS keeps
// pictures of it.
func TestCodexQuestionCard(t *testing.T) {
	raw, err := os.ReadFile("../herdr/testdata/codex-question-panels.json")
	if err != nil {
		t.Fatal(err)
	}
	var panels []struct {
		Screen []string `json:"screen"`
	}
	if err := json.Unmarshal(raw, &panels); err != nil {
		t.Fatal(err)
	}
	was := i18n.Language()
	t.Cleanup(func() { i18n.SetLanguage(was) })
	i18n.SetLanguage("zh")
	queued := "• Queued follow-up inputs\n  ? 2 questions\n    ⇧← to answer\n\n› \n  ? for shortcuts"
	for _, tc := range []struct {
		name, screen string
		want         []string
	}{
		{"queued", queued, []string{"有 2 个问题等你回答", "回答问题（⇧←）"}},
		{"choices", strings.Join(panels[0].Screen, "\n"), []string{"第 1/2 题", "Which mode do you prefer?", "Option A", "Option B", "输入内容"}},
		{"words", strings.Join(panels[3].Screen, "\n"), []string{"第 2/2 题", "What should the branch be called?", "输入内容"}},
	} {
		prompt := herdr.ParsePrompt(tc.screen)
		if prompt == nil {
			t.Fatalf("%s: no prompt", tc.name)
		}
		for _, dark := range []bool{false, true} {
			a := New()
			ps := &hdcPaneSt{open: map[string]bool{}, sel: &hdcSel{}}
			ps.prompt = hdcPromptSt{mounted: true, ghost: true, prompt: prompt, screen: tc.screen}
			p, name := theme.Light(), tc.name+"-light"
			if dark {
				p, name = theme.Dark(), tc.name+"-dark"
			}
			tt := ui.NewTester(func(c *ui.Context) {
				ui.Column(c).Fill().Background(p.Background).Padding(24).Children(func() {
					a.hdcPromptBanner(c.Key("b"), p, ps, func() {})
				})
			}, 760, 330)
			for range 30 {
				tt.Advance(16 * time.Millisecond)
				tt.Frame()
			}
			for _, w := range tc.want {
				if !tt.HasText(w) {
					t.Errorf("%s: no %q in %q", name, w, tt.Texts())
				}
			}
			if dir := os.Getenv("ALMA_CODEXASK_SHOTS"); dir != "" {
				_ = os.MkdirAll(dir, 0o755)
				f, err := os.Create(filepath.Join(dir, name+".png"))
				if err != nil {
					t.Fatal(err)
				}
				if err := png.Encode(f, tt.Image()); err != nil {
					t.Fatal(err)
				}
				f.Close()
			}
		}
	}
}
