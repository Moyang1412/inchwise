# CutLoom (织帧) Feature Map & Statechart

> Compact shared vocabulary for humans and Agents (~400 tokens vs reading 7,000+ lines). Keep accurate whenever adding modes, gates, or CLI drivers.

## 1. User-Facing Workspaces

| Mode | 中文入口 | 核心任务与交互组件 | Key Files |
| :--- | :--- | :--- | :--- |
| `.inbox` | 今天 | 审批 `handoff/inbox` Agent 提案（行级 Diff）、横向「各期视频封面墙」、阻塞队列与 3-Way 回滚 | `UI/InboxDashboardView.swift`, `Core/WorkspaceStore+Handoff.swift` |
| `.studio` | 创作台 | 4 个子页：`脚本与节奏`（240字/分估算 + 5s 钩子局部生成 + 一键机器质检）、`包装与封面`、`分镜表`、`版本 Diff` | `UI/StudioWorkspaceView.swift`, `UI/StudioWorkspaceView+Actions.swift`, `Core/NativeGeneration.swift` |
| `.review` | 审片 | `AVPlayer` 原位预览、时间码批注（`@ 当前时间点` / 截图设封面）、目录索引、机器 QA 与人工门禁 | `UI/MediaReviewWorkspaceView.swift`, `UI/ContentImportReviewController.swift` |
| `.schedule` | 排期 | 月历网格视图、平台筛选、未排期/已发布条目调度与阶段推进 | `UI/SchedulePublishWorkspaceView.swift`, `Core/NativePlatform.swift` |
| `.insights` | 复盘 | 累计播放与互动分布图、JSON/CSV 数据导入、假设对照表、评论区挖选题、写作规则沉淀 | `UI/InsightsRulesWorkspaceView.swift`, `Core/NativeDataIngest.swift` |
| `Inspector` | 检查器 (`⌘I`) | 选题基础信息、封面上传/拉取、多平台发布链接绑定 | `UI/InspectorAndPalette.swift`, `Services/CoverService.swift` |
| `Core / App` | 核心层与入口 | 无 AppKit 依赖的状态/事务/导入/生成层 (`Core/`) 与分栏窗口/CLI 入口 (`App/`) | `Core/WorkspaceStore*.swift`, `Services/NativeVerification.swift`, `App/CutLoomApp.swift` |

## 2. Token-Efficient CLI Drivers (`dist/CutLoom.app/Contents/MacOS/CutLoom`)

- `CutLoom --list [--compact] [--status draft] [--json]`: 极简条目摘要，替代直接读 `72KB` `state.json`
- `CutLoom --lint-item [itemId]`: 零 LLM Token 校验前 5 秒钩子字数、套话黑名单、安全区文案与封面就绪度
- `CutLoom --verify-ui`: 离线构建 5 个工作区 + 检查器，输出 JSON 布局重叠/裁切检查（替代日常多模态读图）
- `CutLoom --import-video-data <file.json|csv> [--json]`: 导入播放/互动/留存数据与封面链接
- `CutLoom --set-cover <itemId> <imagePath>` / `--bind-release <itemId> <platform> <url>`
- `CutLoom --export <agent|notion|obsidian|ingest-template> [--id <itemId>]`
- `bash macos/lint.sh` / `bash macos/build-app.sh --dev`（单架构快速增量验证）

## 3. Content Lifecycle Statechart

```mermaid
stateDiagram-v2
    [*] --> idea: 新建选题 / 捕获灵感
    idea --> draft: 生成口播+分镜 / 人工编辑
    draft --> review: 关联音视频素材并提交审片
    review --> draft: "退回修改 / 有未解决时间码批注 (blocker > 0)"
    review --> ready: "机器 QA 通过 + 人工审片通过 + 0 未确认素材"
    ready --> scheduled: 排期到目标平台与日期
    scheduled --> published: 绑定平台发布链接 / 导入表现快照
    published --> insights: 归因留存曲线与沉淀确定性规则
```
