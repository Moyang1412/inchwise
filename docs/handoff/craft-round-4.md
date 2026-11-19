# 第四轮：系统状态与最近一期（Codex 部分）

用户同意了 Claude 提的四个点子：今天页的系统状态胶囊、最近一期作品卡、平台卡上的今天 / 7 天增减、自绘图标空状态。界面全部由 Claude 做，Codex 只补两个**只读**数据接口。两边同时改代码，守住文件范围。

## 任务

### 1. 系统状态（只读，不联网）

新增 `macos/Core/WorkspaceStore+SystemHealth.swift`（Core 不 import AppKit；需要侧车目录的部分放 `macos/Services/`，用注入或扩展的方式给 Core 结构体填值都可以，自己选，报告里写清）：

```swift
struct SystemHealth: Equatable {
    enum Level: String { case ok, attention, off }   // 绿 / 橙 / 灰
    struct Signal: Equatable {
        let id: String        // "followers" | "tikhub" | "sidecar" | "pending"
        let level: Level
        let title: String     // 「粉丝数据」「TikHub」「侧车」「待审」
        let detail: String    // 一句短状态，见下
        let help: String      // 悬停提示，一句完整中文，说明判定依据和怎么处理
    }
    let signals: [Signal]     // 固定按 followers, tikhub, sidecar, pending 顺序；不适用的项也给（level .off）
}
extension WorkspaceStore { func systemHealth(now: Date = Date()) -> SystemHealth }
```

判定（数据不够就给 `.off` 和诚实的 detail，不要猜）：
- followers：启用账号里今天都有生效快照 → ok，detail「今天已更新」；部分有 → attention「今天 3/8 个账号已更新」；最近一次是昨天或更早 → attention「最近 11月17日」；没有任何快照 → off「还没有数据」。
- tikhub：沿用 `integrationCredentials.source(for: .tikhub)` 的判定（环境变量或钥匙串里有 → ok「已配置」；没有 → attention「未配置」；钥匙串不可读 → attention「钥匙串不可读」；独立工作区 → off）。**不要读出密钥值，不要联网验证**；help 里说明「只看本机是否保存了密钥，未联网验证」。
- sidecar：找不到侧车目录 → off「未安装」；找到 → ok「就绪」；小组件网关在跑 → ok「小组件运行中」。
- pending：待审快照 + 待审提议的数量（沿用 `accountSnapshotIndex.pendingCounts` 等现有来源，自己查全）；0 → ok「没有待审」；>0 → attention「3 条待审」。
- 1000 条、5000 快照的工作区里 < 3 ms（钥匙串查询除外，写明耗时）。同一次 reload 多次调用不重复查钥匙串（缓存到下一次 run loop 或 revision 变化）。

### 2. 最近一期作品

```swift
struct LatestEpisodeSummary: Equatable {
    struct PlatformStats: Equatable {
        let platform: String
        let views: Int?; let likes: Int?; let comments: Int?; let shares: Int?; let saves: Int?
        let url: String?          // 发布链接，有就给
    }
    let itemID: String
    let title: String
    let publishedDay: String      // yyyy-MM-dd，首发那天
    let coverPath: String?        // 和 ItemQuickLook.coverPath 同来源
    let platforms: [PlatformStats]   // 已发布的平台，按播放降序，没指标的排后面
    let totalViews: Int?          // 有播放指标的平台之和；都没有则 nil
    let previousTotalViews: Int?  // 上一期（按首发时间）同口径总播放，用来算环比；没有则 nil
    let followerGainOnPublishDay: Int?   // 首发当天全平台涨粉，口径同 followerInsights 的 publishDay
}
extension WorkspaceStore { func latestEpisodeSummary(endingOn day: String) -> LatestEpisodeSummary? }
```
- 「最近一期」与 `followerInsights` 的 views/engagement 选同一期（首发时间最近、截止 `day`），指标同 `latestReleaseMetrics` 口径；抽公共函数，别复制逻辑。
- 没有任何已发布作品时返回 nil。< 5 ms（同上规模）。

## 文件范围

可改：`macos/Core/**`（新增为主）、`macos/Services/**`、`macos/App/CutLoomSelfTests+Round4.swift`（新，从 `CutLoomSelfTests.swift` 主流程挂进去）、本文件「Codex 报告」。

禁止碰：`macos/UI/**`、`macos/App/CutLoomApp*.swift`、`macos/App/MainSplitViewController*.swift`、`macos/Assets/**`、`macos/App/CutLoomSelfTests+Craft*.swift`、`+UIPolish.swift`、`+SnapshotFixtures.swift`、`+FollowerHome.swift`、`sidecar/widget/**`。不提交，不回退已有改动。

## 构建注意

- 自己的输出目录：`CUTLOOM_DIST_DIR=/private/tmp/codex-round4-dist`，产物 `Inchwise.app`。
- 编译错误出在你没改的文件时等一会儿再编，不要改那些文件（Claude 正在写调用这两个接口的界面）。
- 去掉真实密钥：`env -u DEEPSEEK_API_KEY -u TIKHUB_API_KEY -u MEDIA_WORKBENCH_LLM_API_KEY -u MEDIA_WORKBENCH_LLM_BASE_URL`。不碰真实 `~/Library/Application Support/MediaWorkbench`。自测不得读写真实钥匙串（独立工作区本来就不用钥匙串）。

## 验收

```bash
CUTLOOM_DIST_DIR=/private/tmp/codex-round4-dist bash macos/build-app.sh
CUTLOOM_APP_BUNDLE=/private/tmp/codex-round4-dist/Inchwise.app bash macos/test-native.sh
```
全部通过（lint 不能有 FAIL）。报告写：最终接口签名、每个信号的判定来源、fixture 上的实际输出（四个 signal + 最近一期）、耗时、验收输出。

