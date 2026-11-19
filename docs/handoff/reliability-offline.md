# 任务：离线与可靠性收尾（reliability-offline）

依据：`docs/audit/quality-baseline.md` 剩余问题 #7、#8、#13、#15、残留锁（P2）、自动恢复回退到陈旧 revision（P1）。前后端都由 Codex 做，Claude 验收。

## 行为规格

**R1 整批截止时间（#15）**
- 每个「用户发起的一次操作」有一个总截止时间，而不只是每个请求的超时。默认：粉丝/作品批量刷新 60 s 总时长、单请求 15 s；DeepSeek 快搜/读网页 30 s，普通生成 90 s，深研 300 s（保持），OpenAI-compatible 生成显式 60 s。数值放在一个集中常量里（`IntegrationHTTP` 附近），不散落各处。
- 到达截止时间：停止发起后续请求，已成功的账号照常保留，返回部分结果报告 `{succeeded, failed, skippedByDeadline}`；UI 状态行显示「已更新 3 个，2 个超时未完成，可稍后重试」这类一句话，不弹窗。
- 断网（`NSURLErrorNotConnectedToInternet` / `cannotConnectToHost` 等）第一次出现后，同一批剩余请求立刻跳过，不再逐个等超时。
- 所有长操作可取消；取消后不写入半截结果。

**R2 Swift/JS canonical 浮点一致（#7）**
- 让 `canonical-json-v1` 中的浮点数在 Swift 与 `core/handoff.js` 产生完全相同的字节。推荐：Swift 侧用最短往返表示（与 JS `Number.prototype.toString` 一致的 shortest round-trip），不依赖 `JSONSerialization` 的格式化。不改规则含义；若必须改 JS 侧，同步改测试。
- 新增跨语言测试覆盖：0.1、0.2+0.1、1e21、1e-7、-0、整数值浮点（1.0）、大整数。`test-native.sh` 的 native/JS 比对要包含这些。
- 已有磁盘 state 读入后 hash 校验不能因此报损坏（旧 hash 与新算法不同时按迁移处理，写明策略）。

**R3 并发写者不丢编辑（#8）**
- 落后写者遇到「状态已被另一个进程更新」时：自动 reload，若冲突字段与对方改动不重叠则把本地编辑重放后再保存一次；重叠则保留本地编辑到 draft buffer，返回失败并让 UI 显示「另一个窗口改了同一条内容，你的修改已留作草稿」。不静默覆盖对方。
- 自测：两进程同条不同字段 → 两边都保留；同条同字段 → 一方成功、一方草稿可恢复。

**R4 不卡主线程的本地 IO（#13）**
- 本地图片读入/缩略图、CSV 解析、文本文件导入、抽帧放到后台队列；主线程只拿结果。UI 先显示「正在读取…」（超过 150 ms 才显示，避免闪烁）。
- 探针：500 MB 视频抽帧、50 MB CSV、20 MB 图片，主线程单次阻塞 < 50 ms。

**R5 残留锁（P2）**
- 打开工作区时，锁文件若持有者进程已不存在（记录 pid + 启动时间，pid 不在或启动时间不符）就清理；仍存活则保持现有行为。
- `killTrials` 后重启不再残留锁。

**R6 自动恢复不回退（P1）**
- 主 state 损坏自动从备份恢复时，选 revision 最高且 hash 校验通过的备份；同时检查 journal / events 尾部能否把 revision 补到更新的值。恢复后状态行明确说明「已从 r12 备份恢复，最近 2 次修改无法找回」这类事实，并保留原坏文件。

## 约束

- 保存失败语义（返回 Bool、`lastPersistWarning`、draft buffer）、性能目标（`perf-large-workspace.md` 表中数字）不得回退；`run-baseline.sh` 5000 档复跑并给出数字。
- `macos/Core/` 不 import AppKit。测试不得调用真实付费 API，只用 mock / loopback。
- 不碰真实 `~/Library/Application Support/MediaWorkbench`。

