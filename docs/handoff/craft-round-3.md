# 第三轮：改英文名、账号可撤销删除、数据解读（Codex 部分）

用户反馈四件事：英文名还是 CutLoom；图标不是自己的风格、侧栏挤；加错的账号找不到地方删；参考 maitian（github.com/CzzzzzzJ/mdldm-maitian）。界面部分 Claude 同时在做（自绘图标、侧栏、账号右键 / Delete 键删除、数据解读卡片、走势图发布标注、日历状态）。**两边同时改代码**，守住文件范围。

## 任务

### 1. 英文名改成 Inchwise（必须）

用户在 Finder、Dock、压缩包、iPhone 小组件页面看到的还是 CutLoom / MediaWorkbench。

- 构建产物改为 `Inchwise.app`，`CFBundleExecutable` 改为 `Inchwise`（`macos/Info.plist`、`macos/build-app.sh`）。发布压缩包改为 `Inchwise-macOS-<arch>.zip`。
- **不改**：`CFBundleIdentifier`（`local.cutloom.native`，偏好和钥匙串靠它）、数据目录 `~/Library/Application Support/MediaWorkbench`、环境变量名 `CUTLOOM_*`、Swift 类型名、UserDefaults 键。
- 所有按路径找可执行文件的地方都要跟着改，并兼容旧路径：`macos/test-native.sh`、`macos/lint.sh`、`sidecar/src/cutloom-bridge.mjs`（默认 bin 先找 `Inchwise.app/Contents/MacOS/Inchwise`，找不到再找旧的 `CutLoom.app/Contents/MacOS/CutLoom`）、`sidecar` 配置示例、`bin/**`、`docs/handoff/README.md` 的命令。
- 用户能看到的文字：`sidecar/src/widget-server.mjs`（「CutLoom iPhone 小组件安装」「CutLoom 看板」等）、飞书卡片、CLI 帮助 / 错误提示里的「CutLoom」→「积微」（英文语境写 Inchwise）。代码里的函数名、日志前缀可以不改。
- 自测：构建产物路径、`Contents/MacOS/Inchwise` 存在、`CFBundleExecutable == "Inchwise"`、bundle id 不变；sidecar 测试覆盖新旧 bin 路径回退。

### 2. 账号可撤销删除

现在 `WorkspaceStore.deleteAccount(id:)` 直接删账号和全部快照，不能撤销。仿照条目的 `deleteItemForUndo` / `restoreDeletedItem`（`WorkspaceStore+DeleteUndo.swift`）：

```swift
struct DeletedAccountTombstone { let id: String; let displayName: String /* 其余 fileprivate */ }
extension WorkspaceStore {
    func deleteAccountForUndo(id: String) -> DeletedAccountTombstone?
    func restoreDeletedAccount(_ tombstone: DeletedAccountTombstone) -> Bool
}
```
- 捕获并恢复：账号行、它的全部快照（含待审 pending）、所有用 `accountId` 引用它的行（作品 / 发布 / 粉丝作品同步缓存等，自己查全）。原位置恢复，恢复后快照索引（`accountSnapshotIndex`）失效重建。
- 工作区被替换（stateID 变了）或 ID 被占用时恢复失败并给 `errorMessage`，与条目一致。
- 自测：删除后再恢复，`state.json` 规范哈希回到删除前（除 revision）；连续删两个再按相反顺序恢复；被引用的行一起回来。

### 3. 数据解读（只读，仿 maitian「数据分析」）

新增 `macos/Core/FollowerInsights.swift`：

```swift
struct FollowerInsight: Equatable {
    enum Kind: String { case gain, publishDay, views, engagement }
    let kind: Kind
    let tag: String          // 「涨粉」「发布日」「播放」「互动」
    let text: String         // 一句完整中文
    let emphasis: [String]   // text 里要加粗的片段（平台名、数字），按出现顺序
}
extension WorkspaceStore { func followerInsights(days: Int = 7, endingOn day: String) -> [FollowerInsight] }
```
规则（数据不够就不出那一条，最多 4 条，按上面顺序）：
- gain：近 N 天涨粉最多的平台及其占全平台涨粉的百分比。例：「近 7 天涨粉最多的是小红书 +256，占全平台 +691 的 37%。」
- publishDay：最近一次发布当天全平台涨粉，与之前 7 天日均比较。例：「『10 个 Bot 组』发布当天全平台涨了 86 粉，比前 7 天日均（95）少 9%。」
- views：最近一期已发布作品播放最多的平台占比（有作品指标时）。
- engagement：该期互动率最高和最低的平台及倍数。
- 数字格式与界面一致（千分位、`+` 号、百分比取整）；中文与数字之间空格按 `docs/design/visual-language.md`。
- 1000 条、5000 快照的工作区里 < 5 ms；自测覆盖每条规则的出与不出。

### 4. 走势图的发布标注数据

