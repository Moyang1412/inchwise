# 任务：界面聚焦与克制（ui-focus-cleanup）

依据：`docs/audit/ui-walkthrough.md` 的 U3–U10（U1、U2 已完成）。本任务由 Codex 实现，Claude 做截图验收。

原则：一屏只有一个主操作（蓝色）；没有数据就不画占位卡；内部字段（revision、hash）不出现在主界面；同一件事只用一个词。

## 行为规格

**U3 今天页账号区**
- 账号分组里，没有任何粉丝快照的账号不再单独成卡。每个品牌组如果全部账号都没数据，只显示一行：「墨点实验室 · 4 个账号还没有数据」+ 按钮「录入数据…」（打开现有的账号管理）。
- 有数据的账号照常显示卡片；同组里没数据的账号在卡片后面合并为一行小字「另有 N 个账号还没有数据」。
- 不删除、不修改预置账号本身。

**U4 重复计数和内部字段**
- 删掉侧栏底部的「r0 · 0 条内容」行（`SidebarPaneController`）。revision 改放到「关于」或调试菜单里，二选一，你定。
- 今天页标题旁的「N 条内容」徽标保留；右侧「在制 · 已排期 · 已发」保留；不再有第三处计数。

**U5 创作台未选中状态**
- 没有选中条目时，编辑区只显示空状态（`PanelUI.makeEmptyState`）：标题「选一条内容开始写」，副标题「从左侧列表选择，或新建一条」，一个主按钮「新建选题」。子页标签、字号、语速、保存、提词器等全部隐藏。
- 有选中条目但内容未改动时，「保存」不是蓝色主按钮（普通样式）；有未保存改动时才变成主按钮。

**U6 统一用词**
- 「新建」一律叫「新建选题」（列表头部按钮可以缩成「新建」但 tooltip 写「新建选题 ⌘N」）。
- 「快速捕获」「捕获」统一为「快速记一笔」，快捷键不变。
- 「补封面」改为「批量补封面」，tooltip 说明它做什么。

**U7 复盘页（粉丝看板）**
- 每个账号一行改为对齐的三列：账号名（左）、粉丝数与周变化（中，等宽数字 `monospacedDigitSystemFont`）、操作按钮（右）。平台分组标题保留。
- 名字和数据之间至少 16pt 间距；没有数据显示「—」而不是「暂无粉丝数据」整句。
- 视觉上与今天页卡片同一套 token（`ThemeTokens`），用分组卡片包住每个平台。

**U8 预算说明**
- 「每月共用 $1 上限…」从正文移除，改为「刷新全部」按钮的 tooltip；预算用完时才在状态行显示。

**U9 排期平台芯片**
- 拖拽改期的平台芯片只显示用户有启用账号的平台；没有任何账号时显示现有的 4 个支持平台。

**U10 灰掉的按钮说明原因**
- 所有因为没有选中对象而禁用的按钮（排期「排期此平台」「取消排期」、封面墙「上传封面…」「同步链接封面」等），设置 tooltip 说明原因，例如「先在左侧选一条内容」。

## 可改

`macos/UI/**`、`macos/App/MainSplitViewController.swift`、`macos/App/CutLoomApp.swift`（只改菜单）、`macos/App/*SelfTests*.swift`、本文件「Codex 报告」。

## 禁止碰

`macos/Core/**`、`macos/Services/**`（如确需新增只读查询方法，停下写进报告）、`sidecar/**`、`core/**`、`bin/**`。不提交，不回退已有改动。不要用 `layer.backgroundColor = ….cgColor`（lint 会拦），用 `ThemedLayerView` / `ThemedGlassCard`。

## 自测

- UI 自测断言：未选中时创作台没有可见的「保存」按钮；侧栏没有「r」开头的 revision 文本；空账号组只渲染一行。
- `--verify-ui` 保持 `ok: true, issueCount: 0`。

## 验收命令

```bash
bash macos/build-app.sh
bash macos/test-native.sh
APP=dist-next/CutLoom.app/Contents/MacOS/CutLoom; R=$(mktemp -d); $APP --dump-snapshots "$R/snap" --root "$R/root"; ls "$R/snap"
```

报告里写出快照目录路径（空工作区一套；再用 `--create-item` 建 3 条内容做一套），供 Claude 看图。

## Codex 报告

已实现 U3–U10，仅改本任务允许的源码和自测文件。未提交，未回退已有未提交改动。

- 今天页：无粉丝数据的品牌各占一行，可进入账号管理录入；混合组只显示有数据的卡片，其余合并提示。保留标题徽标和右侧汇总，移除侧栏底部重复计数，工作区 revision 可在「关于 CutLoom」查看。
- 创作台：未选中仅显示空状态与「新建选题」；选中后「保存」在有未保存改动时才高亮。统一「新建选题」「快速记一笔」「批量补封面」等入口用词，快捷键不变。
- 复盘与排期：粉丝看板按平台分卡并对齐三列，无数据用「—」；预算说明移到「刷新全部」提示，耗尽时进入状态行。排期图例跟随启用账号，未配置账号时回退四个平台；排期、封面墙等无选中对象的禁用操作补充了原因提示。

验收：`bash macos/build-app.sh` 通过（`arm64` / `x86_64`；集成自测使用模拟 HTTP；有 Swift 兼容库的 Intel 链接警告，不影响构建）；`bash macos/test-native.sh` 通过（含 lint）；`(cd sidecar && npm test)` 通过（9/9）；`git diff --check` 通过。自测覆盖无选中时隐藏「保存」、保存按钮主次切换、侧栏无 revision、空品牌一行及混合组、排期图例、禁用提示和预算说明位置。

供 Claude 截图验收（每套 6 张 PNG，均由最终构建生成）：

| 工作区 | 快照目录（绝对路径） | `--verify-ui` |
| --- | --- | --- |
| 空工作区（0 条内容） | `/private/tmp/cutloom-ui-focus-empty-final.ju1N0e/snap` | `ok: true, issueCount: 0, viewCount: 4076` |
| 用 `--create-item` 创建 3 条内容 | `/private/tmp/cutloom-ui-focus-three-final.LphudE/snap` | `ok: true, issueCount: 0, viewCount: 5478` |
