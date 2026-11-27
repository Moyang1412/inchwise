<p align="center">
  <img src="docs/assets/inchwise-icon.png" alt="Inchwise icon" width="128" height="128">
</p>

<h1 align="center">Inchwise 4.0 · 积微</h1>

<p align="center"><b>A cross-platform (macOS & Windows) creator analytics workbench built with Tauri v2, Rust, and React 19 — track follower growth, review post performance, plan your schedule, and break down benchmark videos in one place.</b></p>

<p align="center">
  <a href="#six-pages--tray-quick-look">Six Pages</a> ·
  <a href="#8-platforms--dual-data-gateways">8 Platforms & Gateways</a> ·
  <a href="#byok-onboarding--credential-security">BYOK & Security</a> ·
  <a href="#browser-helper-sidecar">Sidecar</a> ·
  <a href="#local-build--installation">Local Build</a> ·
  <a href="#github-actions-cicd--releases">CI/CD</a> ·
  <a href="README.md">简体中文</a>
</p>

<p align="center">
  <img alt="Tauri v2 + Rust + React 19" src="https://img.shields.io/badge/Tauri%20v2-Rust%20%2B%20React%2019-111?style=flat-square">
  <img alt="macOS Universal & Windows x64" src="https://img.shields.io/badge/Platform-macOS%20Universal%20%7C%20Windows%20x64-111?style=flat-square">
  <img alt="Sketchbook Light & Dark" src="https://img.shields.io/badge/Theme-Sketchbook%20Light%20%2F%20Dark-111?style=flat-square">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/License-MIT-111?style=flat-square"></a>
</p>

<p align="center">
  <img src="docs/screenshots/today-light.png" alt="Inchwise 4.0 Today page in Sketchbook Light theme" width="100%">
</p>

Inchwise brings multi-account, multi-platform creator metrics into one local-first desktop workbench. Version 4.0 is powered by **Tauri v2 + Rust + TypeScript / React 19** for both **macOS** and **Windows**, while keeping the legacy native Swift (`macos/`) build intact with zero regression. It ships with **Monid + TikHub dual data gateways**, **Bring Your Own Key (BYOK)** onboarding, and a **cross-platform Chrome / Edge Sidecar helper**.

