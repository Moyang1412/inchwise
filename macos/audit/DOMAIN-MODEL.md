# MediaWorkbench 领域模型与信息边界

状态：产品方案前的模型草案，尚未写入 Core Envelope。  
原则：先表达真实生产链，再决定数据库字段；不得把现有迁移字段直接当作最终模型。

## 1. Source of truth

建议将原生 MediaWorkbench 作为本地 accepted state 的唯一 source of truth；旧 DSH state 只能作为导入来源，旧 JavaScript core 只能作为兼容输入和只读导出边界。

在代码前必须完成：

- JS `schemaVersion=1` → 当前 native v2 的映射表；
- native v2 → 目标模型的迁移表；
- 迁移后保留 `sourceRef` 和原始文件 hash；
- 旧 DSH 不再声称是 native accepted-state writer；
- proposal 只能通过 native approval boundary 写入 accepted state。

目标 schema 暂定为 `core-envelope.v3`，这是方案名称，不是已实现承诺。

## 2. 对象图

```text
Topic
  ├── has SourceAsset[]
  ├── produces ContentWork[]
  └── has ResearchClaim[]

ContentWork
  ├── has DraftVersion[]
  ├── has CheckpointRun[]
  ├── produces PlatformVariant[]
  ├── has Review[]
  └── has Decision[]

PlatformVariant
  └── produces PlatformRelease[]
          ├── has MetricSnapshot[]
          └── informs Decision[]

AgentProposal
  └── targets one mutable object and produces Receipt
```

## 3. 对象定义

### Topic / 选题

| 字段 | 定义 |
|---|---|
| identity | `topic:<uuid>`，稳定、不随标题变化 |
| source | 选题库文件、用户输入、观众评论或外部导入 |
| version | 选题描述和边界变更产生新 revision |
| state | `candidate` / `researched` / `selected` / `paused` / `rejected` / `converted` |
| mutable | 标题候选、方向、优先级、排期建议、备注 |
| immutable | 创建者、来源文件 hash、原始文本快照 |
| owner | 当前内容负责人 |
| failure recovery | 回退到上一个选题 revision；不删除原始选题 |
| relations | `SourceAsset[]`、`ResearchClaim[]`、`ContentWork[]` |

### SourceAsset / 原始素材

覆盖研究 PDF、补充材料、研究代码、原稿、Markdown、字幕、录音、音频、视频、图片、封面源文件、平台导出和外部链接。

| 字段 | 定义 |
|---|---|
| identity | `asset:<uuid>`；相同 path 不代表相同资产，hash 参与识别 |
| source | 本地路径、外部 URL、平台导出、用户输入 |
| provenance | 原始路径、来源、创建时间、修改时间、读取方法、导入时间 |
| contentHash | SHA-256 或明确算法；大文件分块 hash 可作为实现扩展 |
| type | `research` / `script` / `audio` / `video` / `image` / `subtitle` / `export` / `log` / `other` |
| state | `discovered` / `indexed` / `linked` / `missing` / `changed` / `quarantined` |
| mutable | 标签、关联对象、人工说明 |
| immutable | 原始 bytes 的 hash、首次发现时间、原始路径快照 |
| owner | 工作区所有者 |
| failure recovery | 路径失效时保留 hash 和 metadata；不自动用同名文件替换 |

### ResearchClaim / 证据说法

| 字段 | 定义 |
|---|---|
| identity | `claim:<uuid>` |
| source | 原始论文、官方数据、实验代码、作者材料或人工判断 |
| evidenceLevel | `primary` / `secondary` / `simulation` / `demonstration` / `inference` / `unverified` |
| state | `draft` / `checked` / `qualified` / `rejected` |
| immutable | 原始引用位置、来源 hash、核对日期 |
| mutable | 中文表述、适用边界、反例、备注 |
| failure recovery | 证据失效时保留 claim，标记为 `stale`，禁止静默升级为 checked |

### ContentWork / 内容主对象

一个从选题推进到交付的内容工作，不等同于一个文件或一个平台发布。

| 字段 | 定义 |
|---|---|
| identity | `content:<uuid>` |
| source | Topic + 原始素材集合 |
| state | `idea` / `researching` / `scripted` / `storyboarded` / `producing` / `qa_blocked` / `ready_for_review` / `approved` / `archived` |
| version | 主稿 revision、工作流 revision |
| mutable | 工作标题、描述、标签、负责人、下一步、阻塞原因 |
| immutable | 创建来源、首次导入快照、topic link |
| owner | 内容负责人 |
| failure recovery | 保留当前 revision 和失败 CheckpointRun，回退只改变 active pointer |
| relations | Topic、SourceAsset、DraftVersion、CheckpointRun、PlatformVariant、Review、Decision |

### DraftVersion / 草稿版本

包括研究简报、总稿、旁白稿、分镜稿、人工修改稿和生成稿。

| 字段 | 定义 |
|---|---|
| identity | `draft:<uuid>` |
| parent | 上一个 DraftVersion 或 ContentWork |
| source | 人工、deterministic provider、外部模型、Agent proposal |
| state | `generated` / `edited` / `submitted` / `approved` / `superseded` / `rejected` |
| provenance | prompt hash、输入资产 hash、provider/model、actor、时间 |
| immutable | 版本内容、输入 hash、生成参数和创建者 |
| mutable | 人工备注、审核标签、active 标记 |
| failure recovery | 版本不可覆盖；创建新版本并将旧版本设为 superseded |

### CheckpointRun / 检查点运行

将现有“研究→分镜→画面→出片→QA”变成机器可读对象。

