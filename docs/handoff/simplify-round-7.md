# 第七轮：化繁为简（Codex 部分）

用户反馈：

- 抖音账号经常绑不上，输名称、输抖音号都找不到。
- 今天、账号页没有头像。
- 软件功能太多。

用户真正要的功能：

1. 看每个账号发了哪些视频、数据怎样。
2. 排期页看到哪个账号哪天发了什么。
3. 复盘页给已发布的视频关联本地成片，在应用里播放，写下哪里不足、下次怎么改。

界面由 Claude 重做：侧栏只留 今天 · 排期 · 复盘 · 账号，账号页里看作品。Codex 做下面的数据和接口。两边同时改代码，守住文件范围。

## 任务

### 1. 抖音找账号（最优先）

现在抖音只走 `douyin/search/fetch_user_search_v2`（POST keyword+cursor）。链接只认 `v.douyin.com` 短链和 `douyin.com/user/<sec_uid>`。

- 先查 TikHub 公开文档（https://docs.tikhub.io 、https://api.tikhub.io 的 OpenAPI，只读文档，不带密钥），确认三件事：
  - 当前可用的抖音用户搜索接口及参数；
  - 按**抖音号（unique_id）**查用户的接口；
  - 分享文本里提取链接的方式。
- 抖音找账号按输入类型分流：
  - 整段分享文本（含 `v.douyin.com/...`）或主页链接 → 解析 sec_uid；
  - 形如抖音号（字母数字下划线点，或纯数字）→ 先按 unique_id 精确查，查不到再走昵称搜索；
  - 其它 → 昵称搜索；搜索接口失败时，换文档里的备用搜索接口再试一次。
- 新增的路径都要进 `FollowerAPI.knownPaths`，走预算 `reserve`。
- 候选解析：
  - 抖音结果里 sec_uid / nickname / unique_id / 头像可能嵌在 `user_info`、`user`、`data[].user_info` 等层级，`candidates` 要能取到；
  - 同时把每个候选的头像 URL 带出来，按候选 ID 对应。
- 失败要说人话：
  - 区分「接口报错」（显示 TikHub 返回的 message / 状态码）、「接口通了但没有这个人」和「预算用完」。
  - 每次失败写一条脱敏诊断到工作区 `logs/follower-lookup.jsonl`：时间、平台、输入类型、路径、HTTP 状态、TikHub code/message、返回顶层键名。**不写密钥、不写完整返回体。**
- 用录制形状的离线 fixture 写自测（`MEDIA_WORKBENCH` 测试用模拟 transport），覆盖：
  - 昵称搜索嵌套结构；
  - 抖音号精确查；
  - 分享文本；
  - 搜索失败转备用接口；
  - 四种失败文案。
- 可以改 `macos/UI/FollowerDashboard.swift` 里 `searchPrompt` / `claim` / `run` 的查找逻辑，不改它的布局。Claude 不碰这个文件。

### 2. 头像

```swift
extension Notification.Name { static let accountAvatarsDidChange: Notification.Name }
extension WorkspaceStore {
    /// 平台账号的本地头像文件；从没取到过返回 nil。
    func avatarFileURL(accountID: String) -> URL?
    /// 账号（brand）头像：该 brand 下第一个有头像的启用平台账号的头像。
    func brandAvatarFileURL(brand: String) -> URL?
    /// 记下头像远程地址（沿用 FollowerAPI.avatar 的 https + 域名白名单），后台下载到工作区 `avatars/<accountID>.<ext>`，
    /// 成功后在主线程发 accountAvatarsDidChange。同一地址不重复下载；失败保留旧文件。
    func recordAvatar(accountID: String, remoteURL: URL)
}
```

- 两个时机记头像：
  - 绑定时用候选里的头像；
  - 每次资料刷新（profile 返回里本来就有头像）时更新。
- 资料刷新不增加 TikHub 请求次数。
- 下载走普通 HTTPS，不带 TikHub 密钥。限制如下：
  - 大小 ≤ 2 MB；
  - 内容必须能被 `NSImage`/`CGImageSource` 解码；
  - Core 里只用 ImageIO，不 import AppKit。
