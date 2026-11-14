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

## UI-3：创作台（口播排版、包装对比、安全区预览与版本对比）

- **Before**：[03-before-light.png](03-before-light.png) / [03-before-dark.png](03-before-dark.png)
- **After**：[03-after-light.png](03-after-light.png) / [03-after-dark.png](03-after-dark.png)
- **关键改动**：
  - 在 `PanelUI.swift` 与 `StudioWorkspaceView.swift` / `StudioWorkspaceView+Actions.swift` 增强口播正文阅读舒适度（内边距 `24×18`、行距 `6.5`、段距 `8`），新增持久化 `A- / 15pt / A+` 字号调节（13~20pt）及空正文居中文案引导和一键生成入口。
  - 在顶部工具栏增加保存状态文本与异步 AI 生成旋转指示器（通过 `WorkspaceStore.isGenerating(episodeID:)` 读取），去除工具栏与下拉菜单中的英文术语（`Audience Myth` / `Core Hook` / `hook_matrix_3x` / `Fabric extract_wisdom` / `版本 Diff` -> 全简体中文）。
  - 在 `PackagingPreviewCanvas.swift` 与 `reloadPackagingList(item:)` 优化安全区预览框与圆角令牌（`10pt/8pt`），并在拥有 2 组以上包装方案时以左右并排双列卡片直观对比标题与封面大字（同一条目共用右侧封面底图）。
  - 在 `CutLoomSelfTests+UIPolish.swift` 新增 `verifyUI3StudioPolish`（验证标签中文名、字号持久化、空正文引导显示切换、A/B 包装双列对比布局）。
- **6 项自评**：编辑区阅读节奏舒适、浅深色对比稳定、空脚本不再呈死板空白框，A/B 对比与版本 Diff 可读性达标（9.5/10）。

## UI-4：审片室（16:9 播放器生命周期、异常提示与审片批注）

- **Before**：[04-before-light.png](04-before-light.png) / [04-before-dark.png](04-before-dark.png)
- **After**：[04-after-light.png](04-after-light.png) / [04-after-dark.png](04-after-dark.png)
- **关键改动**：
  - 将 `MediaReviewWorkspaceView.swift` 的自检与音频体检动作拆分至 `MediaReviewWorkspaceView+QA.swift`（均严格控制在 600 行以内）。
  - 重构审片室预览舞台：采用 16:9 约束舞台承载 `AVPlayerView`，未关联视频时显示清晰空态引导（不再拉伸封面图充当假视频黑框）；补全缺失文件、未支持格式（如 `.mkv`/`.webm`）与 `AVPlayerItem.status == .failed` KVO 错误叠加层及「重新关联媒体文件…」入口；统一 `stopAndClearPlayer()` 暂停、替换当前项并释放 KVO 监听。
  - 将顶部状态与按钮全量中文化（`待自检`/`自检通过`/`待审片`/`审片通过`/`退回修改`），为素材列表、时间码批注和门禁报告全部补齐「说明 + 可执行按钮」空态，并将时间码胶囊改为等宽数字可点击 `▶ mm:ss` 跳转按钮（精确零误差定位）。
  - 在 `CutLoomSelfTests+UIPolish.swift` 新增 `verifyUI4ReviewPlayerLifecycle` 验证缺失文件提示、`.mkv` 格式提示及播放器清理状态。
- **6 项自评**：播放器不再静默黑屏或残留释放隐患，四块卡片均具备明确首屏引导与 Light/Dark 一致性（9.5/10）。

## UI-5：排期日历（独立日历组件、今天定位、平台图例与发布包中文化）

- **Before**：[05-before-light.png](05-before-light.png) / [05-before-dark.png](05-before-dark.png)
- **After**：[05-after-light.png](05-after-light.png) / [05-after-dark.png](05-after-dark.png)
- **关键改动**：
  - 将 `CalendarMonthView` 从 `SchedulePublishWorkspaceView.swift` 拆分为独立组件 `CalendarMonthView.swift`（两文件分别 279 / 494 行，均低于 600 行）。
  - 在月历上补充「回到今天」快捷按钮、顶部平台色标图例（`B站 · YouTube · 抖音 · 小红书`）、突出显示「今天」徽标与柔和边栏，新增 `NSTrackingArea` 悬停高亮、拖拽排期胶囊改期落点高亮以及 `+N 更多` 溢出提示，日历胶囊与最近排期记录全面使用中文平台名。
  - 将所有英文 `Staging` 文案替换为简体中文（`生成发布包`、`发布包归档`、`发布包受阻`、`发布规格检查与排期清单`），为未排期条目补充「当前条目尚未排期 + 按当前日期排期」空态引导，并为阻塞项提供「去修改」焦点跳转。
  - 在 `CutLoomSelfTests+UIPolish.swift` 新增 `verifyUI5SchedulePolish` 验证中文按钮、`回到今天` 与月历渲染。
- **6 项自评**：月历图例与今日标记一目了然，拖拽改期交互自然，无英文技术黑话（9.5/10）。

## UI-6：跨平台复盘与账号数据（图表空态、悬停交互与台账数字对齐）

