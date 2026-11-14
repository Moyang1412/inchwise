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