```swift
struct PublishMarker: Equatable { let day: String /* yyyy-MM-dd */; let itemID: String; let title: String; let platforms: [String] }
extension WorkspaceStore { func publishMarkers(from: String, to: String) -> [PublishMarker] }
```
- 来自已发布的发布记录（`publishedAt`），同一天同一条只出一个，按日期排序。

### 5. 日历条目状态

排期日历要像 maitian 那样区分「已发布 / 已定时 / 等你点发布 / 计划中 / 异常」。

```swift
enum ReleaseCalendarState: String { case published, scheduled, awaitingUser, planned, failed }
struct ReleaseCalendarInfo: Equatable { let state: ReleaseCalendarState; let views: Int? }
extension WorkspaceStore { func releaseCalendarInfo(itemID: String, platform: String) -> ReleaseCalendarInfo }
```
- 判定沿用现有发布 / 侧车状态（`awaiting_user`、失败、已有 `publishedUrl` 等），在报告里写清每种状态的判定来源。`views` 只在已发布且有指标时给。

## 文件范围

可改：`macos/Core/**`（新增为主，改已有写路径要说明）、`macos/Services/**`、`macos/Info.plist`、`macos/*.sh`、`sidecar/**`、`bin/**`、`core/**`、`macos/App/CutLoomSelfTests+Round3.swift`（新，从 `CutLoomSelfTests.swift` 主流程挂进去）、`macos/App/IntegrationSelfTests.swift`、`docs/handoff/README.md`、本文件「Codex 报告」。

禁止碰：`macos/UI/**`、`macos/App/CutLoomApp*.swift`、`macos/App/MainSplitViewController.swift`、`macos/Assets/**`、`macos/App/CutLoomSelfTests+Craft*.swift`、`+UIPolish.swift`、`+SnapshotFixtures.swift`。不提交，不回退已有改动。

## 构建注意

- 自己的输出目录：`CUTLOOM_DIST_DIR=/private/tmp/codex-round3-dist`；Claude 用另一个目录。改名后测试用 `CUTLOOM_APP_BUNDLE=/private/tmp/codex-round3-dist/Inchwise.app`。
- 编译错误出在你没改的文件时等一会儿再编，不要改那些文件。
- 去掉真实密钥：`env -u DEEPSEEK_API_KEY -u TIKHUB_API_KEY -u MEDIA_WORKBENCH_LLM_API_KEY -u MEDIA_WORKBENCH_LLM_BASE_URL`。不碰真实 `~/Library/Application Support/MediaWorkbench`。

## 验收

```bash
CUTLOOM_DIST_DIR=/private/tmp/codex-round3-dist bash macos/build-app.sh
CUTLOOM_APP_BUNDLE=/private/tmp/codex-round3-dist/Inchwise.app bash macos/test-native.sh
(cd sidecar && npm test)
```
全部通过（lint 不能有 FAIL）。报告写：最终接口签名、改名涉及的文件清单、数据解读在 fixture 上的实际输出、各状态判定来源、验收输出。

## Codex 报告

### 接口

```swift
// WorkspaceStore
func deleteAccountForUndo(id: String) -> DeletedAccountTombstone?
func restoreDeletedAccount(_ tombstone: DeletedAccountTombstone) -> Bool
func followerInsights(days: Int = 7, endingOn day: String) -> [FollowerInsight]
func publishMarkers(from: String, to: String) -> [PublishMarker]
func releaseCalendarInfo(itemID: String, platform: String) -> ReleaseCalendarInfo
```

`DeletedAccountTombstone` 对调用方公开 `id` 和 `displayName`。`FollowerInsight` 提供 `kind`、`tag`、`text`、`emphasis`。`PublishMarker` 提供 `day`、`itemID`、`title`、`platforms`。`ReleaseCalendarInfo` 提供 `state` 和可选 `views`。

### 改名涉及的文件

- `macos/Info.plist`、`macos/app-paths.sh`、`macos/build-app.sh`、`macos/test-native.sh`、`macos/lint.sh`。生成 `Inchwise.app/Contents/MacOS/Inchwise` 和 `Inchwise-macOS-<arch>.zip`，逐次隔离构建目录。脚本优先查找新包，再兼容旧包。构建和测试核对可执行文件以及 `local.cutloom.native` 标识。
- `macos/Services/NativeVerification.swift`、`bin/handoff.mjs`、`core/contracts/INGEST.md`、`docs/handoff/README.md`。更新可见 CLI 文案与验收示例。
- `sidecar/config.example.json`、`sidecar/package.json`、`sidecar/README.md`、`sidecar/src/config.mjs`、`sidecar/src/cutloom-bridge.mjs`、`sidecar/src/collectors.mjs`、`sidecar/src/feishu.mjs`、`sidecar/src/widget-server.mjs`、`sidecar/test/m3-bridge.test.mjs`、`sidecar/test/m4-widget-and-feishu.test.mjs`。保留 `CUTLOOM_BIN` 显式覆盖，兼容旧的默认路径和自定义配置。安装页、看板名称和飞书卡片显示积微。Scriptable 小组件内部固定文案在 Claude 负责的 `sidecar/widget/**`。

### 账号撤销与发布标注

