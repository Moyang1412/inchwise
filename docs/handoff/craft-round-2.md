# 质感第二轮：后端与测试部分（Codex）

背景见 `docs/handoff/craft-round.md`。界面部分由 Claude 同时在做（工具栏分段、检查器分栏、菜单图标、设置窗口、相对日期、阶段回弹、拖拽预览卡片、空格预览、轻扫操作、排版、封面墙悬停）。本文件只列 Codex 负责的部分。**两边同时改代码**，请严格守住下面的文件范围。

## 任务

### 1. 账号页切换性能（必须）

现在切到「账号」约 212 ms，要求 < 50 ms（与其它页面同一标准）。

- 先量：找到切换时的耗时分布（`FollowerTrends` 计算、快照遍历、视图重建哪个占大头），在报告里写数字。
- 优先在 `macos/Core/` 做缓存或增量（例如按 `snapshot.revision` 缓存每个账号的走势、快照计数），不要靠延迟加载把工作挪到切换之后再卡一次。
- 允许为性能改 `macos/UI/AccountsWorkspaceView*.swift`（这一轮 Claude 不碰这些文件），只改数据获取方式，不改布局和外观。
- 在 `test-native.sh` 或自测里加一条切换耗时断言（大工作区 fixture，账号页 < 50 ms），沿用现有 perf-large-workspace 的写法。

### 2. 粉丝刷新入口抽出来（菜单栏 popover 要用）

现在手动刷新粉丝的流程写在 `macos/UI/FollowerDashboard.swift`（`run(...)`、`IntegrationLimits.$deadline`、批量预算）。菜单栏 popover 也要一个「刷新」按钮，必须走同一套流程和预算。

- 新增 `macos/Services/FollowerRefreshCoordinator.swift`（不 import AppKit 视图类即可，可以 `@MainActor`）：
  ```swift
  @MainActor final class FollowerRefreshCoordinator {
      static let shared: FollowerRefreshCoordinator
      enum Outcome: Equatable { case updated(accounts: Int), nothingToRefresh, missingCredentials, failed(String), alreadyRunning }
      static let didChange: Notification.Name          // 开始 / 结束时都发
      var isRunning: Bool { get }
      func refresh(store: WorkspaceStore, manual: Bool) async -> Outcome
  }
  ```
  - 同一时间只跑一次（第二次调用返回 `.alreadyRunning`，不排队）。
  - 预算、离线取消、凭证缺失的行为与现在 `FollowerDashboard` 完全一致。
  - 刷新成功后让 `FollowerStatusItemController.storeDidChange` 被发出（可直接 post 这个通知名）。
- 把 `FollowerDashboard.swift` 里的刷新改成调用它（这是允许你改的唯一一处 UI 文件，按钮、文案、状态显示不动）。
- Claude 会在 `FollowerStatusItemController.swift` 里接这个按钮，你不用改那个文件。
- 自测：用 mock HTTP（沿用 Integration self-test 的做法），覆盖 updated / missingCredentials / alreadyRunning / 离线取消。**不调用真实 TikHub / DeepSeek。**

### 3. 空格预览的数据（只读）

新增 `macos/Core/WorkspaceStore+QuickLook.swift`：

```swift
struct ItemQuickLook: Equatable {
    let id: String
    let title: String
    let stage: String            // 与列表一致的阶段原始值
    let coverPath: String?       // 已有封面的本地绝对路径，没有就 nil
    let excerpt: String          // 脚本正文前 200 个字符（按字符，不拆 emoji），去掉首尾空白，超出加「…」
    let wordCount: Int           // 与创作台底栏同一口径
    let platforms: [String]
    let nextRelease: (platform: String, scheduledAt: String)?   // 最近一个未发布排期，没有就 nil
}
extension WorkspaceStore { func quickLook(itemID: String) -> ItemQuickLook? }
```
（`nextRelease` 是元组，`Equatable` 请手写，或改成小结构体 `ItemQuickLook.Release`，在报告里写最终签名。）
- 纯只读，不写盘，在 1000 条的大工作区里单次 < 2 ms。
- 自测覆盖：无正文、超长正文截断、emoji 不被拆、有 / 无封面、有 / 无排期。

### 4. 界面文案排版检查（只查不改）

在 `macos/lint.sh` 加一条 **警告级**（不让 lint 失败）规则 `ui-copy-spacing`：扫描 `macos/UI/**/*.swift` 和 `macos/App/*.swift` 里的中文字符串字面量，列出：
- 中文与英文 / 数字之间缺空格（例外：品牌写法「B站」、单位紧贴如「5秒」不算，`%d`/`\(...)` 插值两侧按插值结果是数字处理）；
- 分隔符不是「 · 」（例如「·」前后缺空格、用了「｜」「/」做分隔）。
输出 `文件:行: 片段`。规则先只警告；把完整清单贴进报告，Claude 来改字符串。

