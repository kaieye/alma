package refs

import "github.com/yetone/alma/server-go/internal/uilang"

// The @ picker's own words in the client's UI language (?lang=), or the one
// Alma is in for a client that doesn't say. An English UI showed 今天 / 本周 /
// 下周一 and 正式 / 休眠 (Discord: humorce).

func pickerLang(tag string) string { return uilang.Key(tag) }

var defaultDateQueries = []string{"今天", "本周", "下周一"}

var dateNames = map[string][]string{
	"en":    {"Today", "This week", "Next Monday"},
	"zh":    {"今天", "本周", "下周一"},
	"ja":    {"今日", "今週", "来週の月曜日"},
	"ko":    {"오늘", "이번 주", "다음 주 월요일"},
	"zh-TW": {"今天", "本週", "下週一"},
	"ru":    {"Сегодня", "Эта неделя", "Следующий понедельник"},
	"vi":    {"Hôm nay", "Tuần này", "Thứ hai tuần sau"},
	"tr":    {"Bugün", "Bu hafta", "Gelecek pazartesi"},
}

func defaultDateName(lang string, i int) string {
	if n, ok := dateNames[lang]; ok {
		return n[i]
	}
	return dateNames[uilang.English][i]
}

func exclusiveNote(lang string) string {
	switch lang {
	case "zh", "zh-TW":
		return "（不含）"
	case "ja":
		return "（含まず）"
	case "ko":
		return " (미포함)"
	case "ru":
		return " (не включая)"
	case "vi":
		return " (không bao gồm)"
	case "tr":
		return " (hariç)"
	}
	return " (exclusive)"
}

type crystalWords struct {
	formal, seed, nucleus, dormant string
	types                          map[string]string
}

var crystalLabels = map[string]crystalWords{
	"en": {formal: "Formal", seed: "Seed", nucleus: "Nucleus", dormant: "Dormant",
		types: map[string]string{"entity": "Entity/Event", "concept": "Concept", "claim": "Claim", "process": "Process", "rule": "Rule", "project": "Project"}},
	"zh": {formal: "正式", seed: "晶种", nucleus: "晶核", dormant: "休眠",
		types: map[string]string{"entity": "实体／事件", "concept": "概念", "claim": "主张／论证", "process": "流程", "rule": "规则", "project": "项目／成果"}},
	"ja": {formal: "正式", seed: "晶種", nucleus: "晶核", dormant: "休眠",
		types: map[string]string{"entity": "実体／イベント", "concept": "概念", "claim": "主張", "process": "プロセス", "rule": "ルール", "project": "プロジェクト"}},
	"ko": {formal: "정식", seed: "시드", nucleus: "핵", dormant: "휴면",
		types: map[string]string{"entity": "대상/사건", "concept": "개념", "claim": "주장", "process": "절차", "rule": "규칙", "project": "프로젝트"}},
	"zh-TW": {formal: "正式", seed: "晶種", nucleus: "晶核", dormant: "休眠",
		types: map[string]string{"entity": "實體／事件", "concept": "概念", "claim": "主張／論證", "process": "流程", "rule": "規則", "project": "專案／成果"}},
	"ru": {formal: "Готов", seed: "Семя", nucleus: "Ядро", dormant: "Спящий",
		types: map[string]string{"entity": "Сущность или событие", "concept": "Понятие", "claim": "Утверждение", "process": "Процесс", "rule": "Правило", "project": "Проект"}},
	"vi": {formal: "Chính thức", seed: "Hạt giống", nucleus: "Hạt nhân", dormant: "Ngủ",
		types: map[string]string{"entity": "Thực thể/Sự kiện", "concept": "Khái niệm", "claim": "Tuyên bố", "process": "Quy trình", "rule": "Quy tắc", "project": "Dự án"}},
	"tr": {formal: "Kesin", seed: "Tohum", nucleus: "Çekirdek", dormant: "Uykuda",
		types: map[string]string{"entity": "Varlık/Olay", "concept": "Kavram", "claim": "İddia", "process": "Süreç", "rule": "Kural", "project": "Proje"}},
}
