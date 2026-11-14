<p align="center">
  <img src="docs/assets/cutloom-icon.png" alt="CutLoom Logo" width="128" height="128">
</p>

<h1 align="center">CutLoom</h1>

<p align="center"><b>Native macOS video creation workbench — weave raw ideas, spoken pacing, cover art, and cross-platform analytics into finished episodes.</b></p>

<p align="center">
  <a href="#quick-start">Quick Start</a> ·
  <a href="#core-features">Core Features</a> ·
  <a href="#data-ingestion--agent-handoff">Data Ingestion &amp; CLI</a> ·
  <a href="README.md">简体中文</a>
</p>

<p align="center">
  <img alt="macOS 13.0+ Universal" src="https://img.shields.io/badge/macOS-13.0%2B%20Universal-111?style=flat-square">
  <img alt="Native AppKit" src="https://img.shields.io/badge/AppKit-Native%20App-111?style=flat-square">
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/MIT-Open%20Source-111?style=flat-square"></a>
</p>

<br>

<p align="center">
  <img src="docs/assets/01-inbox.png" alt="CutLoom Today Dashboard and Episode Cover Wall" width="100%">
</p>

---

## Core Features

- **Today Overview &amp; Cover Wall**: Inspect pending agent handoff proposals, unresolved review blockers, cumulative views/engagement, and an interactive **Episode Cover Wall** supporting local uploads, video frame extraction, and one-click cover fetching from Bilibili, YouTube, and TikTok URLs.
- **Studio &amp; Cover Safe-Zone Packaging**: Live pacing calculation (`5s hook word budget`, `30s retention anchor`, estimated duration), title &amp; thumbnail safe-zone canvas with A/B/C packaging options, storyboard shots, and 3-way draft diffs.
- **Inline AVPlayer Review**: Preview local video/audio deliverables side-by-side with linked source assets, record clickable timecode review notes, capture video frames directly as episode covers, and run automated + human review gates.
- **Calendar Schedule &amp; Insights**: Visual monthly schedule grid plus multi-platform performance ingestion (JSON/CSV), retention drop-off diagnostics, hypothesis tracking, and writing rule extraction.

<table>
  <tr>
    <td width="50%"><img src="docs/assets/02-studio.png" alt="CutLoom Studio" width="100%"></td>
    <td width="50%"><img src="docs/assets/03-review.png" alt="CutLoom Review Stage" width="100%"></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/assets/04-schedule.png" alt="CutLoom Schedule Calendar" width="100%"></td>
    <td width="50%"><img src="docs/assets/05-insights.png" alt="CutLoom Performance Insights" width="100%"></td>
  </tr>
</table>

<details>
<summary>Studio workspace with Inspector pane open</summary>
<p><img src="docs/assets/06-studio-inspector.png" alt="CutLoom Studio with Inspector" width="100%"></p>
</details>

---

## Quick Start

```bash
cd /Users/milo/Project/media-workbench
bash macos/build-app.sh
open dist/CutLoom.app
```

> Existing state under `~/Library/Application Support/MediaWorkbench/` is preserved automatically on launch.

---

## Data Ingestion &amp; Agent Handoff

`CutLoom` exposes a standalone CLI paired with the versioned state core (`canonical-json-v1`, cross-process file lock, and `handoff.v1 / handoff.v2` approval workflow):

```bash
# Ingest analytics JSON bundles or CSV exports (supports Chinese & English headers + cover URLs)
dist/CutLoom.app/Contents/MacOS/CutLoom --import-video-data ./analytics.csv --json

# Bind published URL or assign a local cover image
dist/CutLoom.app/Contents/MacOS/CutLoom --bind-release <itemId> YouTube "https://youtu.be/..."
dist/CutLoom.app/Contents/MacOS/CutLoom --set-cover <itemId> ./cover.jpg

# Export schema template or agent handoff package
dist/CutLoom.app/Contents/MacOS/CutLoom --export ingest-template
dist/CutLoom.app/Contents/MacOS/CutLoom --export agent --id <itemId>
```

---

## Verification

```bash
npm test
bash macos/test-native.sh
```

---

## Credits

Evolved into the native macOS studio **CutLoom** from the open-source foundation of [dsh-media-desk](https://github.com/woniuniuniu/dsh-media-desk) by [蜗牛的科技笔记](https://www.xiaohongshu.com/user/profile/5faedce8000000000101c8a3). Licensed under the [MIT License](LICENSE).