### 5. 快照补齐

`--dump-snapshots` 现在出 8 张主界面 + compact / contrast / dark。补：
- 排期页周视图（目前要靠手动写 `CutLoom.schedule.calendarMode`；请在快照流程里临时切到周视图，截完恢复，不写真实 defaults——用 `SchedulePublishWorkspaceView.setCalendarModeForTest(.week)`）。
- 创作台专注写作 + 设了时长目标（60 秒）的状态（`StudioWorkspaceView` 已有 `applyWritingAids()`；时长目标键 `CutLoom.durationTarget.<id>`，截完删掉）。
- 关于窗口、菜单栏 popover（`FollowerStatusItemController`，可以加一个只供快照用的 `makeContentForSnapshot()`——**这个方法让 Claude 来加**，你在报告里说你需要的签名；如果到时还没有，就先跳过 popover）。
- 浅色、深色各一套。设置窗口的各标签页由 Claude 之后补。

## 文件范围

可改：
- `macos/Core/**`（新增文件为主；改已有写路径要在报告里逐条说明原因）
- `macos/Services/FollowerRefreshCoordinator.swift`（新）、`macos/Services/NativeVerification.swift`（快照、断言）
- `macos/UI/AccountsWorkspaceView*.swift`（只为任务 1）、`macos/UI/FollowerDashboard.swift`（只为任务 2）
- `macos/App/CutLoomSelfTests*.swift`、`macos/App/IntegrationSelfTests.swift`——新断言放新文件 `macos/App/CutLoomSelfTests+Round2.swift`，从 `CutLoomSelfTests.swift` 主流程挂进去；**不要改 `CutLoomSelfTests+Craft.swift` 和 `+UIPolish.swift`**（Claude 在改）
- `macos/lint.sh`、`macos/test-native.sh`、`docs/handoff/perf-large-workspace.md`、本文件「Codex 报告」

禁止碰：其余 `macos/UI/**`、`macos/App/CutLoomApp.swift`、`macos/App/MainSplitViewController.swift`、`macos/Assets/**`、`sidecar/**`、`core/**`、`bin/**`、`macos/schema/**`。不提交，不回退任何已有改动。

## 构建注意（两边同时在编译）

- 全量构建用自己的输出目录：`CUTLOOM_DIST_DIR=/private/tmp/codex-round2-dist bash macos/build-app.sh`，测试用 `CUTLOOM_APP_BUNDLE=/private/tmp/codex-round2-dist/CutLoom.app bash macos/test-native.sh`。
- 如果编译错误出在你没改的文件（Claude 正在改），等一两分钟再编，不要去改那些文件。
- 跑测试时去掉真实密钥：`env -u DEEPSEEK_API_KEY -u TIKHUB_API_KEY -u MEDIA_WORKBENCH_LLM_API_KEY -u MEDIA_WORKBENCH_LLM_BASE_URL ...`。
- 不碰真实 `~/Library/Application Support/MediaWorkbench`，快照用 fixture 副本。

## 验收

```bash
CUTLOOM_DIST_DIR=/private/tmp/codex-round2-dist bash macos/build-app.sh
CUTLOOM_APP_BUNDLE=/private/tmp/codex-round2-dist/CutLoom.app bash macos/test-native.sh
(cd sidecar && npm test)
```
全部通过；账号页切换 < 50 ms 有断言；新快照路径写进报告。

## Codex 报告

### 任务 1 · 账号页切换

对同一隔离夹具测量 15 次从创作台切到账号页，计入同步布局。夹具含 5,000 条内容、6 个账号、538 条粉丝快照，选中账号有 90 条历史记录。

| 测量项 | 修改前（ms） | 修改后（ms） |
| --- | ---: | ---: |
| 首次切换 | 250.962 | 13.898 |
| 切换中位数 | 248.725 | 13.090 |
| 切换最大值 | 307.203 | 16.211 |
| 切换调用中位数 | 160.894 | 7.810 |
| 同步布局中位数 | 85.582 | 5.279 |
| 历史快照与图表区中位数 | 135.746 | 0.002 |
| 其中历史行构建与插入 | 98.834 | 0（复用原行） |
| 历史快照筛选与排序 | 0.015 | < 0.001 |
| 顶部快照计数 | 0.013 | 0.002 |
| 账号卡片快照计数 | 0.041 | 0（使用索引） |
| 品牌摘要数据准备 | 3.815 | 0.009 |

这条切换路径两次测量的 `FollowerTrends` 调用均为 0。瓶颈是历史快照视图反复重建及其布局。按账号索引有效快照和待审数量，账号页复用数据未变的行与图表，同步更新变化的历史行。自测要求 15 次切换每次都小于 50 ms，并检查编辑、删除和插入后的图表、行内容及相邻行复用。