- 删除账号时一起删头像文件，撤销删除时恢复，跟现有 AccountDeleteUndo 一致。

### 3. 已发布作品

现在 `followerWorks` 缓存每个账号最近 20 条，只有最新的 播放/赞/评论。改成下面的接口（旧缓存要能读）：

```swift
struct PublishedWork: Equatable {
    var id: String { platform + ":" + workID }
    let accountID: String
    let brand: String
    let platform: String
    let workID: String
    let title: String
    let url: String?
    let publishedAt: Date?
    let coverFileURL: URL?          // 本地缓存的封面
    let views: Int?
    let likes: Int?
    let comments: Int?
    let shares: Int?
    let collects: Int?
    let viewsDelta: Int?            // 和上一次抓取相比；没有上一次为 nil
    let fetchedAt: Date?
    let linkedItemID: String?       // 已关联到的工作区条目（沿用 followerRelease 的匹配）
    let hasReview: Bool             // 写过复盘笔记或关联过本地视频
}
struct CalendarPublishEntry: Equatable {
    enum State: Equatable { case published, scheduled }
    let day: String                 // yyyy-MM-dd，本地时区
    let time: Date?
    let accountID: String?
    let brand: String
    let platform: String
    let title: String
    let state: State
    let workID: String?             // PublishedWork.id（已发布）
    let itemID: String?             // 工作区条目（已排期）
}
extension WorkspaceStore {
    func publishedWorks(accountID: String) -> [PublishedWork]     // 新的在前
    func publishedWorks(brand: String) -> [PublishedWork]
    func allPublishedWorks() -> [PublishedWork]
    func publishedWork(id: String) -> PublishedWork?
    /// 含两端；已发布作品和工作区里已排期的发布记录合在一起；同一作品已发布又有发布记录时只出现一次。
    func calendarEntries(fromDay: String, toDay: String) -> [CalendarPublishEntry]
}
```

- `FollowerAPI.workStats` 补上 分享/收藏/封面 URL。各平台字段名请按文档和现有 fixture 核对。
- 封面缓存在 `covers/works/<platform>-<workID>.<ext>`，限制和头像一样，后台下载，完成后发 `accountAvatarsDidChange`（同一个通知，界面一起刷新）。
- 每个账号保留最近 50 条作品，每条保留最近 2 次指标，用来算 `viewsDelta`。
- 作品刷新服务放在 Services 里，FollowerDashboard 现有的作品刷新改为调用它：

  ```swift
  @MainActor enum AccountWorksRefresher {
      /// 抓取这些账号的作品第一页（每个账号 1 次请求，走预算），写入缓存，返回给人看的一句话结果。
      static func refresh(store: WorkspaceStore, accountIDs: [String]) async -> String
  }
  ```

  报告里写清预算：每月 100 次，现在每天资料刷新要花多少次，作品刷新还剩多少。如果预算明显不够，给出建议，不要擅自改上限。
- 性能：50 个账号 × 50 条作品时，`allPublishedWorks()` 和一个月的 `calendarEntries` 各 < 10 ms（release），按 revision 缓存。

### 4. 复盘笔记

```swift
struct WorkReviewNote: Equatable {
    var localVideoPath: String?
    var shortcomings: String        // 哪里不足
    var improvements: String        // 下次怎么改
    var updatedAt: Date?
}
extension WorkspaceStore {
    func workReview(workID: String) -> WorkReviewNote          // workID = PublishedWork.id；没有时返回空笔记
    /// 一次落盘、一次 revision；全空（无路径且两段文字去空白后为空）时删除记录。返回是否成功。
    @discardableResult func saveWorkReview(_ note: WorkReviewNote, workID: String) -> Bool
}
```

- 存在工作区状态里，不改真实文件。
- 本地路径存绝对路径。文件不存在时 `localVideoPath` 照样返回，由界面提示「找不到文件」。
- 自测要覆盖：
  - 保存 / 读回 / 重开；
  - 清空即删除；
  - `hasReview` 跟着变；
  - 和作品刷新并发时不丢笔记。

