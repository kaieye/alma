# Alma 鸿蒙原生移动端移植与协作规划

> 提案 · 2026-12-26 · 功能基线 `c1492937c`。阶段一（工程骨架）已落地于 `harmony-native/`，其余功能未实现，进度见 [harmony-native/PARITY.md](../harmony-native/PARITY.md)。

**目标：让同一台 Alma 主机上的用户，换到鸿蒙手机后能沿用原来的操作习惯。** 不开发鸿蒙独占功能，不改桌面端、服务端、协议或现有两端的产品行为。以 [iOS](../ios-native/Alma/) 为交互与视觉基准，用 [Android](../android-native/app/src/main/java/me/yetone/alma/) 核对非 Apple 平台的落地方式。两端不一致时，先追溯实际可达入口、开关和系统限制，不把单端能力默认为不做。

## 工程落点

建议在根目录新增与 `ios-native/`、`android-native/` 平级的 `harmony-native/`，以 ArkTS、ArkUI、Stage 模型实现独立客户端。首批代码集中在一个 `entry` 模块，按功能分目录；不借用 Android 的构建、签名、资源目录，不将鸿蒙实现写入 `shared/`。骨架已建成，行为基线与验收清单见 [harmony-native/PARITY.md](../harmony-native/PARITY.md)。

- `app/` 组装生命周期、当前主机、导航和依赖；`features/` 按配对、会话列表、聊天、Agent、设置等用户任务划分。
- `core/` 管理网络、Relay、消息账本与同步；`platform/` 适配系统能力；`design/` 只放视觉规则与跨页面复用控件。页面不直接持有长连接或修改历史快照。
- `shared/` 的协议和测试是行为依据，不假设 TypeScript、Swift 或 Kotlin 源文件能被 ArkTS 直接复用。遵循 [贡献指南](../CONTRIBUTING.md) 和 [线程状态规则](../CLAUDE.md)。

## UI 原则

默认复刻现有两端的页面层级、信息密度、控件位置、手势、文案和状态。Livo-Harmony 只作为鸿蒙悬浮按键的材质、安全区与降级参考；不移入其导航、品牌、业务代码或私有配置。玻璃效果不改变操作入口和点击区域，效果不可用时退回同位置的普通表面。

## 交付顺序与验收

先冻结可达功能和截图基线，再打通配对、读取会话、发送、流式回包和重连；之后并行移植会话操作、消息呈现、Agent 与设置，最后联测平台能力和弱网表现。每个 PR 只交付一个可复核的行为，附对应原端入口、自动化用例和鸿蒙真机证据。阶段性跑通不等于全部移植完成。
