# 积微 · Inchwise Feature Map

> Compact shared vocabulary for humans and agents. Keep it accurate whenever adding pages or CLI commands.

## 1. Pages

| Mode | 中文入口 | 核心任务 | Key Files |
| :--- | :--- | :--- | :--- |
| `.inbox` | 今天 | 全平台粉丝总数与曲线、每日涨粉、各平台卡片、整数关口进度、最近 7 天发布的作品 | `UI/InboxDashboardView.swift`, `UI/InboxFollowerDashboardView*.swift`, `UI/InboxTodayExtras.swift` |
| `.schedule` | 排期 | 月历上每天发了哪些作品、每天的播放，本月与上月对比 | `UI/PublishCalendarView.swift`, `UI/PublishCalendarGridView.swift` |
| `.insights` | 复盘 | 按发布日分组的作品、与同账号中位数比较、评论、本地成片、复盘笔记 | `UI/WorkReviewView*.swift`, `Core/WorkspaceStore+PublishedWorks.swift` |
| `.accounts` | 账号 | 品牌与平台账号、粉丝走势、录入与导入粉丝数据、待审快照、浏览器助手 | `UI/AccountsWorkspaceView*.swift` |
| `Core / App` | 核心层与入口 | 无 AppKit 依赖的状态/事务层 (`Core/`) 与分栏窗口/CLI 入口 (`App/`) | `Core/WorkspaceStore*.swift`, `Services/NativeVerification.swift`, `App/CutLoomApp.swift` |

## 2. CLI (`dist-next/Inchwise.app/Contents/MacOS/Inchwise`)

- `account list | snapshot add | import --file | export`: 账号与粉丝快照（`--source agent:*` 进入待审）
- `--export widget-summary | accounts | account-works`: 只读导出，不迁移、不扫描投递
- `--seed-extended-accounts`: 补齐预设账号
- `--verify-ui` / `--dump-snapshots DIR`: 离线构建四个页面并检查布局、导出截图
- `--self-test` / `--self-test-integrations`: 内核与接口自检（接口用模拟 HTTP 响应）
- 3.0 移除的条目命令（`--create-item`、`--import-video-data`、`--export agent` 等）以退出码 2 报错
- `bash macos/lint.sh` / `bash macos/build-app.sh --dev`（单架构快速增量验证）

## 3. Follower snapshot states

```mermaid
stateDiagram-v2
    [*] --> active: 手动录入 / 导入 / TikHub / 浏览器助手
    [*] --> pending: Agent 写入 / 与手动录入的同一天冲突
    pending --> active: 采纳
    pending --> rejected: 拒绝
```
