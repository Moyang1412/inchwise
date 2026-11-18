# 任务：作品数据入库（follower-works-metrics）

## 目标

「粉丝看板」从 TikHub 拉到账号作品时，播放、点赞、评论现在只被拼进标题字符串，存在 `rawState["followerWorks"]`（`[accountID: [[id, title]]]`）。它们没有写进 `metricSnapshots`，所以「复盘 → 发布后 24 小时」（`postReviewEntries`）用不上这些数据。

本任务让作品数据变成结构化记录：
1. 解析出结构化的作品统计；
2. 作品能匹配到已有 release 时，写一条 `metricSnapshot`（累计值）；
3. 返回同步报告，前端据此显示"已关联 / 未关联 / 本次写入几条"。

## 接口（Codex 实现，签名按此，不要改名）

```swift
// macos/Core/FollowerAPI.swift
struct FollowerWork: Equatable {
    let id: String            // bvid / aweme_id / note_id / video_id
    let title: String         // 纯标题，不再拼统计
    let url: String?          // 能从返回里拿到就填，拿不到为 nil
    let publishedAt: Date?    // create_time / pubdate / time 等，秒或毫秒时间戳都要识别
    let views: Int?
    let likes: Int?
    let comments: Int?
}
extension FollowerAPI {
    static func workStats(_ row: Row, platform: String) -> [FollowerWork]
}
// 现有 FollowerAPI.works(_:) 保留（返回值不变），可以改为基于 workStats 实现。

// 新文件 macos/Core/WorkspaceStore+FollowerWorks.swift
struct FollowerWorksSyncReport: Equatable {
    let fetched: Int             // 本次传入的作品数
    let matched: Int             // 匹配到 release 的作品数
    let snapshotsWritten: Int    // 新写入的 metricSnapshot 数
    let duplicates: Int          // 因幂等被跳过的数
    let unmatchedWorkIDs: [String]
}
extension WorkspaceStore {
    /// 读缓存。兼容旧格式（只有 id/title，title 里可能带 " · 播放 123" 后缀，要剥掉）。
    func followerWorks(accountID: String) -> [FollowerWork]

    /// 已关联到的条目 ID；没有则 nil。
    func linkedItemID(platform: String, workID: String) -> String?

    /// 写缓存（最多 20 条，按传入顺序）+ 为匹配作品写 snapshot，一次 persist。
    /// works 为空时 throw IntegrationError.message("没有返回可显示的作品，保留上次结果。")，不写盘。
    @discardableResult
    func recordFollowerWorks(accountID: String, platform: String, works: [FollowerWork], observedAt: Date = Date()) throws -> FollowerWorksSyncReport
}
```

失败语义：persist 失败时按现有惯例 `reloadFromDiskAfterFailure()` 后 rethrow，内存状态不得半写。

## 数据结构

### `rawState["followerWorks"]`（新格式）

```json
{ "<accountID>": [ { "id": "BV1xx", "title": "标题", "url": "https://…", "publishedAt": "ISO8601", "views": 123, "likes": 4, "comments": 1, "fetchedAt": "ISO8601" } ] }
```
缺失的数值字段不写（不要写 0 或 null 冒充）。

### 匹配规则（作品 → release）

`release.platform == platform`，且满足任一：`release.externalId == work.id`；或 `release.url` 包含 `work.id`。若 release 有 `accountId` 且与 `accountID` 不同，则不匹配。多条 release 都命中时不匹配（计入 unmatched），不要猜。

### 写入的 `metricSnapshot`（符合 `macos/schema/core-envelope.v2.schema.json`）

| 字段 | 值 |
| --- | --- |
| `episodeId` / `releaseId` / `accountId` / `platform` | 来自匹配到的 release；accountId 用传入的 accountID |
| `values` | 只放非 nil 的 `views` / `likes` / `comments` |
| `metricKind` | `"cumulative"` |
| `observedAt` / `capturedAt` | 传入的 observedAt，ISO8601 |
| `sourceKind` | `"tikhub_follower_works"` |
| `sourceRef` | `"tikhub:<platform>:<workID>"` |
| `rawHash` | 沿用现有 ingest 的 `sha256:` 计算方式 |

三个值都为 nil 时不写 snapshot。幂等：同一 releaseId、同一 observedAt（精确到分钟）、相同 values 已存在时跳过并计入 `duplicates`。优先复用 `WorkspaceStore+Ingest.swift` 里已有的 snapshot 构造逻辑，不要另起一套。不修改 release 本身。persist 的 reason 用 `"record_follower_works"`。

## 可改目录（Codex）

- `macos/Core/FollowerAPI.swift`
- 新建 `macos/Core/WorkspaceStore+FollowerWorks.swift`
- 新建 `macos/App/CutLoomSelfTests+FollowerWorks.swift`，并在 `macos/App/CutLoomSelfTests.swift` 注册
- `macos/App/IntegrationSelfTests.swift`（如需给 workStats 加模拟返回）

## 禁止碰

`macos/UI/**`、`macos/App/MainSplitViewController.swift`、`sidecar/**`、`core/**`、`bin/**`、本交接文件除「Codex 报告」以外的部分。不提交，不回退任何已有的未提交改动。现在 `FollowerDashboard.swift` 调用的是旧的 `works(_:)`，保持它可编译即可，前端由 Claude 改。

