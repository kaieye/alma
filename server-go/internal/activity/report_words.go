package activity

import (
	"database/sql"
	"strconv"
	"strings"
	"time"

	"github.com/yetone/alma/server-go/internal/uilang"
)

// reportWords is the journal's own wording. It was Chinese for everyone
// whose Alma isn't (GitHub: #1805). Counts stand where no language has to
// bend a word around them, except English and Turkish, which don't mind.
type reportWords struct {
	journal     string
	weekdays    [7]string // from Sunday
	day         string    // the heading: {date} {weekday} {journal}
	active      string    // {min} {all} {analyzed} {themes}
	apps, stop  string    // "Mostly in: a, b."
	theme       string    // {min} {n}
	misc        string
	untitled    string
	did         string
	key         string
	timeline    string
	people      string
	versions    string
	identifiers string
	decisions   string
	sep, colon  string
	empty       string
}

// block is a bold line that opens a part: "**Timeline:**".
func (w *reportWords) block(name string) string { return "**" + name + w.colon + "**" }

func (w *reportWords) heading(date string, d time.Weekday) string {
	return strings.NewReplacer("{date}", date, "{weekday}", w.weekdays[d], "{journal}", w.journal).Replace(w.day)
}

func (w *reportWords) activeLine(st reportStats) string {
	s := strings.NewReplacer("{min}", num(st.totalActiveMinutes), "{all}", num(st.sessionCount),
		"{analyzed}", num(st.analyzedCount), "{themes}", num(st.clusterCount)).Replace(w.active)
	if len(st.topApps) == 0 {
		return s
	}
	parts := make([]string, len(st.topApps))
	for i, a := range st.topApps {
		parts[i] = a.app + " (" + num(a.minutes) + "m)"
	}
	return s + w.apps + strings.Join(parts, w.sep) + w.stop
}

func (w *reportWords) themeLine(minutes float64, sessions int) string {
	return "_" + strings.NewReplacer("{min}", num(minutes), "{n}", strconv.Itoa(sessions)).Replace(w.theme) + "_"
}

// reportWordsOf is the wording of a language; English for one it lacks.
func reportWordsOf(lang string) *reportWords {
	if w := reportWordings[lang]; w != nil {
		return w
	}
	return reportWordings[uilang.English]
}

