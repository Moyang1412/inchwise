# 任务：不丢工作（no-lost-work）

依据：`docs/audit/quality-baseline.md` 的优先问题 #1、#2、#4、#5、#9。

## 目标

1. 保存失败时绝不显示「已保存」；调用方能拿到成功或失败。
2. state 已写盘、只是事件日志写不进去时，算保存成功并给出警告，不报「保存失败」。
3. 启动时，有效的 state 不能因为事件日志不可写就被隔离、回退到旧备份。
4. 编辑中的文字（防抖窗口内、未点「添加批注」的批注、粉丝复盘草稿）在崩溃或被杀后能恢复。

## 接口（Codex 实现）

### B1. 变更方法返回成功与否

```swift
@discardableResult
func update(item: ContentItem, notifyObservers: Bool = true) -> Bool   // 持久化失败返回 false；errorMessage 行为保持现状
```

找出 `WorkspaceDetailController.commitActiveEdits()` 和 `InspectorAndPalette.commitPendingEdits()` 调用链里所有会写盘的 store 方法（UI 文件只读，用来找调用点），凡是现在吞掉错误、返回 Void 的，都改成 `@discardableResult ... -> Bool`，语义同上。在 Codex 报告里列出改了哪些方法。不要改方法名和参数。

### B2. 事件追加失败不算保存失败

`persist(reason:receipt:)`：`state.json` 原子写成功后，如果 `appendEvent` / `appendReceipt` 失败：
- 不 throw；保留 pending journal，下次启动由 `recoverPendingEvent` 补写（现有逻辑）；
- 设置新属性 `var lastPersistWarning: String?` 为 `"已保存。操作记录暂时写不进去，下次启动会自动补写。"`；
- 下一次完整成功的 persist 把它清回 nil。

`state.json` 本身写失败时，行为和现在一样（throw）。

### B3. 启动时不隔离有效 state

`WorkspaceStore.swift` 的启动 `catch` 分支（约 `:120`–`:135`）：只有 `state.json` 读不出来、JSON 无效或 hash 校验失败时，才隔离到 `corrupt-*` 并从备份恢复。如果 state 有效，只是 `recoverPendingCommit` / `recoverPendingEvent` 失败（比如事件日志不可写）：
- 照常加载这份 state，不移动文件，保留 journal；
- `errorMessage = "操作记录无法写入（<原始错误>）。内容已正常加载，修复后重启会自动补写。"`。

### B4. 编辑缓冲（崩溃恢复）

```swift
struct DraftBuffer: Equatable {
    let key: String
    let text: String
    let savedAt: Date
}
extension WorkspaceStore {
    /// 原子写 <root>/drafts/<key 的 sha256>.json（内含 key/text/savedAt）。不做备份、不算 state hash、不写事件。
    /// 100 KB 文字在本机 < 5 ms。权限与 state 文件一致（securePermissions）。
    func writeDraftBuffer(key: String, text: String) throws
    func clearDraftBuffer(key: String)            // 文件不存在时静默
    func pendingDraftBuffers() -> [DraftBuffer]   // 读出全部；坏文件跳过并留在原地
}
```

key 约定（前端使用，后端只当不透明字符串）：`item:<id>:body`、`item:<id>:audienceMyth`、`item:<id>:coreHook`、`review-note:<itemID>`、`follower-note:<scope>`。

`drafts/` 不进 `state.json`、不进备份、不参与 handoff 哈希。

## 可改目录（Codex）

`macos/Core/**`、`macos/Services/**`、`macos/App/*SelfTests*.swift`、`macos/App/IntegrationSelfTests.swift`、`test/quality/**`（可补探针）。

## 禁止碰

`macos/UI/**`、`macos/App/MainSplitViewController.swift`、`macos/App/CutLoomApp.swift`（AppDelegate 的退出逻辑这次由 Claude 改）、`sidecar/**`、`core/**`、`bin/**`。不提交，不回退任何已有改动。

## 自测必须覆盖

