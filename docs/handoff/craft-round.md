# 任务：精致度打磨（craft-round）

用户：「还有哪里可以设计得更精美、更精致、更优美的？你多想想吧。」下面是 Claude 的设计决定。Codex 实现，Claude 截图验收。规格依据 `docs/design/principles.md` 和 `docs/design/visual-language.md`，本任务的新规则写回 `visual-language.md`。

排在 `followers-home-and-sidebar` 之后做，不要与它同时改同一批文件。

## 已由 Claude 完成（2026-11-19，不要重做）

- A5 相对日期（列表；`macos/UI/RelativeDateText.swift`）。其余位置（接着做、批注）待做。
- B2 拖到日历：目标格「排到 … 」提示 + 触控板轻触。拖拽预览卡片待做。
- B5 「已保存」淡入。
- D1 日历条目小条、D2 过去日子减淡与周末底色。
- D3 周视图：排期页标题旁「月 / 周」切换（记在 `CutLoom.schedule.calendarMode`）；周日起始，默认 08–22 点，有更早或更晚的条目时自动撑开；条目按时刻摆放，同一小时并排；今天有红色「现在」线；拖到某格按该小时排期（保留原分钟）。
- E 菜单栏粉丝（`macos/UI/FollowerStatusItemController.swift`，「积微」菜单可关闭）。不用定时器，靠 app 激活/失活和 `reloadAll` 通知刷新。
- C1 打字机滚动、C2 专注淡化、C3 时长目标（`StudioWorkspaceView+Timing.swift` / `+Editor.swift`）。打字机滚动开关在「显示 › 专注时打字机滚动」，键 `CutLoom.editor.typewriterScrolling`；时长目标键 `CutLoom.durationTarget.<条目ID>`，选项 30 秒 / 60 秒 / 90 秒 / 2 分钟 / 3 分钟（没做自定义输入）。
- 第二轮（见 `craft-round-2.md`）：A3 菜单图标（`MenuSymbols.swift`）、A4 设置窗口（`SettingsWindowController.swift`，⌘,）、A5 「接着做」相对时间、B1 阶段回弹、B2 拖拽预览卡片（`ContentDragPreview.swift`）、B3 空格预览（`ContentQuickLook.swift`）、B4 轻扫删除 / 下一步、G2 封面墙悬停、菜单栏 popover「刷新」、F 文案空格与分隔符（只改界面字符串，剩余警告多为自测夹具和插值误报）。
- 试过又撤回：A1 工具栏跟随列表分栏（窗口标题会被挤进列表栏）、A2 系统 inspector 分栏（快照里检查器空白、工具栏按钮重叠）。需要单独排查后再做。
- 自测：`macos/App/CutLoomSelfTests+Craft.swift`、`+CraftUI.swift`（相对日期、日历条目预算、周视图、菜单栏开关、专注淡化、时长目标格式）。
- G1 审片空状态已有，不用改。G3 关于窗口文案已更新（居中、两行）。
- 另：账号页走势图改为平台色、去掉逐点圆圈；账号列表行收紧；本周节奏今天改底色。

## A 原生质感

1. **工具栏跟着分栏对齐**：用 `NSTrackingSeparatorToolbarItem` 让工具栏分成「侧栏 / 列表 / 详情」三段，搜索框和「+」落在列表栏正上方，详情的操作落在详情栏上方。拖动分栏时工具栏分段跟着动。
2. **检查器改为系统检查器分栏**：`NSSplitViewItem(inspectorWithViewController:)`，⌥⌘I 开关，宽度记住。
3. **菜单带图标**：主菜单和右键菜单的常用项加 SF Symbol（macOS 26 的菜单样式），分组用分隔线，快捷键齐全。
4. **设置窗口（⌘,）重做**：系统设置风格的工具栏标签页：「通用、外观、账号与连接、高级」。外观里放：涨跌颜色、时间刻度、侧栏图标大小跟随系统。每页一列表单，标签右对齐、控件左对齐（Mac 表单惯例）。
5. **相对日期**：列表、接着做、批注里的日期用「今天 14:20」「昨天」「3 天前」「11月10日」（超过 7 天才写日期）；tooltip 给完整时间。

## B 微交互（全部遵守减少动态效果）

