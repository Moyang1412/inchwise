<p align="center">
  <img src="docs/assets/inchwise-icon.png" alt="积微图标" width="128" height="128">
</p>

<h1 align="center">积微 · Inchwise 4.0</h1>

<p align="center"><b>跨平台（macOS & Windows）创作者数据工作台：基于 Tauri v2 + Rust + React，在一处看清全平台粉丝增长、作品复盘、发布排期与对标拆解。</b></p>

<p align="center">
  <a href="#六大页面与托盘速览">六大页面</a> ·
  <a href="#全-8-平台与双数据网关">8 平台与双网关</a> ·
  <a href="#byok-引导与凭据安全">BYOK 凭据</a> ·
  <a href="#浏览器助手sidecar">Sidecar</a> ·
  <a href="#本地构建与安装">本地构建</a> ·
  <a href="#github-actions-cicd-与发版">CI/CD</a> ·
  <a href="README.en.md">English</a>
</p>

<p align="center">
  <img alt="Tauri v2 + Rust + React 19" src="https://img.shields.io/badge/Tauri%20v2-Rust%20%2B%20React%2019-111?style=flat-square">
  <img alt="macOS Universal & Windows x64" src="https://img.shields.io/badge/Platform-macOS%20Universal%20%7C%20Windows%20x64-111?style=flat-square">
  <img alt="Sketchbook Light & Dark" src="https://img.shields.io/badge/Theme-Sketchbook%20Light%20%2F%20Dark-111?style=flat-square">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/License-MIT-111?style=flat-square"></a>
</p>

<p align="center">
  <img src="docs/screenshots/today-light.png" alt="积微 4.0「今天」页面（浅色素描本主题）" width="100%">
</p>

积微（Inchwise）面向同时在国内外多平台创作的个人与团队，将分散在各平台后台的粉丝趋势、作品表现、评论反馈、月度排期与对标拉片统一沉淀在本机。桌面端 4.0 基于 **Tauri v2 + Rust + TypeScript / React 19** 构建，在保留既有 `macos/` Swift 原生版零回归的同时，提供 macOS 与 Windows 双端一致体验、**Monid + TikHub 双数据网关**、**自带密钥（BYOK）** 与**跨平台 Chrome / Edge Sidecar 助手**。

> 下文截图中的品牌、账号、作品与数值均为脱敏演示数据；实际运行时全部工作区状态仅存储在本地（macOS `~/Library/Application Support/Inchwise/`，Windows `%APPDATA%\Inchwise\`），仅在主动发起数据采集或 AI 分析时向你配置的 API 网关发送对应请求。

---

## 素描本（Sketchbook）双主题与预热托盘卡片

积微 4.0 采用克制的**素描本（Sketchbook）设计系统**：暖纸底色、细墨线边框、24px 网格与 16px 点阵底纹、等宽数字（`tabular-nums`），并随系统外观实时切换 **Light / Dark** 双主题。

<table>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/today-light.png" alt="今天页面 - 浅色模式" width="100%">
      <p align="center"><sub>「今天」总览（Light 主题）</sub></p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/today-dark.png" alt="今天页面 - 深色模式" width="100%">
      <p align="center"><sub>「今天」总览（Dark 主题）</sub></p>
    </td>
  </tr>
</table>

### 预热系统托盘悬浮卡片（Tray Card）

桌面端在后台预加载隐藏的轻量悬浮窗（`tray-card`，尺寸 `344×460`），点击菜单栏 / 系统托盘图标即刻弹出且**零首次闪白**；支持品牌筛选、全平台总粉与今日增量、各平台 30 天 Sparkline 走势及一键跳转至主窗口对应账号。Windows 端通过监听注册表 `AppsUseLightTheme` 实时切换托盘图标与主题。

<table>
  <tr>
    <td width="50%" align="center">
      <img src="docs/screenshots/tray-card-light.png" alt="托盘悬浮卡片 - 浅色模式" width="344">
      <p align="center"><sub>托盘速览卡片（Light）</sub></p>
    </td>
    <td width="50%" align="center">
      <img src="docs/screenshots/tray-card-dark.png" alt="托盘悬浮卡片 - 深色模式" width="344">
      <p align="center"><sub>托盘速览卡片（Dark）</sub></p>
    </td>
  </tr>
</table>

---

## 六大页面与托盘速览

| 页面 | 核心能力 |
| --- | --- |
| **今天** | 全平台总粉与整数关口进度、近 7 / 30 / 90 天增量/总量曲线、每日涨粉柱、平台明细卡片、自动健康状态条、近期发布及一键刷新进度。 |
| **排期** | 月历视图标注每日已发布作品与排期计划、本月/上月对比、`±1` 天自动对账、侧边栏当日明细与排期 CRUD。 |
| **复盘** | 作品按发布日分组，与同账号作品中位数对比（跑赢平常 / 平常 / 低于平常）、同龄增长对比曲线、`inchwise-media://` HTTP 206 Range 本地视频播放、评论拉取/词频与 AI 洞察、`↑/↓` 键盘切换。 |
| **账号** | 品牌与平台矩阵树、8 平台统一绑定弹窗、微信视频号扫码快捷入口、待审冲突快照审核、支持 `万/w/千/k` 的手工录入、CSV 批量导入、`⌘Z` 撤销及 Sidecar 控制面板。 |
| **对标** | 贴入无水印链接下载（直链优先 + `yt-dlp`/`ffmpeg` 兜底）、拉片库（上限 200 条）与对标博主（上限 20 名）、倍速/±3s/`⌘T` 时间码笔记、5 模块 AI 拆解并一键转为排期。 |
| **设置** | 定时刷新与数据目录管理、双主题与涨跌配色、BYOK 密钥与数据源路由（含实时 Monid 余额与 TikHub 月度护栏）、本机依赖检查（`yt-dlp` / `ffmpeg` / Node / Chrome & Edge）及备份恢复。 |

