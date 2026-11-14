# MediaWorkbench 证据矩阵

日期：2026-11-12  
范围：原始审计、产品研究、最小原生纵切和当前独立回放。  
证据等级：A = 原始文件/可重复脚本；B = 源码或机器可读契约；C = 人工整理或推断；U = 尚未取得。

| 结论 / 要求 | 证据 | 等级 | 当前状态 |
|---|---|---:|---|
| 工作区完整文件面已登记 | `macos/audit/raw-inventory.json`；media-workbench、native state、DSH legacy state 逐文件 hash；AIContentPipeline 扩展名/路径盘点 | A | 已完成 |
| 真实内容生产材料存在 | `AIContentPipeline/VibeKnowledge/skia_episodes`：18,164 文件、约 50.7 GB；含 Markdown、视频、音频、字幕、封面和日志 | A | 已确认 |
| 原生 state 不是完整真实生产样本 | native state 20 items、20 episodes、12 metrics；assets/draftVersions/generationRuns 为 0 | A | 已确认 |
| DSH 与 native schema 存在冲突 | JS `CORE_SCHEMA_VERSION=1`；native state/schema=2；`REVISION.md` 仍称 DSH Host 为唯一 writer | B | 已记录，尚未完成全量兼容迁移 |
| 目标用户已收窄 | `AGENTS.md`、排班、交接、复盘、总稿和发布流程共同指向研究型科普创作者/小团队 | A/B | 已形成候选结论，真人访谈未完成 |
| 核心任务已定义 | `PRODUCT-RESEARCH.md`：从真实目录到可审阅、可追溯、可 staging 的内容链 | C（由 A/B 推断） | 已形成方案 |
| 领域对象已定义 | `DOMAIN-MODEL.md`：Topic、SourceAsset、ResearchClaim、ContentWork、DraftVersion、CheckpointRun、PlatformVariant、Release、MetricSnapshot、Review、Decision、Proposal、Receipt | C（方案） | 已完成模型草案 |
| 产品信息架构已定义 | `PRODUCT-PROPOSAL.md`：Queue、Production Chain、Content Record、Review & Staging | C（方案） | 已完成方案门 |
| 原始目录扫描不复制媒体 | `SourceDirectoryScanner.swift`；`storageMode=linked`；隔离回放检查 root/assets 不产生复制文件 | A/B | 已实现并通过回放 |
| 大目录使用流式 hash | `SourceDirectoryScanner.streamHash`；每次 1 MiB chunk | B | 已实现 |
| 扫描与 accepted state 写入分离 | `scanContentDirectory` 后保存 pending preview；UI 弹出确认；`confirmContentImport` 才调用 persist | B | 已实现 |
| 目录索引写入 provenance | 记录 sourceRoot/sourcePath/relativePath/mtime/bytes/mediaType/sha256/sourceRef | B | 已实现 |
| 内容关系不是自动静默绑定 | `ContentImportReviewController` 逐文件显示路径/role/hash/决策；接受、隔离、跳过写入 mappings；取消时 accepted state 不改变 | B | 已实现；仍需陌生用户验证是否易懂 |
| 内容链有 review/QA gate | `recordContentReview` 分开写 QA/review；支持 `passed` 与 `changes_requested`，staging 保持 blocked；`stageRelease` 阻止未通过内容 | B | 已实现 |
| staging 前重新校验文件 hash | `stageRelease` 对 linked assets 检查存在性和 SHA-256 | B | 已实现 |
| staging 明确 remoteWrite=false | `LocalPlatformAdapter`、publication package 和 receipt | B | 已实现 |
| staging receipt 可追溯 | staging package 和 receipt 包含 contentId、draftVersionId、platformVariantId、输入 asset hashes、inputHash、packageHash、idempotencyKey、stateId、revision、afterHash、capturedAt、remoteWrite | B | 已实现；receipt 与 state 仍不是同一事务，需要后续强化 |
| 旧内容兼容 staging | 未导入 contentRecord 的旧 item 保持原行为；`reconcileEpisodeProjection` 为新建/旧 item 补齐 episodes 投影；现有回放仍通过 | A/B | 已确认 |
| native source scanner 回放 | `macos/test-native.sh` 输出 `native-source-scan: PASS`；fixture 覆盖递归文件、未知扩展、隐藏文件和可创建时的符号链接缺口 | A | 已完成 |
| 原始目录→review→staging 回放 | `macos/test-native.sh` 输出 `content-review-history: PASS`、`content-import-review-stage: PASS`、`content-changed-input-gate: PASS`、`content-quarantine-gate: PASS`；逐项断言 relativePath、role、decision、bytes、SHA-256、sourceHash、linked asset、退回历史、输入变化、隔离文件和 staged release | A | 已完成 |
| 迁移/hash/故障/提案回放 | `native-suite: PASS`；native/JS hash、schedule/metric、proposal replay、backup recovery | A | 已完成 |
| JS core 回归 | `npm test`：5/5 通过 | A | 已完成 |
| Universal binary | `lipo -info` 已在前一轮验证 arm64 + x86_64；最终打包需再次执行 | A | 待最终构建确认 |
| 新用户任务测试 | `macos/test-native.sh` 在全新临时 HOME 下会自建普通 item 并通过完整回放；独立验收者复核退出码 0 | A/B | clean-room 自动化已完成，真人陌生用户验证仍未完成 |
| 独立 UX/产品评审 | 独立新上下文指出逐文件关系、review 状态、provenance、幂等和可发现性缺口；其中关系/provenance/幂等/可发现性已修复，仍需真人任务验证 | B | 已完成一次独立评审，真人验证未完成 |
| 真实平台 API 发布 | 当前 adapter 只做本地 staging | B | 未完成，不能宣称已发布 |
| 完整平台原始导出与线上 receipt | 当前有小红书汇总和部分发布记录，但原始导出/每条线上链接未全量取得 | A/C | 未完成 |
| Developer ID notarization | 当前 ad-hoc 签名；无 Apple Developer 凭证 | B | 未完成 |

## 当前不能声称已经证明的结论

- 不能声称陌生创作者能自然理解当前 UI；
- 不能声称原始目录自动映射关系全部正确；
- 不能声称真实平台已发布成功；
- 不能声称指标变化由某个标题、封面或机制造成；
- 不能声称 JS schema 1 和 native schema 2 已经完成统一兼容；
- 不能声称 staging receipt 和 state 写入已经具备单事务保证；
- 不能声称已完成 Developer ID 分发和 notarization。

## 下一轮独立验收

1. 让未参与实现者从一个真实内容目录开始，完成扫描确认、查看链、完成 review、生成 staging；
2. 记录耗时、误解、回退和是否需要解释 schema；
3. 让独立 UX 评审阅读当前 UI 和任务结果；
4. 在 clean-room root 复现迁移、目录变更、缺失文件、stale hash、review gate 和 staging receipt；
5. 再决定是否扩展 PlatformVariant、MetricSnapshot 导入和真实远程 adapter。