1. **阶段完成**：某条内容进入下一阶段时，阶段条上新点亮的节点做一次 180 ms 的放大回弹（1.0→1.25→1.0），只在发生的那一刻，不在加载时播放。
2. **拖到日历排期**：从列表拖条目到日历时，拖拽预览是带封面（或标题）的小卡片 + 阴影；悬停到某天时格子高亮并显示「排到 11月21日 08:00」；放下时用 `NSHapticFeedbackManager` 给一次触控板轻触反馈（`.alignment`）。
3. **空格预览**：列表选中条目按空格，弹出系统 Quick Look 风格的浮层（`NSPopover` 或 QLPreviewPanel）：封面、标题、阶段、脚本前 200 字；再按空格或 Esc 关闭。
4. **触控板轻扫**：列表行支持两指左扫出现「删除」（可撤销）、右扫出现「推进到下一步」（打开下一步对应的页面）。用 `NSTableView` 的 `rowActionsForRow`（需要列表是 `NSTableView`；如果现在不是，评估成本后在报告说明）。
5. **保存状态**：「已保存」出现时 180 ms 淡入，3 秒后降为 tertiary 颜色（不消失）。

## C 编辑器

1. **打字机滚动**（「显示」菜单开关，专注写作时默认开）：当前行保持在可视区约 40% 高度。
2. **专注写作淡化**：专注写作时，非当前段落降到 secondaryLabel 颜色，当前段落 label 颜色（iA Writer 式）。
3. **时长目标**：底栏可设目标时长（30 秒 / 60 秒 / 90 秒 / 自定义，按条目记在 UserDefaults 以条目 ID 为键，不进 state.json），显示一个 12 pt 的进度环 +「0:42 / 1:00」；超出时进度环变橙色。

## D 排期日历

1. 日历格子里显示已排条目的小条：左侧 2 pt 平台色竖条 + 标题（11 pt，单行截断）；一天多条时最多 2 条 +「+1」。
2. 过去的日子文字降为 tertiary；周末格子底色更淡一级；今天的数字用强调色圆点（已有）。
3. 提供「月 / 周」切换（分段控件）；周视图按小时显示排期时间。

## E 菜单栏小组件（每天第一眼看粉丝，不用打开软件）

- `NSStatusItem`：图标 + 今天的全平台增减，如「↑412」（没有今天的数据时只显示图标）。设置里可关闭，默认开。
- 点开是一个 popover（宽 320 pt）：全平台总数、每个平台一行（平台名、粉丝、今天增减、30 天迷你折线，复用 `FollowerTrendView` 的迷你模式），底部「打开 CutLoom」「刷新」。
- 数据来自 `FollowerTrends`，不额外联网；刷新按钮走现有的刷新流程和预算限制。

## F 文字排版

1. 界面文案里中文与英文 / 数字之间加空格（「共 8 条」「B 站」→ 保持品牌写法「B站」不改，其余统一）。写一个只用于界面字符串的检查（自测里扫描 `macos/UI/**` 的字面量，列出不一致的地方，修掉明显的）。
2. 分隔符统一用「 · 」（前后各一个空格）。
3. 正文中文行高统一 1.6；列表和说明 1.4。
4. 所有数字列都用等宽数字。

## G 小处

1. 审片播放器没有加载视频时，不画纯黑块：用 `quaternarySystemFill` 底 + `film` 图标 +「拖入成片或点关联成片」；视频加载后才是黑底。
2. 封面墙：16:9 海报网格，悬停时海报放大 1.02 + 系统阴影（120 ms），按空格预览。
3. 关于窗口：App 图标、版本、一行说明、工作区 revision（之前移到这里的），排版居中。

## 可改 / 禁止碰

可改：`macos/UI/**`、`macos/App/MainSplitViewController.swift`、`macos/App/CutLoomApp.swift`（菜单、设置、关于、状态栏、快照）、`macos/App/*SelfTests*.swift`、`macos/Services/NativeVerification.swift`（UI 断言、快照）、`docs/design/visual-language.md`、本文件「Codex 报告」。只读查询可在 `macos/Core/` 新增文件。
禁止碰：已有 `macos/Core/**` 的写路径、其余 `macos/Services/**`、`sidecar/**`、`core/**`、`bin/**`、`macos/schema/**`。不提交，不回退已有改动。性能不回退（工作区切换 < 50 ms，输入不卡）。

## 自测

为每一项加能自动验证的断言（例如：工具栏有 tracking separator；检查器是 inspector 分栏；相对日期格式；减少动态效果时动画时长为 0；状态栏项存在且可关闭；日历格子的条目数）。手势、触感、Quick Look 写清楚哪些只能人工验证。

## 快照

沿用 creator-pipeline 的多阶段 fixture 和 followers 的粉丝 fixture，浅色、深色各一套；另截设置窗口每个标签页、菜单栏 popover、关于窗口、日历周视图。报告写绝对路径。

## Codex 报告