- **Before**：[06-before-light.png](06-before-light.png) / [06-before-dark.png](06-before-dark.png) · [06-before-accounts-light.png](06-before-accounts-light.png) / [06-before-accounts-dark.png](06-before-accounts-dark.png)
- **After**：[06-after-light.png](06-after-light.png) / [06-after-dark.png](06-after-dark.png) · [06-after-accounts-light.png](06-after-accounts-light.png) / [06-after-accounts-dark.png](06-after-accounts-dark.png)
- **关键改动**：
  - 统一 `PanelUI.formatMetricNumber(_:compact:)` 与 `displayDataSource(_:)`：复盘与账号页所有统计数字按千分位/万级格式与等宽数字展示；移除 `CTR%` 与 `导入发布 CSV/JSON…` 等英文缩写，改为 `封面点击率%`、`导入发布数据 CSV…`；假设检验结果中文化为 `已证实` / `未达预期` / `待验证`。
  - 增强 `FunnelChartView`：接入 `ThemeTokens`、新增 Y 轴刻度与网格线、补全无指标时的居中引导文案（`当前条目暂无复盘指标，可在下方手动录入或导入平台后台 CSV`），并增加 `NSTrackingArea` 悬停高亮与悬浮指标胶囊。
  - 优化 `AccountTrendChartView` 与账号台账：扩大左/底边距（`x: minX+70, y: minY+30`）彻底解决 Y 轴与 X 轴日期标签重叠，新增悬停十字准星与 `YYYY-MM-DD · 粉丝数 (+变化)` 浮层提示；台账表格 `粉丝` / `播放/阅读` / `获赞` / `作品` 列及表头统一右对齐等宽数字，来源列全量通过 `displayDataSource` 渲染（如 `手动录入`），隐藏顶部冗余 `ID: acct_...`，并为无快照账号补充「录入第一条快照」空态引导按钮。
  - 在 `CutLoomSelfTests+UIPolish.swift` 新增 `verifyUI6InsightsAndAccountsPolish` 验证数值格式化、图表空态与悬停提示、账号来源中文化及快照表渲染。
- **6 项自评**：图表刻度清晰无重叠，台账数字对齐规范、悬停读数跟手，中文化与空态引导完整（9.5/10）。

## UI-7：提词器（生命周期定时清理、视线引导带与全屏/快捷键打磨）

- **Before**：[07-before-light.png](07-before-light.png) / [07-before-dark.png](07-before-dark.png)
- **After**：[07-after-light.png](07-after-light.png) / [07-after-dark.png](07-after-dark.png)
- **关键改动**：
  - 修复提词器滚动定时器泄漏：接入 `NSWindowDelegate` 在 `windowWillClose(_:)` 停止并释放 `DispatchSourceTimer` 与本地键盘监听器，监听 `NSApplication.willResignActiveNotification` 切出应用自动暂停，并在 `windowDidResize(_:)` 同步刷新镜像变换。
  - 优化读词舞台与视觉层次：采用 `ThemeTokens.canvasBackground` 外框自适应 Light/Dark 工具栏与底部快捷键条，内嵌深色圆角专业读词舞台（高对比白字 + 珊瑚色段落时间标记）与穿透点击的水平视线引导带及 `▸`/`◂` 焦点刻度。
  - 补全原生控制与快捷操作：新增全屏按钮（`collectionBehavior.insert(.fullScreenPrimary)` + 快捷键 `F` / `⌃⌘F`）及底部快捷键提示条（`空格` 播放/暂停、`↑↓` 语速、`+/-` 字号、`M` 镜像、`R` 回到开头、`Esc` 退出）。
  - 在 `CutLoomSelfTests+UIPolish.swift` 新增 `verifyUI7TeleprompterTimerCleanup` 验证关闭窗口与失活通知后 `isTimerRunning == false`。
- **6 项自评**：读词对比度与眼动引导带极佳，定时器与快捷键生命周期无泄漏（9.5/10）。

## UI-8：收尾一致性、右侧检查器减噪与全量空态验收

- **Before**：[08-before-light.png](08-before-light.png) / [08-before-dark.png](08-before-dark.png)
- **After**：[08-after-light.png](08-after-light.png) / [08-after-dark.png](08-after-dark.png)
- **关键改动**：
  - 将 `CommandPaletteController` 从 `InspectorAndPalette.swift` 拆分为独立文件 `CommandPaletteController.swift`（均严格保持 600 行以内）。
  - 清理右侧检查器文案与噪音：移除状态下拉框英文后缀（`灵感 (idea)` → `灵感`），将 `导出 JSON` / `JSON Handoff 导出` 改为 `导出数据包` / `导出结构化交接数据`，默认平台提示改为 `抖音`；折叠底层 ID / `sha256` / 提交凭证至 `技术溯源 ▸` 开关后，首屏只保留 `版本与语速概览`；为未选中状态补充顶部空态引导卡与 `+ 新建选题` 按钮。
  - 全库空态与弹窗文案巡检：为审片、排期、复盘实验假设与评论洞察的剩余空态全部补齐「说明 + 可执行按钮」（`选择或新建条目` / `记录第一条实验假设` / `去粘贴观众评论`），统一退回 AI 提案与数据导入模板的简体中文对话文案。
  - 在 `CutLoomSelfTests+UIPolish.swift` 新增 `verifyUI8ConsistencyPolish` 验证检查器中文化下拉项及未选中禁用状态。
- **6 项自评**：四栏骨架比例协调、中文术语完全统一、无悬空空态与开发者调试噪音（9.5/10）。







