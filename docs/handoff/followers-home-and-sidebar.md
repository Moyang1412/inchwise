# 任务：粉丝看板放到首屏 + 侧栏重做（followers-home-and-sidebar）

用户反馈（2026-11-19）：
- 「最左边的审片台排期什么的，感觉那边非常拥挤，图标也没有好好设计一下。」
- 「每天打开这个软件，第一件事就能看到哪个平台有多少粉丝、涨了多少粉丝。最好能画出类似 K 线的那种线条方式呈现出来。每个不同的平台，然后多少粉丝都能展现出来。」

Claude 的设计决定如下（已给用户看过草图）。Codex 实现，Claude 截图验收。规格依据 `docs/design/visual-language.md`，本任务新增的组件规则写回该文件。

## S1 侧栏

- **分组**：今天（单独一项）→ 小标题「制作」：创作台、审片、排期 → 小标题「数据」：复盘、账号。小标题 11 pt tertiaryLabel、不加粗，上方 14 pt 空隙。
- **图标**：系统设置风格的彩色圆角方块。22×22 pt、圆角 6 pt，白色 SF Symbol 13 pt medium 居中。颜色与阶段色一致，让「侧栏 = 阶段」在视觉上成立：
  - 今天 `sun.max.fill`，systemRed
  - 创作台 `pencil.line`，systemIndigo（= 写稿）
  - 审片 `film`，systemOrange（= 审片）
  - 排期 `calendar`，systemBlue（= 排期）
  - 复盘 `chart.line.uptrend.xyaxis`，systemGreen
  - 账号 `person.2.fill`，systemGray
- **行**：高 30 pt，图标到文字 9 pt，文字 13 pt regular；选中用系统源列表选中态。行间 2 pt。
- **计数**：右侧 11 pt tertiary 数字（沿用 F5 的数据），选中行里用 secondary。
- 侧栏默认宽度 200 pt（可拖动，最小 180）。
- 图标是方块底 + 白色图形，所以不再跟随强调色；选中态由行背景表达。

## S2 今天页首屏：粉丝看板

放在今天页大标题下面、「本周节奏」上面。

**顶部一行**：「全平台粉丝」12 pt secondary + 总数 28 pt semibold 等宽（≥ 1 万显示「12.86 万」，tooltip 给精确值）+ 「今天 +412」「近 30 天 +6,930」。右侧区间切换「7 天 · 30 天 · 90 天」（无边框分段，默认 30 天，记住选择）。

**平台卡片**：每个有启用账号的平台一张，网格两列（窗口宽度 ≥ 1280 pt 时四列），卡片用分组块样式（无描边、`quaternarySystemFill`、圆角 10）。卡片内容：
1. 平台圆点 + 平台名（13 pt medium）+ 右侧「2 个账号」（11 pt tertiary）。
2. 该平台粉丝合计（20 pt semibold 等宽）+ 区间内增减（12 pt，涨跌色）。
3. **走势图（新组件 `FollowerTrendView`，自绘 NSView）**：
   - 上半部：粉丝合计的折线，2 pt、圆角连接，颜色 labelColor 85%；线下 8% 的淡面积。没有快照的日子**断开**，不插值、不估算。
   - 下半部：每日增减的柱子（像 K 线下面的成交量柱），宽 5 pt、圆角 1，**涨红跌绿**（与国内 K 线习惯一致；设置里提供「涨绿跌红」切换，存 UserDefaults）。
   - 悬停：竖线十字准星 + 小浮层「11月14日 · 52,310 · +128」，键盘焦点在卡片上时 ←→ 移动准星。
   - 首尾值不画坐标轴，只在悬停时显示数值。
   - 高 54 pt（折线）+ 18 pt（柱）。
4. 账号明细：每个账号一行「墨点实验室 ······ 31,200  +188」，数字右对齐等宽。
5. 点击卡片 = 跳到复盘页并定位到该平台（复盘页已有的平台分组）。

**没有数据时**：卡片仍在，但走势区显示一条 tertiary 虚线和「还没有数据 · 录入或连接账号」（inline 按钮，打开现有的账号管理）。所有平台都没数据时，整个看板折叠成一行：「还没有粉丝数据 · 连接账号后，每天打开就能看到各平台涨了多少」+ 按钮。

**数据来源**：`store.accountSnapshots`（status == active，按 accountId、date）。平台合计 = 当天各账号快照之和；某账号当天缺数据时，那天的平台合计只在所有账号都有数据时画点（否则断开），并在 tooltip 里说明「莫扬 当天无数据」。计算放在 Core 的只读查询里（新增 `macos/Core/FollowerTrends.swift`：`func followerTrend(platform:days:endingOn:) -> FollowerTrend`，含 points、dailyDeltas、perAccount），store revision 不变时缓存；5000 条快照计算 < 10 ms。