## 文件范围

可改：
- `macos/Core/**`（新增为主）
- `macos/Services/**`
- `macos/UI/FollowerDashboard.swift`（只改查找/绑定/刷新逻辑）
- `macos/App/CutLoomSelfTests+Round7.swift`（新）。从 `CutLoomSelfTests.swift` 主流程挂进去，挂载那一行可以改。
- 本文件的「Codex 报告」。

禁止碰：
- `macos/UI/**` 里除上面那个文件以外的文件
- `macos/App/CutLoomApp*.swift`、`macos/App/MainSplitViewController*.swift`
- `macos/Assets/**`、`macos/Info.plist`
- 其它 `macos/App/CutLoomSelfTests+*.swift`
- `sidecar/**`

不提交，不回退已有改动。

## 构建注意

- 输出目录：`CUTLOOM_DIST_DIR=/private/tmp/codex-round7-dist`。
- 编译错误出在你没改的文件里时，等一会儿再编，不要去改那些文件（Claude 正在写调用这些接口的界面）。
- 去掉真实密钥：`env -u DEEPSEEK_API_KEY -u TIKHUB_API_KEY -u MEDIA_WORKBENCH_LLM_API_KEY -u MEDIA_WORKBENCH_LLM_BASE_URL`。
- 不碰真实 `~/Library/Application Support/MediaWorkbench`，不读写真实钥匙串，不调用 TikHub 真实接口。可以读公开文档。
- `debug` 构建里的耗时门槛按现有做法放宽（参考 Round6）。

## 验收

```bash
CUTLOOM_DIST_DIR=/private/tmp/codex-round7-dist bash macos/build-app.sh
CUTLOOM_APP_BUNDLE=/private/tmp/codex-round7-dist/Inchwise.app bash macos/test-native.sh
```

全部通过，lint 不能有 FAIL。报告写：
- 最终接口签名；
- 抖音查找的分流与接口（附文档出处）；
- 失败文案；
- 预算测算；
- 耗时；
- 验收输出。

## Codex 报告

### 接口

```swift
extension Notification.Name {
    static let accountAvatarsDidChange: Notification.Name
}

extension WorkspaceStore {
    func avatarFileURL(accountID: String) -> URL?
    func brandAvatarFileURL(brand: String) -> URL?
    func recordAvatar(accountID: String, remoteURL: URL)

    func publishedWorks(accountID: String) -> [PublishedWork]
    func publishedWorks(brand: String) -> [PublishedWork]
    func allPublishedWorks() -> [PublishedWork]
    func publishedWork(id: String) -> PublishedWork?
    func calendarEntries(fromDay: String, toDay: String) -> [CalendarPublishEntry]

    func workReview(workID: String) -> WorkReviewNote
    @discardableResult func saveWorkReview(_ note: WorkReviewNote, workID: String) -> Bool
}

@MainActor enum AccountWorksRefresher {
    static func refresh(store: WorkspaceStore, accountIDs: [String]) async -> String
}

enum FollowerLookup {
    static func find(platform: String, input: String, key: String, workspaceRoot: URL,
                     transport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production) async throws -> [FollowerCandidate]
    static func douyinLink(in value: String) -> URL?
    static func douyinHomepageCandidate(in value: String) -> FollowerCandidate?
}

extension FollowerAPI {
    static func accountCandidates(_ payload: Any, platform: String) -> [FollowerCandidate]
    static func workStats(_ row: Row, platform: String) -> [FollowerWork]
}
```

`PublishedWork.id` 为 `platform:workID`。`CalendarPublishEntry` 合并已发布作品和本地发布记录，按本地日期查询，包含两个边界日。`WorkReviewNote` 保存成片的绝对路径、哪里不足、下次怎么改和更新时间。实际变更占一个工作区 revision。全空时删除该笔记，成片文件缺失时保留路径。

### 抖音查找

