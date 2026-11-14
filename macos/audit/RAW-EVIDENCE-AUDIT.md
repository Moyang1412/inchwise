# MediaWorkbench 原始证据审计

日期：2026-11-12（Asia/Shanghai）  
审计对象：`/Users/milo/Project/media-workbench`、旧 DSH 状态、原始内容生产目录。  
审计阶段：只读取、登记和比较；未修改原始状态、旧 DSH 状态或内容素材。

## 审计结论

现有 MediaWorkbench 已经有一套可运行的原生 AppKit 纵切和一套 DSH 插件/JavaScript core，但当前材料还不能证明它已经代表真实内容生产闭环。

最重要的事实是：真实内容生产材料存在于 `AIContentPipeline/VibeKnowledge`，而原生 MediaWorkbench 的当前状态只包含迁移后的 20 条内容、20 条 release、12 个指标快照，`assets`、`draftVersions`、`generationRuns` 均为 0。原生 App 目前主要验证了“迁移后的结构和写入机制”，还没有把真实原始素材、真实稿件版本、真实发布回读和真实用户行为接入同一个可追溯闭环。

因此，下一阶段必须先完成用户任务和领域模型研究，再决定哪些原始材料进入 Core Envelope，不能直接继续扩展 UI 或增加工作区。

## 证据清单

逐文件清单和 SHA-256 见：

- `macos/audit/raw-inventory.json`

清单生成范围：

- `/Users/milo/Project/media-workbench`：源码、schema、文档、测试、构建产物；文件逐个登记并计算 SHA-256；
- `/Users/milo/Library/Application Support/MediaWorkbench`：原生 state、events、backups；逐个登记并计算 SHA-256；
- `/Users/milo/.dsh/media-desk`：旧 DSH state、events、backups、files；逐个登记并计算 SHA-256；
- `/Users/milo/Project/AIContentPipeline`：目前按扩展名和路径做宽范围元数据盘点，未复制或改写其中的原始媒体。

### 文件规模

| 来源 | 文件数 | 目录数 | 总字节 | 证据性质 |
|---|---:|---:|---:|---|
| media-workbench | 83 | 19 | 7,943,346 | 源码、插件、原生 App、文档和测试 |
| MediaWorkbench Application Support | 10 | 1 | 432,057 | 原生运行状态和备份 |
| `.dsh/media-desk` | 3 | 2 | 54,769 | 旧 DSH state、events、backup；`files/` 当前为空 |
| `AIContentPipeline/VibeKnowledge/skia_episodes` | 18,164 | — | 50,671,473,912 | 原始内容生产材料，未逐文件复制 |

`AIContentPipeline/VibeKnowledge/skia_episodes` 的文件类型统计：

- PNG：7,150
- WAV：4,393
- MP3：1,529
- JSON：1,196
- LOG：927
- Python：617
- Markdown：609
- OGG：611
- MP4：520
- SRT：86
- TXT：334

这组材料远大于当前 MediaWorkbench 的 `assets=0`，说明目前产品模型和真实素材库之间还没有建立事实映射。

## 已读取的原始材料

### A. 旧 DSH 和原生状态

| 材料 | 路径 | 观察 | 可信度 |
|---|---|---|---|
| 旧 DSH state | `/Users/milo/.dsh/media-desk/state.json` | 41,160 bytes；20 items、2 accounts、12 metrics；schema 旧版； | 高，原始运行文件 |
| 旧 DSH events | `/Users/milo/.dsh/media-desk/events.ndjson` | 1 条 `state.migrated` 事件； | 高，原始事件文件 |
| 旧 DSH backup | `/Users/milo/.dsh/media-desk/backups/state-before-notion-2026-11-10T16-21-14-267Z.json` | 迁移前状态副本； | 高，原始备份 |
| 原生 state | `~/Library/Application Support/MediaWorkbench/state.json` | 72,081 bytes；schema 2；20 items、20 episodes、20 releases、2 accounts、12 metrics；assets/drafts/generationRuns/proposals/decisions 为 0； | 高，原生运行文件 |
| 原生 events | `~/Library/Application Support/MediaWorkbench/events.ndjson` | 7 条事件，主要是 migration 相关； | 高，原始事件文件 |
| 原生 backups | `~/Library/Application Support/MediaWorkbench/backups/` | 8 个备份，含 legacy backup 和多次迁移/保存快照； | 高，原始备份 |

当前原生 state：