## 自测必须覆盖

1. B站、抖音、小红书、YouTube 各一份模拟返回 → `workStats` 字段正确（含毫秒时间戳、"1.2万" 这类数值，若平台会返回）。
2. 匹配：externalId 命中、url 命中、accountId 冲突不匹配、两条 release 同时命中不匹配。
3. 写入后 `postReviewEntries` 能读到 views（observedAt 距 publishedAt 18–30 小时的场景）。
4. 同参数调用两次：第二次 `snapshotsWritten == 0`、`duplicates == matched`。
5. 旧格式缓存（`[[id,title]]`，title 带 " · 播放 12"）能被 `followerWorks` 读出纯标题。
6. 重新从磁盘打开 store 后数据一致；native/JS stateHash 仍一致（test-native.sh 已覆盖）。

## 验收命令

```bash
bash macos/build-app.sh
bash macos/test-native.sh
(cd sidecar && npm test)
git status --short macos/UI sidecar core bin   # 不得出现本任务带来的新改动
```

## 完成标准

- 以上命令全部通过；`--self-test` 输出包含本任务的检查项且通过。
- 接口签名与本文一致。
- 「Codex 报告」写清：改了哪些文件、各平台用了哪些字段名、哪些平台拿不到 url/publishedAt、遗留问题。

## 前端（Claude，后端完成后做）

`macos/UI/FollowerDashboard.swift`：作品列表改用 `followerWorks` / `recordFollowerWorks`，每行显示标题 + 播放/赞/评论 + "已关联 / 未关联" 标记；刷新后状态栏显示"拉到 N 条，关联 M 条，新写入 K 条数据"。

## Codex 报告

后端已完成，未改前端、未提交、未回退已有改动。

**改动文件**

- `macos/Core/FollowerAPI.swift`：新增 `FollowerWork` / `workStats`；保留旧 `works(_:)` 的签名和输出。
- `macos/Core/WorkspaceStore+FollowerWorks.swift`：新增缓存读取、唯一 release 匹配及同步报告。缓存保留传入顺序的前 20 条；全部传入作品参与匹配。缓存与新快照一次写盘，失败后重读磁盘并抛出错误；不改 release。快照沿用 ingest 的 `canonicalMetricHashInput` 和 `hashText`，加 `sha256:` 前缀；既有整条 ingest 路径不能指定精确的 release，也会处理其他状态，因此未调用。
- `macos/App/CutLoomSelfTests+FollowerWorks.swift`、`macos/App/CutLoomSelfTests.swift`：新增并注册自测。

**平台字段与缺失值**

| 平台 | 作品字段和统计 | `url` / `publishedAt` |
| --- | --- | --- |
| B站 | `bvid`、`title`；`play`、`comment`，有 `stat` 时也读 `view` / `like` / `reply` | 样本无 URL；`created` / `pubdate` / `ctime` 可读时间 |
| 抖音 | `aweme_id`、`desc` / `title`；`statistics.play_count` / `digg_count` / `comment_count` | 样本用 `share_url`、`create_time` |
| 小红书 | `note_id` / `noteId`（笔记列表也支持 `id`）；`display_title` / `displayTitle` / `title` / `desc`；`interact_info` 或笔记行里的 `liked_count` / `likes`、`comment_count`、`view_count` / `play_count` 等 | 样本无 URL；支持 `time` / `create_time` / `createTime`，含毫秒时间戳，未返回就留空 |
| YouTube | `video_id`、`title`；优先 `view_count`，其次 `short_view_count`；赞评仅在返回时读取 | 读取 `url`；官方列表示例中的 `published_time` 是相对时间（如「18小时前」），不推算，只有绝对时间才填 |

URL 仅从返回字段读取，不按作品 ID 拼装。平台未提供的指标保留缺失，显式 `0` 保留。四个平台均验证了模拟返回，未调用真实 TikHub，不把模拟字段当作线上保证。

**验收**

- `bash macos/build-app.sh`：通过，生成 `dist-next/CutLoom.app`；`--self-test` 包含 `Follower works self-test passed`，`--self-test-integrations` 通过。
- `bash macos/test-native.sh`：通过，`native-state: PASS`、`native-suite: PASS`，lint 通过。另用 JS 对原生自测实际写出的含 `followerWorks` 和 TikHub 快照的 `state.json` 重算哈希，一致。
- `(cd sidecar && npm test)`：9 项通过。`git status --short macos/UI sidecar core bin` 与开工前相同；受保护路径的已跟踪 diff 和未跟踪文件校验和也一致。`git diff --check` 通过。
- 新自测覆盖四平台字段、毫秒时间和缩写数值、外部 ID/URL 匹配及冲突、23 小时复盘播放量、重复调用及同分钟去重、两种旧缓存、20 条上限、空结果不写盘、重开一致及持久化冲突回滚。

**遗留问题**：前端仍走旧缓存逻辑，待 Claude 切换新接口后联调。现有复盘要求 release 的 `accountId` 与快照一致：未绑定账号的 release 按本合同可匹配并写快照，但复盘不会采用这条带账号的快照，需先补绑 release 账号。`linkedItemID` 不接收账号参数，只返回平台内唯一命中的条目；同步报告才按传入账号匹配。