| 输入或结果 | 处理 |
| --- | --- |
| 完整主页链接 | 本地提取 `douyin.com/user/<sec_uid>`，打开候选确认。消耗 0 次。 |
| 分享文本 | 从正文提取 `v.douyin.com` 短链，去掉跟踪参数，调用 `GET douyin/web/get_sec_user_id`，参数 `url`。官方示例给出完整主页链接，短链分流和返回形状用离线 fixture 验证。 [TikHub 主页解析](https://docs.tikhub.io/186826167e0) |
| 抖音号 | 字母、数字、下划线或点组成的账号号先走 `GET douyin/web/handler_user_profile_v2`，参数 `unique_id`。纯数字和带 `@` 的输入均可识别。精确查无结果后走昵称搜索。 [TikHub 抖音号查询](https://docs.tikhub.io/232379586e0) |
| 昵称 | `POST douyin/search/fetch_user_search_v2`，参数 `keyword`、`cursor: 0`。成功返回空候选时提示查无此人。 [TikHub 用户搜索 V2](https://docs.tikhub.io/370212785e0) |
| 昵称接口报错 | 用 `POST douyin/search/fetch_user_search` 再查一次。首屏附带空的 `search_id`、`douyin_user_fans` 和 `douyin_user_type`。 [TikHub 备用搜索](https://docs.tikhub.io/370212784e0) |

新增路径注册在 `FollowerAPI.knownPaths`。候选解析覆盖 `user_info`、`user` 和嵌套列表，按 `sec_uid` 归并头像。接口路径和参数也按公开规格核对。 [TikHub OpenAPI](https://api.tikhub.io/openapi.json)

| 失败情况 | 应用提示 |
| --- | --- |
| 接口异常 | 例如「TikHub 接口报错（HTTP 502 · 备用接口维护）。」随响应附上可用的状态码、TikHub code 和脱敏后的 message。 |
| 无候选 | 「接口已响应，但没找到这个账号。请核对名称或账号 ID，或试试主页链接。」 |
| 本月预算用尽 | 「本月 50 美元预算已用完，未发送请求。」 |
| 主页链接无法识别 | 「没认出抖音账号主页。请从抖音账号主页复制分享文本或主页链接。」 |

每次失败尝试向工作区 `logs/follower-lookup.jsonl` 追加时间、平台、输入类型、路径、HTTP 状态、TikHub code、可用的上游 code、脱敏 message、响应顶层键名和失败分类。原始输入、凭据和完整响应体均在日志之外。

### 头像、作品和排期

- 绑定候选和现有资料刷新响应都可触发头像缓存。头像写入 `avatars/<accountID>.<ext>`，封面写入 `covers/works/<platform>-<workID>.<ext>`。图片走白名单内的普通 HTTPS，流式限制为 2 MiB，ImageIO 解码通过后原子替换。成功后在主线程通知，同一来源地址保留指纹，替换失败时保留旧图片。删除账号时移除头像，撤销删除时恢复。B站的粉丝关系接口通常只有计数，头像可由认领候选提供。 [TikHub B站关系数据](https://docs.tikhub.io/410358093e0)
- 继续读取既有 `followerWorks`。新读接口每账号保留最近 50 条和每条最近两次指标，兼容读取旧版数组和指标行。`viewsDelta` 来自最近两次播放数，缺任一值时返回 `nil`。每账号只请求首屏，单页少于 50 条时，缓存可随多轮刷新滚动积累。播放、赞、评论、分享、收藏、封面使用各端点实际提供的字段。缺失指标留空。YouTube 仅返回相对发布时间时，作品仍可查看，有确切日期或匹配的本地发布日期才进入日历。 [B站作品](https://docs.tikhub.io/219522638e0) · [抖音作品](https://docs.tikhub.io/186826143e0) · [抖音作品统计](https://docs.tikhub.io/370212798e0) · [小红书作品](https://docs.tikhub.io/420136396e0) · [YouTube 作品](https://docs.tikhub.io/419083089e0)

### 月预算

现行共享额度每月 100 次，每次预留 $0.01。每天首次自动刷新会对每个启用且已绑定的账号发 1 次资料请求。头像及封面下载额外占用 0 次 TikHub 额度。每刷新一个账号的作品占 1 次，搜索、短链解析和已经发出的失败请求也从同一额度扣除。

| 每日刷新账号数 | 30 天月的资料请求和可剩余作品请求 | 31 天月的资料请求和可剩余作品请求 |
| --- | --- | --- |
| 1 | 30 次，剩 70 次 | 31 次，剩 69 次 |
| 2 | 60 次，剩 40 次 | 62 次，剩 38 次 |
| 3 | 90 次，剩 10 次 | 93 次，剩 7 次 |
| 4 | 计划 120 次，额度用尽 | 计划 124 次，额度用尽 |

表里假设每天打开一次并完成自动刷新，余量还要扣除搜索、手动资料刷新和其他 TikHub 请求。若经常刷新 3 个以上账号的作品，建议把资料自动更新降到每周一次，优先留额度给按需的作品刷新。预算保留现行上限。

### 耗时和验收

release 自测使用 50 个账号、2,500 条缓存作品和 2,500 条匹配发布记录。分别清空索引后测冷查询，再测同一查询的热缓存。下表为 `build-app.sh` 编出的 app 自测结果。

| 查询 | 冷查询 | 热查询 |
| --- | ---: | ---: |
| `allPublishedWorks()` | 6.865 ms | < 0.001 ms |
| `calendarEntries`（整月） | 7.923 ms | 0.093 ms |

独立 arm64 release 探针退出码为 0，冷查询分别为 6.564 ms 和 7.201 ms。探针和整包的第七轮自测覆盖旧缓存、作品保留和两次采样、四平台字段、排期去重、抖音查找、头像与封面、笔记重开和刷新并发。`test-native.sh` 的诊断包重跑中，两项冷查询分别为 6.066 ms 和 6.942 ms。

| 验收项 | 结果 |
| --- | --- |
| `CUTLOOM_DIST_DIR=/private/tmp/codex-round7-dist bash macos/build-app.sh` | 工作树中的并行文件更新曾中断编译。用临时源码快照重跑后，arm64 和 x86_64 编译、签名以及第七轮自测通过。整包脚本退出 1，报 `SELF-TEST FAIL: follower-home: card did not open the platform peek`，正式输出目录没有生成 `Inchwise.app`。 |
| `bash macos/test-native.sh` | 使用与当前 `macos/` 源码逐文件一致的 arm64 release 诊断包重跑。`app-bundle-identity`、`independent-runtime`、`native-js-canonical-floats` 和第七轮自测通过。脚本在同一 `follower-home` 断言处退出 1，后续脚本步骤未执行。 |
| `--self-test-integrations` | 诊断包单独运行通过，输出 `Integration self-test passed`，使用模拟 HTTP。 |
| `macos/lint.sh --bundle` | 诊断包检查输出 `[lint] PASS`，有中英文间距提示。 |
| `--verify-ui --root <临时目录>` | 用诊断包单独运行，检查了 5,267 个视图。`compact-light` 报 4 处「下一步」按钮截断和 1 处排期窗口超宽。 |

整包验收仍待通过。`follower-home` 的断言位于 `macos/App/CutLoomSelfTests+FollowerHome.swift:84`，相关今天页浮层与界面回归处于 Claude 的修改范围。完整输出保存在 `/private/tmp/codex-round7-build.log`、`/private/tmp/codex-round7-native.log`、`/private/tmp/codex-round7-integrations.log`、`/private/tmp/codex-round7-lint.log` 和 `/private/tmp/codex-round7-verify-ui.json`。

验收使用临时工作区，并从测试进程环境中移除了交接指定的凭据。未提交、未回退已有改动、未访问真实工作区和钥匙串、未调用 TikHub 真实接口。会话自检读到 TraceMemo Reader `1.4.0`，本机 `/health` 连接失败，本次未能比对版本。
