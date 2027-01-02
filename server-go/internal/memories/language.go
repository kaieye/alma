package memories

import (
	"context"
	"database/sql"

	"github.com/yetone/alma/server-go/internal/uilang"
)

// memoryLanguage names the language the user's own words are written in
// when its letters tell (see uilang.Of), else "". The prompt's general
// "write in the user's language" rule with its English examples still had
// a Chinese conversation's memories come out in English (Discord:
// Lifesign), and a Russian one's too, so the run names the language outright.
func memoryLanguage(text string) string {
	if l := uilang.Of(text); l != uilang.Chinese {
		return uilang.Name(l)
	}
	return "Chinese" // simplified or traditional, as they write it
}

// memoriesLanguage is the language most of these memories are written in,
// "" when English (or anything else) has as many. A turn whose own words
// don't settle it (a pasted log, a one-word reply) writes in it, so the
// list stays in one language.
func memoriesLanguage(contents []string) string {
	votes := map[string]int{}
	for _, c := range contents {
		votes[memoryLanguage(c)]++
	}
	best := ""
	for _, l := range []string{"Chinese", "Japanese", "Korean", "Russian", "Vietnamese", "Turkish"} {
		if votes[l] > votes[best] {
			best = l
		}
	}
	return best
}

// storedMemoriesLanguage is memoriesLanguage over the newest memories.
func storedMemoriesLanguage(ctx context.Context, db *sql.DB) string {
	rows, err := db.QueryContext(ctx, `SELECT "content" FROM "memories" ORDER BY "created_at" DESC LIMIT 40`)
	if err != nil {
		return ""
	}
	defer rows.Close()
	var contents []string
	for rows.Next() {
		var c string
		if rows.Scan(&c) == nil {
			contents = append(contents, c)
		}
	}
	return memoriesLanguage(contents)
}

// memoryLanguageHint is the extraction prompt's line naming that language.
func memoryLanguageHint(userText string) string {
	return memoryLanguageLine(memoryLanguage(userText))
}

func memoryLanguageLine(lang string) string {
	if lang == "" {
		return ""
	}
	return "\n\nLANGUAGE: The user writes in " + lang + ". Write every memory's \"content\" in " + lang + ", not English, keeping names, code, file paths and product names as they are."
}