## 可改

`macos/Core/**`、`macos/Services/**`、`core/**`、`macos/App/*SelfTests*.swift`、`macos/App/IntegrationSelfTests.swift`、`test/**`、`macos/test-native.sh`、`macos/build-app.sh`；UI 只允许改状态行文案接线（`macos/UI/FollowerDashboard.swift`、`macos/UI/IntegrationToolsWindow.swift`、`macos/UI/AccountsWorkspaceView+CSVImport.swift`、`macos/UI/MediaReviewWorkspaceView*.swift`）和本文件「Codex 报告」。

## 禁止碰

`sidecar/**`、`bin/**`、`macos/schema/**`、其余 `macos/UI/**`。不提交，不回退已有改动。不要用 `layer.backgroundColor = ….cgColor`。

## 验收命令

```bash
bash macos/build-app.sh
bash macos/test-native.sh
(cd sidecar && npm test)
bash test/quality/run-baseline.sh
```

## 完成标准

R1–R6 每项写：做了什么、对应自测名、实测数字（R1 断网整批耗时、R4 主线程最大阻塞）。没做到的写原因和下一步。

## Codex 报告

2026-11-19（北京时间）。四条验收命令均退出 0：`bash macos/build-app.sh`、`bash macos/test-native.sh`、`(cd sidecar && npm test)`（9/9）、`bash test/quality/run-baseline.sh`（输出另存 `test/quality/out/reliability-offline.json`）。未调用真实付费 API 或使用真实工作区数据。

- **R1**：统一各操作总时限和粉丝/作品单请求时限；到期保留成功项，断网短路，取消不写入半批数据。`refresh-deadline-offline-cancellation`：模拟断网整批 **0.068 ms**，实际发 2 个请求，跳过后续 2 个；另通过 100 ms 模拟截止和主动取消。粉丝页可取消；创作台生成已有取消接口，未接按钮（不在允许修改的 UI 内）。
- **R2**：Swift 与 JS 使用相同的最短往返数字表示。`native-js-canonical-floats` 逐字节通过；`canonical-hash-migration` 验证旧哈希匹配时按迁移处理，重存新哈希并增加一个 revision，不把旧状态判成损坏。
- **R3**：过期写者重读后只重放不重叠字段，最多重试一次。`raceDisjoint` 两边修改均保留；`race` 同字段仅一方保存，另一方收到提示并能恢复草稿。标题等通用字段已验证存储层恢复，未新增界面入口。
- **R4**：账号 CSV 解析与预览、审片文本/图片读取和抽帧移到后台，读取超过 150 ms 才提示；列表缩略图后台解码。`largeLocalIO` 主线程最大阻塞：50 MB CSV **2.77 ms**、21.7 MB 图片 **3.32 ms**、500 MB 合成 MP4 **45.29 ms**（均 <50 ms，视频为可抽帧的大小夹具）。未获准修改的旧封面上传入口仍同步；后续应将它们接入异步服务。
- **R5**：按 PID 和进程启动时间清理陈旧锁，保留存活锁。`lock-pid-start-reuse` 通过，`killTrials` 重启后 **0/16** 残留。
- **R6**：从通过哈希校验的最高 revision 恢复，原坏文件另存。`checkpointRecovery` 恢复到最新 r1；`revisionRecovery` 跳过损坏的更高版本，恢复 r1，并据 journal/events 报告 1 次已记录修改不可找回（日志不含正文，不能重放）。恢复结果已写入状态消息；冷启动时现有界面会忽略初始状态消息，仍需在获准后接入启动提示。
- **5000 条基线**：单条编辑 p95 **84.27 ms**；重载中位/最慢 **47.46/48.20 ms**；工作区最慢切换 **45.06 ms**，复盘详情主线程 **49.10 ms**；100 次编辑后备份目录 **11 份 / 192,857,786 字节**；全量 `verify` **3.14 s、0 问题**，Swift/JS 状态哈希一致。均在交接性能门槛内。

