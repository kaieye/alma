# Alma 鸿蒙原生移动端移植与协作规划

> 初稿 2026-12-26 · 修订 2026-12-27 · iOS / Android 行为基线 `72061c973` · 鸿蒙代码盘点 `804d767a6`

**目标：同一位用户在同一台 Alma 主机上换用鸿蒙手机，不必重新学习入口、操作和状态含义。** 继续在已有的 `harmony-native/` 中移植，不另起工程。优先做两件事：让弱网下的消息收发可靠；复用已拆出的会话列表，核对它与应用外壳的接线，让不同贡献者能独立改页面。两件事可以并行。

本文决定**移植什么、代码放哪、谁先做、如何验收**。[PARITY.md](../harmony-native/PARITY.md) 维护逐项状态与证据，[工程 README](../harmony-native/README.md) 维护环境、构建和签名说明。本文的“已有”指在盘点版本中找到实现或已有验证记录，不代表本次重跑过测试，也不代表整项对齐。

## 1. 范围与取舍

- **只移植已有体验。** 鸿蒙仍是 Alma 主机的原生客户端，沿用现有 REST、WebSocket 和 Relay 协议，与其他端读写同一份主机数据。不做手机独立推理、鸿蒙专属首页、新菜单、新开关或服务端改造；不套用桌面 Web UI。
- **按可达路径定范围。** 从非调试构建的入口追到操作和结果，不按文件名或 API 数量算完成度。两端共有的行为必须覆盖；单端行为要区分产品能力与系统设施，前者找鸿蒙等价入口，后者记录替代或限制。调试页、演示数据和无入口的接口不是新需求。
- **冲突处理。** 数据与事件语义以 [共享规范](../shared/lib/) 和实际主机接口为准；页面结构、默认值、文案、动效以 [iOS](../ios-native/Alma/) 为准；非 Apple 的权限、返回、文件选择等参考 [Android](../android-native/app/src/main/java/me/yetone/alma/)。例如 Lead 目标编辑默认按 iOS 失焦保存，不再叠加 Android 的保存按钮。
- **保留条件入口。** 使用模式、主机能力、工作区、当前会话和 [功能显隐](../ios-native/Alma/Settings/Features.swift) 分别判断。隐藏按钮不等于撤销权限；写回 `general.hiddenFeatures` 时保留未知项。未支持的能力不展示假操作，也不能从验收表中消失。

## 2. 已有基础与剩余范围

初稿基于 `c1492937c`。本次将原端基线对齐到 PARITY 采用的 `72061c973`，再核对鸿蒙后续合入的实现。已有配对、加密连接、读列表、发消息和流式回包记录；**无需重做工程骨架**。例如 `804d767a6` 已含问答和审批，`80cf24dd6` 已含 herdr 首页与单个会话，早期截图不能代表最新实现。

**列表合入补记**：`efedc31e3` 已合入 `01a86dbab`。`AppShell.hostPage` 已调用 `features/threads/ThreadListView.ets`，包含按日分组、三种布局、主机切换和最近删除入口。接手 02、03 时复用这组实现，优先验证切换后选中状态、排序持久化与恢复操作。此处确认了源码接线，真机表现仍需验收。

下表按用户任务划分，不是新增一级菜单。原端列中的名称可在 iOS 与 Android 源码下按文件名或符号查找；有差异的标明路径。每行列出最容易漏掉的验收点，详细用例随对应 PR 回填 PARITY。

