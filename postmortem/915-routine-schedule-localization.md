# Postmortem: 例程计划本地化

## 事故概述

| 属性 | 值 |
|------|-----|
| **事故 ID** | PM-915 |
| **严重级别** | P2 - 一般（用户体验与本地化缺陷） |
| **影响范围** | 使用桌面端与 Android 端查看和创建 Bot 例程、打开右键菜单的用户 |
| **发生时间** | 2027-01-02 22:15:01 – 22:15:02（修复提交时间，问题此前已存在） |
| **持续时间** | 约 1 秒（两个修复提交间隔） |
| **修复 Commits** | 2 个 |

## 事故描述

本次事故是一组影响用户界面本地化与交互一致性的缺陷集合，不涉及数据安全或服务中断。在桌面端和 Android 端，Bot 例程的 Cron 计划在列表中未能以用户语言中的自然表达显示，用户会看到 `0 18 * * 5` 之类的原始 Cron 表达式，或在 Android 端看到 “Fri 18:00 · Not run yet” 这种中英混杂状态。Android 端新建 Bot 的入口会先打开整个目录，再在其上叠加表单，导致用户无法直接到达创建页；名称输入框缺少占位提示，难以识别字段用途。桌面端 Web 菜单的深色模式依赖浏览器系统主题，在应用主题与系统主题不一致时会出现浅色菜单浮在深色应用上的视觉割裂。

## 时间线

| 时间 | 事件 | Commit |
|------|------|--------|
| 2027-01-02 22:15:02 | `fix(desktop-native): a routine's row says its days in words, and the browser's menus follow the app's theme` | `0481d2c53` |
| 2027-01-02 22:15:01 | `fix(android): New Bot opens the page that makes one, and a routine's time is in your language` | `b28885ede` |

> 注：两个提交按任务给出的顺序列出；Git 提交时间显示 `b28885ede`（22:15:01）早于 `0481d2c53`（22:15:02）约 1 秒。

## 根因分析

### 问题 1：桌面端 Cron 计划仅识别“每天”和“工作日”，其他星期表达式以原始文本显示

**文件**: `desktop-native/internal/app/ux25_cron.go`、`desktop-native/internal/app/ux25_cron_words.go`

**问题**：`cronSchedule` 对 Cron 类型只处理了 `daily` 与 `weekdays` 两个特殊别名，其余如 `0 9 * * 1`（每周一的 09:00）直接返回原始表达式。Android/iOS 端已经有类似的人类可读描述逻辑，桌面端没有等价实现，导致同一例程在不同平台上显示不一致。用户看到技术表达式而非可读的自然语言描述。

```go
// 问题代码
func cronSchedule(j api.CronJob) string {
	...
		} else if f.kind == "weekdays" {
			return g4T("settings.cron.weekdaysAt", "Weekdays at {{time}}", "time", f.clock)
		}
	}
	return s
}
```

**修复**：新增 `cronWords` 函数，解析只在一个固定时间点执行的 Cron 表达式，将星期字段或月内日期字段转换为本地化自然语言；无法识别的表达式仍原样返回。同时新增 `cronWeekdays` 辅助函数，用于将 `5`、`1,3,5`、`MON-FRI` 等星期字段解析为具体星期集合。

```go
// 修复代码
		} else if f.kind == "weekdays" {
			return g4T("settings.cron.weekdaysAt", "Weekdays at {{time}}", "time", f.clock)
		}
		if w := cronWords(s); w != "" {
			return w
		}
	}
	return s
}
```

新增的自然语言解析核心逻辑示例：

```go
func cronWords(expr string) string {
	f := strings.Fields(expr)
	if len(f) != 5 || f[3] != "*" {
		return ""
	}
	m, err1 := strconv.Atoi(f[0])
	h, err2 := strconv.Atoi(f[1])
	if err1 != nil || err2 != nil || m < 0 || m > 59 || h < 0 || h > 23 {
		return ""
	}
	clock := fmt.Sprintf("%02d:%02d", h, m)
	if f[2] != "*" {
		d, err := strconv.Atoi(f[2])
		if err != nil || d < 1 || d > 31 || f[4] != "*" {
			return ""
		}
		return g4T("settings.cron.monthlyAt", "Monthly on day {{day}} at {{time}}", "day", d, "time", clock)
	}
	...
}
```

