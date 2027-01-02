package app

import (
	"strings"

	"github.com/yetone/alma/desktop-native/internal/i18n"
	"github.com/yetone/alma/desktop-native/internal/lazyre"
)

var (
	rePromptPlace   = lazyre.New(`^(?:(.+) · )?Question (\d+)/(\d+)$`)
	rePromptWaiting = lazyre.New(`^(\d+) questions? waiting$`)
)

// hdcPromptWords is a line of a question's card in the user's language when
// it is Alma's own ("Question 1/2", "2 questions waiting", over a question
// Codex keeps in its queue, or on a row for the user's words), which the readers of every client write in
// English; the agent's words as they are.
func hdcPromptWords(s string) string {
	switch s {
	case "1 question waiting":
		return i18n.T("herdr.prompt.oneWaiting", s)
	case "Type something":
		return i18n.T("herdr.prompt.typeSomething", s)
	case "Answer question (⇧←)":
		return i18n.T("herdr.prompt.answerOne", s)
	case "Answer questions (⇧←)":
		return i18n.T("herdr.prompt.answerMany", s)
	}
	if m := rePromptWaiting.FindStringSubmatch(s); m != nil {
		return i18n.T("herdr.prompt.manyWaiting", "{{count}} questions waiting", "count", m[1])
	}
	if m := rePromptPlace.FindStringSubmatch(s); m != nil {
		place := i18n.T("herdr.prompt.questionOf", "Question {{n}}/{{total}}", "n", m[2], "total", m[3])
		if m[1] != "" {
			return m[1] + " · " + place
		}
		return place
	}
	return s
}

// hdcPromptDetail is hdcPromptWords for a line under the card's title, where
// the questions after this one are named.
func hdcPromptDetail(s string) string {
	if next, ok := strings.CutPrefix(s, "Next: "); ok {
		return i18n.T("herdr.prompt.next", "Next: {{question}}", "question", next)
	}
	return s
}
