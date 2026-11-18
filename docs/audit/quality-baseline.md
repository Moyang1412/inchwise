# CutLoom 质量体检基线

## 环境与复跑

- 在 macOS（Apple Silicon，登录桌面会话）安装 Xcode Command Line Tools 和 Node 22+，以普通用户从仓库根目录运行 `bash test/quality/run-baseline.sh`。检查 `test -s test/quality/out/baseline.json`。`out/` 已忽略；最终 JSON 原子覆盖，失败时不会覆盖上次成功结果，复跑须核对 `runAt`。
- 脚本用当前工作树的 Swift 源码编译 `-O` 原生探针，读写只在随机 `/tmp/cutloom-quality.*` 根目录；`HOME` / `CFFIXED_USER_HOME` 隔离，模型环境变量清除。合成数据不带可访问的远程资源。测试使用 injected mock 或无监听的 `127.0.0.1`，不使用真实 Key、账号或付费服务。`productSourceSha256` 覆盖四个保护目录内已跟踪及非忽略未跟踪文件，`productSourceUnchanged` 比较运行前后。
- seed 是当前代码创建的空工作台及内建预设，不是用户数据库。500/5000 档为 1:1:1:1 的条目、episode、release、metric snapshot，单品牌/单平台，D+1/D+3/D+7 轮换；无大媒体素材。seed 无可编辑条目，**仅保存测量**用一条占位条目。所有容量是逻辑字节，不等于 APFS 实占。不把杀进程等同于断电，也不把测试探针的首布局等同于可交互检测。

## A. 操作速度、存储

首轮：macOS 27.0 / arm64 / Node v22.23.5，2026-11-19 01:30（UTC+8）。下表单位 ms；100 次真实 `update(item:)` 的 p95 为 nearest rank，其余计时取中位数（5000 档 UI 切换单次）。原始样本见 `baseline.json`。

| 测量方法 → 数字 | seed | 500 | 5000 | 严重度与位置 |
| --- | ---: | ---: | ---: | --- |
| 新进程执行 `--verify-ui` 的原生入口全流程；含两次 load、各模式核验及 run-loop 等待，**冷启动的上游代理，不是首屏时间** | 2276，0 问题 | 3649，0 问题 | >20,000，达到脚本预算，未拿到核验结果 | P1；`macos/Services/NativeVerification.swift:196`、`:241` |
| 补充代理：`WorkspaceStore` 已初始化后到 test window 首次同步 layout，不含进程拉起/状态加载，不等于已接收真实用户事件 | 280 | 326 | 436 | P1；`test/quality/QualityProbe.swift:90`、`macos/App/CutLoomApp.swift:29` |
| `persist(reason:)` 独立测 5 次，先在内存改一条标题及 episode 投影，计时不含构造编辑及 rebuild | 1.3 | 73.8 | 722.8 | P1；`macos/Core/WorkspaceStore+Persistence.swift:327` |
| `update(item:)` 真正单改一条标题 100 次，关闭 observers，含持久化/重建；中位 / p95 | 2.1 / 2.4 | 75.4 / 80.0 | 735.9 / 745.1 | P1；`macos/Core/WorkspaceStore.swift:200` |
| 备份、三次 hash、编码、原子 journal/state、追加事件，依次列五个**分段代理** | 0.10 / 0.57 / 0.06 / 0.22 / 0.04 | 0.13 / 63.5 / 5.65 / 0.80 / 0.05 | 0.19 / 634.4 / 56.25 / 3.99 / 0.06 | P1，优先看 hash；`macos/Core/WorkspaceStore+Persistence.swift:332`、`:340`、`:352`、`:356`、`:379`、`:384`、`:397` |
| 重新加载 `load(scanAccountInbox: false)`，含读取/迁移检查/重建；不扫账号收件箱 | 0.49 | 50.1 | 481.8 | P1；`macos/Core/WorkspaceStore.swift:85` |
| `rebuildItems()`，5 次、只测重新投影 | 0.02 | 1.01 | 10.29 | P2；`macos/Core/WorkspaceStore+Persistence.swift:419` |