- 原始数据 `/private/tmp/codex-round2-accounts-profile/baseline-timings.txt` 和 `/private/tmp/codex-round2-accounts-profile/optimized-timings.txt`。
- 既有 Core 写入口调整仅涉及 `WorkspaceStore.accountSnapshots` 的 `didSet`，用于在快照数组被替换或原地编辑时使内存索引失效。读接口为 `WorkspaceStore.accountSnapshotIndex: AccountSnapshotIndex { get }`，索引提供 `activeByAccount: [String: [AccountSnapshotRecord]]` 及 `pendingCounts: [String: Int]`。持久化继续使用既有实现。

### 任务 2–3 · 最终接口

```swift
@MainActor final class FollowerRefreshCoordinator {
    static let shared: FollowerRefreshCoordinator
    static let didChange: Notification.Name
    var isRunning: Bool { get }

    enum Outcome: Equatable {
        case updated(accounts: Int), nothingToRefresh, missingCredentials
        case failed(String), alreadyRunning
    }

    func refresh(store: WorkspaceStore, manual: Bool) async -> Outcome
    func refresh(store: WorkspaceStore, manual: Bool,
                 onReport: (AccountRefreshReport<Int>) -> Void) async -> Outcome
}

struct ItemQuickLook: Equatable {
    struct Release: Equatable {
        let platform: String
        let scheduledAt: String
    }

    let id: String
    let title: String
    let stage: String
    let coverPath: String?
    let excerpt: String
    let wordCount: Int
    let platforms: [String]
    let nextRelease: Release?
}

extension WorkspaceStore {
    func quickLook(itemID: String) -> ItemQuickLook?
}
```

刷新开始和结束各发一次 `didChange`，持久化成功且有更新时发 `CutLoom.followerStatusItem.storeDidChange`。`FollowerAPI.request(_:platform:value:key:transport:)` 增加默认生产 transport 参数，用于注入自测 mock。生产路径继续经由现有 TikHub 预算预留与批量超时机制。mock 覆盖成功写入、缺凭证、并发拦截、离线保留已有成功结果并跳过剩余账号，以及取消后保留原状态。

`stage` 为列表同源的 `String(PipelineStage.rawValue)`。`wordCount` 按创作台口径逐个计数非空白字符。`nextRelease` 保留最近一条未发布排期的原始时间字符串，比较时按实际时间排序。封面路径按条目、旧封面文件命名、关联图像查本地文件。自测核对空正文、恰好 200 字、跨 200 字截断、复合 emoji、封面与排期有无，并比较预览前后的 `state.json` 与修订号。已有列表阶段缓存时复用缓存，冷查询复用原阶段规则，只评估目标条目的证据。

### 任务 4 · ui-copy-spacing 完整清单

本次扫描共 122 条。规则按 Swift 字面量扫描中文与英文／数字的间距和分隔符，按警告级输出。清单包含 App 自测夹具里的字面量。