1. 目录 `chmod 0500` 后 `update(item:)` 返回 false，磁盘不变。
2. `events.ndjson` 换成目录：persist 不 throw，`lastPersistWarning` 非 nil，state 已是新 revision；恢复后重启补写一次事件、不重复。
3. 事件日志**持续**不可写时重启：state 保持新 revision，没有新的 `corrupt-*`，`errorMessage` 含「操作记录无法写入」。
4. `state.json` 真坏（截断 JSON）时，仍按原逻辑从备份恢复。
5. draft buffer：写、读、覆盖、清除、坏文件跳过；写入后重开 store 仍能读到；不改变 state hash。
6. `bash test/quality/run-baseline.sh` 中 `reliability.eventStillDenied` 与 `reliability.deniedEditor`（store 层部分）的结果从失败变为通过，在报告里给出前后对比。

## 验收命令

```bash
bash macos/build-app.sh
bash macos/test-native.sh
(cd sidecar && npm test)
git status --short macos/UI macos/App/MainSplitViewController.swift macos/App/CutLoomApp.swift sidecar core bin
```

## 完成标准

命令全部通过；接口与本文一致；报告写清改动文件、B1 涉及的方法清单、前后对比数字和遗留问题。

## 前端（Claude，后端完成后做）

- `StudioWorkspaceView`：`update` 返回 false 时显示错误，不调用 `markSavedStatus`；有 `lastPersistWarning` 时显示它。
- `MainSplitViewController.flushAllPendingEdits()` 返回 Bool；切换条目或工作区前如果失败，弹窗：重试 / 放弃改动 / 取消。
- `CutLoomApp.swift`：`applicationShouldTerminate` 先提交编辑，失败时弹同样的选择。
- 编辑时写 draft buffer（节流约 150 ms），保存成功后清除；审片未添加的批注、粉丝复盘草稿也写。启动时有和已保存内容不同的 buffer，顶部提示「发现 N 处未保存的文字」：恢复 / 丢弃。

## Codex 报告

2026-11-19：B1–B4 后端完成，等待前端接入；未提交，未回退已有改动。

### 改动与接口

- `macos/Core/WorkspaceStore.swift`：条目保存返回结果；启动先验证 `state.json`，日志补写失败时加载原 revision、保留 journal，并在 `errorMessage` 显示原始错误。截断 JSON 和哈希不匹配仍走隔离与备份恢复。
- B1 改为 `@discardableResult ... -> Bool` 的完整清单：`update(item:notifyObservers:)`、`addPackagingOption(itemID:label:title:coverText:hookText:ratio:)`、`addStoryboardShot(itemID:shotType:visual:voice:seconds:assetHint:)`、`saveStyleCard(name:summary:tone:opening:avoidCSV:)`。名称和参数不变。排期的 `upsertPlatformVariant(itemID:platform:title:body:tags:)` 原本就返回成功或失败文案，本次保留其 `String` 接口。
- `macos/Core/WorkspaceStore+Persistence.swift`：原子写入状态后即更新内存快照；追加事件或回执失败只设置 `lastPersistWarning`。连续保存不会覆盖尚未补写的已提交记录；补写按 ID 去重，完整保存后清除警告。`macos/Core/WorkspaceStore+Workflow.swift` 将包装、分镜和风格卡的保存结果传回调用者。
- `macos/Core/WorkspaceStore+DraftBuffer.swift`：增加草稿写入、读取和清除；按 key 的 SHA-256 命名，目录 `0700`、文件 `0600`，坏文件跳过并保留，不改状态、备份或事件。最终两次原生自测的 100 KB 覆盖写入耗时为 **0.968 ms / 1.010 ms**。
- `macos/App/CutLoomSelfTests.swift`、`macos/App/CutLoomSelfTests+NoLostWork.swift` 增加故障和草稿回归测试；`test/quality/QualityProbe.swift`、`test/quality/run-baseline.mjs`、`test/quality/run-baseline.sh` 增加明确的通过断言及独立报告输出路径。

### 验收与基线