分段试验复用 `createBackup`、原生 canonical hash、原子写及 `appendEvent`，备份不计修剪，原子写到隔离子目录，追加用真实最后一条事件；没有在产品 `persist` 内打点，不把代理数字做相减或强行求和。Hash 代理只计三次计算，不含磁盘反序列化。未测 `fsync`、系统冷缓存或外接盘。

工作区在 1400×880 浅色窗口中依次测 `switchMode` + 同步 layout；检查器单独计展开；60 ms 驱动 run-loop 的等待不计入区间。包括当前代码实际可核验的 6 工作区及复盘详情。

| 界面 | seed | 500 | 5000 | 严重度与位置 |
| --- | ---: | ---: | ---: | --- |
| 今天 | 17.9 | 57.7 | 166.4 | P1 `macos/UI/InboxDashboardView.swift:270` |
| 创作台 | 9.1 | 20.5 | 37.4 | P2 `macos/UI/StudioWorkspaceView.swift:451` |
| 审片 | 6.8 | 15.4 | 21.1 | P2 `macos/UI/MediaReviewWorkspaceView.swift:329` |
| 排期 | 6.7 | 25.7 | 84.9 | P2 `macos/UI/SchedulePublishWorkspaceView.swift:283` |
| 复盘默认 | 26.9 | 21.8 | 27.6 | P2 `macos/UI/WorkspaceDetailController.swift:288` |
| **复盘详情** | 8.8 | 348.6 | **21,331** | **P0 同步卡死约 21 s** `macos/Core/CohortReviewEngine.swift:100` |
| 账号 | 27.6 | 25.0 | 26.8 | P2 `macos/UI/AccountsWorkspaceView.swift:238` |
| 检查器展开 | 4.4 | 5.1 | 18.0 | P2 `macos/App/MainSplitViewController.swift:265` |

100 次成功编辑前 → 后（bytes；备份以 `backups/` 文件逻辑大小计）：

| 规模 | state.json | events.ndjson | backups/ |
| --- | ---: | ---: | ---: |
| seed（无条目原始值为 4416 / 423 / 0 B；下行以建一条占位后为起点） | 5,365 → 5,357 | 848 → 43,534 | 4,416（1）→ 267,702（50） |
| 500 | 1,751,712 → 1,752,027 | 846 → 43,528 | 0 → 87,601,200（50） |
| 5000 | 17,532,214 → 17,532,529 | 846 → 43,528 | 0 → 876,626,300（50） |

现象：P1，备份上限是 50 份，不是字节上限；相同标题长度下 state 本身基本不涨，事件长约 42.7 KB/100 次，本路径未轮转；`macos/Core/WorkspaceStore+Persistence.swift:313`、`:396`、`:408`。

**静态扫描**：`rg -n 'Data\(contentsOf:|NSImage\(contentsOf:|waitUntilExit|DispatchQueue.main.async|arrangedSubviews.*forEach' macos` 后沿调用者核对线程归属。以下是热点候选，不把每个同步语句都算成一次卡顿。