````text
macos/App/CutLoomApp.swift:162: 显示 / 隐藏导航栏
macos/App/CutLoomApp.swift:165: 显示 / 隐藏内容列表
macos/App/CutLoomApp.swift:166: 显示 / 隐藏检查器
macos/App/CutLoomApp.swift:202: 进入 / 退出全屏
macos/App/CutLoomSelfTests+FollowerWorks.swift:16: 343,369次观看
macos/App/CutLoomSelfTests+MaitianIntegration.swift:107: 中文a
macos/App/CutLoomSelfTests+MaitianIntegration.swift:132: 把4501人连成网
macos/App/CutLoomSelfTests+MaitianIntegration.swift:139: 加vx: hello，看课程站 https://x.com/test
macos/App/CutLoomSelfTests+MaitianIntegration.swift:150: 测试Claude
macos/App/CutLoomSelfTests+MaitianIntegration.swift:159: 测试Claude
macos/App/CutLoomSelfTests+MaitianIntegration.swift:209: vk/62_测试网络
macos/App/CutLoomSelfTests+MaitianIntegration.swift:231: **抖音 / 视频号**
macos/App/CutLoomSelfTests+P0.swift:153: P0-8 条目A
macos/App/CutLoomSelfTests+P0.swift:155: P0-8 条目B
macos/App/CutLoomSelfTests+UIPolish.swift:80: 还没有粉丝数据 ·
macos/App/CutLoomSelfTests.swift:46: 🔥 织帧中文封面测试：为什么90%的人剪错节奏🎬
macos/App/CutLoomSelfTests.swift:47: 第09期🔥
macos/App/CutLoomSelfTests.swift:61: 前5秒反常识开场\n正文案例拆解
macos/App/CutLoomSelfTests.swift:64: 3步翻倍
macos/App/CutLoomSelfTests.swift:90: B版
macos/App/CutLoomSelfTests.swift:90: 看第5秒
macos/App/CutLoomSelfTests.swift:128: Agent改标题
macos/App/CutLoomSelfTests.swift:128: Agent改正文
macos/App/CutLoomSelfTests.swift:129: Agent改标题
macos/App/CutLoomSelfTests.swift:163: 作品ID,发布平台,播放量,点赞,评论,转发,收藏,点击率,5s完播率,完播率,平均播放时长
macos/App/CutLoomSelfTests.swift:176: 前5秒对比开场
macos/App/CutLoomSelfTests.swift:191: 第5秒对比很直观，想知道具体参数？
macos/App/CutLoomSelfTests.swift:192: 5秒完播达69%
macos/App/CutLoomSelfTests.swift:192: 前5秒对比开场
macos/App/CutLoomSelfTests.swift:293: P0-2防丢稿条目
macos/App/CutLoomSelfTests.swift:337: P0-3审片资产测试A
macos/App/CutLoomSelfTests.swift:350: P0-3审片资产测试B
macos/App/CutLoomSelfTests.swift:350: 口播正文B
macos/App/CutLoomSelfTests.swift:379: P0-4测试卡
macos/App/CutLoomSelfTests.swift:379: 前3秒直接给结论
macos/App/CutLoomSelfTests.swift:381: 前3秒直接给结论
macos/App/CutLoomSelfTests.swift:389: 前3秒直接给结论
macos/App/CutLoomSelfTests.swift:394: P0-4复盘指标测试
macos/App/CutLoomSelfTests.swift:422: P0-5空正文AI生成
macos/App/CutLoomSelfTests.swift:424: AI首次生成正文内容
macos/App/CutLoomSelfTests.swift:426: AI首次生成正文内容
macos/App/CutLoomSelfTests.swift:434: AI改写候选题纲v2
macos/App/CutLoomSelfTests.swift:441: AI改写候选题纲v2
macos/App/CutLoomSelfTests.swift:446: 方案A
macos/App/CutLoomSelfTests.swift:450: 方案B
macos/App/CutLoomSelfTests.swift:475: P0-6未排期标题测试
macos/App/CutLoomSelfTests.swift:509: P0-6全新无数据视频
macos/App/MainSplitViewController.swift:408: 显示 / 隐藏导航栏
macos/App/MainSplitViewController.swift:411: 显示 / 隐藏内容列表栏
macos/App/MainSplitViewController.swift:414: 显示 / 隐藏右侧检查器
macos/App/MainSplitViewController.swift:417: 识别分镜/脚本/QA/字幕/封面素材
macos/App/MainSplitViewController.swift:461: 粘贴 B站 / YouTube / 抖音 / 小红书链接可一键解析标题与封面，或手动录入选题：
macos/App/MainSplitViewController.swift:466: 参考链接 / 对标视频 URL（可选）
macos/UI/AccountsWorkspaceView+CSVImport.swift:194: \(acc.platform)默认映射
macos/UI/AccountsWorkspaceView+CSVImport.swift:253: \(acc.platform)默认映射
macos/UI/AccountsWorkspaceView+CSVImport.swift:391: 将新增：\(preview.willInsert.count) 天  |  将覆盖：\(preview.willOverwrite.count) 天  |  将跳过异常行：\(preview.invalidRows.count) 行
macos/UI/AccountsWorkspaceView+CSVImport.swift:396: + 第\(r.lineNumber)行 \(r.date)：粉丝 \(ChineseNumberParser.format(r.followers))
macos/UI/AccountsWorkspaceView+CSVImport.swift:404: ~ 第\(r.lineNumber)行 \(r.date)：粉丝 \(oldText) -> \(ChineseNumberParser.format(r.followers))
macos/UI/AccountsWorkspaceView+CSVImport.swift:411: ! 第\(bad.lineNumber)行跳过：\(bad.reason)（内容：\(bad.rawSummary.prefix(160))）
macos/UI/AccountsWorkspaceView+DetailAndChart.swift:198: \(pt.date) · \(ChineseNumberParser.format(pt.followers)) 粉\(prevDelta)
macos/UI/AccountsWorkspaceView+DetailAndChart.swift:357: 播放/阅读
macos/UI/AccountsWorkspaceView.swift:24: 支持 1.2万 / 12,345 / 1.2w 格式；解析失败不会写入 0
macos/UI/AccountsWorkspaceView.swift:120: 必填：如 1.2万 / 12,345 / 1.2w
macos/UI/AccountsWorkspaceView.swift:121: 选填：累计播放/阅读
macos/UI/AccountsWorkspaceView.swift:144: 累计播放/阅读
macos/UI/AccountsWorkspaceView.swift:390: 累计播放/阅读
macos/UI/AccountsWorkspaceView.swift:524: 品牌（如 墨点实验室 / 莫扬）
macos/UI/ContentPipelineBar.swift:118: \(state) · 前往\(nodeStage.workspaceMode.title)
macos/UI/FollowerDashboard.swift:224: \(account.displayName)粉丝走势
macos/UI/FollowerDashboard.swift:233: 都不是／换主页链接…
macos/UI/FollowerDashboard.swift:238: \(account.platform) · \(account.displayName)的作品
macos/UI/FollowerDashboard.swift:349: 确认\($0.platform)账号
macos/UI/InboxDashboardView.swift:273: 停在\(entry.stage.title) \(stalled) 天
macos/UI/InboxDashboardView.swift:279: \(action.title) · \(when)\(when.last?.isNumber == true ? " " : "")改过
macos/UI/InboxFollowerDashboardView.swift:213: 还没有数据 ·
macos/UI/InsightsRulesWorkspaceView+Cohort.swift:36: 历史对照 · D+1 / D+3 / D+7
macos/UI/InsightsRulesWorkspaceView+TabsAndActions.swift:99: 沉淀写作规则（可逐条启用/停用）
macos/UI/InsightsRulesWorkspaceView+TabsAndActions.swift:232: 选择平台导出的作品数据（CSV / TSV / JSON）
macos/UI/InsightsRulesWorkspaceView+TabsAndActions.swift:274: \(url.lastPathComponent) · 匹配 \(matched) 条 / 跳过 \(records.count - matched) 条。只写入下方列出的目标；未匹配项不会写入当前作品。指标按现有规则去重。
macos/UI/InsightsRulesWorkspaceView+TabsAndActions.swift:394: 选择一条内容后汇总赞/藏/评/转
macos/UI/InsightsRulesWorkspaceView.swift:19: 累计赞/藏/评/转
macos/UI/InsightsRulesWorkspaceView.swift:20: 平均互动 / 完播率
macos/UI/InsightsRulesWorkspaceView.swift:195: 2s跳出%
macos/UI/InsightsRulesWorkspaceView.swift:196: 5s完播%
macos/UI/InsightsRulesWorkspaceView.swift:197: 30s留存%
macos/UI/InsightsRulesWorkspaceView.swift:279: 查看／编辑结论…
macos/UI/InsightsRulesWorkspaceView.swift:317: 综合互动率 (赞藏评转/播放)
macos/UI/InsightsRulesWorkspaceView.swift:396: •  30s留存 %.1f%%
macos/UI/InspectorAndPalette.swift:150: 绑定发布链接/ID…
macos/UI/InspectorAndPalette.swift:287: 发布绑定: 尚未绑定外部链接/作品 ID
macos/UI/InspectorAndPalette.swift:295: 条目 ID: \(item.id)\nstoreRev: r\(store.snapshot.revision) | hash: \(store.snapshot.hash.prefix(20))…
macos/UI/InspectorAndPalette.swift:481: 绑定已发布视频链接 / 作品 ID
macos/UI/InspectorAndPalette.swift:488: 平台（如 B站 / YouTube / 抖音 / 小红书）
macos/UI/InspectorAndPalette.swift:491: 平台作品 ID（如 BV号 / aweme_id / video_id）
macos/UI/InspectorAndPalette.swift:502: 不新增／修改关联账号
macos/UI/IntegrationToolsWindow.swift:282: 正在转写第 \(index) / \(total) 段
macos/UI/IntegrationToolsWindow.swift:283: \(index) / \(total) 段
macos/UI/MediaReviewWorkspaceView+QA.swift:177: ⚠ 请先在左侧选择一条已关联的 MP4/MOV/M4V/MP3/WAV/M4A 素材，再执行音频与气口体检。
macos/UI/MediaReviewWorkspaceView+QA.swift:194: 写入冷场时间码批注 (\(min(8, report.silenceSegments.count))处)
macos/UI/MediaReviewWorkspaceView.swift:212: 拖入 MP4/MOV，或点「关联成片…」。
macos/UI/MediaReviewWorkspaceView.swift:499: 原生播放器当前仅支持 MP4 / MOV / M4V / MP3 / WAV / M4A，请转码为 MP4 后再关联。
macos/UI/MenuSymbols.swift:28: 显示 / 隐藏导航栏
macos/UI/MenuSymbols.swift:29: 显示 / 隐藏内容列表
macos/UI/MenuSymbols.swift:30: 显示 / 隐藏检查器
macos/UI/PackagingPreviewCanvas.swift:170: 绿虚线框：安全文字区  ·  红区：平台状态栏 / 底部文案 / 右侧按钮遮挡区
macos/UI/PanelUI.swift:37: b站
macos/UI/SettingsWindowController.swift:180: 粘贴或移除 DeepSeek / TikHub 的 API 密钥（保存在登录钥匙串）
macos/UI/StudioWorkspaceView+Actions.swift:334: 按平台语境重写口播（B站 / YouTube）
macos/UI/StudioWorkspaceView+Actions.swift:342: 复制 B站 / YouTube 简介章节时间轴
macos/UI/StudioWorkspaceView+Actions.swift:474: 当前还没有可对比的脚本历史版本。\n修改并保存脚本，或点击右上角「生成脚本框架 / AI 生成」后，系统会自动保留每版草稿供你逐行对比与采纳。
macos/UI/StudioWorkspaceView+Editor.swift:218: \(chars) 字 · 约 \(time) ·
macos/UI/StudioWorkspaceView.swift:165: 封面角标 / 前 3 秒副标题
macos/UI/StudioWorkspaceView.swift:182: 封面副标 / 开场钩子
macos/UI/StudioWorkspaceView.swift:270: B-Roll对比
macos/UI/StudioWorkspaceView.swift:270: 收口CTA
macos/UI/StudioWorkspaceView.swift:271: 画面 / B-Roll 描述
macos/UI/StudioWorkspaceView.swift:350: 脚本版本对比（新增绿底 / 删除红底）
macos/UI/TeleprompterWindowController.swift:140: 开始 / 暂停滚词（空格）
macos/UI/TeleprompterWindowController.swift:157: 切换全屏（F / ⌃⌘F）
macos/UI/TeleprompterWindowController.swift:206: 空格 播放/暂停  ·  ↑↓ 语速  ·  +/- 字号  ·  M 镜像  ·  R 回到开头  ·  F 全屏  ·  Esc 退出
macos/UI/TeleprompterWindowController.swift:253: [00:00-00:05 前5秒钩子]\n\(coreHook)\n\n（正文尚未撰写，可在创作台继续补充。）
macos/UI/WorkspaceDetailController.swift:210: 补充发布时间／账号…
````

