# CutLoom · 织帧（原生 macOS 视频创作工作台）

`CutLoom.app` 是一个独立的原生 AppKit 应用（兼容 `MediaWorkbench` 既有数据目录）。运行时不启动 DeepSeek Harness，也不加载 `dsh-media-desk` 的 Client bundle。

## 构建

```bash
cd /Users/milo/Project/media-workbench
macos/build-app.sh
open dist/CutLoom.app
```

当前构建目标是 macOS 13.0+ Universal（arm64 + x86_64），自动嵌入高清 `AppIcon.icns` 与侧栏品牌视觉资源。应用默认使用可回放的 deterministic provider；要启用可选的 OpenAI-compatible provider，启动应用前设置 `MEDIA_WORKBENCH_LLM_ENDPOINT`、`MEDIA_WORKBENCH_LLM_API_KEY` 和 `MEDIA_WORKBENCH_LLM_MODEL`。密钥只从环境读取，不写入 state.json。

## 首次启动与数据兼容

原生状态与封面资源统一存储在：

```text
~/Library/Application Support/MediaWorkbench/
```

保留历史目录路径以确保升级到 `CutLoom.app` 时所有现有选题、脚本、平台指标与封面图无缝继承，不发生任何数据迁移断裂。

## 已实现的原生纵切

- 内容列表、排期筛选、复盘和风格只读视图；
- 新建内容；
- 标题、正文、状态和标签保存；
- 本地 deterministic 草稿模板生成；
- Core Envelope v2：Episode、PlatformRelease、MetricSnapshot、Asset、DraftVersion、GenerationRun、Proposal、Decision；
- revision/hash，使用 `canonical-json-v1`；
- 跨进程 state lock 和写前 hash 检查；
- 本地原子保存；
- 安全权限、备份保留和损坏状态的最近备份恢复；
- pending event recovery 和带 before/after hash 的事件记录；
- Notion staging projection 导出；
- Obsidian Markdown staging 导出；
- Agent proposal 的 schema、state、target、长度、幂等和 base revision/hash 校验；
- proposal 预演、人工批准、正式写入、duplicate receipt；
- native core self-test：`MediaWorkbench --self-test`；
- 隔离回放套件：`macos/test-native.sh`，覆盖独立运行依赖检查、迁移 hash、原始目录流式扫描、目录导入/人工审阅/staging 门禁、排期/取消、指标 null/0、平台 staging、proposal 批准/duplicate、备份恢复。
- 原始内容目录索引：选择目录后先在后台生成预览；用户逐文件确认 role 和接受/隔离/跳过关系后，才把文件路径、mtime、字节数、流式 SHA-256 和 mapping 写入 accepted state。隔离/跳过项会保留为缺口并阻止后续 staging。默认只保存 linked index，不复制原始媒体。
- 内容链门禁：被索引的内容必须记录 QA 和人工审阅通过，且 staging 前重新校验输入文件 hash；文件缺失或改变时阻止 staging。

## CLI 交接

原生二进制可以在没有打开窗口时工作：

```bash
MediaWorkbench --export agent --id ITEM_ID
MediaWorkbench --export notion --id ITEM_ID
MediaWorkbench --validate proposal.json
MediaWorkbench --approve proposal.json
MediaWorkbench --schedule ITEM_ID 小红书 2026-12-01T10:00:00+08:00
MediaWorkbench --stage-release ITEM_ID 小红书
MediaWorkbench --import-metrics metrics.csv
MediaWorkbench --import-asset /path/to/source.mov
```

测试和自动化可以加 `--root /path/to/isolated-state`，不会触碰默认用户目录。

## 当前边界

图片生成、平台 API 发布、指标抓取和 Developer ID notarization 还需要接入。文本生成已经有 deterministic provider 和可选的 OpenAI-compatible provider；两者都记录 DraftVersion、GenerationRun、provider/model、输入 hash 和 prompt hash。原始内容目录目前只建立 linked index 和本地 staging，不复制媒体、不声称已发布。Notion 和 Obsidian 只生成经过读回验证的 staging 包，不直接写入目标库或 vault。

当前构建使用 ad-hoc 签名，适合本机和隔离测试。对外分发还需要用户自己的 Developer ID、硬化运行时 entitlement、notarytool 公证和 stapler 验证；这些步骤需要 Apple Developer 凭证，无法由本地构建脚本代替。
