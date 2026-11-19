# 第六轮：作品复盘数据接口（Codex 部分）

用户反馈复盘页「实际是账号连接」。账号连接已搬到「账号」页，复盘总览要改成**作品复盘**：近 N 天发了几条、总播放、互动率，对比上一个 N 天，下面是一张按作品排的表，点开进单期复盘。界面全部由 Claude 做，Codex 补一个**只读**数据接口，外加一个账号改名的原子操作。两边同时改代码，守住文件范围。

## 任务

### 1. 作品复盘（只读，不联网）

新增 `macos/Core/WorkspaceStore+WorksRetrospective.swift`（Core 不 import AppKit）：

```swift
struct WorksRetrospective: Equatable {
    struct Work: Equatable {
        let itemID: String
        let title: String
        let publishedDay: String                 // yyyy-MM-dd，首发那天（和 latestEpisodeSummary 同口径）
        let coverPath: String?                   // 同 ItemQuickLook / latestEpisodeSummary
        let platforms: [LatestEpisodeSummary.PlatformStats]   // 已发布平台，按播放降序，没指标的排后面
        let totalViews: Int?                     // 有播放指标的平台之和；都没有则 nil
        let engagements: Int?                    // 各平台已记录的 赞+评+转+藏 之和；都没有则 nil
        let engagementRate: Double?              // engagements / totalViews，两者都 > 0 才给（0...1）
        let followerGainOnPublishDay: Int?       // 首发当天全平台净涨粉，口径同 latestEpisodeSummary
        let hasConclusion: Bool                  // 已写过复盘结论（postReviewConclusion 非空）
    }
    struct Period: Equatable {
        let startDay: String                     // yyyy-MM-dd，含
        let endDay: String                       // yyyy-MM-dd，含
        let workCount: Int                       // 这段时间内首发的作品数
        let totalViews: Int?                     // 这些作品的总播放（只加有指标的）
        let medianViews: Int?                    // 有播放指标的作品的播放中位数
        let engagementRate: Double?              // Σengagements / Σviews，只算两者都有的作品
        let followerGain: Int?                   // 这段时间启用账号的净涨粉，口径同 followerInsights；数据不够给 nil
    }
    let current: Period
    let previous: Period                         // 紧挨着 current 之前、同样长度的一段
    let works: [Work]                            // current 内首发的作品，新的在前
}
extension WorkspaceStore {
    /// days == nil 表示全部时间：current 从最早一条首发到 day，previous 为空段（workCount 0、各项 nil、两个日期为 ""）。
    func worksRetrospective(days: Int?, endingOn day: String) -> WorksRetrospective
}
```

- 指标截止到 `day`（含），口径和 `latestReleaseMetrics` / `latestEpisodeSummary` 一样：累计样本、发布关联、同平台取最新。**抽公共函数，别复制逻辑**；`latestEpisodeSummary` 最好改成复用同一套单作品统计。
- 首发日期、平台列表和 `latestEpisodeSummary` 一致：同一个 fixture 上，`worksRetrospective(days: 30, …).works.first` 的 itemID、totalViews、platforms 要和 `latestEpisodeSummary` 相同（自测里断言）。
- 性能：1000 条作品、5000 条账号快照、1010 条指标快照的工作区里，`days: 30` 和 `days: nil` 各 < 15 ms。现在 `latestReleaseMetricSamples` 每次扫全部 metricSnapshots，按作品调用会变成 O(作品 × 快照)；请先按 `episodeId` 建一次索引（缓存到 revision 变化），报告里写清。
- 没有任何已发布作品：works 为空，两个 Period 的 workCount 为 0、指标为 nil，日期照常给。

### 2. 账号改名一次落盘

现在 `AccountsWorkspaceView.renameBrand` 在界面里循环调用 `updateAccount`，每个平台落一次盘、撤销要按好几次。新增：

