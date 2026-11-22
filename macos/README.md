# 积微 · Inchwise（原生 macOS 应用）

`Inchwise.app`（旧名 CutLoom）是一个独立的原生 AppKit 应用（兼容 `MediaWorkbench` 既有数据目录）。运行时不启动 DeepSeek Harness，也不加载 `dsh-media-desk` 的 Client bundle。

## 构建

```bash
bash macos/build-app.sh
open dist-next/Inchwise.app
```

当前构建目标是 macOS 13.0+ Universal（arm64 + x86_64），自动嵌入高清 `AppIcon.icns` 与侧栏品牌视觉资源。离线模板仍可使用；显式使用工作台中的 AI 生成时，优先使用已配置的 OpenAI-compatible provider（`MEDIA_WORKBENCH_LLM_ENDPOINT`、`MEDIA_WORKBENCH_LLM_API_KEY`、`MEDIA_WORKBENCH_LLM_MODEL`），其次使用已配置的 DeepSeek。

## DeepSeek 与 TikHub

复盘首页按平台显示账号。点「添加账号…」输入一次昵称，或在已有档案点「确认账号…」。搜索结果需要认领，不按昵称自动绑定。已核实的墨点实验室 B站预设复用 UID `602666692`。在首页、账号或作品下写一句话按回车即可保存；历史档案仍从「账号管理」访问。

主工作区每天首次打开时仅查询已绑定的启用账号；「刷新全部」可手动重试。周变化只使用恰好七天前的有效快照。查询失败保留旧数据；作品列表仅按需查询。账号搜索、资料、作品预览与工具窗口的 TikHub 查询共用本机月预算：每次在发请求前保守预留 $0.01，本地自然月最多预留 $50。拉作品时，账号第一次会往前翻页拉全历史（每页一次），之后每次只取最新一页，新作品多于一页时才多翻。预留额不是账单；中断也不自动释放。预算与工作区备份分开存储，恢复备份不会恢复额度。独立测试工作区不会自动刷新。

1. 在 `CutLoom → 服务设置…`（`⌘,`）分别填入 DeepSeek API 密钥和 TikHub API Token，不带 `Bearer` 前缀。密钥仅存本机登录钥匙串，不写入工作区或日志。也可通过启动进程的 `DEEPSEEK_API_KEY` 和 `TIKHUB_API_KEY` 环境变量配置，环境变量优先；`--root` 独立工作区不会读写钥匙串。
2. 从 `创作工具 → AI 与数据工具…` 使用 DeepSeek `deepseek-flash`：关键词搜索、网页正文读取、联网问答（带可用引用）、深度搜索、以图找资料、OCR、文件问答、音视频转文字和文字配音。转写需要 FFmpeg，先在本机提取首条音轨、转单声道并分段；每次最多 30 分钟，只上传 WAV 音轨，不上传视频画面，也不生成时间码。配音可使用当前稿件并导出 WAV。
3. 从 `创作工具 → TikHub 作品查询…` 粘贴一条小红书、抖音、B站、视频号或 TikTok 的公开作品链接或分享文案。结果显示平台返回的作品文字、作者及可用互动数据。缺失的指标不按 0 计算。查询不下载视频，也不自动写入复盘指标。
4. 工具窗口点「运行」才会调用服务，可能产生 API 费用；保存密钥不发请求。附件仅在运行对应工具时发送给 DeepSeek；文件问答的上传文件设为一小时到期，并在调用结束时尝试删除。只有点击「存为参考」才将文字结果另存到工作区，不覆盖原稿。

接口断言用模拟 HTTP 响应执行，可运行 `dist-next/Inchwise.app/Contents/MacOS/Inchwise --self-test-integrations`，不需要密钥或 API 额度。它不验证真实账户权限、余额或平台返回的实时数据。

## 首次启动与数据兼容

原生状态与封面资源统一存储在：

```text
~/Library/Application Support/MediaWorkbench/
```

保留历史目录路径以确保升级到 `CutLoom.app` 时所有现有选题、脚本、平台指标与封面图无缝继承，不发生任何数据迁移断裂。

## 已实现的原生纵切

- 四个页面：今天、排期、复盘、账号（⌘1–⌘4）；
- 内容条目（选题、脚本、审片）的界面已在 3.0 移除；条目数据仍保留在 state.json，CLI 与 sidecar 交接照常读写；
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

## 复盘优先的入口

- 默认进入「复盘总览」；「录入数据…」可批量导入作品或账号快照，也可手动补录。作品模板在导入文件窗口，秒级指标在补录表的「展开详细指标…」，风格与写作规则仍在单独的页签。
- 账号列表用于选择和查看；编辑、停用与删除在当前账号详情。「采集与诊断」包含扫描投递、Chrome 登录和小组件，待审及拒绝状态仍独立显示。
- 命令面板（⌘K）保留原键位。「文件」菜单提供整库备份和确认后恢复，不等同于单条撤销。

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

图片生成、平台 API 发布、批量指标同步和 Developer ID notarization 尚未接入。文本生成支持 deterministic provider、内置 DeepSeek 和可选的 OpenAI-compatible provider，并记录 DraftVersion、GenerationRun、provider/model、输入 hash 和 prompt hash。原始内容目录目前只建立 linked index 和本地 staging，不复制媒体、不声称已发布。Notion 和 Obsidian 只生成经过读回验证的 staging 包，不直接写入目标库或 vault。

当前构建使用 ad-hoc 签名，适合本机和隔离测试。对外分发还需要用户自己的 Developer ID、硬化运行时 entitlement、notarytool 公证和 stapler 验证；这些步骤需要 Apple Developer 凭证，无法由本地构建脚本代替。