### 问题 2：Android 例程时间由多个未本地化的英文片段拼接

**文件**: `android-native/app/src/main/java/me/yetone/alma/personal/RoutinesView.kt`

**问题**：`RoutineSchedule` 返回的字符串由多个硬编码英文片段拼成，例如 `"Every " + interval(...)`、`"$time · Not run yet"`、`"Weekdays"`、`"Monthly on the ${ordinal(...)}"` 等。这些片段没有经过 `L10n.tr`，只有整句被外部翻译时才会翻译框架部分，内部片段仍为英文。因此用户会看到 “Fri 18:00 · Not run yet” 或 “Every 2 hours” 之类的混合语言输出。

```kotlin
// 问题代码
fun describe(r: Routine): String = when (r.kind) {
    Routine.Kind.Every -> "Every " + interval(r.schedule)
    ...
}

fun line(r: Routine): String {
    val time = describe(r)
    if (!r.enabled) return "$time · Paused"
    val last = r.lastRunAt ?: return "$time · Not run yet"
    return "$time · " + me.yetone.alma.threads.relative(last.toEpochMilli())
}

private fun interval(s: String): String {
    if (s.isEmpty()) return s
    val n = s.dropLast(1)
    return when (s.last()) {
        'm' -> if (n == "1") "minute" else "$n min"
        'h' -> if (n == "1") "hour" else "$n hours"
        'd' -> if (n == "1") "day" else "$n days"
        's' -> "$n s"
        else -> s
    }
}
```

**修复**：将每个语义片段单独经过 `L10n.tr` 后再进行拼接。频率、星期几、状态、月内日期等全部先本地化，再组合进最终句子。例如月内日期 `"Monthly on the 1st"` 现在会作为完整句子被翻译为 “每月 1 日”。同时 `L10nTest.kt` 新增了 `routineSchedules()` 测试，覆盖了各个拼接片段的翻译结果。

```kotlin
// 修复代码
fun describe(r: Routine): String = when (r.kind) {
    Routine.Kind.Every -> L10n.tr(every(r.schedule))
    ...
}

fun line(r: Routine): String {
    val time = describe(r)
    if (!r.enabled) return L10n.tr("$time · Paused")
    val last = r.lastRunAt ?: return L10n.tr("$time · Not run yet")
    return "$time · " + me.yetone.alma.threads.relative(last.toEpochMilli())
}

private fun every(s: String): String {
    if (s.isEmpty()) return "Every"
    val n = s.dropLast(1)
    return when (s.last()) {
        'm' -> if (n == "1") "Every minute" else "Every $n min"
        'h' -> if (n == "1") "Every hour" else "Every $n hours"
        'd' -> if (n == "1") "Every day" else "Every $n days"
        's' -> "Every $n s"
        else -> "Every $s"
    }
}
```

### 问题 3：Android “New Bot” 入口初始导航路径将表单页压栈，导致目录仍保留在底层

**文件**: `android-native/app/src/main/java/me/yetone/alma/personal/BotsViews.kt`

**问题**：`BotsDirectorySheet` 使用 `rememberNavPath` 时，如果 `newBot` 为 true，会将 `BotsNavPage.NEW_BOT` 预先放入导航路径。这样打开 sheet 后，底部是完整的 Bot 目录，创建 Bot 的表单覆盖在上面。用户关闭表单时会返回到目录，行为与 iOS 不一致，也容易造成导航混乱。

```kotlin
// 问题代码
val path = rememberNavPath { if (newBot) listOf(BotsNavPage.NEW_BOT) else emptyList() }
```

**修复**：始终以空路径作为根，在 `root` 渲染分支中根据 `newBot` 直接渲染 `CreateBotPage`，而不是通过初始导航栈叠加页面。这样 “New Bot” 打开的是独立的创建页，关闭时直接回到触发入口列表。