```text
protocol = media-workbench/core
schemaVersion = 2
revision = 0
episodes = 20
releases = 20
accounts = 2
metricSnapshots = 12
assets = 0
draftVersions = 0
generationRuns = 0
proposals = 0
decisions = 0
```

当前原生 state 的文件 SHA-256：

```text
52015b09d245cc1ba24d0a3819c1eeae378611ba5fcabedf28c3c3d114c6301a
```

旧 DSH state 的文件 SHA-256：

```text
e224e93260d11207cbb50c0a68eeb9dcbf205d9926b3795c413c002a3a14dfc0
```

### B. 现有 DSH 插件和 headless core

| 材料 | 路径 | 观察 | 可信度 |
|---|---|---|---|
| DSH 插件说明 | `README.md` | 明确把项目定义为 DeepSeek Harness 插件，UI 通过 `media-desk/` 路由工作； | 高，项目声明 |
| DSH package contract | `package.json` | `dsh` bundle、client runtime、DSH engine 约束仍然存在； | 高，机器可读配置 |
| DSH Store | `src/store.js` | 默认写入 `$DSH_HOME/media-desk/state.json`，有 lock、mtime 和 mutate； | 高，源码 |
| Handoff contract | `core/contracts/HANDOFF.md` | manifest/proposal/receipt 机制；第一版只允许 `save_draft`；正式导入要求 DSH 鉴权； | 高，契约文档 |
| Revision contract | `core/contracts/REVISION.md` | 文档明确写着 DSH Host 是唯一 accepted-state writer； | 高，契约文档 |
| JavaScript handoff | `core/handoff.js` | `CORE_SCHEMA_VERSION = 1`；canonical JSON、state hash、idempotency 和 receipt； | 高，源码 |
| Native schema | `macos/schema/core-envelope.v2.schema.json` | 原生侧使用 Core Envelope v2； | 高，schema |

### C. 真实内容生产材料

| 材料 | 路径 | 观察 | 可信度 |
|---|---|---|---|
| 内容项目总规则 | `AIContentPipeline/VibeKnowledge/AGENTS.md` | 规定研究→分镜→画面→出片四个检查点、当前用户偏好、平台规格、证据标签和验收方式； | 高，项目规则 |
| 短片生产规则 | `.../skia_episodes/README.md` | 规定素材规格、平台、封面、字幕、音效、抽帧和 QA； | 高，项目规则 |
| 长片队列 | `.../docs/选题与排班/深度长片队列.md` | L01–L15 / N 系列、选题方向、切片关系、证据边界和待核状态； | 高，人工维护的队列 |
| 排班 | `.../docs/选题与排班/排班.md` | 日期、内容线、状态、已发/待审/待制作、产能风险和待拍板事项； | 高，人工维护的工作表 |
| 选题库 | `.../docs/选题与排班/选题库.md` | 选题、机制、边界、红线、来源和待核状态； | 高，人工维护的选题库 |
| 原始总稿 | `.../skia_episodes/L01_自我效能/总稿.md` | 含定稿说明、分章、逐句旁白、来源标签、页码、推测与未验证边界； | 高，接近原始生产材料 |
| 字幕时间轴 | `.../skia_episodes/L01_自我效能/out/字幕通读.txt` | 实际音频/字幕时间点和全文； | 高，成片产物 |
| 发布流程 | `.../docs/发布追踪/流程.md` | 审片→发布→导数据→复盘的闭环；包含平台导出、列名缺口和人工截图需求； | 高，工作流文档 |
| 发布数据 | `.../docs/发布追踪/数据汇总.md` | 小红书 2026-10-24 导出，16 条；有曝光、观看、点击率、点赞率、收藏率、分享率、涨粉/千观看、人均时长； | 高，来源为平台导出，但需保留原始 xlsx 核对 |
| 历史复盘 | `.../docs/reviews/2026-11-06_47-52期复盘.md` | 记录真实返工、模型成本、迁移问题、流程缺陷、抽帧发现和未完成项； | 高，历史复盘原文 |
| 封面对标抓取说明 | `.../docs/研究/封面对标/抓取说明.md` | B 站、YouTube 样本量、筛选规则、接口风控和样本偏差； | 高，研究过程说明 |

## 已整理但不能代替原始证据的材料

- `media-workbench/README.md` 的产品描述和功能宣传；
- `macos/ARCHITECTURE.md`、`PRODUCT-UI-SPEC.md`、`UI-REVIEW.md`；
- 已生成的 Core Envelope state；
- Notion 镜像、选题库镜像和汇总表；
- 历史审计摘要；
- 当前 UI 和当前产品方案；
- 由脚本生成的汇总 Markdown。