| 方法 → 现象 | 严重度 | 涉及位置 |
| --- | --- | --- |
| 跟踪保存及启动：`WorkspaceStore` 整体为 `@MainActor`；加载读/hash/重建，保存持锁并读取、三次全量哈希、编码、备份、journal/state 两次原子写、追加事件、修剪备份。锁争用同步轮询 25 ms、上限约 1.2 s。 | P1；长时间占满主线程时 P0 | `macos/Core/WorkspaceStore.swift:5`、`:85`、`:246`；`macos/Core/WorkspaceStore+Persistence.swift:273`、`:313`、`:327`、`:396`、`:408`、`:419`、`:449` |
| 跟踪复盘详情：为每个 peer 重新查 release；每个桶尝试 peer 时可重新扫 snapshot 表。数据缺桶时更容易扫完所有 peer。 | P1，规模增长后有 P0 风险 | `macos/UI/InsightsRulesWorkspaceView.swift:375`；`macos/UI/InsightsRulesWorkspaceView+Cohort.swift:5`；`macos/Core/CohortReviewEngine.swift:100`、`:132`、`:225`、`:238`；`macos/Core/WorkspaceStore+Ingest.swift:173` |
| 跟踪本地同步 IO：列表/详情封面用同步 `NSImage(contentsOf:)`；审片文本预览同步读取；账号 CSV 选择文件回调同步全读。封面服务还有同步 AV 抽帧和 `Process.waitUntilExit()`，需区别后台自动抽帧路径与同步调用点。 | P1（未用大文件压测） | `macos/UI/ContentListPaneController.swift:246`、`:285`；`macos/Services/WorkspaceStore+Covers.swift:7`、`:46`、`:72`；`macos/Services/CoverService.swift:45`、`:83`、`:122`、`:355`；`macos/UI/MediaReviewWorkspaceView.swift:514`；`macos/UI/AccountsWorkspaceView+CSVImport.swift:293` |
| 跟踪 `DispatchQueue.main.async`：`notify` → split 再派发 → sidebar/list/detail/inspector 整体刷新；直接切换时也同样刷新，隐藏列表仍对全量 items 过滤并重绑表格。后台封面完成后回主线程写状态、重建。没有在这些入口发现同步 HTTP 请求；异步不代表解析、保存和绘制也离开主线程。 | P1 | `macos/Core/WorkspaceStore+Persistence.swift:100`；`macos/App/MainSplitViewController.swift:87`、`:240`、`:279`；`macos/UI/ContentListPaneController.swift:163`；`macos/UI/WorkspaceDetailController.swift:283`；`macos/Services/CoverService.swift:169`；`macos/Services/WorkspaceStore+Covers.swift:130` |
| 搜索清空 `arrangedSubviews`：今天的封面/提案/变更/队列与账号总览，创作台方案/镜头，审片素材/批注，排期规范，复盘指标/假设/评论/规则，账号列表/管理/图表/快照，以及作品对比列表。全量刷新会反复触发相应模式的这些重建；不是说每次都刷新所有非激活模式。 | P1/P2 | `macos/UI/InboxDashboardView.swift:270`、`:279`、`:287`、`:292`；`macos/UI/InboxAccountOverviewSection.swift:31`；`macos/UI/StudioWorkspaceView+Actions.swift:112`、`:546`、`:554`；`macos/UI/MediaReviewWorkspaceView.swift:379`、`:413`；`macos/UI/SchedulePublishWorkspaceView.swift:384`；`macos/UI/InsightsRulesWorkspaceView.swift:375`、`:415`、`:436`、`:475`；`macos/UI/AccountsWorkspaceView.swift:238`、`:328`；`macos/UI/AccountsWorkspaceView+DetailAndChart.swift:228`、`:289`；`macos/UI/AccountsWorkspaceView+AgentReview.swift:7`；`macos/UI/AccountsWorkspaceView+Sidecar.swift:6`；`macos/UI/PostReviewOverviewView.swift:76` |

## B. 可靠性 / 不丢工作

