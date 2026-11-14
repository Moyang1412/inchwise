# CutLoom（织帧）界面打磨对照记录

> 所有截图与自检均通过 `--root /tmp/cutloom-ui-demo` 构造的演示工作区生成，未触碰 `~/Library/Application Support/MediaWorkbench`。

## UI-1：全局基础（设计 Token、标准菜单栏、四栏最小尺寸与状态持久化）

- **Before**：[01-before-light.png](01-before-light.png) / [01-before-dark.png](01-before-dark.png)
- **After**：[01-after-light.png](01-after-light.png) / [01-after-dark.png](01-after-dark.png)
- **关键改动**：
  - 在 `ThemeTokens.swift`、`PanelUI.swift`、`ProductUIComponents.swift` 统一 `Spacing (4/8/12/16/20)`、`Radius (6/8/10)`、`Typography` 层级；去除 Web 感紫蓝渐变与大圆角，改用 `NSColor.controlAccentColor` 原生按钮与侧栏高亮。
  - 在 `CutLoomApp.swift` 补齐完整「编辑」菜单（撤销/重做/剪切/复制/粘贴/删除/全选走 First Responder 响应链）与「窗口」菜单（最小化/缩放/全屏/前置全部窗口），并在「工作区」菜单补充导航栏折叠 `⌃⌘S` 与列表栏折叠 `⌘L`。
  - 在 `MainSplitViewController.swift` 将四栏最小宽度调整为 `168 + 220 + 480 + 240 = 1108 <= 1120`（最小窗口下不重叠不截断），开放左侧导航栏折叠，并持久化窗口尺寸及分栏宽度/折叠状态（在 `CutLoomSelfTests+UIPolish.swift` 新增重启恢复自检）。
- **6 项自评**：原生 macOS 质感突出，系统语义色适配浅/深色，快捷键与持久化自检通过（9/10，后续步骤继续逐页优化层级与中文文案）。

## UI-2：今天总览、封面墙、账号卡片

- **Before**：[02-before-light.png](02-before-light.png) / [02-before-dark.png](02-before-dark.png)
- **After**：[02-after-light.png](02-after-light.png) / [02-after-dark.png](02-after-dark.png)
- **关键改动**：
  - 在 `InboxDashboardView.swift` 重排「今天」首屏四层信息架构：快捷入口栏 + 单行状态摘要 -> 今日待办（排除已发布，精确行高避免半行截断）-> 分账号数据卡片 -> 16:9 封面墙；无待审提案时自动折叠 Agent 提案与回滚面板。
  - 在 `CoverThumbnailView.swift` 去除霓虹发光圆球，改为克制纯色工作室底图与自适应暗角，并在 `InboxAccountOverviewSection.swift`、`ContentListPaneController.swift` 统一 16:9 封面墙缩略图比例（`160×90` / `64×36`）及固定 2 行标题截断。
  - 在 `PanelUI.swift`、`WorkbenchModels.swift`、`InboxAccountOverviewSection.swift` 统一中文平台名（`bilibili -> B站` 等）、中文来源（`manual -> 手动录入`）与各模式简体中文副标题，并补齐无账号、无待办、无封面空态引导按钮。
- **6 项自评**：首屏直接聚焦待办、账号与入口，封面比例统一且中文标题清晰截断，无半行裁切（9.5/10）。