### 任务 5 · 快照

CLI 签名为 `--dump-snapshots <目录> --root <fixture>`，可用 `--snapshot-pipeline` 同时生成七阶段图。菜单栏入口使用 Claude 已接入的 `@objc func makeContentForSnapshot() -> NSViewController`。本次实跑生成 56 张 PNG，其中新增浅色、深色各 4 张，已核查画面。

| 画面 | 浅色绝对路径 | 深色绝对路径 |
| --- | --- | --- |
| 排期周视图 | `/private/tmp/codex-round2-verify.wp2V2A/latest/snapshots/09-schedule-week.png` | `/private/tmp/codex-round2-verify.wp2V2A/latest/snapshots/dark/09-schedule-week.png` |
| 专注写作 60 秒目标 | `/private/tmp/codex-round2-verify.wp2V2A/latest/snapshots/10-studio-focus-60s.png` | `/private/tmp/codex-round2-verify.wp2V2A/latest/snapshots/dark/10-studio-focus-60s.png` |
| 关于窗口 | `/private/tmp/codex-round2-verify.wp2V2A/latest/snapshots/11-about.png` | `/private/tmp/codex-round2-verify.wp2V2A/latest/snapshots/dark/11-about.png` |
| 菜单栏粉丝面板 | `/private/tmp/codex-round2-verify.wp2V2A/latest/snapshots/12-followers-popover.png` | `/private/tmp/codex-round2-verify.wp2V2A/latest/snapshots/dark/12-followers-popover.png` |