| 方法 → 实际现象（首轮） | 严重度 | 涉及位置 |
| --- | --- | --- |
| `killTrials`：子进程先读同一份 5000 条种子，父进程观察写锁、备份可见、journal 出现、state inode 更换、事件长度，然后送 `SIGSTOP`/`SIGKILL`。按最终文件状态归类，不用“尝试注入”的阶段代替实际证据。16/16 确认 `SIGKILL`；锁前 1、仅锁 3、备份可见 3、仅 journal 3：重启保持 r0、最后编辑未保存；state 已替换未追加 3：保持 r1/编辑存在、重启补齐事件；已有事件 3：保持 r1、未见重复。全部重启可读、revision/hash/事件尾一致、无残留 journal；15 次锁文件仍在，正常写入时才有清理逻辑。未切入单个原子写内部或验证掉电。 | P2 残留锁；未见提交后丢工作 | `macos/Core/WorkspaceStore+Persistence.swift:127`、`:273`、`:379`、`:383`、`:386`；`test/quality/run-baseline.mjs:60` |
| 同一 root 双进程从 r0 起跑：1 成功、1 “状态已被另一个进程更新，请重新读取后再试”；重启状态 r1、仅 1 条新增事件、hash 一致。后者不自动合并或留存编辑；只覆盖这组同条冲突，不证明锁的全部交错安全。 | P1 | `macos/Core/WorkspaceStore+Persistence.swift:273`、`:332`；`macos/Core/WorkspaceStore.swift:254` |
| root `chmod 0500` 后请求保存：store 报“保存失败：无法创建工作台写入锁”，旧 revision / hash / 事件不变。真实 Studio 静默保存探针显示 **“已保存 · …”**，新文字只在编辑控件、磁盘没写进去。`chmod` 不是只读物理卷，也未模拟磁盘写满。 | **P0 假确认** | `macos/Core/WorkspaceStore+Persistence.swift:285`；`macos/Core/WorkspaceStore.swift:254`；`macos/UI/StudioWorkspaceView.swift:582`；`test/quality/QualityProbe.swift:140` |
| 原子 state 已写、故意把 `events.ndjson` 改成目录：写入回报“保存失败”，实为 r1 已落盘、journal 保留。解除故障再开，补齐一次事件（3 条），再开不重复。**持续阻断再开**：有效 r1 被误判损坏并移入 `corrupt-*`，主 state 回到 r0，UI 报已从最近备份恢复、未报原始错误；新文字的文件仍在隔离文件中，正常工作区不显示，journal 残留。 | **P0 有效状态被回退**；解除后可恢复 | `macos/Core/WorkspaceStore.swift:120`、`:130`；`macos/Core/WorkspaceStore+Persistence.swift:127`、`:383`；`test/quality/run-baseline.mjs:155` |
| 手动备份 → 新改动 → 调 `restoreBackup(at:)`：标题回到备份值，revision r0 → r2，disk/hash/事件吻合。故意损坏 JSON 则自动从最近备份恢复，坏文件原样保留；基线中恢复到陈旧备份也可将 revision 从 r2 降到 r0。产品菜单是“恢复最近备份”再确认，不是备份选择器；外部素材不在 `state.json` 恢复范围。原生已有 `backup-recovery` / `pending-commit-recovery`，两项通过，未测试真人点击恢复对话框。 | P1 自动恢复可能回退至旧 revision；手动恢复通过 | `macos/App/MainSplitViewController.swift:211`；`macos/Core/WorkspaceStore+DirectoryReview.swift:530`；`macos/Core/WorkspaceStore.swift:130`；`macos/test-native.sh:239`、`:270` |

**未保存文字去向（代码审查，非手工走查）**

| 场景 → 现象 | 严重度 | 涉及位置 |
| --- | --- | --- |
| 正常输入：脚本、受众误区和钩子在主线程 600 ms 防抖后保存；输入法仍有 marked text 时延期；结束编辑另一次尝试 flush。防抖期间、持续输入或主线程拥堵时，崩溃只保上次写盘版本。磁盘上的 `draftVersions` 是另一个业务概念，不是此编辑缓冲的崩溃恢复。 | P0 潜在丢字窗口 | `macos/UI/StudioWorkspaceView+Actions.swift:4`、`:24`、`:31`；`macos/UI/StudioWorkspaceView.swift:529`、`:562` |
| 切条目/工作区：主路先 flush 再换选择/模式；flush 尝试脚本、包装、镜头、排期、复盘详情和检查器，但没有成功返回值阻止切换。Studio 在换条目时用持久值覆盖编辑器，清包装/镜头字段。 | P0 失败后切换有丢字风险 | `macos/App/MainSplitViewController.swift:144`、`:235`、`:240`；`macos/UI/WorkspaceDetailController.swift:308`；`macos/UI/StudioWorkspaceView.swift:451`；`macos/UI/StudioWorkspaceView+Actions.swift:196`；`macos/UI/InspectorAndPalette.swift:294` |
| 关窗/退出：最后一窗关闭触发退出，`applicationWillTerminate` 提交现有编辑，但不根据保存成功与否拦截退出；异常结束不走回调。未点“添加批注”的审片文字不在 flush 清单，切条会清空；粉丝复盘草稿仅保进程内，须点保存才持久化。 | P0（未提交的文本可丢失） | `macos/App/CutLoomApp.swift:64`、`:112`；`macos/App/MainSplitViewController.swift:296`；`macos/UI/MediaReviewWorkspaceView.swift:354`；`macos/UI/MediaReviewWorkspaceView+QA.swift:72`；`macos/UI/FollowerDashboard.swift:24`、`:63`、`:97` |

## C. 离线