<table>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/accounts-light.png" alt="账号页面 - 浅色模式" width="100%">
      <p align="center"><sub>账号与 6 平台矩阵（Light）</sub></p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/accounts-dark.png" alt="账号页面 - 深色模式" width="100%">
      <p align="center"><sub>账号与 6 平台矩阵（Dark）</sub></p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/review-light.png" alt="复盘页面 - 浅色模式" width="100%">
      <p align="center"><sub>作品复盘：中位数对比与同龄曲线（Light）</sub></p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/review-dark.png" alt="复盘页面 - 深色模式" width="100%">
      <p align="center"><sub>作品复盘：中位数对比与同龄曲线（Dark）</sub></p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/schedule-light.png" alt="排期页面 - 浅色模式" width="100%">
      <p align="center"><sub>发布排期月历与当日明细</sub></p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/benchmark-light.png" alt="对标页面 - 浅色模式" width="100%">
      <p align="center"><sub>对标拆解：Range 本地播放与时间戳笔记</sub></p>
    </td>
  </tr>
</table>

---

## 全 8 平台与双数据网关

### 全 8 平台支持矩阵

| 平台 | API 网关（Monid / TikHub） | 增强能力与兼容策略 |
| --- | --- | --- |
| **B站（Bilibili）** | 支持 | 粉丝数、全量/增量作品拉取、评论采集与封面缓存 |
| **小红书（Xiaohongshu）** | 支持 | 账号主页、笔记列表、点赞/收藏与评论洞察 |
| **抖音（Douyin）** | 支持 | `sec_uid` 反查、作品翻页游标、互动指标 |
| **微信视频号（WeChat Channels）** | 支持 | `v2_...@finder` 过滤、拒 0 粉占位、`cover_url_token` 拼接、账号页集成 Sidecar 扫码快捷入口 |
| **YouTube** | 支持 | 播放数（`number_of_views`）对齐 + **官方 Atom RSS 零额度补齐最新 15 条上传（含 `/shorts/<id>`）**与精确发布时间 |
| **TikTok** | 支持 | 16 域名区域 CDN 白名单与 HTTPS 升级、防 403 Referer 重试 |
| **X (Twitter) / Instagram** | Sidecar / 手工 | 统一纳入「账号」绑定弹窗、Sidecar 浏览器采集及 `万/w/千/k` 手工录入与 CSV 导入 |

### Monid vs TikHub 双数据网关对比与 `auto` 兜底

| 特性 | Monid (`https://api.monid.ai`) | TikHub (`https://api.tikhub.io`) |
| --- | --- | --- |
| **认证方式** | `Authorization: Bearer <MONID_API_KEY>` | `TIKHUB_API_KEY` |
| **计费与余额** | 单一钱包按量计费，`/v1/wallet/balance` 实时查询美元余额 | 按次/点数计费，内置本地每月 5,000 次（约 $50）预算护栏 |
| **协议与调用** | `/v1/discover`、`/v1/inspect`、`/v1/run`（HTTP 202 异步 + 轮询 `/v1/runs/{runId}`；非幂等接口禁止超时自动重试） | 直连 6 平台 31 业务路由 |
| **路由策略 (`INCHWISE_DATA_SOURCE`)** | 支持 `auto` / `monid` / `tikhub`：`auto` 模式下优先 Monid，单接口遇到网络或网关错误时自动安全兜底至已配置密钥的 TikHub | — |

---

## BYOK 引导与凭据安全

### 首次启动 2 步向导

