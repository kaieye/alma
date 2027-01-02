package refs

import "testing"

// The @ picker's own words follow ?lang= (Discord: humorce).
func TestPickerLabelsFollowLang(t *testing.T) {
	if got := pickerLang("en-US"); got != "en" {
		t.Fatalf("pickerLang(en-US) = %q", got)
	}
	if got := pickerLang("fr"); got != "" {
		t.Fatalf("pickerLang(fr) = %q", got)
	}
	if got := defaultDateName("en", 2); got != "Next Monday" {
		t.Fatalf("en date name = %q", got)
	}
	if got := defaultDateName("zh-TW", 1); got != "本週" {
		t.Fatalf("zh-TW date name = %q", got)
	}
	if w := crystalLabels["en"]; w.formal != "Formal" || w.dormant != "Dormant" || w.types["concept"] != "Concept" {
		t.Fatalf("en crystal words = %+v", w)
	}
	if w := crystalLabels[pickerLang("ko-KR")]; w.formal != "정식" || w.types["concept"] != "개념" {
		t.Fatalf("ko crystal words = %+v", w)
	}
	// Every language Alma is in has every word (GitHub: #1805).
	for _, l := range []string{"en", "zh", "zh-TW", "ja", "ko", "ru", "vi", "tr"} {
		w := crystalLabels[l]
		if len(dateNames[l]) != len(defaultDateQueries) || w.formal == "" || w.seed == "" || w.nucleus == "" || w.dormant == "" || len(w.types) != 6 {
			t.Errorf("%s lacks words: %v %+v", l, dateNames[l], w)
		}
	}
}
