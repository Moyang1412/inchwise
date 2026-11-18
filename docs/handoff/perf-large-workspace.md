# 任务：大数据量下不卡（perf-large-workspace）

依据：`docs/audit/quality-baseline.md` 优先问题 #3、#6、#10、#11、#12。用 `bash test/quality/run-baseline.sh` 的 5000 条档位做前后对比。

本任务前后端都由 Codex 做（Claude 验收）。

## 目标与数字

| # | 问题（基线） | 目标 |
| --- | --- | --- |
| 3 | 5000 条切到复盘详情，主线程约 21 s | 主线程单次阻塞 < 100 ms；计算放后台，界面先显示「正在计算…」再填结果；计算期间切走不报错、不回写旧结果 |
| 6 | 5000 条单条编辑保存约 736 ms（hash 占大头） | p95 < 150 ms。可以考虑增量/缓存 hash、把 canonical 序列化移出主线程等，方法你定；**Swift/JS hash 必须仍一致**（test-native.sh 的 native/JS 比对） |
| 11 | 5000 条 reload 约 482 ms | < 200 ms |
| 10 | 切到「今天」160+ ms；隐藏的列表也刷新；整块重建 stack | 切换工作区 < 50 ms（5000 条）；隐藏的面板不刷新，可见时再刷新 |
| 12 | 100 次编辑后 50 份备份约 877 MB | 备份总量有上限（数量 + 字节，建议默认保留最近 20 份且总量 ≤ 200 MB，其余按时间稀疏保留每天 1 份，最多 14 天），旧备份清理不在主线程 |

## 约束

- 正确性优先于速度：`--self-test`、`test-native.sh`、`no-lost-work` 的自测全部继续通过；保存失败语义（返回 Bool、`lastPersistWarning`、draft buffer）不变。
- 不改 `state.json` 格式和 `canonical-json-v1` 规则；如必须改，先停下在报告里说明。
- 后台计算不得在后台线程读写 `rawState`；先在主线程取快照（值类型拷贝），后台算完回主线程比对 revision 后再应用。
- `macos/Core/` 仍不得 import AppKit。

## 可改

`macos/Core/**`、`macos/Services/**`、`macos/UI/**`、`macos/App/MainSplitViewController.swift`、`macos/App/*SelfTests*.swift`、`test/quality/**`、本文件「Codex 报告」。

## 禁止碰

`macos/App/CutLoomApp.swift` 的 CLI 分支、`sidecar/**`、`core/**`、`bin/**`、`macos/schema/**`。不提交，不回退已有改动。

## 验收命令

```bash
bash macos/build-app.sh
bash macos/test-native.sh
(cd sidecar && npm test)
bash test/quality/run-baseline.sh     # 报告里给出 5000 条档位每项的前后数字
```

5000 条的全量 `verify` 探针要在 20 s 预算内完成。

## 完成标准

上表每项给出前后数字；没达标的写清原因和下一步。基线 JSON 存到 `test/quality/out/perf-final.json`。

## Codex 报告

2026-11-19（北京时间）。同一台 Mac、5000 条合成工作区，对比 `test/quality/out/baseline.json` 和 `test/quality/out/perf-final.json`。切换耗时包含同步布局；保存为 100 次单条编辑的 p95；重载列出 5 次同一实例重载的中位数和最慢值。

| 项目 | 改前 | 改后 | 结论 |
| --- | ---: | ---: | --- |
| #3 复盘详情主线程 | 21,369.24 ms | 42.63 ms | <100 ms；先显示「正在计算…」，再填入后台结果 |
| #6 单条编辑保存 p95 | 739.74 ms | 85.69 ms | <150 ms；Swift / JS hash 一致 |
| #10 工作区切换 | 今天 165.44 ms，排期 84.94 ms | 今天 1.73 ms，排期 43.13 ms（最慢） | 六个工作区均 <50 ms；隐藏列表在再次可见时才刷新 |
| #11 重载（中位数 / 最慢） | 476.43 / 479.52 ms | 48.24 / 49.12 ms | 五次均 <200 ms |
| #12 100 次编辑后备份 | 50 份 / 876,626,300 字节 | 11 份 / 192,857,786 字节 | 后台清理完成后 ≤200,000,000 字节 |
| 5000 条全量 `verify` | 20 s 超时 | 3.28 s，0 项问题 | 在 20 s 预算内 |

- 其余界面切换（改前 → 改后）：创作台 43.36 → 37.62 ms，审片 21.42 → 10.50 ms，复盘首页 34.02 → 21.11 ms，账号 28.68 → 25.12 ms，检查器展开 17.97 → 23.77 ms（变慢，但仍低于 50 ms）。
- 复盘在主线程捕获值类型快照，后台不读写 `rawState`。探针验证了加载提示、正常填入、切走／换条目／revision 变化后不回填旧结果，以及隐藏列表显示后再刷新。
- 保存仍按原顺序写提交日志和原子替换状态文件，不改 `state.json` 或 `canonical-json-v1`。已验证拒绝写入、草稿恢复、失败提示、并发只允许一个写入成功，以及外部修改正文但保留原 `coreMeta` 时不会覆盖对方。重载数据针对同一实例、磁盘内容不变的情况，不代表冷启动或外部改写后的全量重算耗时。
- 备份按最近 20 份优先，再补最近 14 个自然日中尚未覆盖的日期（日均至多 1 份），总数最多 34 份；字节上限优先，所以大文件下可能不足 20 份。清理在后台执行，保存后、清理完成前可能短时超限。另用小文件验证了 20 份近期备份加 2 份日归档，窗口外旧归档被清理。
- 四条验收命令均退出 0：`bash macos/build-app.sh`（含 `--self-test`、集成自测和 `no-lost-work`）、`bash macos/test-native.sh`（含原生/JS 对照及 lint）、`(cd sidecar && npm test)`（9/9）、指定 `CUTLOOM_BASELINE_OUTPUT` 的 `bash test/quality/run-baseline.sh`。飞书通知仅测离线本地回环失败路径，返回 `fetch failed`，未验证真实发送。未提交，未回退已有改动。