```swift
extension WorkspaceStore {
    /// 把 brand 等于 `from` 的所有账号改成 `to`（去首尾空白；空串、同名、目标名已被别的账号占用时返回 false 不改）。
    /// 一次落盘、一次 revision，返回是否成功。
    func renameBrand(from: String, to: String) -> Bool
}
```
Claude 会把界面改成调用它并注册单步撤销。

## 文件范围

可改：`macos/Core/**`（新增为主）、`macos/Services/**`、`macos/App/CutLoomSelfTests+Round6.swift`（新，从 `CutLoomSelfTests.swift` 主流程挂进去，挂载那一行可以改 `CutLoomSelfTests.swift`）、本文件「Codex 报告」。

禁止碰：`macos/UI/**`、`macos/App/CutLoomApp*.swift`、`macos/App/MainSplitViewController*.swift`、`macos/Assets/**`、`macos/App/CutLoomSelfTests+Craft*.swift`、`+UIPolish.swift`、`+SnapshotFixtures.swift`、`+FollowerHome.swift`、`+ReviewPolish.swift`、`sidecar/**`。不提交，不回退已有改动。

## 构建注意

- 自己的输出目录：`CUTLOOM_DIST_DIR=/private/tmp/codex-round6-dist`，产物 `Inchwise.app`。
- 编译错误出在你没改的文件时等一会儿再编，不要改那些文件（Claude 正在写调用这个接口的界面，可能暂时引用还不存在的类型）。
- 去掉真实密钥：`env -u DEEPSEEK_API_KEY -u TIKHUB_API_KEY -u MEDIA_WORKBENCH_LLM_API_KEY -u MEDIA_WORKBENCH_LLM_BASE_URL`。不碰真实 `~/Library/Application Support/MediaWorkbench`，不读写真实钥匙串，不联网。

## 验收

```bash
CUTLOOM_DIST_DIR=/private/tmp/codex-round6-dist bash macos/build-app.sh
CUTLOOM_APP_BUNDLE=/private/tmp/codex-round6-dist/Inchwise.app bash macos/test-native.sh
```
全部通过（lint 不能有 FAIL）。报告写：最终接口签名、口径说明、`/private/tmp/codex-round2-snapshot-check.7VtOO4/full-fixture` 的拷贝上 `days: 30` 和 `days: nil` 的实际输出（两个 Period + 每条 Work 一行）、耗时、验收输出。

## Codex 报告

### 接口与数据口径

```swift
func worksRetrospective(days: Int?, endingOn day: String) -> WorksRetrospective
func renameBrand(from: String, to: String) -> Bool
```

- 作品按本地日历中的首发日期归入区间，首发时间较新的排在前面。有限区间首尾都含，上一期等长且紧邻当期。全量从最早首发日算起，上一期日期为空串。全量没有可确认的首发时，当期起止日均为截止日，两期作品数为 0，指标为 `nil`。
- 复盘与 `latestEpisodeSummary` 共用首发历史和平台统计。两期的发布及累计指标都以所选截止日为上限。按发布记录关联样本，优先取有有效播放的最新样本。缺播放的平台仍可用已记录的互动数据。封面与 Quick Look 共用解析顺序。复盘结论取作品记录里的非空 `postReviewConclusion`。
- 播放、互动都只汇总已记录的值，保留真实 0。中位数按有播放数据的作品计算，偶数样本的两项平均值舍去半次播放。单作品互动率要求分子和分母均大于 0，上限为 1。区间互动率用同时有两项数据的作品计算 `Σ互动 / Σ播放`，合计播放大于 0 才有结果。
- 净涨粉复用 `followerInsights` 的生效快照和启用账号汇总规则。区间比较起始日前一天与截止日，作品比较首发日前一天与首发日。任一端缺启用账号有效快照则为 `nil`。
- 指标快照按 `episodeId` 建一次内存索引。同一 `revision` 复用，原始状态变更或 `revision` 变化后重建。粉丝快照一次扫描，封面候选文件名、关联素材和结论也按批次读取。标准日期位移使用快速解析路径，兼容原有日期输入。
- `renameBrand` 去除两端空白，批量改写匹配账号的 `brand`。空名、同名、目标被占用、源品牌不存在时返回 `false`。成功提交只增加一个 revision 和一条 `rename_brand` 事件。落盘失败时恢复状态。自测验证了停用账号、原有扩展字段、快照和选中账号的保留，以及重新打开后的结果。

