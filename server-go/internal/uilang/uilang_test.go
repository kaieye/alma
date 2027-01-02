package uilang

import (
	"net/http"
	"testing"
)

func TestKey(t *testing.T) {
	for tag, want := range map[string]string{
		"": "", "auto": "", "system": "", "fr-FR": "", "C": "",
		"en": English, "en-GB": English, "EN_us": English,
		"zh": Chinese, "zh-CN": Chinese, "zh-Hans-HK": Chinese, "zh_SG": Chinese,
		"zh-TW": ChineseTW, "zh-Hant": ChineseTW, "zh-Hant-HK": ChineseTW, "zh-HK": ChineseTW,
		"ja-JP": Japanese, "ko": Korean, "ru_RU": Russian, "vi-VN": Vietnamese, "tr": Turkish,
	} {
		if got := Key(tag); got != want {
			t.Errorf("Key(%q) = %q, want %q", tag, got, want)
		}
	}
	for _, k := range []string{English, Chinese, ChineseTW, Japanese, Korean, Russian, Vietnamese, Turkish} {
		if Key(k) != k || Name(k) == "" {
			t.Errorf("%q: key %q, name %q", k, Key(k), Name(k))
		}
	}
}

func TestOf(t *testing.T) {
	for text, want := range map[string]string{
		"": "", "ok": "", "please fix the login page": "", "где?": "",
		"帮我修一下登录页": Chinese,
		"帮我看看 ~/Library/Application Support/ChatMemo/index.sqlite 里有什么":                                  Chinese,
		"ログインページを直してください":                                                                                Japanese,
		"로그인 페이지를 고쳐 주세요":                                                                                Korean,
		"Почини, пожалуйста, страницу входа":                                                             Russian,
		"Почини login page в React и Next.js, пожалуйста":                                                Russian,
		"The word привет means hello in the Russian language, I think":                                   "",
		"Sửa giúp tôi trang đăng nhập với":                                                               Vietnamese,
		"Lütfen giriş sayfasını düzeltir misin, çalışmıyor":                                              Turkish,
		"The café's naïve résumé, über alles":                                                            "",
		"why does this fail\n```\n// 这里是中文注释这里是中文注释\n```\nplease look at the whole function and tell me": "",
	} {
		if got := Of(text); got != want {
			t.Errorf("Of(%q) = %q, want %q", text, got, want)
		}
	}
}

// The picked language is read by the callers' own tests, with a database;
// without one the words decide, then the computer.
func TestForFollowsTheWordsThenTheComputer(t *testing.T) {
	defer SetSystem("zh-Hans-CN")()
	if got := For(nil, "please fix the login page"); got != Chinese {
		t.Errorf("too little to tell: %q", got)
	}
	if got := For(nil, "Почини, пожалуйста, страницу входа"); got != Russian {
		t.Errorf("Russian words: %q", got)
	}
	defer SetSystem("zh-Hant-TW")()
	if got := For(nil, "幫我修一下登入頁"); got != ChineseTW {
		t.Errorf("Chinese on a Taiwanese computer: %q", got)
	}
	defer SetSystem("en-US")()
	if got := For(nil, "帮我修一下登录页"); got != Chinese {
		t.Errorf("Chinese on an English computer: %q", got)
	}
	defer SetSystem("fr-FR")()
	if got := UI(nil); got != English {
		t.Errorf("a language Alma isn't in: %q", got)
	}
}

// A container says nothing about itself: the windows that ask do.
func TestSystemIsHeardFromTheWindows(t *testing.T) {
	defer SetSystem("")()
	defer heard.Store("")
	r, _ := http.NewRequest("GET", "/", nil)
	Hear(r)
	if got := System(); got != English {
		t.Fatalf("nobody asked yet: %q", got)
	}
	r.Header.Set("Accept-Language", "ja;q=0.9, en")
	Hear(r)
	if got := System(); got != Japanese {
		t.Fatalf("asked in Japanese: %q", got)
	}
	r.Header.Set("Accept-Language", "*")
	Hear(r)
	if got := System(); got != Japanese {
		t.Fatalf("any language is no language: %q", got)
	}
	defer SetSystem("ko_KR")()
	if got := System(); got != Korean {
		t.Fatalf("the computer's own comes first: %q", got)
	}
}
