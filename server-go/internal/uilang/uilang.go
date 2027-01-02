// Package uilang is the one place that says which language the words Alma
// writes for a person are in: the one picked in Settings → General, or, with
// "System" picked (an empty setting, which most people have), this
// computer's. Each feature used to read the setting by itself and knew two to
// four languages: with "System" an English Mac got a Chinese work journal and
// a Chinese one got command warnings in English (GitHub: #1805).
package uilang

import (
	"context"
	"database/sql"
	"net/http"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
	"unicode"

	"github.com/yetone/alma/server-go/internal/toolmodel"
)

// The languages Alma's own words come in, by the keys of shared/locales.
const (
	English    = "en"
	Chinese    = "zh"
	ChineseTW  = "zh-TW"
	Japanese   = "ja"
	Korean     = "ko"
	Russian    = "ru"
	Vietnamese = "vi"
	Turkish    = "tr"
)

// Key is the language a tag ("zh-Hant-HK", "ru_RU", "en-GB") names, one of
// those above; "" for a language Alma isn't in, and for "", auto and system.
func Key(tag string) string {
	l := strings.ReplaceAll(strings.ToLower(strings.TrimSpace(tag)), "_", "-")
	base, rest, _ := strings.Cut(l, "-")
	switch base {
	case "zh":
		for _, p := range strings.Split(rest, "-") {
			switch p {
			case "hans":
				return Chinese
			case "hant", "tw", "hk", "mo":
				return ChineseTW
			}
		}
		return Chinese
	case "en", "ja", "ko", "ru", "vi", "tr":
		return base
	}
	return ""
}

// Name is what a model is told a language is called; "" for an unknown key.
func Name(key string) string {
	switch key {
	case English:
		return "English"
	case Chinese:
		return "Simplified Chinese"
	case ChineseTW:
		return "Traditional Chinese"
	case Japanese:
		return "Japanese"
	case Korean:
		return "Korean"
	case Russian:
		return "Russian"
	case Vietnamese:
		return "Vietnamese"
	case Turkish:
		return "Turkish"
	}
	return ""
}

// Picked is the language chosen in Settings → General, "" when it follows
// the system (or can't be read).
func Picked(db *sql.DB) string {
	if db == nil {
		return ""
	}
	v, err := toolmodel.Setting(db, "general", "language")
	if err != nil {
		return ""
	}
	s, _ := v.(string)
	return Key(s)
}

// UI is the language Alma's own windows are in: the picked one, else this
// computer's, else English.
func UI(db *sql.DB) string {
	if k := Picked(db); k != "" {
		return k
	}
	return System()
}

// For is the language to write in about [text], the person's own words or
// what was made from them: the picked one, else the one they write in, else
// their computer's. Plenty of people keep an English Mac and write Chinese.
func For(db *sql.DB, text string) string {
	if k := Picked(db); k != "" {
		return k
	}
	k := Of(text)
	if sys := System(); k == "" || (k == Chinese && sys == ChineseTW) {
		return sys
	}
	return k
}

// Of is the language [text] is written in, when its letters tell: "" for
// English and the others in plain Latin letters, and for too little text.
//
// Fenced code is not words a person writes, whatever its comments are in.
// Nor are paths, URLs and identifiers: a Chinese question about
// ~/Library/Application Support/ChatMemo counted every letter of the path as
// English (Discord: Lifesign), so only their other letters count.
func Of(text string) string {
	var han, kana, hangul, cyrillic, latin, vi, tr int
	for i, part := range strings.Split(text, "```") {
		if i%2 == 1 {
			continue
		}
		for _, tok := range strings.Fields(part) {
			codeish := strings.ContainsAny(tok, "/\\._`~=$@{}<>[]|#")
			for _, r := range tok {
				switch {
				case unicode.Is(unicode.Hiragana, r), unicode.Is(unicode.Katakana, r):
					kana++
				case unicode.Is(unicode.Hangul, r):
					hangul++
				case unicode.Is(unicode.Han, r):
					han++
				case unicode.Is(unicode.Cyrillic, r):
					cyrillic++
				case codeish:
				case r < 0x80 && unicode.IsLetter(r):
					latin++
				case r >= 0x1ea0 && r <= 0x1ef9, strings.ContainsRune("ăđơưĂĐƠƯ", r):
					vi++
					latin++
				case strings.ContainsRune("ğışĞİŞ", r):
					tr++
					latin++
				}
			}
		}
	}
	// One CJK character carries about a word: a Chinese sentence with a few
	// product names in it is still Chinese.
	cjk := han + kana + hangul
	switch {
	case cjk >= 4 && cjk*4 >= latin && cjk*4 >= cyrillic:
		switch {
		case kana >= 2:
			return Japanese
		case hangul > han:
			return Korean
		}
		return Chinese
	// Cyrillic is spelled out as Latin is, so it has to hold its own.
	case cyrillic >= 6 && cyrillic*2 >= latin:
		return Russian
	case vi >= 3 && vi*12 >= latin:
		return Vietnamese
	case tr >= 3 && tr*25 >= latin:
		return Turkish
	}
	return ""
}

// system reads this computer's language. Under go test every computer is
// one that doesn't say, so no test hangs on whose machine it runs on;
// SetSystem gives it a language.
var system = func(ctx context.Context) string {
	if testing.Testing() {
		return ""
	}
	return systemTag(ctx)
}

var sys struct {
	sync.Mutex
	key string
	at  time.Time
}

// heard is the language the last of Alma's own windows asked in, for a
// server on a machine with none of its own (a container, a cloud server).
var heard atomic.Value

// Hear notes the language a request came in.
func Hear(r *http.Request) {
	tag := r.Header.Get("Accept-Language")
	if tag == "" || tag[0] == '*' {
		return
	}
	first, _, _ := strings.Cut(tag, ",")
	first, _, _ = strings.Cut(first, ";")
	if k := Key(first); k != "" && heard.Load() != any(k) {
		heard.Store(k)
	}
}

// System is the language this computer is set to, English when Alma isn't
// in it or the machine doesn't say. Asked again every ten minutes: people
// change it and the server runs for weeks.
func System() string {
	sys.Lock()
	defer sys.Unlock()
	if sys.at.IsZero() || time.Since(sys.at) > 10*time.Minute {
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		tag := system(ctx)
		cancel()
		sys.at = time.Now()
		if sys.key = Key(tag); sys.key == "" && tag != "" {
			sys.key = English // as the windows do for a language they don't have
		}
	}
	if sys.key != "" {
		return sys.key
	}
	if k, _ := heard.Load().(string); k != "" {
		return k
	}
	return English
}

// SetSystem makes this computer speak [tag] (tests); the returned function
// puts it back.
func SetSystem(tag string) (restore func()) {
	was := system
	set := func(f func(context.Context) string) {
		sys.Lock()
		system, sys.at = f, time.Time{}
		sys.Unlock()
	}
	set(func(context.Context) string { return tag })
	return func() { set(was) }
}