### 指定 fixture 的实际输出

Round6 自测复制 `/private/tmp/codex-round2-snapshot-check.7VtOO4/full-fixture` 后读取，截止日为 `2026-11-19`。副本载入 7 条作品、1 条 `planned` 发布记录、240 条账号快照。发布记录没有 `publishedAt`，两次查询均返回 `works: []`。源 `state.json` 前后 MD5 均为 `48aa2fb94b432b1004bab2a739671ecd`。

| `days` | Period | `startDay` | `endDay` | `workCount` | `totalViews` | `medianViews` | `engagementRate` | `followerGain` |
| --- | --- | --- | --- | ---: | --- | --- | --- | --- |
| `30` | `current` | `2026-10-21` | `2026-11-19` | 0 | `nil` | `nil` | `nil` | `nil` |
| `30` | `previous` | `2026-09-21` | `2026-10-20` | 0 | `nil` | `nil` | `nil` | `nil` |
| `nil` | `current` | `2026-11-19` | `2026-11-19` | 0 | `nil` | `nil` | `nil` | `nil` |
| `nil` | `previous` | `""` | `""` | 0 | `nil` | `nil` | `nil` | `nil` |

### 耗时与验收

以下为 `macos/build-app.sh` 自测阶段在 arm64 上的实测。性能样本的 1,000 条作品分布在 350 个首发日，另有 5,000 条账号快照和 1,010 条指标快照。两种查询分别对新工作区计时，含索引首次构建。首轮全量耗时 16.535 ms，日期解析优化后两种查询均通过 15 ms 门槛。

| 查询 | 性能样本首次调用 | 指定 fixture 副本 |
| --- | ---: | ---: |
| `days: 30` | 2.363 ms | 0.027 ms |
| `days: nil` | 5.827 ms | 0.010 ms |

- `round6-works: PASS`、`round6-rename: PASS`、两项 `round6-performance: PASS`。自测同时核对 `latestEpisodeSummary` 的首条作品 ID、平台和总播放，及查询前后状态、哈希和磁盘内容。
- 独立运行的集成自测通过，使用模拟 HTTP。`bash macos/lint.sh` 输出 `[lint] PASS`，`git diff --check` 通过。
- `macos/build-app.sh` 编译并签名后，因 `SELF-TEST FAIL: no-lost-work-ui: follower composer missing` 退出 1。`macos/App/CutLoomSelfTests+NoLostWork.swift:87` 切到复盘页查找粉丝编辑器，当前界面把该编辑器放在账号连接面板。该旧用例超出 Codex 文件范围。构建未发布 `Inchwise.app`，指定路径上的 `macos/test-native.sh` 随后返回 `Missing executable`，退出 1。
- 用同一轮 arm64 编译产物独立运行 `--verify-ui`，在 6,176 个视图中报告 6 项问题。紧凑排期窗口为 1,224 pt，目标 1,060 pt。紧凑账号页有 5 处标签压到 4 pt。整包验收仍待界面侧修复后复跑。

构建、原生验收及独立检查使用隔离目录，移除了真实服务凭据。日志位于 `/private/tmp/codex-round6-build.log`、`/private/tmp/codex-round6-native.log`、`/private/tmp/codex-round6-lint-preflight.log`、`/private/tmp/codex-round6-integration-preflight.log` 和 `/private/tmp/codex-round6-verify-ui.json`。改动限于交接允许的文件范围，未提交。