| 编号 / 原端入口 | 鸿蒙起点 | 还要对齐或验证的用户行为 |
|---|---|---|
| **01 配对与多主机** · `PairingView`、`AppModel`、`RelayTunnel` | 已有扫码、粘贴、外链确认、持久化、切换、忘记、直连与加密隧道 | 首次启动与设置中加设备的返回路径不同；冷、热启动只确认一次。核对重复配对、主机撤销、代理路径前缀、局域网 / VPN / 远程选路、WebRTC 协商与回退。普通直连可用不代表以上都已通过。 |
| **02 首页与导航** · `RootView`、`ThreadsView`、`PhoneUse`、iOS `DuoHome` | 现有 `AppShell` 在配对后呈现列表及若干按钮 | 按 Alma、herdr 或两者及个人首页偏好恢复启动页；不可用时走原端回退。窄屏返回原列表和滚动位置，宽屏保持选中会话；折叠、旋转不多开订阅。 |
| **03 会话与项目** · `ChatHomeTop`、`ChatDays`、`ThreadGrouping`、`ProjectOrderView` | 已有项目分组、搜索、折叠、收藏、新建、重命名、归档和删除 | 对齐 Recents / Projects / GTD 切换、按日分组、标签与状态、未读、项目筛选与拖排、批量和滑动操作、后台会话、归档及最近删除恢复。复查早期截图里的收藏星裁切是否消除。 |
| **04 普通聊天** · `ThreadModel`、`SendOutbox`、`ComposerView`、`MessageRow` | 已有账本、模型选择、上下文用量、发送、流式输出、重生成、复制、反应、分支与删除 | 核对草稿/输入历史、引用与回复、编辑、停止、排队与引导、失败重试、翻页锚点、定时发送、快捷短语、提示词优化、工具与引用选择、推理档位。发送后的可靠性见 §4。 |
| **05 内容与交互卡** · `Markdown/`、`ToolGroupSummaries`、`QuestionCard`、`ApprovalCard` | 已有 Markdown、表格、工具卡、图片上传、问答和审批 | 源码展示不等于 Mermaid 图形呈现。核对公式、脚注、代码高亮/复制、长表全屏、链接与内置浏览器、引用、思考/工具折叠、翻译、聊天内 Widget、文件预览与导出、图片标注。问答与审批要覆盖另一端先处理、失败回滚。 |
| **06 个人页与 Bots** · `PersonalHomeView`、`TodayView`、`RoutinesView`、`BotsViews` | 已接入 Personal 首页、Alma 私人会话、Today、Routines 基础开关与 Bots/Rooms 目录 | 保留 Chat / Today / Routines 层级、个人运行记录与结果回跳、搜索、记忆、Bots & Rooms、会话和房间切换。当前 Harmony 完成首页、Today/记忆摘要、Routines 查看与暂停/恢复、Bot/Room 聊天入口与模板创建；Routines 增删改和运行记录、Bot/Room 管理等差异见 [PARITY §06](../harmony-native/PARITY.md#personal-page-and-bots--plan-06-2026-12-27)。 |
| **07 herdr 与 Agent** · `AgentsHomeView`、`AgentPaneView`、`AgentDockSheet` | 已有工作区/面板摘要、基础翻页与发送、停止；无 herdr 时保留已有子任务入口 | 当前 pane 聊天以 `since` 轮询，不能算实时流。补齐实时聊天与屏幕流、启动与工作区/标签管理、搜索/归档、稍后处理、静音、历史轨道、摘要、PR、交接、子代理与 Swarm、附件、终端和 Dock。保留已有 Games 入口与显隐条件，不扩充内容。 |
| **08 工作区** · `Artifacts/WorkspaceSheet`、`ScreenLiveView` | 可复用传输和文件预览基础；不等于已实现工作区 | 普通聊天标题栏进入 Files、Changes、Browser、Terminal、Screen；验证目录预览、Git 差异、实时浏览器、终端输入、远屏控制及返回原页。无显示器的主机不提供远屏。与 herdr 的文件、输出、模拟器等 Dock 共享底层能力，不合并入口。 |
| **09 看板** · iOS `Boards/BoardsView`、Android `agents/BoardsView` | 已有 herdr 上下文，不等于看板 UI | 在工作区外、开关开启、服务可用且电脑匹配时展示。空板入口在列表底部，有板显示数量；建板、改卡、拖列、附件、任务启动与回到卡片、同步 Agent、关联 Issue / Project 按原端验收。 |
| **10 Lead 与 Legion** · `LeadViews`、`LeadDetail`、`LegionViews` | 已接问答与工具审批，不能替代协作流程 | 普通聊天及 pane 内进入 Lead / Hand Off，核对目标、子线程、问题、归档和回跳。Legion 在对应电脑已有小队且条件满足时出现；从既有小队部署、查看成员、确认、暂停/恢复及答复。不新造组队向导。 |
| **11 设置** · `SettingsView`、`Features`、`DesktopUpdate` | 已有主机、Providers、模型、Skills 和审批设置 | 按原端分组和二级页组织，避免首屏铺满技能。补核使用模式、连接日志/路由、主机更新、Bots、Coding Agents、后台模型、显隐、排序折叠、外观/图标/字号/动效、翻译、语音、通知、终端、远屏与休眠。区分主机配置和本机偏好。 |
| **12 语音与附件** · `HoldToTalk`、`VoiceNote`、`VoiceOut`、`ImageViewer` | 已有系统听写、朗读和图片选择 | 分开验收听写入草稿、按住说话、语音消息录制/上传/回放、桌面 TTS 与系统回退、原有识别选项、文件/图片粘贴和分享。拒绝麦克风不影响打字；跨 Relay 的附件不能依赖手机直接访问主机本地地址。 |
| **13 系统入口** · `AlmaApp` / `AlmaActivity`、分享扩展、桌面组件、`PushNotifications` | 已接配对深链和应用存活时的本地提醒 | 补齐打开会话、新聊、预填、分享、快捷入口、组件、通知偏好和动作。区分在线本地通知与离线远程推送，后者受协议限制，见 §5。 |

## 3. UI：默认复刻，液态玻璃只用于原本悬浮的控件

先对照 [iOS Theme](../ios-native/Alma/Design/Theme.swift)、[Android Theme](../android-native/app/src/main/java/me/yetone/alma/design/Theme.kt) 与 [鸿蒙 Tokens](../harmony-native/entry/src/main/ets/design/Tokens.ets)。ArkUI 重写控件实现，不重排产品信息。保持标题、图标语义、行高、留白、弹层顺序、手势、禁用/加载/错误状态一致。用 `vp` 处理布局、`fp` 处理可缩放文字，不按截图物理像素硬编码。

| 区域 | 视觉决策 | 对照方式 |
|---|---|---|
| 配对、列表、设置、个人页 | 白/深灰画布、石墨色操作、细分隔线。个人卡片保持实底；选中态有对比度，删除保持危险色。 | 先比首屏可见行数、层级、文本截断与按钮热区，再调圆角和颜色。 |
| 聊天、Agent、工具卡 | 助手内容平铺，用户浅色气泡；输入栏、附件、审批卡与键盘互相避让。保留原端滚动跟随和用户上滑后暂停跟随的规则。 | 同一段长回复、表格和工具结果下核对换行、折叠、最后一行、返回锚点。 |
| 悬浮按钮 | 首选 [聊天回到底部](../ios-native/Alma/Chat/ChatView.swift) 与 [内置浏览器关闭/更多](../ios-native/Alma/Markdown/WebBrowserView.swift) 两处。只换圆形或胶囊背景，不增加按钮、不挪主操作、不把整页玻璃化。 | 同位置对照常态、按下、禁用、键盘弹起、浅/深色和关闭效果。点圆钮边缘必须命中本钮，不能穿透网页。 |

**Livo-Harmony 借鉴点**（参考版本 `35b9bf2`，下列路径相对该项目 `entry/src/main/ets/common/`；构建与评审不需要该私有仓库）：

- `components/PageHeader.ets` 的圆形尾按钮把底色、细边、背景模糊和按压反馈分开。鸿蒙端可在 `design/` 统一实现 `FloatingActionSurface`，只接收形状、主题、效果状态与内容；位置、动作、无障碍名称由业务页决定。浅色沿用 Alma 细线，不直接复制 Livo 的阴影、色值或动效幅度。
- `components/HomeRootOverlayControls.ets` 与 `coordinators/index-home/IndexRootChrome.ets` 展示 HDS 自适应材质；`components/FloatingRootPageLayout.ets` 展示避让区与占位。借其做法，不引入它的底部导航。先验证目标 SDK 与设备是否支持材质；现有效果开关关闭、系统要求减弱动效、模糊不可用或影响滚动时，原位回退为不透明表面。不得为每个消息行做实时模糊。
- 颜色从现有语义值取：画布 `#FFFFFF / #1A1A1E`、正文 `#1C1C21 / #EDEDF1`、主操作 `#45474E / #C6C8CE`。语言以现有中文、英文移动端资源为准；图标选有使用权的资源或语义等价的系统符号。不拷贝私有项目业务、素材和配置。

## 4. 代码怎么分，谁负责合并

维持 **ArkTS + ArkUI、Stage 模型、单 `entry` HAP**。在出现独立打包或复用需求前，按目录分工即可，不按人建独立工程、HAR 或 HSP。下表路径相对 [`harmony-native/entry/src/main/ets/`](../harmony-native/entry/src/main/ets/)；“拟”是落点建议，不表示已建目录。角色按代码责任划分，一人可兼任。

| 主责 | 代码落点 | 负责的接口与交接 |
|---|---|---|
| 集成与导航 | `entryability/`、`pages/`、`app/AppShell.ets`、`app/Dependencies.ets` | 管理主机切换、连接释放、路由与依赖注入；集中合入路由、权限清单、构建配置和测试入口。页面提交自己的入口和回调，不各自改根导航。 |
| 连接与配对 | `features/pairing/`、`core/relay/`、`core/networking/` | `DirectClient` 与 `RelayClient` 实现同一个 [HostTransport](../harmony-native/entry/src/main/ets/core/networking/HostTransport.ets)。业务只调已有 API 和事件接口；为测试提供可重放的响应。凭据继续由系统安全存储管理。 |
| 会话与个人页 | `core/threads/`、`features/threads/`、拟 `features/personal/` | 由 `ThreadListView` 管理行与分组展示，`AppShell` 只负责交接数据与回调；不再另写列表。个人页通过路由打开聊天，不复制聊天内核。 |
| 消息状态 | `core/ledger/`、`core/networking/ThreadSocket.ets`，拟 `core/threads/` 下的发送与同步逻辑 | 统一快照、增量、未确认发送与重连；向页面提供按主机和线程隔离的可渲染状态。账本变更由另一位熟悉原端的维护者复核。 |
| 聊天呈现 | `features/chat/`、`core/markdown/`、`core/speech/` | 从 `ChatView` 按消息体、输入栏、审批卡逐步拆分；消费状态、发出操作，不维护第二份历史。工具卡和语音共用同一消息身份。 |
| Agent 与工作区 | `features/agents/`、`core/herdr/`、`core/networking/HerdrClient.ets`；拟 `features/{artifacts,boards,lead,legion}/` | 普通线程、pane、看板分别用各自的状态模型。共享文件、终端、远屏显示能力；不把 pane 增量喂给普通线程账本。协作功能按入口各自提 PR。 |
| 外观、设置与系统 | `design/`、`features/settings/`、`platform/`、`entry/src/main/resources/`（工程根相对） | 统一主题、跨页控件、多语言、通知、分享、语音和系统权限。系统适配只返回结果或取消原因，不决定业务路由；单页样式留在本页。 |

### 并行开发的约束

1. **先分开写入点。** 在盘点版本中，`AppShell` 同时承载列表、设置回调与连接，`ChatView` 同时承载收发和渲染。先做不改变行为的小型提取，再分别改功能。固定一位集成人处理上述公共文件、`module.json5`、`List.test.ets` 和 PARITY 的冲突；不要把整页重写与目录迁移混在一起。
2. **明确共享面。** 新领域沿用 `HerdrClient` 的做法，按领域扩展小接口，避免所有人往 `AlmaApi.ets` 和根页面追加分支。`design/` 不导入业务页面，`core/` 的解析与账本不依赖 ArkUI；两个页面通过导航或共享状态协作，不互相读取私有状态。
3. **保持仓库隔离。** 鸿蒙实现、测试、脚本、资源只进 `harmony-native/`。`shared/` 是行为参考，不能假定其 TypeScript 可直接编进 ArkTS；不借用 Android 构建目录。确需改变跨端协议时先单独评审，本移植不夹带。按 [CONTRIBUTING.md](../CONTRIBUTING.md) 一次 PR 一个用户可观察行为，沿用 `feat(harmony): …` / `fix(harmony): …`，任务跟踪用 `bd`。
4. **防止后续漂移。** 每个 PR 标注对应原端版本、文件/符号、显示条件和验证证据。合入前比较基线后同一入口的 iOS/Android 变更；有行为变化先更新对应 PARITY 行，再调整本端。一次性重构、生成物、签名材料和个人路径不混入功能提交。

### 消息与连接的硬性规则

- [线程账本](../shared/lib/threadStateLedger.ts) 是唯一合并规则。请求**发出前**记录 `requestedAt` 和序号，回包核对主机、线程与导航代次。缓存只补元数据；普通历史须由本次进入后的请求确认。实时写入记 `markLiveWrite`，删除/回滚记 `addTombstone`。除有删除证据或请求晚于最后一次实时写入外，快照只合并不删行。
- 活跃路径由合并后的消息推导。编辑或重试不能先截断路径、稍后才插入替代行。乐观行和回显共用 `sendKey`（优先 `metadata.optimisticId`，否则消息 ID）；动画、展开状态和滚动锚点跟随该键。只因本机发送或实时到达触发入场，不因重绘触发。
- **写入 Socket 不等于送达。** 对照 `SendOutbox` / `SendSettle`：先保存可恢复的待确认内容，按回显或可信快照结算；重查后仍需重发时沿用原发送身份。断线重启后呈现未发送状态，不承诺恢复原端未持久化的附件。按主机和线程隔离草稿、待发与缓存。
- 重连后补拉历史、待答问题与审批；增量缺口按原端序号规则补齐，不能重复追加文本。`reason: reset` 不是完成事件，不触发通知或朗读。切主机先释放旧订阅并丢弃迟到的回包，验证进程共享账本不会串线。

相关复盘：[旧快照吞消息](../postmortem/011-thread-state-snapshot-clobber.md) · [重置事件语义](../postmortem/012-ambiguous-broadcast-semantics.md) · [发送可靠性](../postmortem/269-mobile-relay-send-reliability.md) · [重复气泡](../postmortem/364-sent-bubble-floats-in-twice.md) · [流式中断](../postmortem/399-android-streamed-reply-stops-halfway.md)。

## 5. 鸿蒙系统差异与阻塞项

| 原端能力 | 移植决策 | 验收边界 |
|---|---|---|
| 扫码、外链、分享、快捷入口 | 保留 Scan Kit 和 `onCreate` / `onNewWant` 双路径。通过 Want 对接原有 `connect`、`thread`、`compose`、`widget` 语义；分享以系统选择器和受授权文件为准。 | 配对需确认；分享及 `compose` 只入草稿，不自动发送。iOS 专有的显式发送快捷指令不能套用到普通分享。取消、拒权或失效链接不能破坏当前会话。 |
| 桌面组件、锁屏与实时状态 | 用鸿蒙服务卡片或系统支持的状态呈现映射新聊、个人页、语音、Agent 等既有入口；分别验证平台可用性。 | 不照搬 App Intents、Android 前台服务、厂商特效或 APK 自更新，不以后台常驻替代系统投递。手机应用分发与主机更新是两件事。 |
| 通知、回复与审批 | 先验收 [现有本地通知](../harmony-native/entry/src/main/ets/platform/Notifications.ets)：按原端偏好、可见会话和事件去重；跳转时确认目标主机。 | **离线远程推送受阻。** [Node 注册逻辑](../electron/mobile-push.ts) 与 [Go 注册逻辑](../server-go/internal/mobilepush/mobilepush.go) 均只接受 `ios` / `android`，现有通道为 APNs / FCM。不能冒用平台值，也不能把在线通知算成进程退出后的推送。保留缺口，不在本项目改后端。 |
| 实时媒体、终端、语音 | 先用原端相同会话验证设备编解码、音频焦点、输入法、长连接与 RTC 能力，再接对应页面。 | 能显示静态预览不等于可交互；不能即时收发时不得标记实时能力完成。仅采用已有回退路径，缺少等价能力时记录设备、系统版本、限制及影响。 |

## 6. 合入次序与验收

| 阶段 | 依赖与建议切分 | 离开阶段的条件 |
|---|---|---|
| **A 基线复核** | 复用现有工程与 [首批截图](../harmony-native/docs/snapshots/)，补同主机、同数据的 iOS / Android 对照；先核对 herdr 和审批合入后的实际入口。 | 干净环境能建包；配对 → 读列表 → 发消息 → 收完整回复 → 断线重连可重复。截图标明设备、主题、语言和提交号，脱敏后再提交。 |
| **B 并行拆分** | A 后并行：① 集成与列表负责人核对 `hostPage` 到 `ThreadListView` 的迁移；② 消息组补发送与回显测试；③ 设计组统一主题和悬浮按钮样例；④ Agent 组验证实时流。 | 提取前后列表操作等价；弱网不丢不重；两处按钮无穿透；能区分 Agent 全量、增量和缺口恢复。各自独立合入。 |
| **C 按入口补齐** | 列表拆出后做 02、03、06；状态稳定后做 04、05、12；Agent 接口稳定后做 07–10；11、13 可按能力并行。01 的选路、切主机与故障用例贯穿各阶段。 | 每条路径都能从真实入口进入、操作、回退，应同步的修改在主机及另一端可见，本机偏好不串端；隐藏条件和拒权分支同样有证据。只有 API、占位页或轮询替代实时流时标部分完成。 |
| **D 交叉回归** | 集成与各功能负责人交叉验证下表，核对基线后原端变化，更新 PARITY。 | 每行有结论和证据。阻塞项单列原因、影响和解除条件；只要仍有未解差异，不能宣称三端完全一致。 |

### 必测场景

| 场景 | 操作与可观察结果 |
|---|---|
| 弱网、杀进程、切主机 | 发送后、回显前断网，再恢复或重启。消息只出现一次，未送达可找回。生成中从主机 A 切 B，A 的迟到事件不出现在 B；切回后历史与主机一致。 |
| 快照、流式与编辑 | 刻意让旧快照晚于新消息返回，重复/跳过一段增量，编辑后切换线程再返回。前一轮不消失、删除不复活、文本不重不缺、锚点稳定；重置不误报完成。 |
| 跨端审批 | 手机打开问题或审批，电脑先处理；手机卡片撤下，重复点击不产生第二次操作。断网提交失败恢复可操作状态，切主机不沿用旧授权。 |
| 列表与视觉 | 同一数据集对照空列表、多项目、长标题、二级设置、长回复和键盘。覆盖浅/深色、中/英、大字号和窄屏/宽屏。无裁切、错色、手势冲突或点击穿透；见 [UI 回归复盘](../postmortem/544-ios-ui-regressions.md)。 |
| 性能与系统 | 同机同数据比较改动前后打开长会话、连续流式输出、滚动大图和切换 pane 的卡顿与内存。确认增量只更新相关行、退出页面释放订阅与媒体。真机覆盖扫码、麦克风、通知拒权、分享取消和后台恢复。 |

### 每个代码 PR 的最小证据

在 [README](../harmony-native/README.md) 指定的 DevEco 环境下，从仓库根目录运行相关命令。以下是**后续代码提交的检查方法**，不是本次文档修订的测试结果：

```sh
cd harmony-native
ohpm install
hvigorw assembleHap --mode module -p product=default
hvigorw test --mode module -p module=entry@default -p product=default
grep OHOS_REPORT_RESULT entry/.test/default/intermediates/test/coverage_data/coverage.log
```

- 纯逻辑用例放 `entry/src/test/<领域>/` 并登记到 [List.test.ets](../harmony-native/entry/src/test/List.test.ets)。核对实际执行数大于零、预期用例确实运行、失败和错误为零；不能只看 `BUILD SUCCESSFUL`。预览器因缺少原生模块跳过的密码库断言要用真机互操作记录补证。CI 入口是 [harmony-chat-fences](../.github/workflows/tests.yml)，执行器需具备 DevEco 工具链。
- 涉及账本时，从**仓库根目录**运行 `pnpm exec vitest run shared/lib/threadStateLedger.test.ts`；配合 `ThreadLedgerTest.ets`、iOS `RowKeysTests` 和 Android `RowKeysTest` / `SendSettleTest` 对照相同输入与输出。网络改动补直连和加密 Relay 两条记录。
- UI 改动附同状态原端与鸿蒙对照图，手势或流式问题附短录屏。PR 描述写明：**编号 / 原端入口与版本 / 改动路径 / 验证步骤与结果 / 已知差异**。在仓库根运行 `node harmony-native/scripts/signing-config.mjs guard` 检查待提交配置，不上传签名材料、真实配对链接、业务聊天或本机路径。