周视图使用 `setCalendarModeForTest(.week)`，抓取后恢复原模式。60 秒目标使用进程内的 volatile defaults，抓取后恢复临时域。fixture 副本为 `/private/tmp/codex-round2-verify.wp2V2A/latest/snapshot-fixture`，抓取前后 `state.json` 的 SHA-256 一致。关于窗口复用原生菜单动作，快照进程的 About 缺少工作区修订号。原生 popover 的离屏抓取带有系统玻璃边缘彩带。

### 验收命令与输出

构建和原生验收使用隔离源码副本，避免争用项目的 `macos/.build`。构建、原生验收、侧车测试和快照均通过 `env -u` 去掉交接文档列出的四个凭证或地址环境变量。快照与验证使用隔离 fixture。

**构建 · 退出 0**

````text
$ CUTLOOM_DIST_DIR=/private/tmp/codex-round2-dist bash macos/build-app.sh
ld: warning: ignoring file '/Library/Developer/CommandLineTools/usr/lib/swift/macosx/libswiftCompatibilityPacks.a': fat file missing arch 'x86_64', file has 'arm64,arm64e'
ld: warning: ignoring file '/Library/Developer/CommandLineTools/usr/lib/swift/macosx/libswiftCompatibilityPacks.a': fat file missing arch 'x86_64', file has 'arm64,arm64e'
/private/tmp/codex-round2-verify.wp2V2A/latest/source/macos/.build-app.10433: replacing existing signature
content-pipeline-5000: PASS (8.98 ms)
F4: 5000-character editor timing median 0.85 ms
Follower works self-test passed: four platform fixtures, release matching, 24h review, minute idempotency, legacy cache, disk round-trip and rollback
follower-trends: PASS (gaps, totals, intervals, deltas, read-only and cache refresh)
follower-trends-5000: PASS (2.11 ms cold, 0.00 ms cached)
round2-quick-look-1000: PASS (cold 0.126 ms, warm median 0.062 ms, warm max 0.072 ms)
round2-accounts-5000: PASS (15 switches; first 21.85 ms, median 12.56 ms, max 21.85 ms; synchronous layout)
canonical-hash-migration: PASS
lock-pid-start-reuse: PASS
no-lost-work: PASS (100 KB draft write 0.949 ms)
no-lost-work-ui: denied save, cancelled/discarded navigation, recovery and warning OK
{
  "dryRun" : true,
  "ok" : true,
  "source" : "agent:cli-bot",
  "status" : "pending",
  "willInsert" : [
    {
      "accountId" : "acct_modian_bilibili",
      "date" : "2026-11-12",
      "followers" : 13000,
      "source" : "agent:cli-bot"
    }
  ],
  "willOverwrite" : [

  ]
}
follower-home: PASS (grid, empty platform, period, colors, startup and review navigation)
Self-test passed: canonicalHash=sha256:0cadb1b208ed9b1e5511fcfa09d90ed68e398bd3a219b3e761524003a78b653b rev=r100
refresh-deadline-offline-cancellation: PASS (0.145 ms offline batch)
round2-follower-refresh: PASS (mocked HTTP, updated, missing credentials, already running, offline, cancellation)
Integration self-test passed: credentials, DeepSeek web/image, OCR/files, ASR/TTS, TikHub (5 platforms); mocked HTTP
/private/tmp/codex-round2-dist/CutLoom.app
env -u DEEPSEEK_API_KEY -u TIKHUB_API_KEY -u MEDIA_WORKBENCH_LLM_API_KEY -u    154.50s user 10.97s system 98% cpu 2:47.33 total
````

