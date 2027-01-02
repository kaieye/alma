package uilang

import "testing"

func TestFirstListed(t *testing.T) {
	for out, want := range map[string]string{
		"(\n    \"zh-Hans-CN\",\n    en\n)\n": "zh-Hans-CN",
		"(\n    en\n)\n":                      "en",
		"()\n":                                "",
		"":                                    "",
	} {
		if got := firstListed(out); got != want {
			t.Errorf("%q: %q, want %q", out, got, want)
		}
	}
	if Key(systemTag(t.Context())) == "" {
		t.Log("this Mac is in a language Alma isn't:", systemTag(t.Context()))
	}
}