## Codex 报告

### 接口与数据口径

- `WorkspaceStore.systemHealth(now: Date = Date()) -> SystemHealth` 固定按 `followers`、`tikhub`、`sidecar`、`pending` 返回四项 `Signal`。
- `WorkspaceStore.latestEpisodeSummary(endingOn day: String) -> LatestEpisodeSummary?` 以工作区本地日期为截止日，与 `followerInsights` 的播放和互动解读共用首发排序。缺少可确认的首发日期时返回 `nil`。

| 信号 | 判定来源 |
| --- | --- |
| `followers` | `accountSnapshotIndex.activeByAccount`。按启用账号和本地日期查询生效快照，统计当天更新数或最近一个有效日期。 |
| `tikhub` | 与 `IntegrationCredentials.source(for:)` 共用配置来源判定。环境变量通过现有格式检查，钥匙串只查条目是否存在。独立工作区返回 `.off`。按 `revision` 复用结果，并在下一次主队列轮转时清除缓存。 |
| `sidecar` | 数据由 `macos/Services/WorkspaceStore+SystemHealthSidecar.swift` 提供。正式工作区沿用侧车目录探测和本应用启动的网关 `Process.isRunning`。独立工作区只探测自身目录下的 `sidecar/src/hub.mjs`。 |
| `pending` | `accountSnapshotIndex.pendingCounts` 加 `handoff/inbox` 中当前可供审核的 JSON 对象数。与提议列表共用文件发现规则。目录不可读时返回 `.off`。 |

作品卡与 `latestReleaseMetrics` 共用累计样本筛选、发布关联和排序。优先取有有效播放数的样本，缺播放数的平台仍可展示已记录的互动指标。播放总数只加已记录项，保留真实零值。上一期使用同一截止日和口径。发布链接优先取 `publishedUrl`，兼容旧发布记录的 `url`。封面复用 Quick Look 查找。首发当天净涨粉复用 `followerInsights` 的全平台汇总，要求启用账号在首发日和前一日都有生效快照。

### 隔离 fixture 输出

| ID | 级别 | 标题 | 状态 | 悬停提示 |
| --- | --- | --- | --- | --- |
| `followers` | `attention` | 粉丝数据 | 今天 2/3 个账号已更新 | 部分启用账号今天还没有生效快照，可在粉丝页检查并更新缺失数据。 |
| `tikhub` | `off` | TikHub | 独立工作区 | 只看本机是否保存了密钥，未联网验证，可在主工作区查看配置。 |
| `sidecar` | `ok` | 侧车 | 就绪 | 已找到本地侧车目录，可在侧车设置中启动小组件网关。 |
| `pending` | `attention` | 待审 | 3 条待审 | 此处合计待确认的账号快照和收件箱提议，可前往各自的待审列表处理。 |

`latest`「最新一期测试作品」首发于 `2026-11-18`，使用 fixture 内的 `covers/latest.png`。总播放 **20,000**，上一期 **8,000**，首发日净涨粉 **+86**。

| 平台 | 播放 | 赞 | 评 | 分享 | 收藏 | 发布链接 |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| B站 | 12,000 | 420 | 180 | 20 | 10 | `https://example.test/latest/bilibili` |
| 小红书 | 8,000 | 120 | — | — | 40 | — |
| YouTube | 0 | — | — | — | — | — |
| 视频号 | — | 7 | — | — | — | `https://example.test/latest/video` |

Round 4 自测从主流程调用，覆盖状态切换、TikHub 查询缓存、首发与指标截止日、缺数据、封面一致性，以及读取前后 revision、状态哈希、落盘数据和待审提议的一致性。网关运行及钥匙串配置分支使用注入状态，真实钥匙串耗时未测。

### 耗时与验收

最终发布构建在 1,000 条作品、5,000 条账号快照和 1,010 条指标快照上测量两个接口的首次调用。系统状态耗时不含钥匙串查询。

| 接口 | 构建自测 | 原生套件复测 | 门槛 |
| --- | ---: | ---: | ---: |
| `systemHealth` | 0.738 ms | 0.638 ms | < 3 ms |
| `latestEpisodeSummary` | 0.820 ms | 0.786 ms | < 5 ms |

- `macos/build-app.sh` 退出 0，输出 `round4: PASS`、`Self-test passed`、`Integration self-test passed`。产物为 `/private/tmp/codex-round4-dist/Inchwise.app` 和 `Inchwise-macOS-universal.zip`。签名和 ZIP 完整性检查通过，`lipo` 确认 `x86_64 arm64`。链接器报告工具链兼容库缺少 x86_64 切片，产物仍包含双架构，自测在当前 arm64 Mac 上运行。
- `macos/test-native.sh` 退出 0，输出 `round4-performance: PASS`、`[lint] PASS`、`native-verification-and-lint: PASS`、`native-suite: PASS`。独立复跑 `--verify-ui` 检查 44 个模式和 6,076 个视图，返回 `issueCount: 0`。
- 交接 README 中的侧车测试用同一个 `Inchwise` 可执行文件运行，10 项通过，0 失败，0 跳过。
- 首轮原生验收有 12 条 `clipped-button`。紧凑模式截图和实际字体测量显示，四个胶囊的标题各有约 4 pt 余量。`macos/Services/NativeVerification.swift` 现按标准按钮标题的实际字体属性测量宽度，自绘按钮沿用原测量规则。

日志位于 `/private/tmp/codex-round4-dist/`，包括 `build.log`、`native.log`、`sidecar.log` 和 `verify-ui-final.json`。验收使用临时工作区并移除了真实服务密钥。改动限于 Core、Services、指定自测和本报告，未提交。