Bundle 经 `codesign --verify --deep --strict` 验证，`lipo -archs` 输出 `x86_64 arm64`。

**原生验收 · 退出 1**

全部新增断言通过。脚本到 lint 时因 `App/CutLoomApp.swift` 620 行超过 600 行上限退出，该文件超出本轮 Codex 修改范围。独立跑完了脚本中 lint 之后的 CLI 检查。以下输出里的逐条文案警告已完整列在上方。

````text
$ CUTLOOM_APP_BUNDLE=/private/tmp/codex-round2-dist/CutLoom.app bash macos/test-native.sh
independent-runtime: PASS
native-js-canonical-floats: PASS
content-pipeline-5000: PASS (8.79 ms)
F4: 5000-character editor timing median 0.85 ms
Follower works self-test passed: four platform fixtures, release matching, 24h review, minute idempotency, legacy cache, disk round-trip and rollback
follower-trends: PASS (gaps, totals, intervals, deltas, read-only and cache refresh)
follower-trends-5000: PASS (2.17 ms cold, 0.00 ms cached)
round2-quick-look-1000: PASS (cold 0.129 ms, warm median 0.064 ms, warm max 0.070 ms)
round2-accounts-5000: PASS (15 switches; first 19.68 ms, median 12.37 ms, max 19.68 ms; synchronous layout)
canonical-hash-migration: PASS
lock-pid-start-reuse: PASS
no-lost-work: PASS (100 KB draft write 0.942 ms)
no-lost-work-ui: denied save, cancelled/discarded navigation, recovery and warning OK
{
  "dryRun" : true,
  "ok" : true,
  "source" : "agent:cli-bot",
  "status" : "pending",
  "willInsert" : [
    {
      "accountId" : "acct_modian_bilibili",
      "date" : "2026-11-12",
      "followers" : 13000,
      "source" : "agent:cli-bot"
    }
  ],
  "willOverwrite" : [

  ]
}
follower-home: PASS (grid, empty platform, period, colors, startup and review navigation)
Self-test passed: canonicalHash=sha256:c36e9e379d33c4b39b74ab4610fe9eca36ea9ce8cbbbd0e5555adb86956c8649 rev=r100
refresh-deadline-offline-cancellation: PASS (0.082 ms offline batch)
round2-follower-refresh: PASS (mocked HTTP, updated, missing credentials, already running, offline, cancellation)
Integration self-test passed: credentials, DeepSeek web/image, OCR/files, ASR/TTS, TikHub (5 platforms); mocked HTTP
native-state: PASS
content-review-history: PASS
content-import-review-stage: PASS
content-changed-input-gate: PASS
content-quarantine-gate: PASS
schedule-metric: PASS
platform-stage: PASS
proposal-replay: PASS
backup-recovery: PASS
pending-commit-recovery: PASS
handoff-v2-field-concurrency: PASS
video-data-ingest-interfaces: PASS
[lint] Running deterministic guardrails on /private/tmp/codex-round2-verify.wp2V2A/latest/source/macos...
LINT FAIL [file-size-ceiling]: App/CutLoomApp.swift has 620 lines (limit 600). Split into focused modules.
LINT WARN [ui-copy-spacing]: 122 Chinese copy fragments
env -u DEEPSEEK_API_KEY -u TIKHUB_API_KEY -u MEDIA_WORKBENCH_LLM_API_KEY -u    6.15s user 1.17s system 94% cpu 7.738 total
$ CutLoom --verify-ui --root /private/tmp/codex-round2-verify.wp2V2A/latest/snapshot-fixture
{"ok": true, "issueCount": 0, "viewCount": 9339}
post-lint CLI assertions: PASS (list, lint-item result, verify-ui 0 issues / 9339 views)
````