| 探针 | 修改前 | 修改后 |
| --- | --- | --- |
| `reliability.eventStillDenied` | 重启 revision `1 → 0`，误隔离 `1` 份有效状态 | **通过**：`1 → 1`，误隔离 `0` 份，正文和哈希有效，journal 保留，提示「操作记录无法写入」 |
| `reliability.deniedEditor`（store） | `update` 无返回值；未落盘，revision `0 → 0` | **通过**：`update == false`，有保存错误，revision `0 → 0` 且磁盘哈希不变；原生测试另核对了文件字节不变 |
| `reliability.eventDenied` | 状态已写到 revision `1`，调用方却收到「保存失败」 | **通过**：返回 `true` 并给出补写警告；修复权限后，事件数从 `2 → 3 → 3`（连续两次重启），无重复 |

- `bash macos/build-app.sh`（临时输出目录）、`bash macos/test-native.sh`（使用同一构建）、`(cd sidecar && npm test)`（9/9）、`bash test/quality/run-baseline.sh`（独立输出）均退出 `0`。基线对比：`test/quality/out/baseline.json` → `test/quality/out/no-lost-work-final.json`。
- 按验收命令检查受保护目录：`git status --short` 前后一致，已跟踪文件的 diff、未跟踪文件的 SHA-256 前后一致。`git diff --check` 通过。

### 遗留

- 前端尚未接入这些返回值、补写警告和草稿缓冲。探针仍能看到写盘失败时编辑器显示「已保存」；切换及退出保护、草稿恢复提示也留给前端验收。
- 5,000 条数据的全量 `verify` 探针前后都触发已有的 20 秒预算（约 `20.012 s → 20.014 s`）；基线脚本完成，后端可靠性断言通过，不代表该性能问题已解决。

---

## 第二阶段：前端接入（Codex 实现，Claude 验收）

后端接口已就绪（见上方报告）。本阶段由 Codex 改前端，Claude 做视觉和交互验收。

### 可改

`macos/UI/**`、`macos/App/MainSplitViewController.swift`、`macos/App/CutLoomApp.swift`（只改 AppDelegate 生命周期和菜单，不动 CLI 分支）、`macos/App/*SelfTests*.swift`、本文件末尾的「Codex 前端报告」。

### 禁止碰

`macos/Core/**`、`macos/Services/**`（除非发现后端缺陷：先停下，在报告里写清楚，不要自己改）、`sidecar/**`、`core/**`、`bin/**`。不提交，不回退已有改动。

### 行为规格

**F1 保存状态如实显示**
- `StudioWorkspaceView` 等所有调用 `update` / `addPackagingOption` / `addStoryboardShot` / `saveStyleCard` 的地方：返回 false 时不调用 `markSavedStatus`；状态文字改为「未保存：<store.errorMessage>」，用 `NSColor.systemRed`。
- 返回 true 且 `store.lastPersistWarning != nil` 时显示该警告，用 `NSColor.systemOrange`；否则保持现有「已保存 · 时间」。

**F2 切换前拦截**
- `WorkspaceDetailController.commitActiveEdits()`、`InspectorView.commitPendingEdits()`、`MainSplitViewController.flushAllPendingEdits()` 返回 `Bool`（`@discardableResult`）。
- 切换条目、切换工作区之前 flush；失败时弹 `NSAlert`（作为窗口 sheet）：
  - 标题「有改动没有保存」，正文为 `store.errorMessage`；
  - 按钮依次：「重试」（默认，回车）、「放弃改动」、「取消」（Esc）。
  - 重试：再 flush，仍失败就再弹；放弃：清除该条目的 draft buffer，编辑器重新读已保存内容，然后继续切换；取消：留在原处，列表选中项恢复为原条目。

**F3 退出拦截**
- `applicationShouldTerminate`：先 flush；失败时用 F2 同样的弹窗；取消返回 `.terminateCancel`，放弃返回 `.terminateNow`。`applicationWillTerminate` 里不再重复提交。