首次打开积微 4.0 会自动弹出 **2 步 BYOK 配置向导**（也可随时在「设置 → 数据源与密钥」或页面内「去配置密钥…」重新唤起）：
1. **第 1 步（数据网关）**：直观对比 **Monid（推荐）**、**TikHub** 与 **暂不配密钥（本地免费使用 Sidecar + 手工录入/CSV）**，提供获取直达链接、单次成本估算与「测试连接」按钮。
2. **第 2 步（AI 模型 · 可选）**：配置 DeepSeek 或任意 OpenAI-Compatible `Base URL` / `Model` / `API Key`，用于作品评论洞察与对标视频 5 模块拆解。

<table>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/byok-wizard-light.png" alt="首次启动 2 步 BYOK 配置向导" width="100%">
      <p align="center"><sub>首次启动 2 步 BYOK 引导向导</sub></p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/settings-light.png" alt="设置页面：数据源、BYOK 与依赖状态" width="100%">
      <p align="center"><sub>设置页：双数据源路由、实时余额与本机依赖就绪检查</sub></p>
    </td>
  </tr>
</table>

### 凭据分层优先级（`CredentialStore`）

Rust 核心按以下优先级读取密钥，并在所有 IPC 返回中仅暴露脱敏掩码预览（严禁返回明文）：
1. **环境变量**：`MONID_API_KEY`、`TIKHUB_API_KEY`、`DEEPSEEK_API_KEY`（回退 `OPENAI_API_KEY`）、`INCHWISE_AI_BASE_URL`、`INCHWISE_AI_MODEL`、`INCHWISE_DATA_SOURCE`（详见根目录 [`.env.example`](.env.example)）。
2. **本机安全存储**：macOS 为 `0600` 权限私有文件 `~/Library/Application Support/Inchwise/credentials.json`（含 `O_NOFOLLOW` / 属主 / 大小校验，避免开发版重复触发系统钥匙串弹窗）；Windows 使用系统 **DPAPI** 加密保存至 `%APPDATA%\Inchwise\credentials.json`。
3. **可选系统钥匙串**：标准模式可读写系统钥匙串；在 `--root <dir>` 或 `INCHWISE_ROOT` 隔离测试模式下**自动禁用系统钥匙串与定时刷新**。

```bash
cp .env.example .env
# 按需填入 MONID_API_KEY / TIKHUB_API_KEY / DEEPSEEK_API_KEY（切勿提交 .env）
```

---

## 浏览器助手（Sidecar）

`sidecar/` 基于 Node.js（`>= 22.5`，零第三方 npm 依赖）通过 Chrome DevTools Protocol（CDP）连接用户已登录的独立浏览器 Profile，实现**只读不发布**的数据与评论采集及只读小组件网关：

- **跨平台浏览器探测**：macOS 探测 Google Chrome / Chromium；Windows 自动探测 Google Chrome 与系统预装 **Microsoft Edge**，通过 `Get-CimInstance` / `Get-NetTCPConnection` 管理进程与端口。
- **隔离数据目录**：
  - macOS：`~/Library/Application Support/Inchwise/sidecar/profiles/<key>`
  - Windows：`%APPDATA%\Inchwise\sidecar\profiles\<key>`
- **常用命令**（先将 [`sidecar/config.example.json`](sidecar/config.example.json) 复制为 `sidecar/config.json`）：

```bash
cd sidecar
cp config.example.json config.json
# 编辑 config.json：设置 profiles、chromeBin（留空可自动探测）与随机 web.widgetToken

node src/hub.mjs doctor --brand example     # 检查 Node、浏览器与 Profile 就绪状态
node src/hub.mjs login --brand example      # 打开独立 Profile 窗口扫码登录
node src/hub.mjs collect --brand example    # 采集粉丝数并写入工作区
node src/hub.mjs comments --brand example   # 采集作品评论（支持 --work 平台:作品ID）
node src/widget-server.mjs                  # 启动只读 Widget HTTP 网关（默认 127.0.0.1:8787）
```

> 更多协议细节与环境变量说明见 [`sidecar/README.md`](sidecar/README.md) 与 [`.env.example`](.env.example)。

---

## 本地构建与安装

### 环境前置

- **Node.js `>= 22.5`**、**Rust stable (`rustup` / `cargo`)**
- **macOS**：Xcode Command Line Tools（若需本地编译自适应 `Assets.car` 需完整 Xcode）
- **Windows**：Visual Studio C++ Build Tools + WebView2 Runtime（Windows 10/11 通常已内置）
- **可选媒体工具**：`yt-dlp` 与 `ffmpeg`（用于对标无水印直链失败兜底与转写音频抽取，可在「设置」页一键复制 `brew` / `winget` 安装命令）

