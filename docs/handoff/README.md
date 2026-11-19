# 前后端分工与交接约定

项目是原生 AppKit 应用（Swift，`macos/`），另有 Node 侧车（`sidecar/`）和 JS handoff 核心（`core/`、`bin/`）。没有 HTTP 后端，前后端之间的"接口"是 **Swift 方法签名 + 数据结构 + `state.json` 字段**；侧车部分才有 HTTP 路由。

## 目录归属

| 归属 | 目录 / 文件 |
| --- | --- |
| 前端（Claude） | `macos/UI/**`、`macos/App/MainSplitViewController.swift`、`macos/Assets/**`、`sidecar/widget/**` |
| 后端（Codex） | `macos/Core/**`、`macos/Services/**`、`macos/schema/**`、`macos/App/CutLoomApp.swift`（CLI 入口）、`macos/App/*SelfTests*.swift`、`core/**`、`bin/**`、`sidecar/src/**`、`sidecar/test/**`、`test/**`、`macos/*.sh` |
| 共享（改前在交接文件里写明） | `macos/*.md`、`docs/**` |

硬规则：`macos/Core/` 不得 import AppKit/AVKit/AVFoundation（`macos/lint.sh` 会拦）。

## 每个任务的流程

1. Claude 写 `docs/handoff/<任务名>.md`：目标、接口、数据结构、可改目录、禁止目录、验收命令、完成标准。
2. 派给 Codex，让它先读交接文件，只改后端目录，完成后在交接文件末尾的「Codex 报告」一节写结果。
3. Claude 按交接文件里的接口改前端、联调、跑验收命令、收尾。
4. 一两行的小改 Claude 自己改，不派。
5. 双方都不提交、不回退别人的未提交改动；提交由用户决定。

## 统一验收命令

```bash
bash macos/build-app.sh          # 生成 dist-next/Inchwise.app 和发布 ZIP，运行两个内置自测
CUTLOOM_APP_BUNDLE="$PWD/dist-next/Inchwise.app" bash macos/test-native.sh
(cd sidecar && CUTLOOM_BIN="$PWD/../dist-next/Inchwise.app/Contents/MacOS/Inchwise" npm test)
```

## 派活命令（Claude 用）

```bash
codex exec -m gpt-6.2-sol -c model_reasoning_effort='"ultra"' -C /Users/milo/Project/media-workbench \
  "先读 docs/handoff/README.md 和 docs/handoff/<任务名>.md，按其中要求完成后端部分，最后在交接文件末尾写 Codex 报告。" < /dev/null
```

必须带 `< /dev/null`：stdin 不是终端时，codex 会停在 "Reading additional input from stdin..." 一直等。
