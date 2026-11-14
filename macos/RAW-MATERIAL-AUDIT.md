# 原生 macOS 工作台原始材料审计

日期：2026-11-11

这份审计区分已经读取的原始材料、经过整理的材料和仍需补采的材料。原生 App 的正式数据目录是 `~/Library/Application Support/MediaWorkbench/`；DSH 目录只作为首次迁移输入。

## 已读取的原始材料

| 材料 | 路径或来源 | 用途 | 状态 |
|---|---|---|---|
| DSH Host 领域逻辑 | `src/ops.js` | 操作白名单、状态转换、回执 | 已读取 |
| DSH 持久化实现 | `src/store.js` | 状态读取、原子写、撤销、mtime 行为 | 已读取 |
| DSH 样例和迁移 | `src/seed.js` | 旧 state 字段和样例迁移 | 已读取 |
| DSH Host 路由 | `src/host.js` | 现有 UI 能力、请求边界 | 已读取 |
| DSH UI bundle | `dist/client.js` | 现有 UI 行为基线 | 已校验 hash，未作为原生运行时依赖 |
| 本地状态 | `~/.dsh/media-desk/state.json` | 原生 App 首次迁移输入 | 已读取，20 条内容、12 条指标、2 个账号 |
| 本地素材目录 | `~/.dsh/media-desk/files/` | 迁移和素材索引依据 | 已发现，逐文件资产索引待补 |
| 现有 core 事件 | `~/.dsh/media-desk/events.ndjson` | revision / migration 记录 | 已读取 |
| Notion 结构 | 已有 Episodes、PlatformRelease、MetricSnapshot 数据源 | 外部投影字段和数据缺口 | 已审计 |
| Obsidian 规则 | `_notes/obsidian-vault/Areas/Agents/_kb/ADR-005-no-direct-vault-write.md` | staging、回读和 sync receipt 约束 | 已读取 |

## 已整理但不能代替原始证据的材料

- Notion 汇总行和当前统计数字；
- CSV tracking 和 schedule 文件；
- 既有 handoff 设计说明；
- README 和功能描述；
- Agent 之前的审计摘要。

它们适合做导航和迁移对照，不能单独证明平台事实、用户行为或内容效果。

## 尚需补采的原始材料

- 一次从灵感到发布再到复盘的屏幕录制或逐步操作日志；
- 平台后台原始导出和 API 原始响应；
- 原始视频、音频、字幕、封面和发布后的回读素材；
- Agent 完整运行记录，包括 prompt、tool call、proposal、approval 和失败重试；
- 真实的人工审稿意见和撤销行为；
- 当前素材目录逐文件的 MIME、字节数、sha256 和来源；
- macOS 外置磁盘、权限、离线和多用户需求；
- 至少一位未参与实现者的任务完成记录。

## 当前结论

原生 App 已经把旧 state 迁移成 Core Envelope v2，并建立了 Episode、PlatformRelease、MetricSnapshot、Asset、DraftVersion、GenerationRun 和 proposal receipt 的边界。旧 state 仍保留为迁移兼容字段和来源证据。真实平台 API 的回读、图片 provider 和 Developer ID notarization 仍需要平台凭证或 Apple Developer 账号，不能由本地 fixture 代替。
