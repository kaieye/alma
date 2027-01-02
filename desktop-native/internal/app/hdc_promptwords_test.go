package app

import (
	"testing"

	"github.com/yetone/alma/desktop-native/internal/i18n"
)

// What the readers say in English about Codex's waiting questions is the
// app's own and shows in its language; the agent's words stay as they are.
func TestPromptWords(t *testing.T) {
	was := i18n.Language()
	t.Cleanup(func() { i18n.SetLanguage(was) })
	for lang, want := range map[string]map[string]string{
		"en": {
			"Mode · Question 1/2":   "Mode · Question 1/2",
			"2 questions waiting":   "2 questions waiting",
			"Answer questions (⇧←)": "Answer questions (⇧←)",
			"Question 1/2 is hard":  "Question 1/2 is hard",
		},
		"zh": {
			"Question 2/3":          "第 2/3 题",
			"Type something":        "输入内容",
			"Mode · Question 1/2":   "Mode · 第 1/2 题",
			"1 question waiting":    "有 1 个问题等你回答",
			"12 questions waiting":  "有 12 个问题等你回答",
			"Answer question (⇧←)":  "回答问题（⇧←）",
			"Answer questions (⇧←)": "回答问题（⇧←）",
			"Question 1/2 is hard":  "Question 1/2 is hard",
			"Next: which branch?":   "Next: which branch?",
		},
	} {
		i18n.SetLanguage(lang)
		for in, out := range want {
			if got := hdcPromptWords(in); got != out {
				t.Errorf("%s: hdcPromptWords(%q) = %q, want %q", lang, in, got, out)
			}
		}
	}
	if got := hdcPromptDetail("Next: which {{question}}?"); got != "下一题：which {{question}}?" && got != "Next: which {{question}}?" {
		t.Errorf("hdcPromptDetail = %q", got)
	}
}
