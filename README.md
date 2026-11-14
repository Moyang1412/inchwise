<p align="center">
  <img src="docs/assets/cutloom-icon.png" alt="CutLoom Logo" width="128" height="128">
</p>

<h1 align="center">CutLoom · 织帧</h1>

<p align="center"><b>原生 macOS 视频创作与复盘工作台 —— 把零散灵感、口播节奏、封面包装与跨平台数据回流编织为完整作品。</b></p>

<p align="center">
  <a href="#快速启动">快速启动</a> ·
  <a href="#核心能力">核心能力</a> ·
  <a href="#外部数据与-agent-交接">外部数据导入</a> ·
  <a href="README.en.md">English</a>
</p>

<p align="center">
  <img alt="macOS 13.0+ Universal" src="https://img.shields.io/badge/macOS-13.0%2B%20Universal-111?style=flat-square">
  <img alt="Native AppKit" src="https://img.shields.io/badge/AppKit-Native%20App-111?style=flat-square">
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/MIT-开源协议-111?style=flat-square"></a>
</p>

<br>

<p align="center">
  <img src="docs/assets/01-inbox.png" alt="CutLoom 今天工作台与各期视频封面墙" width="100%">
</p>

---

## 核心能力

- **今天 · 总览与各期封面墙**：集中查看待审批 Agent 提案、时间码未解决批注、总播放与互动汇总，以及全周期**各期视频封面墙**（支持本地上传、视频抽帧与 B站 / YouTube / TikTok 链接一键抓取真实封面）。
- **创作台 · 节奏与安全区包装**：按口播语速自动换算 `5s 黄金钩子字数`、`30s 铺垫节奏` 与预计时长；封面包装区叠加 16:9 / 竖屏安全框预览与 A/B/C 备选方案管理；分镜表与 3-Way 版本 Diff 同台协同。
- **原位审片室（AVPlayer）**：支持拖入本地 `mp4 / mov / m4a` 音视频或关联项目目录，按播放时间码一键打点批注、截取当前帧设为视频封面，并用机器 QA + 人工审批门禁把关。
- **排期日历与跨平台复盘**：按日历直观管理多平台发布队列，批量导入各平台播放、点赞、互动率、留存掉线归因与评论挖选题，沉淀个人写作与表达规则。

<table>
  <tr>
    <td width="50%"><img src="docs/assets/02-studio.png" alt="创作台：口播节奏与脚本编辑" width="100%"></td>
    <td width="50%"><img src="docs/assets/03-review.png" alt="审片室：AVPlayer 与时间码批注" width="100%"></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/assets/04-schedule.png" alt="排期视图：多平台月历队列" width="100%"></td>
    <td width="50%"><img src="docs/assets/05-insights.png" alt="复盘页：播放分布与留存分析" width="100%"></td>
  </tr>
</table>

<details>
<summary>查看带有右侧检查器（Inspector）的完整工作区截图</summary>
<p><img src="docs/assets/06-studio-inspector.png" alt="CutLoom 创作台与右侧检查器" width="100%"></p>
</details>

---

## 快速启动

### 编译并启动 macOS 原生应用

```bash
cd /Users/milo/Project/media-workbench
bash macos/build-app.sh
open dist/CutLoom.app
```

> 应用数据默认保存在 `~/Library/Application Support/MediaWorkbench/`，原有选题、历史封面图与平台数据快照会自动无缝继承。

### 启用可选 AI 文本生成

默认内置可离线回放的确定性模板引擎；如需连接 OpenAI-compatible 服务，在启动前设置环境变量：

```bash
export MEDIA_WORKBENCH_LLM_ENDPOINT="https://your-endpoint/v1/chat/completions"
export MEDIA_WORKBENCH_LLM_API_KEY="your-key"
export MEDIA_WORKBENCH_LLM_MODEL="your-model"
open dist/CutLoom.app
```

---

## 外部数据与 Agent 交接

`CutLoom` 保留独立 CLI 入口与版本化状态核心（`canonical-json-v1` + 跨进程文件锁 + `handoff.v1 / handoff.v2` 审批流）：

```bash
# 批量导入发布后的平台表现数据（支持 JSON Bundle 与 CSV 报表，含中文/英文列名及封面链接）
dist/CutLoom.app/Contents/MacOS/CutLoom --import-video-data ./analytics.csv --json

# 为指定条目绑定线上链接或设置本地封面
dist/CutLoom.app/Contents/MacOS/CutLoom --bind-release <itemId> B站 "https://www.bilibili.com/video/BV..."
dist/CutLoom.app/Contents/MacOS/CutLoom --set-cover <itemId> ./cover.jpg

# 导出标准数据模板 / 交接包
dist/CutLoom.app/Contents/MacOS/CutLoom --export ingest-template
dist/CutLoom.app/Contents/MacOS/CutLoom --export agent --id <itemId>
```

详细数据契约见 [INGEST.md](core/contracts/INGEST.md) 与 [macos/README.md](macos/README.md)。

---

## 测试验证

```bash
npm test                  # 校验 core/ 状态规范化、版本递增与 handoff manifest 契约
bash macos/test-native.sh # 验证原生运行时独立性、自检、封面接口、数据导入与隔离回放
```

---

## 致谢与渊源

本项目基于 [dsh-media-desk](https://github.com/woniuniuniu/dsh-media-desk)（作者：[蜗牛的科技笔记](https://www.xiaohongshu.com/user/profile/5faedce8000000000101c8a3)）的初始开源底座深度演进为原生 macOS 应用 **CutLoom（织帧）**。感谢社区贡献者在深浅色模式、模型兼容与跨平台工具链上的宝贵工作。

<p align="center"><sub><a href="LICENSE">MIT License</a> · CutLoom Studio</sub></p>