## S3 今天页顺序

大标题 → 粉丝看板 → 本周节奏 → 接着做。删除今天页底部原来的「账号数据」一行（被 S2 取代）。

## S4 复盘页联动

复盘页的平台分组里，每个已连接账号也用同一个 `FollowerTrendView`（单账号版本，高度可小一些），保证两处视觉一致。

## 可改 / 禁止碰

可改：`macos/Core/FollowerTrends.swift`（新增，只读）、`macos/UI/**`、`macos/App/MainSplitViewController.swift`、`macos/App/CutLoomApp.swift`（菜单、设置项、快照）、`macos/App/*SelfTests*.swift`、`macos/Services/NativeVerification.swift`（UI 断言、快照）、`docs/design/visual-language.md`、本文件「Codex 报告」。
禁止碰：其余 `macos/Core/**`、其余 `macos/Services/**`、`sidecar/**`、`core/**`、`bin/**`、`macos/schema/**`。不提交，不回退已有改动。测试不调用真实 TikHub / 付费 API。性能不回退（工作区切换 < 50 ms）。

## 自测

- `FollowerTrends`：缺天断开、平台合计规则、区间切换、涨跌计算；5000 快照 < 10 ms。
- 今天页：粉丝看板在本周节奏之上；无数据时折叠为一行；平台卡片数 = 有启用账号的平台数。
- 侧栏：两个小标题、六个彩色图标方块、行高 30 pt。
- `--verify-ui` 保持 `ok: true, issueCount: 0`。

## 快照

做一套带粉丝数据的 fixture：4 个平台、2 个品牌共 6 个启用账号、90 天快照（其中某个账号缺 2 天、某平台有下跌的日子），浅色、深色各一套；再加一套没有任何快照的。报告写绝对路径。

## Codex 报告

- S1–S4 已实现。每天首次启动进入「今天」，同日重开恢复上次工作区。看板支持 7、30、90 天，点击平台卡片定位复盘分组。复盘账号图展示 30 天，保留原来的一周对照。
- Core 查询与自测通过构建和 `test-native` 后才开始 UI。最终 `build-app.sh`、`test-native.sh`、侧车 `npm test`（9/9）通过。两套 fixture 的 `--verify-ui` 各检查 44 个场景，均为 `ok: true, issueCount: 0`。测试使用本地 fixture 和 mock HTTP。草稿自测由固定等待改为检查指定草稿落盘后重跑通过。
- 5,000 条快照冷查询 2.16 ms，缓存命中低于 0.01 ms。带数据 fixture 每个工作区测 15 次，今天和复盘切换包含布局的最大值分别为 5.16 和 34.84 ms。账号页同步重建历史快照行，切换中位数 212.01 ms、最大值 252.61 ms，仍超 50 ms，本轮跳过其列表重构。[性能记录](/tmp/cutloom-quality.followers-epoHOn/final-measurements.AlNuJb/summary.json)
- 最终构建为 arm64。验收期间 `IntegrationTools.swift` 有并行改动，Intel 编译中止，脚本按原逻辑使用 arm64 产物。并行工作区改动已保留。[验收构建](/private/tmp/cutloom-followers-home.bXMofD/final-build/CutLoom.app)

带数据 fixture 有 4 个平台、2 个品牌、6 个启用账号，覆盖 90 天共 538 条快照。莫扬的 B 站账号缺 10 月 26 日和 11 月 7 日，抖音 11 月 12 日净减 185。无数据 fixture 使用相同账号，快照为 0。

| 快照 | 浅色 | 深色 |
| --- | --- | --- |
| 带粉丝数据 · 今天 | [浅色](/private/tmp/cutloom-followers-home.bXMofD/snapshots/with-data/01-inbox.png) | [深色](/private/tmp/cutloom-followers-home.bXMofD/snapshots/with-data/dark/01-inbox.png) |
| 无粉丝数据 · 今天 | [浅色](/private/tmp/cutloom-followers-home.bXMofD/snapshots/no-data/01-inbox.png) | [深色](/private/tmp/cutloom-followers-home.bXMofD/snapshots/no-data/dark/01-inbox.png) |
| 带粉丝数据 · 复盘 | [浅色](/private/tmp/cutloom-followers-home.bXMofD/snapshots/with-data/05-insights.png) | [深色](/private/tmp/cutloom-followers-home.bXMofD/snapshots/with-data/dark/05-insights.png) |