方法：用 `rg -n 'URLSession|fetch\(|https?://|timeoutInterval|AbortSignal.timeout' macos sidecar/src` 找发包、调用和保存边界。`offline.clients.requests` 取请求对象里的超时值；模拟超时只验证映射，不实际等待配置秒数。下表明确区分端到端、传输层和代码审查，不用客户端异步推断整个 UI 已通过走查。

首轮实测：20 个 mock 调用全部返回预期断网/超时映射（0.01–2.27 ms 是立即注入耗时，不是线上超时）。文案为“无法连接 TikHub/DeepSeek。请检查网络连接。”或“TikHub/DeepSeek（408）：请求超时。请尝试更短的内容。”同一 fixture 的 revision/hash/事件数不变。loopback 拒绝：封面下载 6.3 ms、头像传输 0.8 ms（底层均 `Could not connect to the server.`），飞书 35.3 ms（`飞书通知发送失败： fetch failed`）。OpenAI-compatible 从发起到记录失败 172.7 ms，正文未改，revision r0 → r2、事件 2 → 4，结果显示 `模型生成失败：Could not connect to the server.`。

**额外发现（P1，跨语言一致性）**：生成失败留下 `checkpoint.progress = 0.1`；原生重启可读，事件尾仍匹配原生存储 hash，但 `core/handoff.js` 复算不相等。对实际 JSON 独立验证，只把 JS canonical 串该位置 `0.1` 替成 `0.10000000000000001`，hash 即吻合；当前 Foundation `JSONSerialization` 也独立重现该浮点表示差异。不是已证明数据损坏；是 Swift/JS 的 `canonical-json-v1` 字节不一致，不能用 JS hash 判这类 state 丢坏。`macos/Core/WorkspaceStore+Generation.swift:139`、`macos/Core/WorkbenchModels.swift:393`、`core/handoff.js:23`。

