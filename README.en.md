<p align="center">
  <img src="docs/assets/inchwise-icon.png" alt="Inchwise icon" width="128" height="128">
</p>

<h1 align="center">Inchwise · 积微</h1>

<p align="center"><b>A native macOS app for tracking follower growth across platforms, seeing how each post performed, and writing reviews for your posts.</b></p>

<p align="center">
  <a href="#four-pages">Four pages</a> ·
  <a href="#where-the-data-comes-from">Data sources</a> ·
  <a href="#build-and-run">Build and run</a> ·
  <a href="README.md">简体中文</a>
</p>

<p align="center">
  <img alt="macOS 13+ Universal" src="https://img.shields.io/badge/macOS-13%2B%20Universal-111?style=flat-square">
  <img alt="Native AppKit" src="https://img.shields.io/badge/AppKit-Native-111?style=flat-square">
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/License-MIT-111?style=flat-square"></a>
</p>

<p align="center">
  <img src="docs/assets/today.png" alt="The Today page: an all-platform follower curve, daily gain bars, one card per platform and recent posts" width="100%">
</p>

Inchwise is for creators who post on Bilibili, Xiaohongshu, Douyin and YouTube. It brings several accounts on several platforms into one window and records their numbers day by day. Data stays on your Mac. When you use TikHub or DeepSeek, what you query (an account ID, a file you pick) goes to that service. The interface is in Chinese.

> The accounts, posts and numbers in the screenshots are demo data.

## Four pages

| Page | What it does |
| --- | --- |
| **今天 (Today)** | Total followers across all platforms, with a 7, 30 or 90-day curve (gain or total) and daily gain bars under it. There is one card per platform with each account's count and today's change. The page also shows progress to the next round number and the posts from the last 7 days. |
| **排期 (Schedule)** | A month calendar with each day's posts and plays, plus a comparison with the previous month. Select a day to see its posts and follower change in the side panel. |
| **复盘 (Review)** | Posts are grouped by publish day. Each post is compared with the median for its account and marked above, at or below usual. You can pull its comments (including replies), link the local video file, and write notes on what fell short and what to change next time. |
| **账号 (Accounts)** | Manage each brand's accounts on each platform: follower counts, 7-day change, last update and the list of posts. |

<table>
  <tr>
    <td width="50%"><img src="docs/assets/review.png" alt="Review page: posts, comparison with usual, notes" width="100%"></td>
    <td width="50%"><img src="docs/assets/schedule.png" alt="Schedule page: month calendar with plays and posts" width="100%"></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/assets/accounts.png" alt="Accounts page: brands, platform accounts and posts" width="100%"></td>
    <td width="50%"><img src="docs/assets/today-dark.png" alt="The Today page in dark mode" width="100%"></td>
  </tr>
</table>

## Where the data comes from

- **TikHub API**: follower counts, posts and public post links, per account. The API token is stored only in the login Keychain. Each request reserves US$0.01 locally before it is sent, up to US$50 per calendar month. This is a local safety limit, not a bill. An account's first works fetch pages back through its whole history, one request per page. Later fetches read only the newest page.
- **Browser helper** (`sidecar/`): reads follower counts and comments through a separate Chrome profile for each brand, where you have signed in yourself. The counts it reads take effect at once. A day you already typed in by hand goes to the pending list instead.
- **Manual entry and import**: type in a day's follower count, or import CSV / JSON follower reports, which take effect right away. Follower counts written with `account snapshot add --source agent:…` go to a pending list and take effect only after you accept them.
- **Read-only widget**: an optional local gateway that serves accepted numbers to an iPhone widget. It requires a token.

DeepSeek tools (web search, OCR, transcription, text-to-speech) are under 工具 → AI 与数据工具…. They call the API only when you click Run, and they send the text, image, file or audio you picked to DeepSeek.

## Build and run

Requires the Xcode command line tools. From the repository root:

```bash
bash macos/build-app.sh
open dist-next/Inchwise.app
```

The script builds for arm64 and x86_64 (arm64 only when this Mac cannot build x86_64), and runs the self-tests before packaging.

<details>
<summary>Asked for your Keychain password on every refresh?</summary>

The Keychain remembers Always Allow for one code signature. Without a stable signature, every rebuild looks like a new app. Create a certificate in Certificate Assistant → Create a Certificate…, with the name `Inchwise Local Signing`, identity type Self-Signed Root and certificate type Code Signing. The build script uses that certificate when it finds it, so one Always Allow then lasts across builds. If signing with it fails (for example because codesign was not allowed to use the key), the script warns and signs ad hoc, and the prompts come back. To sign with a different identity, set `INCHWISE_SIGN_IDENTITY` (`CUTLOOM_SIGN_IDENTITY` from before 3.0 still works).
</details>

App data lives in `~/Library/Application Support/Inchwise/` by default. On the first normal 3.1 launch, the app moves the old folder there and leaves a relative symlink at the old location for older builds. To try the app in a separate workspace, launch it with `--root <dir>`. That workspace does not touch the default data or the Keychain.

## Command line

The app binary is also a command-line tool for scripts and agents:

```bash
APP=dist-next/Inchwise.app/Contents/MacOS/Inchwise

# List accounts / record a follower count (--source agent:* goes to the pending list)
$APP account list --json
$APP account snapshot add --account <account id> --date 2026-11-22 --followers 12345 --source agent:my-script

# Read-only exports: widget summary, accounts, each account's works
$APP --export widget-summary
$APP --export accounts
$APP --export account-works
```

Since 3.0 Inchwise no longer manages content items. Old commands such as `--create-item`, `--import-video-data` and `--export agent` exit with an error. The account API is in [docs/agent-account-api.md](docs/agent-account-api.md) and the browser helper in [sidecar/README.md](sidecar/README.md).

## Tests

```bash
bash macos/test-native.sh                 # native app: self-tests, UI checks, exports, isolated replay
(cd sidecar && npm test)                  # browser helper
```

Every API test uses mocked HTTP responses. No keys are needed and no quota is used.

## Origin

Inchwise grew out of [dsh-media-desk](https://github.com/woniuniuniu/dsh-media-desk) (by 蜗牛的科技笔记) and was later rewritten as a native macOS app. The original MIT license is kept in [LICENSE](LICENSE).

<p align="center"><sub><a href="LICENSE">MIT License</a></sub></p>
