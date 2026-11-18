# 任务：质量体检基线（quality-baseline）

## 目标

用户的反馈：UI、交互、操作速度与性能、可靠/离线/不丢工作、聚焦与克制、品味与品质、上手与微交互，各方面都有明显问题。在动手优化前，先得到**可复现、带数字的基线**，用来排优先级，之后每次优化都用同一套脚本对比前后结果。

本任务**只测量、只写报告和脚本，不改产品代码**。

## 分工

- **Codex（本文件）**：性能、可靠/不丢工作、离线三个维度。
- **Claude**：UI、交互、聚焦与克制、品味、上手与微交互（基于 `--verify-ui`、截图和走查），写在 `docs/audit/ui-walkthrough.md`。

## Codex 要测的内容

### A. 操作速度与性能

用合成数据测三档规模：当前 seed、500 条、5000 条（items 和对应的 episodes/releases/metricSnapshots 按比例生成；用 CLI 或独立 Swift/Node 脚本生成，写到临时 `--root`，不碰真实的 `~/Library/Application Support/MediaWorkbench`）。

1. 冷启动到主窗口出现首个可交互界面的时间（如果 CLI 能测就用 CLI，不能就用 `--verify-ui` 的耗时做代理，并在报告里说明）。
2. `persist` 一次（单条编辑）的耗时，拆出 备份 / 哈希 / 写盘 / 追加事件 四段。
3. `rebuildItems` / 重新加载 state 的耗时。
4. 切换工作区（`--verify-ui` 能覆盖的 5 个模式 + 检查器）每个的构建耗时。
5. 静态扫描：在主线程上做的同步磁盘 IO、同步网络、`DispatchQueue.main.async` 里做的重活；每次状态变化都整块重建视图的地方（例如 `stack.arrangedSubviews.forEach { $0.removeFromSuperview() }`）。给出文件:行号清单。
6. `state.json`、`events.ndjson`、`backups/` 随编辑次数的增长（100 次编辑后各多大）。

### B. 可靠 / 不丢工作

1. 写盘中途被 kill：在 persist 的各阶段之间注入 `kill -9`（可以用环境变量钩子或循环 kill 子进程的方式，选你认为可行且不改产品代码的方法；如果不改代码做不到，在报告里写清需要加什么钩子），重启后检查：state 能否打开、revision/hash 是否一致、最后一次编辑丢没丢。
2. 两个进程同时写同一个 root。
3. 磁盘只读 / 目录不可写时的表现。
4. 代码审查：编辑器里未保存的文字在 切换条目 / 切换工作区 / 关窗 / 退出 / 崩溃 时的去向；有没有自动保存或草稿恢复。给出文件:行号。
5. 备份能否一键恢复；恢复路径有没有测试。

### C. 离线

列出所有会发网络请求的功能（TikHub、DeepSeek、OpenAI-compatible、头像下载、侧车等），逐个说明：断网时是否阻塞界面、超时多久、错误文案是什么、本地数据是否保持不变。能用 mock 或把 endpoint 指向不可达地址实测的就实测。

## 交付

1. `docs/audit/quality-baseline.md`：每一项写 **测量方法 → 数字/现象 → 严重度（P0 丢数据或卡死 / P1 明显慢或易错 / P2 体验问题）→ 涉及文件:行号**。最后给出按严重度排序的前 15 条问题。
2. 可重复运行的脚本放在 `test/quality/`（新建），入口 `bash test/quality/run-baseline.sh`，输出机器可读的 `test/quality/out/baseline.json`（`out/` 加到 `.gitignore` 或在报告里说明）。

## 可改目录

- 新建 `test/quality/**`、`docs/audit/quality-baseline.md`
- `.gitignore`（只加 `test/quality/out/`）
- 本文件的「Codex 报告」一节

## 禁止碰

`macos/**` 下任何文件（只读）、`sidecar/**`、`core/**`、`bin/**`、用户真实数据目录。不提交、不回退已有改动。不要调用真实付费接口（TikHub/DeepSeek 等），只用 mock 或不可达地址。

## 验收命令

```bash
bash test/quality/run-baseline.sh
test -s test/quality/out/baseline.json
git status --short macos sidecar core bin   # 不得出现本任务带来的新改动
```

## 完成标准

- 脚本能在干净环境下重复跑通，两次结果数量级一致。
- 报告里每条问题都有可复现方法和文件:行号；做不到实测的项写清原因。

## Codex 报告

2026-11-19（北京时间）完成两轮测量。完整结果、复现步骤和未实测项见[质量基线报告](../audit/quality-baseline.md)。入口：`test/quality/run-baseline.sh`；原始结果：`test/quality/out/baseline-run-1.json`、`test/quality/out/baseline.json`（均不入 Git）。

- 两轮基线命令和非空检查均通过，数量级一致。5000 条时单条编辑中位数为 736／732 ms，切到复盘详情在主线程耗时 21.33／21.37 s；`--verify-ui` 两轮均触及 20 s 上限，未判通过。
- 实测两个数据风险：事件日志持续不可写时，重启把已提交的新状态隔离并恢复到旧版本；工作区目录不可写时，编辑器仍显示“已保存”，但磁盘未更新。
- 通用验收：原生构建通过，侧车测试 9/9 通过；原生套件未通过，单条数据下紧凑布局的审片和排期均超出目标宽度。
- 受保护目录状态与任务开始前一致。未改产品代码，未碰真实数据或调用真实付费接口，未提交、未回退已有改动。