| 功能 → 失败行为与本地状态 | 严重度 | 涉及位置 |
| --- | --- | --- |
| TikHub 单作品：注入断网和超时，UI 以 Task 等待、将错误放到输出状态；不写库。账号查找/绑定候选、粉丝更新、最近作品及写回：**静态**，走相同传输、请求 90 s、session 资源 360 s；单调用失败不写对应业务数据，先前成功的账号可能已写入；请求前会记本地预算（不等于未写任何磁盘）。逐个账号串行，不把 90 s 当整批上限。 | P1 批量等待；P2 单条反馈 | `macos/Core/TikHubClient.swift:71`；`macos/Core/FollowerAPI.swift:26`、`:51`、`:66`；`macos/Core/IntegrationHTTP.swift:49`、`:61`、`:65`；`macos/UI/FollowerDashboard.swift:101`、`:112`、`:130`、`:156`；`macos/UI/IntegrationToolsWindow.swift:251`、`:315` |
| DeepSeek 快搜/读网页 90 s；普通/图像调研与脚本 120 s，深研 300 s；ASR 120 s/分块、OCR/TTS 300 s，文件问答上传 300 s + 问答 120 s + 清理 8 s（逐请求，不是端到端上限）。覆盖底层快搜、网页、普通/深研、ASR、OCR、TTS、脚本、文件上传首步；图像分支、分块流水线及后续清理为静态。工具任务可取消，失败不自动覆盖本地正文，结果需另行写入；生成脚本的 store 路径另有运行记录。 | P1 长等待/非总时限 | `macos/Core/DeepSeekClient.swift:58`、`:65`、`:75`、`:86`、`:95`、`:118`、`:140`、`:155`、`:161`、`:165`；`macos/Services/IntegrationTools.swift:59`；`macos/Services/SpeechTranscription.swift:15`、`:30`；`macos/UI/IntegrationToolsWindow.swift:251`、`:287`、`:343` |
| OpenAI-compatible 生成：走真实 store 流程到无监听 loopback。async 请求不等于开始/失败两次写盘不阻塞；源码没设专用超时，本机 Foundation 实际读出 `URLRequest` / `shared` 请求默认 60 s，资源默认 604800 s，不代表沉默主机实测上限。正文保持不变，但会持久化失败运行记录/事件。 | P1 | `macos/Core/NativeGeneration.swift:385`；`macos/Core/WorkspaceStore+Generation.swift:111`、`:139`、`:148`、`:194` |
| 头像：传输层 loopback；线上 UI 逻辑异步，以 `try?` 吞错误（无文案），8 s 请求配置，失败没有写入 state、无磁盘头像缓存。封面：直链及 YouTube/B 站/TikTok/HTML 元数据每次默认 8 s；远程抓取异步，完全失败不改封面路径，前台显示“未能拉取封面：…”。另有 `yt-dlp` 元数据探测（Inspector 及封面 fallback），后台调用，socket 10 s、子进程 18 s 等待限，失败返回 nil，Inspector 不写平台/标签、无单独错误。批量/多级 fallback 未测总耗时。打开外链由外部浏览器负责。 | P2 | `macos/UI/FollowerDashboard.swift:55`；`macos/Services/CoverService.swift:132`、`:189`、`:258`、`:269`；`macos/Services/MediaToolchainService.swift:129`、`:181`；`macos/Services/WorkspaceStore+Covers.swift:130`、`:147`、`:153`；`macos/UI/InspectorAndPalette.swift:392`；`macos/UI/AccountsWorkspaceView+Sidecar.swift:119` |
| 侧车 Chrome/CDP、浏览器创作者平台登录/填表/状态/采集：**静态**，没启动真实浏览器或进入站点；侧车桥准备阶段同步找 Node/读配置，等待在后台队列。启动 45 s、体检/采集/同步 180 s、填表 600 s；外层超时“Sidecar 执行超时（已终止子进程）”。DevTools loopback 2 s/请求，启动有 30 次轮询；网络失败可能保留本地 SQLite/Pending/截图，非跨平台事务，不保证本地全不变。 | P1 | `macos/Services/SidecarBridgeService.swift:135`、`:202`、`:260`；`sidecar/src/chrome-shim.mjs:26`、`:32`；`sidecar/src/config.mjs:23`；`sidecar/src/followers.mjs:10`；`sidecar/src/metrics.mjs:22`；`sidecar/src/hub.mjs:67`、`:167`、`:224`；`sidecar/src/collectors.mjs:36` |
| 侧车飞书：实测无监听 loopback；配置 10 s/发包（服务拒卡可能再试文字），失败打日志，不写 CutLoom state。Widget 本地 HTTP 可脱离外部互联网，需侧车存活；可选 cloudflared 隧道需联网，未实测（未开隧道，无已验证的超时/提示）；缩略图 `sips` 同步最多 20 s，可阻塞 Widget 服务请求，不等于阻塞 macOS 主窗口。 | P2 / Widget 同步工作 P1 候选 | `sidecar/src/feishu.mjs:125`、`:134`、`:149`；`sidecar/src/widget-server.mjs:19`、`:123`、`:171`、`:186`；`macos/Services/SidecarBridgeService.swift:159` |

## 优先问题（按严重度）