**侧车 · 退出 0**

````text
$ (cd sidecar && npm test)

> cutloom-sidecar@1.0.0 test
> node --test test/*.test.mjs

TAP version 13
# (node:5283) ExperimentalWarning: SQLite is an experimental feature and might change at any time
# (Use `node --trace-warnings ...` to show where the warning was created)
# Subtest: dual-brand profile routing isolates chromePort and userDataDir
ok 1 - dual-brand profile routing isolates chromePort and userDataDir
  ---
  duration_ms: 1.281583
  type: 'test'
  ...
# Subtest: hub.run stops ALL 7 platforms at awaiting_user with zero submit clicks and archives screenshots
ok 2 - hub.run stops ALL 7 platforms at awaiting_user with zero submit clicks and archives screenshots
  ---
  duration_ms: 17.231542
  type: 'test'
  ...
# Subtest: hub.run honors skip platforms and hub.sync alerts on >60s schedule drift
ok 3 - hub.run honors skip platforms and hub.sync alerts on >60s schedule drift
  ---
  duration_ms: 9.378292
  type: 'test'
  ...
# Subtest: validateBundleWithPlugin supports external plugin validators and CutLoom bundle format
ok 4 - validateBundleWithPlugin supports external plugin validators and CutLoom bundle format
  ---
  duration_ms: 29.709875
  type: 'test'
  ...
# (node:5284) ExperimentalWarning: SQLite is an experimental feature and might change at any time
# (Use `node --trace-warnings ...` to show where the warning was created)
# Subtest: parseMetricNumber and resolveFollowerSeries handle localized numbers and backfill
ok 5 - parseMetricNumber and resolveFollowerSeries handle localized numbers and backfill
  ---
  duration_ms: 0.879958
  type: 'test'
  ...
# Subtest: collectBrandTelemetry strictly queues pending records in real CutLoom CLI and excludes them from widget-summary until approved
ok 6 - collectBrandTelemetry strictly queues pending records in real CutLoom CLI and excludes them from widget-summary until approved
  ---
  duration_ms: 220.910584
  type: 'test'
  ...
# Subtest: Feishu cards cover awaiting_user, login-expired, schedule-mismatch, pending-queued, and cohort-review
ok 7 - Feishu cards cover awaiting_user, login-expired, schedule-mismatch, pending-queued, and cohort-review
  ---
  duration_ms: 14.685584
  type: 'test'
  ...
# Subtest: timingSafeTokenEqual handles unequal lengths cleanly
ok 8 - timingSafeTokenEqual handles unequal lengths cleanly
  ---
  duration_ms: 0.143458
  type: 'test'
  ...
# Subtest: Read-only Widget HTTP server enforces token auth, rejects writes, serves dual-brand active data & sips thumbnail
ok 9 - Read-only Widget HTTP server enforces token auth, rejects writes, serves dual-brand active data & sips thumbnail
  ---
  duration_ms: 238.062709
  type: 'test'
  ...
1..9
# tests 9
# suites 0
# pass 9
# fail 0
# cancelled 0
# skipped 0
# todo 0
# duration_ms 308.192917
````

完整日志位于 `/private/tmp/codex-round2-verify.wp2V2A/latest/build.log`、`/private/tmp/codex-round2-verify.wp2V2A/latest/native-test.log`、`/private/tmp/codex-round2-verify.wp2V2A/sidecar-test.log`、`/private/tmp/codex-round2-verify.wp2V2A/latest/verify-ui.log` 和 `/private/tmp/codex-round2-verify.wp2V2A/latest/snapshots.log`。

### Claude 联调记录

菜单栏当前传入 `manual: true`，与复盘页「刷新全部」使用同一路径，会重新查询今天已尝试的绑定账号。按钮提示里的「不会重复扣次数」和 `.nothingToRefresh` 的「今天都已更新」与该调用语义有出入。复盘页已在刷新时打开菜单栏面板，按钮会以禁用态创建。该面板需要监听协调器的 `didChange` 才能在结束时原位恢复按钮，这个接线属于菜单栏 UI。