### macOS 构建（Tauri 4.0）

```bash
cd desktop
npm ci
npm run build:mac-bundle
```

`npm run build:mac-bundle` 会先运行 `desktop/scripts/prepare-macos-icon.sh` 生成图标叠加配置：
- **完整 Xcode 环境（含 GitHub Actions `macos-15`）**：调用 `xcrun actool` 将 `macos/Assets/AppIcon-1024.png` 与 `AppIcon-Dark-1024.png` 编译为 `Assets.car` 并写入 `CFBundleIconName = AppIcon`，实现系统级深浅图标自适应。
- **仅 Command Line Tools 环境（无 `Xcode.app`）**：自动按宿主 `AppleInterfaceStyle` 选择静态 `AppIcon.icns` 或 `AppIcon-Dark.icns`（可通过 `INCHWISE_STATIC_ICON=auto|light|dark` 显式指定），避免缺失 `actool` 导致无图标。

### Windows 构建（`.exe` NSIS & `.msi` WiX）

```powershell
cd desktop
npm ci
npm run build
npx tauri build --bundles nsis,msi
```

产物位于 `desktop/src-tauri/target/release/bundle/nsis/*.exe` 与 `msi/*.msi`。应用内置多尺寸 `.ico`（16–256px），并在运行时通过 `RegNotifyChangeKeyValue` 监听 `HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize\AppsUseLightTheme` 实时切换托盘浅色/深色图标。

### 原生 `macos/` Swift 版（保留兼容）

仓库完整保留了既有的原生 AppKit 版（`macos/`），二者共享 `state.json` v2 协议与 `CanonicalJSON` SHA-256 校验算法：

```bash
bash macos/build-app.sh       # 编译原生 macOS 应用到 dist-next/Inchwise.app
bash macos/lint.sh            # 静态与冻结兼容键检查
bash macos/test-native.sh     # 原生 Swift 自测、导出与隔离回放
```

---

## GitHub Actions CI/CD 与发版

- **持续集成（[`.github/workflows/ci.yml`](.github/workflows/ci.yml)）**：每次 `push` / `pull_request` 自动运行：
  1. `hygiene`：扫描密钥泄漏、个人本机路径及历史个人备份目录；
  2. `frontend`：TypeScript 类型检查、Vite 构建与 Vitest 单测；
  3. `sidecar`：在 `ubuntu-latest`、`macos-15`、`windows-latest` 三端运行 `npm test`；
  4. `rust`：在三端执行 `cargo clippy --all-targets -- -D warnings` 与 `cargo test`。
- **双端发版（[`.github/workflows/release.yml`](.github/workflows/release.yml)）**：推送 `v*` tag 或手动 `workflow_dispatch` 时构建：
  - `macos-15`：通过 `xcrun actool` 编译 `Assets.car`，构建 `universal-apple-darwin` 通用 `.dmg`；
  - `windows-latest`：构建 NSIS `.exe` 与 WiX `.msi` 安装包；
  - 条件代码签名与公证（未配置 Secret 时自动优雅跳过构建未签名包；配置以下 **11 个仓库 Secret** 后自动启用签名）：
    - **macOS（9 个）**：`APPLE_CERTIFICATE`、`APPLE_CERTIFICATE_PASSWORD`、`APPLE_SIGNING_IDENTITY`、`APPLE_ID`、`APPLE_PASSWORD`、`APPLE_TEAM_ID`、`APPLE_API_KEY`、`APPLE_API_ISSUER`、`APPLE_API_KEY_PATH`
    - **Windows（2 个）**：`WINDOWS_CERTIFICATE`、`WINDOWS_CERTIFICATE_PASSWORD`

---

## 测试与隔离验证

所有自动化测试均使用确定性 Mock 夹具或 `--root <mktemp -d>` 独立临时目录，绝不读写你的真实工作区或钥匙串：

```bash
# Desktop 前端类型、构建与单测
cd desktop && npx tsc --noEmit && npm run build && npm test

# Desktop Rust 核心单元测试
cargo test --manifest-path desktop/src-tauri/Cargo.toml

# Sidecar 跨平台测试
cd sidecar && npm test

# 原生 macOS 回归基线
bash macos/lint.sh
bash macos/test-native.sh
node test/e2e/run-e2e.mjs --mode full --tier all
```

---

## 来源与协议

积微最初由 [dsh-media-desk](https://github.com/woniuniuniu/dsh-media-desk)（作者：蜗牛的科技笔记）演化而来，先后演进为原生 macOS AppKit 应用与 4.0 Tauri 双端统一工作台。原项目 MIT 许可证保留在 [LICENSE](LICENSE)。

<p align="center"><sub><a href="LICENSE">MIT License</a></sub></p>
