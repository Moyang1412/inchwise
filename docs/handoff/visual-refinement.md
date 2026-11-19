# 任务：视觉精修（visual-refinement）

用户反馈：「整个界面和交互做的都不够优美」。依据：`docs/design/visual-language.md`（先完整读完，这是本任务的规格）和 `docs/design/principles.md`。由 Codex 实现，Claude 截图验收并做最后的细节修整。

这是一次视觉层的重做，不改功能和数据。`ux-interaction-overhaul` 做好的行为（异步按钮反馈、快捷键、撤销、窗口恢复、主按钮唯一）全部保留。

## 顺序

**阶段 A：基础（先做，做完构建 + test-native 通过再往下）**
1. `ThemeTokens`：按视觉语言第 2、3、10 节换成系统语义色、字号表、间距和三档圆角。旧 token 名可以保留但指向新值，避免大面积改调用处；`brandBlue` 等只留给图标和关于窗口。
2. `PanelUI` 组件：`makeCard` → 无描边分组块；`makeActionButton` → 系统 push 按钮（主 / 次）；新增 `makeInlineButton`（无边框强调色文字）、`StatusDotLabel`（圆点 + 文字）、`makeMoreMenuButton`（`…` 下拉）。`PillBadgeView` 改为第 5 节的弱胶囊，只用于警告 / 错误 / 待确认。删掉 `QuietButton` 的自绘底。
3. 窗口外壳（第 1 节）：`.fullSizeContentView`、侧栏系统材质延伸到红绿灯下、去掉侧栏 Logo 块、侧栏行样式；工具栏放搜索、「+」新建选题、当前页操作、检查器开关；`window.title` / `subtitle` 跟随当前条目和页面。
4. `--dump-snapshots` 改为截整个窗口（含工具栏和标题栏区域，例如对 `window.contentView?.superview` 做 `cacheDisplay`），否则看不到外壳效果。

**阶段 B：逐页**
5. 内容列表（第 7 节）：邮件式两行行样式，无卡片、无占位缩略图、系统选中样式；列表顶部只留筛选菜单和计数。
6. 创作台（第 8 节）：正文居中 680 pt、提要两行可折叠、底部状态栏（字数 / 时长 / 语速 / 保存状态）、分段控件切子页、A-/A+ 移到「显示」菜单（⌘+ / ⌘- / ⌘0）。
7. 今天、复盘、账号（第 9 节）：最大宽 960 pt 居中、大标题 + 日期、三列数字统计、平铺行 + 悬停操作。
8. 审片、排期：去嵌套容器，按钮按第 6 节分级；日历格子无描边，用 `quaternarySystemFill` 区分，今天用强调色数字圆点。
9. 检查器、弹窗、集成工具窗口：同样的按钮、徽标、字号规则。

## 可改

`macos/UI/**`、`macos/App/MainSplitViewController.swift`、`macos/App/CutLoomApp.swift`（窗口、菜单、快照截图）、`macos/App/*SelfTests*.swift`（更新被视觉改动影响的断言，不删行为断言）、`macos/Services/NativeVerification.swift`（UI 断言和快照）、`docs/design/visual-language.md`（发现规格有矛盾或在 AppKit 里做不到时，改规格并在报告说明）、本文件「Codex 报告」。

## 禁止碰

`macos/Core/**`、其余 `macos/Services/**`、`sidecar/**`、`core/**`、`bin/**`、`macos/schema/**`。不提交，不回退已有改动。不用 `layer.backgroundColor = ….cgColor`（用 `ThemedLayerView` 的动态颜色）。性能不回退：每个工作区切换 < 50 ms（`bash test/quality/run-baseline.sh` 5000 档）。

## 新增自测断言

- 每个工作区（3 条内容 fixture）：可见的有描边容器嵌套层数 0；填色胶囊 ≤ 1 组；粗体（weight ≥ semibold）文字 ≤ 3 处（不计选中行）；强调色主按钮 ≤ 1。
- 列表行无占位缩略图（没封面时缩略图视图隐藏）。
- 侧栏不含 Logo / 副标题文本。
- 交互控件颜色取自 `controlAccentColor`（代码层检查：`UI/` 里除图标和关于窗口外不再引用 `brandBlue`）。
- 原有 `--verify-ui` 保持 `ok: true, issueCount: 0`。