> All brands, accounts, posts, and numbers shown in the screenshots are sanitized demo data. At runtime, workspace data stays locally on your machine (`~/Library/Application Support/Inchwise/` on macOS, `%APPDATA%\Inchwise\` on Windows). Outbound requests are sent only to the data gateway or AI endpoint you configure. (The UI copy is currently in Simplified Chinese.)

---

## Sketchbook Dual Themes & Pre-warmed Tray Card

Inchwise 4.0 uses a restrained **Sketchbook** design system: warm paper surfaces, crisp ink-line borders, 24px grid + 16px dot patterns, tabular monospace numbers, and live **Light / Dark** theme switching aligned with the host OS.

<table>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/today-light.png" alt="Today page - Light theme" width="100%">
      <p align="center"><sub>Today Overview (Light Theme)</sub></p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/today-dark.png" alt="Today page - Dark theme" width="100%">
      <p align="center"><sub>Today Overview (Dark Theme)</sub></p>
    </td>
  </tr>
</table>

### Pre-warmed Menu Bar / System Tray Card (`tray-card`)

Desktop 4.0 pre-warms a hidden frameless floating window (`344×460`) at startup to eliminate first-open white flash. Clicking the tray icon immediately displays brand filters, total followers, daily delta, 30-day per-platform Sparklines, and one-click navigation into the main window's account detail view. On Windows, a background registry watcher listens to `AppsUseLightTheme` and updates the tray icon dynamically.

<table>
  <tr>
    <td width="50%" align="center">
      <img src="docs/screenshots/tray-card-light.png" alt="Tray card - Light theme" width="344">
      <p align="center"><sub>Tray Quick-Look Card (Light)</sub></p>
    </td>
    <td width="50%" align="center">
      <img src="docs/screenshots/tray-card-dark.png" alt="Tray card - Dark theme" width="344">
      <p align="center"><sub>Tray Quick-Look Card (Dark)</sub></p>
    </td>
  </tr>
</table>

---

## Six Pages & Tray Quick Look

| Page | Capabilities |
| --- | --- |
| **今天 (Today)** | Total followers and milestone progress, 7/30/90-day gain or total curve, daily gain bars, per-platform breakdown cards, health status bar, recent posts, and live refresh progress. |
| **排期 (Schedule)** | Monthly calendar plotting published posts and scheduled drafts, month-over-month comparison, `±1` day automatic reconciliation, and side-panel CRUD. |
| **复盘 (Review)** | Posts grouped by publish day, compared against the account median (above / at / below usual), age-matched growth curve, `inchwise-media://` HTTP 206 Range local video playback, comment fetching + word frequency + AI insight, and `↑/↓` keyboard navigation. |
| **账号 (Accounts)** | Brand & platform matrix tree, unified 8-platform binding modal, WeChat Channels QR quick entry, pending conflict review queue, manual entry (`万/w/千/k`), CSV bulk import, `⌘Z` undo, and Sidecar guide panel. |
| **对标 (Benchmark)** | Paste-link watermark-free download (direct CDN stream first with `yt-dlp` + `ffmpeg` fallback), video clip library (up to 200 clips) and benchmark creators (up to 20), playback speed / `±3s` / `⌘T` timestamped notes, 5-module AI breakdown, and one-click send to Schedule. |
| **设置 (Settings)** | Scheduler & workspace backups, Light/Dark theme & delta colors, BYOK gateway routing (live Monid wallet balance & TikHub monthly budget guard), and local dependency readiness checks (`yt-dlp`, `ffmpeg`, Node.js, Chrome/Edge). |

<table>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/accounts-light.png" alt="Accounts page - Light theme" width="100%">
      <p align="center"><sub>Accounts & 6-Platform Matrix (Light)</sub></p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/accounts-dark.png" alt="Accounts page - Dark theme" width="100%">
      <p align="center"><sub>Accounts & 6-Platform Matrix (Dark)</sub></p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/review-light.png" alt="Review page - Light theme" width="100%">
      <p align="center"><sub>Post Review: Median Strip & Growth Curve (Light)</sub></p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/review-dark.png" alt="Review page - Dark theme" width="100%">
      <p align="center"><sub>Post Review: Median Strip & Growth Curve (Dark)</sub></p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/schedule-light.png" alt="Schedule page - Light theme" width="100%">
      <p align="center"><sub>Publish Schedule Calendar & Day Panel</sub></p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/benchmark-light.png" alt="Benchmark page - Light theme" width="100%">
      <p align="center"><sub>Benchmark Breakdown: Local Range Video & Timestamp Notes</sub></p>
    </td>
  </tr>
</table>

---

## 8 Platforms & Dual Data Gateways

### 8-Platform Coverage

| Platform | API Gateway (Monid / TikHub) | Platform-Specific Enhancements |
| --- | --- | --- |
| **Bilibili (B站)** | Supported | Follower counts, full/incremental post pagination, comments & cover caching |
| **Xiaohongshu (小红书)** | Supported | Profile inspection, notes feed, likes/collects & comment insights |
| **Douyin (抖音)** | Supported | `sec_uid` resolution, paginated work cursors & engagement metrics |
| **WeChat Channels (视频号)** | Supported | `v2_...@finder` filtering, 0-follower placeholder rejection, `cover_url_token` resolution & Sidecar QR quick login |
| **YouTube** | Supported | View counts (`number_of_views`) + **zero-quota official Atom RSS enrichment** for the latest 15 uploads (including `/shorts/<id>`) with exact timestamps |
| **TikTok** | Supported | 16-host regional CDN allowlist, HTTPS upgrade & 403 Referer retry |
| **X (Twitter) / Instagram** | Sidecar / Manual | Managed through the unified binding modal, Sidecar browser profile collection, manual `万/w/千/k` entry & CSV import |

### Monid vs TikHub Comparison & `auto` Fallback

| Dimension | Monid (`https://api.monid.ai`) | TikHub (`https://api.tikhub.io`) |
| --- | --- | --- |
| **Authentication** | `Authorization: Bearer <MONID_API_KEY>` | `TIKHUB_API_KEY` |
| **Billing & Quota** | Single pay-as-you-go wallet with live USD balance via `/v1/wallet/balance` | Per-request billing with a local safety guard of 5,000 calls (~US$50) / calendar month |
| **Protocol** | `/v1/discover`, `/v1/inspect`, async HTTP 202 `/v1/run` + `/v1/runs/{runId}` polling (no timeout auto-retry on non-idempotent runs) | Direct 6-platform 31-route endpoints |
| **Routing (`INCHWISE_DATA_SOURCE`)** | `auto` / `monid` / `tikhub`: in `auto` mode, Monid is preferred and automatically falls back to TikHub (if configured) on gateway/network errors | — |

---

## BYOK Onboarding & Credential Security

### First-Launch 2-Step BYOK Wizard

On first launch, Inchwise 4.0 presents a **2-step BYOK setup wizard** (also re-openable anytime from **Settings → Data Sources & Keys** or inline prompts):
1. **Step 1 (Data Gateway)**: Compares **Monid (Recommended)**, **TikHub**, and **Skip keys for now** (free local Sidecar + manual/CSV mode) with direct key links, cost estimates, and connection testing.
2. **Step 2 (AI Model · Optional)**: Configures DeepSeek or any OpenAI-Compatible `Base URL`, `Model`, and `API Key` for comment insights and 5-module benchmark breakdowns.

<table>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/byok-wizard-light.png" alt="First-launch 2-step BYOK wizard" width="100%">
      <p align="center"><sub>First-Launch 2-Step BYOK Onboarding Wizard</sub></p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/settings-light.png" alt="Settings page: Data sources, BYOK & dependencies" width="100%">
      <p align="center"><sub>Settings: Gateway Routing, Live Balance & Dependency Checks</sub></p>
    </td>
  </tr>
</table>

### Layered `CredentialStore` Precedence

The Rust backend resolves credentials in strict priority order and never returns plaintext secrets across IPC (UI receives masked previews only):
1. **Environment variables**: `MONID_API_KEY`, `TIKHUB_API_KEY`, `DEEPSEEK_API_KEY` (falls back to `OPENAI_API_KEY`), `INCHWISE_AI_BASE_URL`, `INCHWISE_AI_MODEL`, `INCHWISE_DATA_SOURCE` (see [`.env.example`](.env.example)).
2. **Local secure storage**: `0600` private `credentials.json` on macOS (`O_NOFOLLOW`, owner & size verified — avoids repeated Keychain prompts during local builds); Windows **DPAPI**-encrypted `%APPDATA%\Inchwise\credentials.json`.
3. **Optional OS Keychain**: Available in standard mode; **always disabled** alongside the background scheduler when running with `--root <dir>` or `INCHWISE_ROOT`.

```bash
cp .env.example .env
# Fill in MONID_API_KEY / TIKHUB_API_KEY / DEEPSEEK_API_KEY locally (never commit .env)
```

---

## Browser Helper (`sidecar/`)

`sidecar/` runs on Node.js (`>= 22.5`, zero third-party npm dependencies) over the Chrome DevTools Protocol (CDP) using isolated per-brand browser profiles. It is strictly **read-only** (reads follower counts & comments; never posts or sends DMs) and includes an optional read-only HTTP Widget gateway:

- **Cross-platform browser detection**: Detects Google Chrome / Chromium on macOS, and both Google Chrome and built-in **Microsoft Edge** on Windows (using `Get-CimInstance` / `Get-NetTCPConnection` for process & port checks).
- **Profile directories**:
  - macOS: `~/Library/Application Support/Inchwise/sidecar/profiles/<key>`
  - Windows: `%APPDATA%\Inchwise\sidecar\profiles\<key>`
- **CLI workflow** (copy [`sidecar/config.example.json`](sidecar/config.example.json) to `sidecar/config.json` first):

```bash
cd sidecar
cp config.example.json config.json
# Edit config.json: configure profiles, leave chromeBin empty for auto-detection, set a random web.widgetToken

node src/hub.mjs doctor --brand example     # Verify Node, Chrome/Edge, and profile readiness
node src/hub.mjs login --brand example      # Open isolated profile window for QR/session login
node src/hub.mjs collect --brand example    # Collect follower counts into Inchwise workspace
node src/hub.mjs comments --brand example   # Fetch post comments (supports --work platform:workId)
node src/widget-server.mjs                  # Start read-only Widget HTTP gateway (default 127.0.0.1:8787)
```

> See [`sidecar/README.md`](sidecar/README.md) and [`.env.example`](.env.example) for full options.

---

## Local Build & Installation

### Prerequisites

- **Node.js `>= 22.5`**, **Rust stable (`rustup` / `cargo`)**
- **macOS**: Xcode Command Line Tools (full Xcode required locally if compiling adaptive `Assets.car`)
- **Windows**: Visual Studio C++ Build Tools + WebView2 Runtime (preinstalled on Windows 10/11)
- **Optional media tools**: `yt-dlp` and `ffmpeg` (fallback for watermark-free benchmark downloads & audio extraction; copyable `brew`/`winget` install commands are provided in **Settings**)

### macOS Build (Tauri 4.0)

```bash
cd desktop
npm ci
npm run build:mac-bundle
```

`npm run build:mac-bundle` invokes `desktop/scripts/prepare-macos-icon.sh` before `tauri build`:
- **Full Xcode environment (including GitHub Actions `macos-15`)**: Runs `xcrun actool` on `macos/Assets/AppIcon-1024.png` and `AppIcon-Dark-1024.png` to compile `Assets.car` with `CFBundleIconName = AppIcon` for system-wide Light/Dark adaptive icons.
- **Command Line Tools only (no `Xcode.app`)**: Automatically selects the static `AppIcon.icns` or `AppIcon-Dark.icns` matching host `AppleInterfaceStyle` (override with `INCHWISE_STATIC_ICON=auto|light|dark`) so local builds never ship without an icon.

### Windows Build (`.exe` NSIS & `.msi` WiX)

```powershell
cd desktop
npm ci
npm run build
npx tauri build --bundles nsis,msi
```

Installers are written to `desktop/src-tauri/target/release/bundle/nsis/*.exe` and `msi/*.msi`. The app bundles a multi-size `.ico` (16–256px) and monitors `HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize\AppsUseLightTheme` via `RegNotifyChangeKeyValue` to switch Light/Dark tray icons live.

### Native `macos/` Swift Build (Preserved)

The original AppKit native macOS app (`macos/`) remains intact and shares the `state.json` v2 schema & `CanonicalJSON` SHA-256 contract:

```bash
bash macos/build-app.sh       # Build native macOS app to dist-next/Inchwise.app
bash macos/lint.sh            # Static & frozen-key compatibility lint
bash macos/test-native.sh     # Native Swift self-tests, exports & isolated replay
```

---

## GitHub Actions CI/CD & Releases

- **CI ([`.github/workflows/ci.yml`](.github/workflows/ci.yml))** runs on `push` / `pull_request`:
  1. `hygiene`: scans for leaked secrets, personal home paths, and tracked personal backups;
  2. `frontend`: TypeScript check, Vite build, and Vitest unit tests;
  3. `sidecar`: runs `npm test` on `ubuntu-latest`, `macos-15`, and `windows-latest`;
  4. `rust`: runs `cargo clippy --all-targets -- -D warnings` and `cargo test` on all three OSes.
- **Release ([`.github/workflows/release.yml`](.github/workflows/release.yml))** triggers on `v*` tags or `workflow_dispatch`:
  - `macos-15`: compiles `Assets.car` via `xcrun actool` and builds a `universal-apple-darwin` `.dmg`;
  - `windows-latest`: builds NSIS `.exe` and WiX `.msi` installers;
  - Conditional code signing & notarization (gracefully produces unsigned artifacts when Secrets are unset; automatically signs when the **11 repository Secrets** below are configured):
    - **macOS (9 Secrets)**: `APPLE_CERTIFICATE`, `APPLE_CERTIFICATE_PASSWORD`, `APPLE_SIGNING_IDENTITY`, `APPLE_ID`, `APPLE_PASSWORD`, `APPLE_TEAM_ID`, `APPLE_API_KEY`, `APPLE_API_ISSUER`, `APPLE_API_KEY_PATH`
    - **Windows (2 Secrets)**: `WINDOWS_CERTIFICATE`, `WINDOWS_CERTIFICATE_PASSWORD`

---

## Testing & Isolation Guarantees

All test suites use deterministic mock fixtures or isolated `--root <mktemp -d>` workspaces and never touch your real user data or Keychain:

```bash
# Desktop frontend typecheck, build & Vitest
cd desktop && npx tsc --noEmit && npm run build && npm test

# Desktop Rust unit & integration tests
cargo test --manifest-path desktop/src-tauri/Cargo.toml

# Cross-platform Sidecar tests
cd sidecar && npm test

# Native macOS regression baseline
bash macos/lint.sh
bash macos/test-native.sh
node test/e2e/run-e2e.mjs --mode full --tier all
```

---

## Origin & License

Inchwise evolved from [dsh-media-desk](https://github.com/woniuniuniu/dsh-media-desk) (by 蜗牛的科技笔记), was rewritten as a native macOS AppKit app, and expanded in 4.0 into a unified macOS & Windows Tauri workbench. The original MIT license is preserved in [LICENSE](LICENSE).

<p align="center"><sub><a href="LICENSE">MIT License</a></sub></p>
