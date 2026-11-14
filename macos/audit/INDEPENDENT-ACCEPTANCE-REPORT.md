# MediaWorkbench 独立验收报告

日期：2026-11-12  
验收对象：`dist/MediaWorkbench.app` 及 `macos/test-native.sh` 纵切回放。  
运行环境：macOS；Universal `arm64 + x86_64`；ad-hoc signed。

## 结论

当前版本已经成为独立于 DSH/WebView/本地 Web server 的原生 macOS 本地优先工作台，并完成了第一条可回放的内容生产纵切：

`原始目录 → 后台扫描 → 逐文件关系确认 → linked asset index → draft/source version → changes_requested / passed review → 输入 hash 复核 → platform variant → 本地 staging → accepted/duplicate receipt`

自动化和独立验收者复核均通过。这个结论只覆盖本地索引、审阅和 staging 边界。真实平台发布、真人陌生用户可用性、Apple notarization、JS v1/native v2 全量兼容仍未证明。

## 独立验收结果

独立验收者在隔离 HOME/root 执行 `macos/test-native.sh`，未写入项目和原始 `AIContentPipeline`。最终输出：

```text
independent-runtime: PASS
native-source-scan: PASS
native-self-test: PASS
native-state: PASS
content-review-history: PASS
content-import-review-stage: PASS
content-changed-input-gate: PASS
content-quarantine-gate: PASS
schedule-metric: PASS
platform-stage: PASS
proposal-replay: PASS
backup-recovery: PASS
native-suite: PASS
```

同一验收脚本在全新临时 HOME 下也通过。脚本会在没有普通 item 时建立最小本地 seed，避免把已有用户状态误当成前置条件。

## 已验证行为

- 扫描在 detached task 中执行，使用 1 MiB 分块 SHA-256，不把目录媒体复制进 app storage。
- 每个文件保存 `relativePath`、`sourcePath`、role、media type、bytes、mtime、sha256、storage mode 和 sourceRef。
- UI 逐文件显示原始路径和 hash tooltip，并允许调整 role，做 `accepted`、`quarantined` 或 `skipped` 决策。
- 隔离/跳过和扫描缺口会写入 mapping/scanErrors，并阻止 review 通过和 staging。
- scan preview 不改变 accepted state；用户确认后通过单次 `persist` 写入 asset、mapping、content record、episode projection、source draft version 和 import receipt。
- `changes_requested` 会保留 review 历史，staging 继续阻塞；`passed` 会独立记录 QA/review，并保持 staging 直到真实生成本地包。
- staging 重新读取并 hash linked inputs；缺失或变化时返回失败，accepted state revision/hash 保持不变。
- package manifest 回指 `draftVersionId`、`platformVariantId`、review IDs、asset sourceRef/sha256/bytes、inputHash 和 packageHash。
- 相同输入、平台和 variant 的重复 staging 使用同一 idempotency key，revision 不变，只追加 duplicate receipt；输入改变会被拒绝。
- `remoteWrite=false` 始终保留；本地 `staged` 不允许通过普通编辑动作伪装成 `published`。
- 新导入内容同时写入 `contentRecords` 和 `episodes` projection，dashboard、详情和发布读取同一 content ID/title。
- 原有迁移、指标、排期、proposal replay、备份恢复路径继续通过。

## 自动化覆盖的边界

`test-native.sh` 使用临时 root 验证：

- 递归目录、未知扩展、隐藏文件和可创建时的符号链接缺口；
- exact relativePath、role、decision、bytes、sha256、sourceHash 和 linked storage；
- review 前阻塞、changes requested 历史、通过后 staging；
- 隔离文件阻塞；
- 外部文件变更阻塞且 revision/stateHash 不变；
- package inputs、packageHash、accepted/duplicate receipts、单包和 revision 幂等；
- native/JS hash、schema v2、schedule/metric、proposal replay、backup recovery；
- 空 HOME 自举普通 item 后的完整回放。

`npm test` 5/5 通过。`lipo -info` 确认 app 含 `x86_64 arm64`；`codesign --verify --deep --strict` 通过。

## 尚未完成的验收

- 目前没有真实陌生创作者在 GUI 中完成任务的录屏、耗时、误解和回退记录；独立验收者是自动化/代码审查，不替代真人用户测试。
- 当前 mapping UI 允许逐文件 role/decision，但还没有针对复杂目录的 checkpoint candidate、内容对象多选关系和可视化证据面板。
- review evidence 当前是本地用户输入的备注；还没有视频时间码、抽帧、抽听、手机检查等专用 evidence block。
- JS core schema 1、native envelope 2 和目标 v3 仍需要一份正式兼容矩阵与 import-only migration contract；当前 native accepted state 已成为纵切写入源，但旧 DSH 约束文档仍需同步。
- receipt 仍是 state persist 后追加的 NDJSON，崩溃发生在两步之间时需要后续 pending marker/恢复设计。
- 真实平台 API、remote readback、线上 publication receipt、指标原始导出和 Developer ID notarization 仍需凭证和独立环境。

## 交付物

- [Universal 应用压缩包](../../dist/MediaWorkbench-universal.zip)
- [原生源码](../MediaWorkbenchApp.swift)
- [目录扫描器](../SourceDirectoryScanner.swift)
- [逐文件关系确认器](../ContentImportReviewController.swift)
- [原生回放套件](../test-native.sh)
- [证据矩阵](EVIDENCE-MATRIX.md)
- [原始证据审计](RAW-EVIDENCE-AUDIT.md)
- [产品研究](PRODUCT-RESEARCH.md)
- [领域模型](DOMAIN-MODEL.md)
- [产品方案](PRODUCT-PROPOSAL.md)

## 最终边界

这版可以被称为“带本地 staging 的原生内容生产索引原型”，因为本地 provenance、人工门禁、失败拒绝和回执已经可重复验证。它还不能被称为已经完成平台发布闭环或经过真人用户验收的生产系统。