| 字段 | 定义 |
|---|---|
| identity | `checkpoint:<uuid>` |
| kind | `research` / `packaging` / `script` / `storyboard` / `visual` / `audio` / `render` / `qa` / `review` |
| state | `queued` / `running` / `blocked` / `failed` / `passed` / `superseded` |
| inputs | 输入对象和 hash 列表 |
| outputs | 输出资产和版本列表 |
| evidence | 测试命令、QA 摘要、人工判断、外部评审 |
| owner | 人、Agent 或系统 |
| failure recovery | 失败记录不可覆盖；重跑产生新 run，并显示差异 |

### PlatformVariant / 平台适配版本

| 字段 | 定义 |
|---|---|
| identity | `variant:<uuid>` |
| platform | 小红书、抖音、B 站、YouTube、TikTok 等 |
| source | ContentWork 或 DraftVersion |
| state | `draft` / `adapted` / `qa_passed` / `staged` / `published` / `recalled` |
| fields | 标题、正文、封面、视频、字幕、标签、平台限制检查 |
| immutable | 生成时输入 hash、平台规则版本、适配时间 |
| failure recovery | 平台规则变化产生新 variant，不直接覆盖旧 variant |

### PlatformRelease / 发布记录

| 字段 | 定义 |
|---|---|
| identity | `release:<uuid>` |
| platform | 目标平台 |
| account | 账号 identity，不存密钥 |
| source | 一个 PlatformVariant |
| state | `planned` / `staged` / `submitted` / `published` / `failed` / `unknown` / `recalled` |
| remote | `remoteWrite=false` 或真实 API 写入记录 |
| receipt | 请求/响应摘要、远程 ID、URL、时间、错误码、重试 key |
| failure recovery | 远程未知时不能标记 published；只能重试或人工确认 |

### MetricSnapshot / 指标快照

| 字段 | 定义 |
|---|---|
| identity | `metric:<uuid>` |
| source | PlatformRelease + 原始导出文件 |
| capturedAt | 平台导出或读取时间 |
| metricWindow | 发布后的时间窗口 |
| metrics | 曝光、观看、点击率、点赞率、收藏率、分享率、涨粉、时长等 |
| provenance | 原始文件 hash、导入命令、列映射、缺失值规则 |
| state | `imported` / `checked` / `superseded` / `conflicted` |
| failure recovery | 列映射不确定时进入 conflicted，不静默导入 |

### Review / 人工验收

| 字段 | 定义 |
|---|---|
| identity | `review:<uuid>` |
| reviewer | 人或外部评审者 |
| scope | 内容、音频、字幕、画面、封面、平台版本或数据 |
| state | `requested` / `in_progress` / `passed` / `changes_requested` / `waived` |
| evidence | 原话、时间码、截图、抽帧、抽听、任务耗时 |
| failure recovery | 新一轮 review，不删除上一轮判断 |

### Decision / 复盘决策

| 字段 | 定义 |
|---|---|
| identity | `decision:<uuid>` |
| source | MetricSnapshot、Review、ResearchClaim 或人工判断 |
| state | `proposed` / `accepted` / `rejected` / `superseded` |
| claim | 观察、解释、下一步行动和置信程度分开存储 |
| failure recovery | 结论被反例推翻时创建新 decision，并链接原 decision |

### AgentProposal / Agent 提案

| 字段 | 定义 |
|---|---|
| identity | `proposal:<uuid>` |
| actor | Agent identity、model/provider、session ref |
| target | 一个目标对象和字段范围 |
| base | stateId、objectId、revision、hash |
| ops | 有边界的操作 |
| state | `staged` / `validated` / `approved` / `rejected` / `conflicted` / `applied` / `duplicate` |
| failure recovery | proposal 永远不直接改 accepted state；冲突必须重新生成 |

### DecisionReceipt / 操作回执

记录导入、批准、拒绝、冲突、重复和远程 staging/publish 的结果。

| 字段 | 定义 |
|---|---|
| identity | `receipt:<uuid>` + idempotency key |
| operation | 操作类型 |
| before/after | revision/hash 和对象摘要 |
| remoteWrite | 布尔值；必须真实反映是否有远程写入 |
| state | `accepted` / `duplicate` / `rejected` / `conflict` / `unknown` |
| immutable | 结果不可编辑，只能追加更正 receipt |

## 4. 事件模型

最小事件集合：

```text
TopicDiscovered
AssetIndexed
ClaimChecked
ContentCreated
DraftVersionCreated
CheckpointStarted
CheckpointBlocked
CheckpointFailed
CheckpointPassed
PlatformVariantCreated
ReleaseStaged
ReleaseSubmitted
ReleasePublished
ReleaseFailed
MetricsImported
ReviewRequested
ReviewCompleted
DecisionCreated
ProposalStaged
ProposalApproved
ProposalRejected
ProposalApplied
ReceiptRecorded
```

每个事件必须包含：

```text
id
at
actor
source
objectId
beforeRevision / afterRevision
beforeHash / afterHash
inputRefs
outputRefs
```

## 5. 状态机规则

1. 状态转换只能由明确事件触发；
2. `published` 必须有真实远程 receipt 或人工确认记录，staging 不能触发；
3. `passed` 必须有 QA 或 review evidence；
4. 版本内容不可原地覆盖；
5. 原始资产 hash 变化必须产生 `changed` 状态，不自动绑定新文件；
6. 任何 Agent proposal 都必须经过 base revision/hash 校验和人工批准；
7. 失败和冲突保留在历史中，不能通过删除记录制造“成功”；
8. 复盘结论必须把观察、解释和行动分开，不能把相关性直接写成因果。