| # | 严重度 | 复现 / 位置 |
| --- | --- | --- |
| 1 | P0 | 阻断 `events.ndjson` 后重启：有效 r1 被隔离，工作区回 r0。JSON `reliability.eventStillDenied`；`macos/Core/WorkspaceStore.swift:130`。 |
| 2 | P0 | 目录不可写仍报“已保存”。JSON `reliability.deniedEditor`；`macos/UI/StudioWorkspaceView.swift:582`。 |
| 3 | P0 | 5000 条切到复盘详情，主线程约 21 s 不返；跑 `scopes[2].ui`；`macos/Core/CohortReviewEngine.swift:100`。 |
| 4 | P0（静态） | Studio 防抖窗内崩溃／IME 未确认，没有可恢复缓冲；输入后在 600 ms 内杀进程复核。`macos/UI/StudioWorkspaceView+Actions.swift:31`。 |
| 5 | P0（静态） | 录入未点添加的审片批注后切条，控件被清空；粉丝复盘草稿随进程退出。`macos/UI/MediaReviewWorkspaceView.swift:354`、`macos/UI/FollowerDashboard.swift:24`。 |
| 6 | P1 | 5000 条编辑同步保存约 736 ms、p95 745 ms，hash 占主要时间；比较 `editMs` 与 `phaseProxyMs`；`macos/Core/WorkspaceStore+Persistence.swift:332`。 |
| 7 | P1 | 生成失败且正文未动，Swift/JS state hash 不同；看 `offline.compatible.after.validHash`；`macos/Core/WorkbenchModels.swift:393`、`core/handoff.js:23`。 |
| 8 | P1 | 模拟两个写者同步起跑，落后写者报冲突且无草稿重试；`reliability.race`；`macos/Core/WorkspaceStore.swift:254`。 |
| 9 | P1 | state 已提交但事件不可写仍整体报“保存失败”；解锁后重启可回补。`reliability.eventDenied`；`macos/Core/WorkspaceStore+Persistence.swift:383`。 |
| 10 | P1 | 160+ ms 的今天切换、隐藏列表也刷新及全量 stack 重建；对比 `ui` 档位；`macos/App/MainSplitViewController.swift:279`、`macos/UI/ContentListPaneController.swift:163`。 |
| 11 | P1 | 5000 条 reload 约 482 ms；`reloadMs`；`macos/Core/WorkspaceStore.swift:85`。 |
| 12 | P1 | 5000 条、100 次编辑，50 份备份的逻辑大小约 877 MB；`after100`；`macos/Core/WorkspaceStore+Persistence.swift:396`。 |
| 13 | P1 | 同步本地图片/文本/CSV 和抽帧路径；以大文件验证延时，目前仅调用路径审查。`macos/Services/CoverService.swift:83`、`macos/UI/MediaReviewWorkspaceView.swift:514`、`macos/UI/AccountsWorkspaceView+CSVImport.swift:293`。 |
| 14 | P1 | 紧凑宽度原生套件：审片宽 1305、排期 1238，目标均 1060；用单条 fixture 重跑 `--verify-ui`。`macos/Services/NativeVerification.swift:235`、`macos/UI/MediaReviewWorkspaceView.swift:329`、`macos/UI/SchedulePublishWorkspaceView.swift:283`。 |
| 15 | P1 | 离线/慢网逐请求预算较长，不是整批截止；mock 能复现超时提示，串行账号/多步文档总时限未验证。`macos/UI/FollowerDashboard.swift:112`、`macos/Core/DeepSeekClient.swift:118`。 |

## 验收记录

- 2026-11-19（北京时间），连续两次运行 `bash test/quality/run-baseline.sh` 均退出 `0`；每次 `test -s test/quality/out/baseline.json` 均通过。第一轮留在 `test/quality/out/baseline-run-1.json`，第二轮在 `test/quality/out/baseline.json`。脚本每轮使用新的临时环境，不读取真实工作区数据。
- 两轮的指标数量级一致。下表除 `--verify-ui` 外均为中位数；两轮各有 16 次 SIGKILL，六个观测阶段的命中次数一致（1／3／3／3／3／3）。5000 档的 `--verify-ui` 两次均在约 20 秒达到测量上限，不计作通过；seed、500 档每轮均为 44 例、零问题。

| 指标 | seed：第一轮 → 第二轮 | 500：第一轮 → 第二轮 | 5000：第一轮 → 第二轮 |
| --- | ---: | ---: | ---: |
| 持久化（ms） | 1.32 → 1.34 | 73.82 → 73.80 | 722.77 → 723.33 |
| 单条编辑（ms） | 2.09 → 2.19 | 75.42 → 73.72 | 735.96 → 731.68 |
| 重新加载（ms） | 0.49 → 0.53 | 50.11 → 48.68 | 481.80 → 476.43 |
| 切换复盘详情（ms） | 8.81 → 7.97 | 348.60 → 341.06 | 21331.25 → 21369.24 |
| `--verify-ui`（s） | 2.28 → 2.32 | 3.65 → 3.62 | 达 20 s 上限 → 达 20 s 上限 |

- `git status --short macos sidecar core bin` 与开始前逐字节相同；两轮受保护源码的 SHA-256 一致且每轮前后未变。已有修改和未跟踪文件保留，无提交或回退。
- 交接 README 的通用验收在临时源码副本运行（构建输出不写入原仓库）：`bash macos/build-app.sh` 通过；`(cd sidecar && npm test)` 9/9 通过；`bash macos/test-native.sh` 退出 `1`，失败点为 `--verify-ui`。用单条 fixture 独立重跑，确认 `compact-light` 下审片和排期分别宽 1305 和 1238，目标均为 1060。这是原样源码上的失败，本次仅记录。