var reportWordings = map[string]*reportWords{
	uilang.English: {
		journal:  "Work journal",
		weekdays: [7]string{"Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"},
		day:      "{journal} · {weekday}, {date}",
		active:   "Active minutes: {min}. Sessions: {all} ({analyzed} analyzed). Themes: {themes}.",
		apps:     " Mostly in: ", stop: ".",
		theme: "{min} min · sessions: {n}", misc: "Odds and ends", untitled: "Untitled",
		did: "What got done", key: "Key facts", timeline: "Timeline",
		people: "People", versions: "Versions", identifiers: "Identifiers", decisions: "Decisions / output",
		sep: ", ", colon: ":", empty: "No activity to look back on this day.",
	},
	uilang.Chinese: {
		journal:  "打工日记",
		weekdays: [7]string{"周日", "周一", "周二", "周三", "周四", "周五", "周六"},
		day:      "{date} {weekday} {journal}",
		active:   "活跃 {min} 分钟，共 {all} 个 session（已分析 {analyzed}），分到 {themes} 个主题。",
		apps:     " 主用：", stop: "。",
		theme: "{min} 分钟 · {n} 个 session", misc: "其他零碎", untitled: "未命名主题",
		did: "做了什么", key: "关键信息", timeline: "时间线",
		people: "人", versions: "版本", identifiers: "关键标识", decisions: "决定/产出",
		sep: "、", colon: "：", empty: "这一天没有可分析的活动记录。",
	},
	uilang.ChineseTW: {
		journal:  "工作日記",
		weekdays: [7]string{"週日", "週一", "週二", "週三", "週四", "週五", "週六"},
		day:      "{date} {weekday} {journal}",
		active:   "活躍 {min} 分鐘，共 {all} 個 session（已分析 {analyzed}），分成 {themes} 個主題。",
		apps:     " 主要使用：", stop: "。",
		theme: "{min} 分鐘 · {n} 個 session", misc: "其他零碎", untitled: "未命名主題",
		did: "做了什麼", key: "關鍵資訊", timeline: "時間軸",
		people: "人", versions: "版本", identifiers: "關鍵識別碼", decisions: "決定／產出",
		sep: "、", colon: "：", empty: "這一天沒有可分析的活動記錄。",
	},
	uilang.Japanese: {
		journal:  "作業日誌",
		weekdays: [7]string{"日曜日", "月曜日", "火曜日", "水曜日", "木曜日", "金曜日", "土曜日"},
		day:      "{date}（{weekday}）{journal}",
		active:   "作業時間 {min} 分、セッション {all} 件（分析済み {analyzed} 件）、テーマ {themes} 件。",
		apps:     "主に使ったアプリ：", stop: "。",
		theme: "{min} 分 · セッション {n} 件", misc: "その他", untitled: "無題",
		did: "やったこと", key: "要点", timeline: "タイムライン",
		people: "人", versions: "バージョン", identifiers: "識別子", decisions: "決定・成果",
		sep: "、", colon: "：", empty: "この日は振り返れる記録がありません。",
	},
	uilang.Korean: {
		journal:  "업무 일지",
		weekdays: [7]string{"일요일", "월요일", "화요일", "수요일", "목요일", "금요일", "토요일"},
		day:      "{date} {weekday} {journal}",
		active:   "활동 {min}분, 세션 {all}개(분석 {analyzed}개), 주제 {themes}개.",
		apps:     " 주로 쓴 앱: ", stop: ".",
		theme: "{min}분 · 세션 {n}개", misc: "기타", untitled: "제목 없음",
		did: "한 일", key: "핵심 정보", timeline: "타임라인",
		people: "사람", versions: "버전", identifiers: "식별자", decisions: "결정/결과물",
		sep: ", ", colon: ":", empty: "이날은 돌아볼 활동 기록이 없습니다.",
	},
	uilang.Russian: {
		journal:  "Рабочий дневник",
		weekdays: [7]string{"воскресенье", "понедельник", "вторник", "среда", "четверг", "пятница", "суббота"},
		day:      "{journal} · {date}, {weekday}",
		active:   "Активное время: {min} мин. Сессии: {all} (разобрано: {analyzed}). Темы: {themes}.",
		apps:     " В основном: ", stop: ".",
		theme: "{min} мин · сессии: {n}", misc: "Разное", untitled: "Без названия",
		did: "Что сделано", key: "Главное", timeline: "Хронология",
		people: "Люди", versions: "Версии", identifiers: "Идентификаторы", decisions: "Решения и результаты",
		sep: ", ", colon: ":", empty: "За этот день нет записей об активности.",
	},
	uilang.Vietnamese: {
		journal:  "Nhật ký công việc",
		weekdays: [7]string{"Chủ nhật", "Thứ hai", "Thứ ba", "Thứ tư", "Thứ năm", "Thứ sáu", "Thứ bảy"},
		day:      "{journal} · {weekday}, {date}",
		active:   "Hoạt động {min} phút, {all} phiên (đã phân tích {analyzed}), {themes} chủ đề.",
		apps:     " Chủ yếu dùng: ", stop: ".",
		theme: "{min} phút · {n} phiên", misc: "Việc lặt vặt", untitled: "Chưa đặt tên",
		did: "Đã làm gì", key: "Thông tin chính", timeline: "Dòng thời gian",
		people: "Người", versions: "Phiên bản", identifiers: "Định danh", decisions: "Quyết định/kết quả",
		sep: ", ", colon: ":", empty: "Ngày này không có hoạt động nào để xem lại.",
	},
	uilang.Turkish: {
		journal:  "İş günlüğü",
		weekdays: [7]string{"Pazar", "Pazartesi", "Salı", "Çarşamba", "Perşembe", "Cuma", "Cumartesi"},
		day:      "{journal} · {date} {weekday}",
		active:   "{min} dakika etkin, {all} oturum ({analyzed} incelendi), {themes} konu.",
		apps:     " En çok: ", stop: ".",
		theme: "{min} dk · {n} oturum", misc: "Diğer", untitled: "Adsız",
		did: "Yapılanlar", key: "Önemli bilgiler", timeline: "Zaman çizelgesi",
		people: "Kişiler", versions: "Sürümler", identifiers: "Tanımlayıcılar", decisions: "Kararlar / çıktılar",
		sep: ", ", colon: ":", empty: "Bu gün için incelenecek etkinlik kaydı yok.",
	},
}

// reportNarrative is the instructions for the journal's final text.
func reportNarrative(lang string) string {
	w := reportWordsOf(lang)
	return strings.NewReplacer("{language}", uilang.Name(lang), "{timeline}", w.timeline, "{misc}", w.misc).Replace(reportNarrativeSystem)
}

// reportLanguage is the picked language, else the one the day's sessions
// are described in, else this computer's.
func reportLanguage(db *sql.DB, sessions []*rsession) string {
	var b strings.Builder
	for _, se := range sessions {
		b.WriteString(se.title)
		b.WriteByte('\n')
		if se.description != nil {
			b.WriteString(*se.description)
			b.WriteByte('\n')
		}
	}
	return uilang.For(db, b.String())
}