这些材料可以作为导航和设计输入，但不能单独证明真实用户行为、平台发布成功、内容效果或用户愿意采用某个工作流。

## 关键冲突和风险

### 1. Schema 版本冲突

JavaScript core 的 `CORE_SCHEMA_VERSION` 仍是 1，原生 state 和 native schema 已经是 2。两套 core 不能被视为同一个无缝协议，必须先定义兼容矩阵、迁移方向和唯一 source of truth。

### 2. 正式写入者冲突

`core/contracts/REVISION.md` 写明 DSH Host 是唯一 accepted-state writer，原生 README 则把 native App 描述成独立读写自己的 state。需要在产品方案中明确：是否彻底移除 DSH Host 的正式写入角色，还是保留兼容桥；不能同时声称两套系统都是唯一写入者。

### 3. 真实素材尚未进入 Core Envelope

真实内容生产目录约 50.7 GB，但原生 `assets=0`、`draftVersions=0`、`generationRuns=0`。当前迁移主要迁移结构化 items/metrics，不等于已经迁移真实稿件、原始媒体、版本和发布证据。

### 4. 平台闭环尚未被真实回读证明

已有小红书数据汇总和人工复盘，但尚未在本次审计中取得所有原始导出文件、每条发布链接、平台 API response、账号权限状态和真实发布 receipt。当前 native platform adapter 只证明本地 staging。

### 5. Git 证据缺失

`/Users/milo/Project`、`AIContentPipeline`、`media-workbench` 均没有 `.git` 目录。因此当前没有可读取的本地 Git 历史、分支、未追踪文件状态或提交级 provenance。项目文档里提到 Git 的规则，不能替代本地仓库证据。

### 6. 用户任务证据缺失

当前材料包含大量生产规则和人工复盘，但没有找到至少一位未参与实现者完成 MediaWorkbench 任务的记录，也没有真实的工作台屏幕录制、任务耗时或错误恢复观察。

## 当前已确认事实

- 有一个历史 DSH 插件和 JavaScript core；
- 有一个独立 AppKit native build；
- 有可迁移的旧 state 和原生备份；
- 有真实内容生产目录、脚本、音视频、字幕、封面、平台导出摘要和人工复盘；
- 有 handoff、revision/hash、proposal 和 receipt 机制；
- 有 native/JavaScript 测试和 platform staging 测试；
- native 可执行文件可以构建为 arm64 + x86_64。

## 当前推断

- 最有价值的首个目标用户可能是“已有稳定内容生产流程、同时管理长片/短片/平台发布、并需要追溯研究和版本的人”，而不是所有自媒体创作者；
- 产品深度可能来自“研究证据、内容版本、平台版本、发布数据和复盘行动之间的可追溯闭环”，不只是从灵感生成稿件；
- 现有真实材料更像一套成熟的单人内容生产操作系统，MediaWorkbench 需要先研究如何映射这套流程，而不是把 20 条迁移 item 当作完整产品样本。

这些仍是待验证假设，不能作为产品结论。

## 尚需补采的原始材料

1. 至少一次真实用户从选题到发布再到复盘的屏幕录制或逐步操作日志；
2. 原始平台导出文件，而不是只保留 Markdown 汇总；
3. 每条内容的实际发布链接、平台版本、发布时间和账号；
4. 原始研究论文、补充材料、预注册、原始代码和可复现数字；
5. Agent 完整运行记录：prompt、tool call、proposal、approval、失败和重试；
6. 原生素材目录与 `AIContentPipeline` 内容目录的映射规则；
7. 至少一名未参与实现者的任务测试记录；
8. macOS 权限、离线、外置磁盘、多用户和数据退出需求；
9. Developer ID、平台账号和真实 API 访问条件；
10. 独立 UX/产品评审。

## 下一阶段进入条件

在进入 UI 重写或功能扩展前，必须完成：

- 目标用户与核心任务选择；
- 真实生产工作流的 JTBD、任务拆解、Service Blueprint 和 Event Storming；
- JS schema 1 与 native schema 2 的兼容决策；
- 原始素材、内容主稿、生成版本、平台版本、release、指标和复盘对象的领域模型；
- 一份包含空状态、失败状态、人工确认和外部边界的产品方案；
- 至少一个可证伪的成功指标和一个明确的砍功能条件。

如果用户任务观察证明用户只是需要文件检索和发布追踪，计划应删除不必要的生成中心；如果真实平台回读无法取得，发布中心必须停在 staging/receipt，不得声称完成发布闭环。