- 现有写路径 `WorkspaceStore+Accounts.swift` 的 `deleteAccount(id:)` 复用新实现。删除和恢复都先持锁读取最新落盘状态。按原位置保存并恢复原始账号行、全部快照、`accountId` 引用行、由已删 `releaseId` 关联的旧指标，以及 `followerWorks`、`followerAttemptDays` 中的账号条目。恢复后重建账号快照索引。工作区 ID 改变或原行 ID 被占用时，返回 `false` 并设置 `errorMessage`。
- 测试直接读取落盘的 `state.json`，比较排除事务版本 `revision` 和提交时间 `updatedAt` 后的规范哈希。两个字段都会随正常提交更新，并计入协议哈希。单次删除恢复及连续删两条后逆序恢复均通过比较。
- 发布标注只使用有效 `publishedAt`，带时区时间戳转换为本地日期。查询包含起止日期，同一天同一作品合并去重平台，按日期、作品 ID 排序。

### 数据解读 fixture

```text
近 7 天涨粉最多的是小红书 +256，占全平台 +691 的 37%。
『10 个 Bot 组』发布当天全平台涨了 86 粉，比前 7 天日均（95）少 9%。
『10 个 Bot 组』播放最多的是小红书 12,000 次，占已记录播放的 60%。
『10 个 Bot 组』互动率最高的是小红书（5%），是最低的B站（2%）的 2.5 倍。
```

粉丝统计要求启用账号在比较日期有生效快照。发布日采用最近一笔实际发布，前 7 天日均用两端粉丝总量的净变化除以 7。作品指标采用首发时间最近的一期及截止日期内的有效累计样本。播放占比采用有指标的平台。互动率以样本里有记录的赞、评、分享、收藏之和除以播放量，最低互动率为零时省略倍数。分平台播放占比和互动率参考麦田的单期复盘。 [麦田项目说明](https://github.com/CzzzzzzJ/mdldm-maitian#它做什么)

### 日历状态来源

| 状态 | 判定来源 |
| --- | --- |
| `published` | 原生发布记录的 `published`、有效 `publishedAt` 或非空 `publishedUrl` 优先。侧车任务 `published` 同样可确认发布。 |
| `scheduled` | 侧车任务或最近有效原生发布记录的 `scheduled`。 |
| `awaitingUser` | `awaiting_user` 或 `filled`，已填好、等待人工提交。 |
| `planned` | `planned`、`pending`、`running`、`ready`、`staged`、`skipped`，以及缺少有效状态。 |
| `failed` | `failed`、`not_logged_in`、`stopped`。 |

除原生的已发布证据外，优先采用侧车 SQLite `tasks` 中按作品 ID 和平台匹配的状态，再用最近有效原生记录。同一轮日历刷新复用侧车库的只读查询。`views` 仅对已发布状态返回，使用匹配该发布的最新有效累计播放样本，真实零值也会返回。旧指标缺 `releaseId` 时，作品和平台须能唯一关联到发布记录。

### 验收

共享工作区的两次构建分别遇到日历 UI 和 UI 自测在编译期间被改动。最终使用同轮源码的临时快照运行原生构建和全套测试，侧车测试在仓库内运行，并显式使用新构建的 Inchwise。所有命令均移除了真实服务密钥，业务测试使用临时工作区。

- `bash macos/build-app.sh` 退出 0。`Self-test passed`、`Integration self-test passed`。产物为 `/private/tmp/codex-round3-dist/Inchwise.app` 和 `/private/tmp/codex-round3-dist/Inchwise-macOS-universal.zip`。`CFBundleExecutable` 为 `Inchwise`，bundle ID 为 `local.cutloom.native`。`lipo` 确认 `x86_64 arm64`，签名与 ZIP 完整性检查通过。工具链针对兼容库发出 x86_64 切片缺失警告，最终可执行文件包含两个架构，运行自测在当前 arm64 Mac 上完成。
- `bash macos/test-native.sh` 退出 0。`app-bundle-identity: PASS`、`round3-account-undo: PASS`、`round3-publish-calendar: PASS`、`[lint] PASS`、`native-verification-and-lint: PASS`、`native-suite: PASS`。lint 仍输出 UI 文案间距提示。
- `round3-insights: PASS`。1,000 条作品、1,001 条发布记录、5,000 条粉丝快照的大样本首次查询，构建自测为 **2.028 ms**，原生全套复测为 **1.967 ms**，均低于 5 ms。覆盖四条解读的缺数据分支，以及待审、增量、截止日之后的样本过滤。
- `sidecar npm test` 退出 0，10 项通过，0 失败，0 跳过。含优先使用新路径、回退可执行的旧路径，以及新 Inchwise CLI 上的待审导入和小组件回读。

原始验收日志为 `/private/tmp/codex-round3-build.log`、`/private/tmp/codex-round3-native.log`、`/private/tmp/codex-round3-sidecar.log`。本轮由 `CutLoomSelfTests.swift` 主流程调用新增的 `CutLoomSelfTests+Round3.swift`。未提交。

