# 任务：截图验收后的细节修整（polish-round-1）

来自 Claude 对 creator-pipeline 快照的验收。规格依据 `docs/design/visual-language.md`。Codex 实现，Claude 截图复核。

## 修整项

1. **审片页顶部按钮**：现在是两行（运行自检 / 审片通过 / 退回修改；关联素材… / 音频体检 / 扫描目录…）。合成一行：左边「关联素材…」（次按钮）；右边「退回修改」（无边框文字按钮）、「审片通过」（主按钮）、`…` 更多菜单（运行自检、音频体检、扫描目录…，用 `PanelUI.makeMoreMenuButton`）。菜单项与原按钮触发同一 action，快捷键和自测仍可达。
2. **审片页空白**：按钮行与「关联素材文件 / 播放器」之间有约 80 pt 的空白（多阶段 fixture 的 `pipeline/4-审片.png`）。找出原因（隐藏但未 detach 的视图、多余的最小高度等）并去掉，间距按 8 pt 网格（按钮行到内容 16 pt）。
3. **自动检查与门禁报告**：去掉 emoji（🎞️ 🔈 ⚠️ 等），不用等宽字体排整段。每条检查一行：SF Symbol 状态图标（通过 `checkmark.circle` systemGreen、提醒 `exclamationmark.triangle` systemOrange、失败 `xmark.octagon` systemRed）+ 13 pt 正文 + 必要时 12 pt secondary 说明；技术参数中的数字用 `monospacedDigitSystemFont`。如果报告文本来自 Core / Services 的字符串，只在 UI 层解析或改用已有的结构化结果，不改 Core。
4. **审片文本预览**：`textPreview` 从等宽字体改为系统字体 13 pt（代码类文件除外，可按扩展名判断）。
5. **总览页的窗口标题**：今天、复盘、账号这些总览页，`window.title` 只显示页面名（「今天」），不显示「CutLoom」，`subtitle` 为空；详情页保持「条目标题 / 页面名」。
6. **工具栏搜索框**：占位文字应是系统占位样式（不加粗、placeholder 颜色）；宽度 200–240 pt，不要占 460 pt。确认是 `NSSearchToolbarItem` 的系统样式。
7. 复查所有页面里还有没有 emoji 当图标、等宽字体排正文、`Typography` 之外的字号，列在报告里并修掉明显的。

## 可改 / 禁止碰

可改：`macos/UI/**`、`macos/App/MainSplitViewController.swift`、`macos/App/CutLoomApp.swift`（窗口与工具栏）、`macos/App/*SelfTests*.swift`、`macos/Services/NativeVerification.swift`（UI 断言与快照）、本文件「Codex 报告」。
禁止碰：`macos/Core/**`、其余 `macos/Services/**`、`sidecar/**`、`core/**`、`bin/**`。不提交，不回退已有改动。

## 验收

```bash
bash macos/build-app.sh
bash macos/test-native.sh
```
用 creator-pipeline 的多阶段 fixture 重新生成快照（浅色、深色），报告写绝对路径。

## Codex 报告

- **1–2 审片操作与间距**。顶部合为一行，左侧「关联素材…」，右侧「退回修改」「审片通过」和「更多」。自检、音频体检、扫描目录沿用原动作。无成片时保留「关联成片…」作为主入口。原按钮容器只有最小高度，会吸收多余空间。现固定按钮行高度，素材与播放器从其下方 16 pt 开始。
- **3–4 审片报告与预览**。报告在 UI 层把状态标记转为 SF Symbol，正文 13 pt、说明 12 pt、技术数字用等宽数字。普通文本预览用 13 pt 系统字体，代码预览保留等宽字体。
- **5–6 窗口标题与搜索**。今天、复盘、账号只显示页名，详情保留条目标题与页名。原生搜索框限制为 216 pt，占位文字采用常规字重和系统占位色，保留 ⌘F。
- **7 跨页复查**。替换或移除了引导、排期、提词器及账号诊断的装饰符号。版本对比、导入预览和诊断正文改用比例字体，常规标签归到 Typography。保留日历、图表、状态圆点及画布叠字的尺寸，以及编辑器和提词器的可调字号。

**验收**

- `bash macos/build-app.sh`、`bash macos/test-native.sh` 通过，侧车测试 9 项通过。使用临时构建和工作区运行。多阶段 fixture 的 `--verify-ui` 检查 44 个场景，0 个问题。
- 沿用 creator-pipeline 的八条样例，覆盖七个阶段和专注写作，共生成 48 张 PNG，含紧凑与增强对比度版本。已目视复检浅色和深色页面。离屏快照的播放器区域为黑色，实际播放未纳入本轮验收。

**快照目录**

- 浅色 `/tmp/cutloom-polish-round-1.2w552lpn/snapshots`，逐阶段图在 `/tmp/cutloom-polish-round-1.2w552lpn/snapshots/pipeline`。
- 深色 `/tmp/cutloom-polish-round-1.2w552lpn/snapshots/dark`，逐阶段图在 `/tmp/cutloom-polish-round-1.2w552lpn/snapshots/dark/pipeline`。