```kotlin
// 修复代码
val path = rememberNavPath()
...
root = {
    if (newBot) CreateBotPage(
        app = app,
        onBack = ::dismiss,
        onCreated = { bot ->
            app.openBotChat(bot) { tid ->
                app.requestedPush = true
                app.requestedThreadId = tid
            }
        },
        closes = true,
    ) else if (newRoom) CreateRoomPage(
        ...
    ) else {
        ...
    }
}
```

### 问题 4：Android 新建 Bot 名称输入框缺少占位提示

**文件**: `android-native/app/src/main/java/me/yetone/alma/personal/BotApplicants.kt`、`BotCreatePage.kt`、`BotPage.kt`

**问题**：`BotInput` 调用未传入 `placeholder` 参数，名称字段在空态下没有任何提示文字，用户难以判断字段用途。

```kotlin
// 问题代码
BotField("Name") { BotInput("Name", draft.name, { draft = draft.copy(name = it) }) }
```

**修复**：在三处创建/编辑 Bot 的名称输入框中显式传入 `"Name"` 占位符。

```kotlin
// 修复代码
BotField("Name") { BotInput("Name", draft.name, { draft = draft.copy(name = it) }, "Name") }
```

### 问题 5：桌面端 Web 菜单主题跟随浏览器系统而非应用主题

**文件**: `desktop-native/third_party/mygo/internal/web/menu.go`

**问题**：Web 弹出菜单的深色样式使用 CSS 媒体查询 `@media (prefers-color-scheme: dark)`，这取决于操作系统/浏览器的浅深色设置。当应用自身主题与浏览器系统主题不一致时（例如系统为浅色，应用为深色），菜单会错误显示为浅色，形成白色菜单浮在深色应用上的视觉问题。

```css
/* 问题代码 */
@media (prefers-color-scheme:dark){
  .mygo-menu{color:#f5f5f7;background:rgba(40,40,42,.96);box-shadow:0 0 0 .5px rgba(255,255,255,.18),0 8px 24px rgba(0,0,0,.4)}
  .mygo-menu-separator{background:rgba(255,255,255,.14)}
}
```

**修复**：移除媒体查询，改为由 Go 端在打开菜单时根据应用当前主题动态为菜单容器添加 `dark` 类。这样菜单颜色始终跟随应用自身主题选择，而不是浏览器或系统偏好。

```css
/* 修复代码 */
.mygo-menu.dark{color:#f5f5f7;background:rgba(40,40,42,.96);box-shadow:0 0 0 .5px rgba(255,255,255,.18),0 8px 24px rgba(0,0,0,.4)}
.mygo-menu.dark>.mygo-menu-separator{background:rgba(255,255,255,.14)}
```

```go
// 修复代码
class := "mygo-menu"
if (theme{p.b}).IsDark() { // the app's own choice, which need not be the browser's
    class += " dark"
}
el.Set("className", class)
```

## 修复事故的 Commits

| Commit | 描述 |
|--------|------|
| `0481d2c53` | `fix(desktop-native): a routine's row says its days in words, and the browser's menus follow the app's theme`：新增 Cron 自然语言解析，菜单主题跟随应用 |
| `b28885ede` | `fix(android): New Bot opens the page that makes one, and a routine's time is in your language`：修复 New Bot 导航、例程时间本地化、名称占位符 |

## 用户影响

| 影响类型 | 严重程度 | 描述 |
|---------|---------|------|
| **本地化缺失** | 中 | 桌面端例程列表显示原始 Cron 表达式，如 `0 9 * * 1`；Android 端显示中英混杂的例程时间 |
| **导航混淆** | 中 | Android “New Bot” 打开整个目录并叠加表单，用户关闭表单后仍停留在目录，不符合预期 |
| **视觉主题不一致** | 低 | 深色应用中出现白色 Web 菜单，尤其在系统为浅色而应用为深色时明显 |
| **输入框可用性不足** | 低 | 名称字段无占位提示，空态可读性差 |
| **跨平台体验不一致** | 中 | 同一例程在 iOS、Android、桌面端的显示格式不一致，降低用户信任感 |

## 经验教训

### 1. 用户可见字符串必须全部经过本地化管道

硬编码英文字符串、或仅对整句进行翻译而忽略内部拼接片段，都会造成混合语言界面。本地化不是一次性整句翻译，而是需要对每个语义单元单独处理后再组合。