## 验收命令

```bash
bash macos/build-app.sh
bash macos/test-native.sh
(cd sidecar && npm test)
bash test/quality/run-baseline.sh
APP=dist-next/CutLoom.app/Contents/MacOS/CutLoom; R=$(mktemp -d); for t in 春季穿搭三个误区 一分钟讲清复利 城市骑行路线; do $APP --create-item --root "$R/root" --title "$t"; done; $APP --dump-snapshots "$R/snap" --root "$R/root"; ls "$R/snap"
```

报告里给出：阶段 A 结束时的一套快照目录、最终的快照目录（深色、浅色、窄窗，空工作区和 3 条内容各一套），每一项做了什么，以及规格里哪些改了、为什么。

## Codex 报告

阶段 A 通过构建和原生套件后，进入阶段 B。构建使用独立输出目录，快照使用新建的测试工作区。

| 项 | 实现 |
| --- | --- |
| A1 | 统一系统背景色、强调色、文字层级、间距与圆角。 |
| A2 | 分组块去描边，按钮改用原生样式，加入行内操作、状态圆点和更多菜单，填色徽标用于需要注意的状态。 |
| A3 | 全尺寸窗口、原生侧栏和工具栏。搜索与新建在左侧，提词器、更多操作和检查器在右侧。标题和副标题随工作区切换。 |
| A4 | 快照截取完整窗口，包括标题栏、工具栏和检查器。 |
| B5 | 内容列表改为 52 pt 两行，使用系统选中态。列表顶部保留筛选和计数，只有实际封面进入缩略图位。批量补封面和封面墙移至菜单。 |
| B6 | 正文列居中，最大 680 pt。提要可折叠并记住状态，底栏汇总字数、时长、语速和保存结果。分段控件切换子页，字号快捷键在「显示」菜单。 |
| B7 | 今天、复盘和账号采用 960 pt 居中列、日期和三列统计，条目操作随悬停或键盘焦点出现。 |
| B8 | 审片和排期改为平铺，日历格去描边，今天用强调色数字圆点。排期合并记录行的布局并减少重复查找。 |
| B9 | 检查器、命令面板、导入确认和集成工具统一字重、状态与按钮样式。 |

规格已同步记录三处实现细节。工具栏项由 AppKit 排布，等宽统计数字单独计量。macOS 27 用系统内缩表格样式和通用分栏，修复了阶段 A 快照里的侧栏黑底和检查器透明。

| 快照 | 绝对路径 |
| --- | --- |
| 阶段 A | `/Users/milo/Documents/Codex/CutLoom-visual-refinement.pZaxn7/stage-a/snapshots` |
| 最终 | `/Users/milo/Documents/Codex/CutLoom-visual-refinement.pZaxn7/final/snapshots` |

- 最终主窗口快照 64 张，覆盖 0 条和 3 条内容、浅色、深色、1060 pt 窄窗和增强对比度。另有 20 张集成工具快照及 3 张粉色强调色快照。已核对窗口尺寸、检查器和强调色变化。
- `bash macos/build-app.sh`、`bash macos/test-native.sh`、`(cd sidecar && npm test)`（9/9）、`bash test/quality/run-baseline.sh` 和快照命令均通过。两组 `--verify-ui` 各 44 项，均为 `ok: true, issueCount: 0`。三条内容下，有描边容器嵌套 0 层，粗体文案每屏最多 3 处，强调色主按钮最多 1 个。列表无占位缩略图，侧栏无品牌块，`UI/` 无 `ThemeTokens.brandBlue` 引用。
- 5,000 条数据下，切换含布局最慢为复盘详情 43.70 ms，排期为 36.90 ms，各工作区均低于 50 ms。基准结果在 `/Users/milo/Documents/Codex/CutLoom-visual-refinement.pZaxn7/final/quality-baseline.json`。
- HEAD 与开工时一致（`b0af369`），允许范围外的 211 个文件通过逐文件校验。