**F4 编辑缓冲与恢复**
- 写入：创作台的正文、受众误区、钩子，审片里还没点「添加」的批注输入框，粉丝看板的一句话复盘输入框；每次文字变化节流约 150 ms 调 `writeDraftBuffer`，key 按上方约定。写失败静默（不打断输入）。
- 清除：对应内容成功保存（或批注已添加、复盘已保存、用户选了放弃）后调 `clearDraftBuffer`。
- 恢复：启动后主窗口出现时读 `pendingDraftBuffers()`。条目字段的 buffer 与已保存值相同时直接清除；不同的计数。计数 > 0 时在「今天」页顶部（标题下方）显示一条横幅：「发现 N 处上次没保存的文字」+「恢复」「丢弃」。
  - 恢复：条目字段写回条目并保存（走 `update`，失败按 F1 显示）；批注和复盘草稿填回对应输入框（视图未加载时，在下次打开该视图时填回）。成功后清除 buffer、隐藏横幅。
  - 丢弃：弹确认「丢弃后无法找回」，确认后清除全部 buffer。
  - 对应条目已被删除的 buffer：恢复时跳过，丢弃时清除，横幅文案不计入。

### 自测必须覆盖

在 `macos/App/` 新建或扩展 UI 自测（headless，不弹真实窗口；弹窗用可注入的决策函数替代 `runModal`）：
1. 目录不可写时 Studio 的状态文字不含「已保存」，含「未保存」。
2. flush 失败时切换条目被拦截；选「取消」后 `store.selectedID` 不变；选「放弃」后切换成功且 buffer 被清。
3. 写入 buffer 后重建 store 和主界面：横幅出现且计数正确；「恢复」后条目正文等于 buffer 内容且 buffer 已清。
4. `--verify-ui` 仍为 `ok: true, issueCount: 0`（横幅出现时也要跑一次）。

### 验收命令

```bash
bash macos/build-app.sh
bash macos/test-native.sh
bash test/quality/run-baseline.sh   # deniedEditor 的 UI 部分应转为通过
git status --short macos/Core macos/Services sidecar core bin
```

## Codex 前端报告

2026-11-19：**第二阶段阻塞，未实现、未验收。** 按本阶段约定，发现后端缺陷后停止前端改动；只更新本报告。未提交，未回退已有改动。

### 已复现的阻塞

在独立临时工作台创建两条内容，选中非首条，将根目录权限设为 `0500`：

- **F2：失败回滚会改变选中条目。** `macos/Core/WorkspaceStore.swift:277` 的 `update(item:)` 返回 `false` 前调用 `reloadFromDiskAfterFailure()`；`macos/Core/WorkspaceStore+Persistence.swift:104` 重载后无条件将 `selectedID` 设为首条。探针确认写盘失败时、在作出任何弹窗选择之前，选中条目已变。建议回滚时保留仍存在的原选中 ID。
- **F4：批注写盘失败仍发布成功状态。** `macos/Core/WorkspaceStore+Workflow.swift:57` 的 `addReviewNote` 忽略 `update` 的返回值，仍设置「已添加审片批注」，且不返回保存结果。探针确认批注数、revision 均不变，`errorMessage` 是「保存失败：无法创建工作台写入锁」，但 `statusMessage` 仍称已添加。前端不能据此安全清除输入和草稿缓冲。建议返回保存结果，只在成功时发布成功状态。

### 现状验收

- `bash macos/build-app.sh`、`bash macos/test-native.sh` 均退出 `0`。现有 `--verify-ui` 校验通过（`ok: true, issueCount: 0`）；未实现横幅，未运行有横幅的用例。
- `bash test/quality/run-baseline.sh` 退出 `0`；脚本只断言该探针的 store 部分。`deniedEditor.storePassed = true`，写盘失败、正文未落盘、revision 保持 `0`，但 UI 仍显示「已保存 · 02:12:07」，**F1 未通过**。5,000 条的全量 `verify` 仍超过 20 秒预算（约 20.014 秒）。完整输出：`/tmp/cutloom-front-accept.suXNwB/baseline.json`；故障探针输出：`/tmp/cutloom-front-accept.suXNwB/fault.log`。
- `git status --short macos/Core macos/Services sidecar core bin` 前后一致；受保护目录的已跟踪 diff 和未跟踪文件 SHA-256 前后一致。`git diff --check` 通过。构建和基线输出均放在临时目录，未覆盖现有 `dist-next` 或基线报告。