**行动项**: 在 Android/Go/前端代码库中扫描所有直接显示给用户的字符串，确认均已通过 `L10n.tr`、`g4T` 或等价机制；本地化测试应覆盖拼接片段的翻译结果，而非仅覆盖整句。

### 2. 跨平台功能应共享一致的展示逻辑和数据解释

Cron 表达式在 iOS、Android、桌面端存在多套独立实现。本次事故中，桌面端缺少移动端已有的自然语言 Cron 描述逻辑，导致同一数据在不同平台上呈现不一致。

**行动项**: 将 Cron 人类可读描述的规则抽成跨平台共享规范或共享库，至少应有跨平台一致性测试，防止某一端再次落后。

### 3. 导航状态与业务页面渲染应显式分离

在 `rememberNavPath` 中预压入 `NEW_BOT` 是把导航栈当作业务状态使用，造成底层目录无法被正确清除。UI 模态页应显式根据标志渲染唯一内容，而不是通过初始路由栈模拟覆盖效果。

**行动项**: 审查所有 `rememberNavPath`/导航栈初始化代码，禁止用初始路径预加载页面；统一通过根渲染分支处理 `newRoom`、`newBot` 等一次性状态。

### 4. 应用内主题必须驱动所有内嵌 UI，而不是依赖系统媒体查询

桌面端 Web 菜单此前依赖 `prefers-color-scheme`，无法感知应用级别主题设置。任何嵌入 WebView/第三方的 UI 都必须显式传入应用主题状态。

**行动项**: 检查所有 WebView/嵌入页面的样式入口，确保不直接依赖系统媒体查询，而是接收应用主题 token。

## 预防措施

### 短期

- [ ] 为桌面端和 Android 端例程计划显示补充多语言快照测试，覆盖 Cron 星期、月内日期、频率、暂停/未运行状态
- [ ] 扫描并清除 `RoutineSchedule`、`cronSchedule` 等路径中的硬编码英文用户可见字符串
- [ ] 审查所有 WebView/嵌入菜单的主题逻辑，确认其跟随应用主题而非浏览器或系统主题
- [ ] 修复 Android `BotInput` 所有未传 `placeholder` 的调用点

### 长期

- [ ] 提取跨平台的 Cron 自然语言描述库，统一 iOS/Android/桌面端的解析与格式化逻辑
- [ ] 建立本地化 CI 检查，自动扫描未经过 `L10n.tr`/`g4T` 的用户可见字符串
- [ ] 标准化 Bot 创建/编辑表单组件 API，强制 `placeholder` 等可用性参数在编译期或 lint 层约束
- [ ] 将导航状态与业务状态彻底解耦，建立导航栈初始化规范

## 相关文档

- `desktop-native/internal/app/ux25_cron.go` - 桌面端例程计划显示入口，增加 Cron 自然语言回退
- `desktop-native/internal/app/ux25_cron_words.go` - 新增 Cron 自然语言解析与星期解析
- `desktop-native/internal/app/bots_routines_test.go` - 桌面端例程计划测试更新
- `desktop-native/internal/app/ux25_cron_words_test.go` - 新增多语言 Cron 解析测试
- `desktop-native/internal/i18n/locales/*.json` - 桌面端与共享本地化新增 `weekendsAt`、`daysAt`、`monthlyAt`
- `desktop-native/third_party/mygo/internal/web/menu.go` - Web 菜单主题动态化改修
- `android-native/app/src/main/java/me/yetone/alma/personal/RoutinesView.kt` - Android 例程时间输出本地化
- `android-native/app/src/main/java/me/yetone/alma/personal/BotsViews.kt` - New Bot 导航结构修复
- `android-native/app/src/main/java/me/yetone/alma/personal/BotApplicants.kt`、`BotCreatePage.kt`、`BotPage.kt` - 名称输入框占位符修复
- `android-native/app/src/main/assets/l10n/ko.android.strings`、`zh-Hans.android.strings`、`zh-Hant.android.strings` - 月内日期本地化新增
- `android-native/app/src/test/java/me/yetone/alma/support/L10nTest.kt` - 新增例程计划本地化拼接测试