后端修复上述两项后再继续 F1–F4，补齐指定的 headless 回归测试，并交 Claude 做视觉与交互验收。

---

## 第二阶段补充授权（Claude，2026-11-19）

上面报告的两个阻塞确认是后端缺陷。本轮允许 Codex 在 `macos/Core/**` 内**只**修这两处，然后继续完成 F1–F4：

1. `reloadFromDiskAfterFailure()`：重载后如果原 `selectedID` 对应的条目仍存在，保留它；不存在才回落到首条。
2. `addReviewNote(...)`：改为 `@discardableResult ... -> Bool`，只有保存成功才设置「已添加审片批注」；失败时不改 `statusMessage`，返回 false。

两处都要补原生自测。其余 `macos/Core/**`、`macos/Services/**` 仍禁止改动。完成后在「Codex 前端报告」下追加「第二轮」结果。

### 第二轮（2026-11-19）

两处授权的后端修复和 F1–F4 已完成，自动验收通过。真实窗口的视觉与交互验收仍由 Claude 完成。未提交，未回退已有改动。

- **后端**：`WorkspaceStore+Persistence.swift` 在失败回滚后保留仍存在的原选中条目，否则选首条；`WorkspaceStore+Workflow.swift` 的 `addReviewNote` 返回 `Bool`，只在写盘成功后更新成功状态。原生自测覆盖拒写时选中项、审片批注和状态不变。未改其余 Core 或 Services 文件。
- **F1**：保存失败显示红色「未保存」并保留输入；状态已落盘、仅事件日志补写失败时显示橙色警告；普通成功保留保存时间。
- **F2–F3**：切换条目、工作区和退出前先提交编辑。失败时由窗口 sheet 提供重试、放弃或取消；取消保持原条目与输入，放弃清除草稿并重读已保存内容。退出等待 sheet 决策，终止回调不再重复提交。
- **F4**：正文、受众误区、钩子、未提交的审片批注和一句话复盘约每 150 ms 写草稿。启动横幅只计入可恢复且不同于已保存内容的草稿；恢复会写回条目字段或填回批注和复盘输入框。填回输入框不等于保存，磁盘草稿保留到显式保存或放弃，避免再次崩溃时丢字。丢弃需确认，并清理孤立草稿。

**验收证据**

- `bash macos/build-app.sh` 退出 `0`，产物包含 `x86_64` 和 `arm64`；`bash macos/test-native.sh` 退出 `0`，原生套件和 lint 通过。新增 headless 用例验证拒写文案、取消与放弃切换、重建界面的横幅计数、恢复失败保留草稿、恢复后正文落盘并清缓冲，以及事件日志失败的橙色提示。
- `--verify-ui` 无横幅、有一条恢复草稿两次均为 `ok: true, issueCount: 0`，各覆盖 44 个模式。真实窗口中的 sheet、回车/Esc、关窗和 `⌘Q` 仍待人工验收。
- `bash test/quality/run-baseline.sh` 退出 `0`。单独断言 `deniedEditor` 的 UI：显示「未保存：保存失败：无法创建工作台写入锁」，不含「已保存」；输入保留、未落盘，revision `0 → 0`、hash 不变。两项事件拒写探针通过，基线确认产品源文件未变。5,000 条的全量 `verify` 仍在约 20.017 秒时触发 20 秒超时，未列为性能通过。
- 已执行 `git status --short macos/Core macos/Services sidecar core bin`；`git diff --check` 通过；`(cd sidecar && npm test)` 通过（9/9）。证据在 `/tmp/cutloom-round2.M0dehw/`：`accepted-build.log`、`accepted-native.log`、`accepted-baseline.json`、`accepted-verify-ui.json`、`accepted-verify-banner.json`，横幅截图见 `accepted-banner-snapshots/compact-light-inbox.png`。未覆盖原有构建或基线产物。
