# Published Video Data Ingestion Contract (`video-data-bundle.v1`)

Inchwise supports three equivalent paths to ingest post-publish metrics, retention curves, traffic breakdowns, comments, and platform release bindings for published videos:

1. **Direct CLI / Script Import**:
   ```bash
   APP=dist-next/Inchwise.app/Contents/MacOS/Inchwise
   "$APP" --import-video-data ./bili-export.json [--id <itemId>] [--platform B站] [--json]
   "$APP" --import-video-data ./xhs-analytics.csv [--platform 小红书] [--json]
   "$APP" --bind-release <itemId> <platform> <url_or_post_id> [publishedAtISO]
   "$APP" --export ingest-template [--id <itemId>]
   ```
2. **Desktop UI Import**: `复盘 → 数据与趋势 → 导入发布数据 (JSON/CSV)…` or `导出数据模板`.
3. **Multi-Agent Handoff (`handoff.v2` inbox proposal)**: Drop a proposal with `action: "ingest_video_data"` or `action: "propose_metrics"` into `handoff/inbox/`.

## Target Video Resolution Order

Every incoming record is matched automatically against existing episodes and platform releases in priority order:

1. `match.episodeId` / `itemId`
2. `match.externalId` (e.g. `notion:release:skia38:TikTok:7705687533249678606`)
3. `match.platformPostId` (compared against `item.platformPostId`, `release.platformPostId`, `item.externalId` suffix, and `item.url`)
4. `match.url` (normalized URL match against `item.url` or `release.publishedUrl`)
5. `match.issueCode` + optional `match.platform` (e.g. `skia38` matches `期号：skia38`)
6. `match.title` + optional `match.platform`

## Idempotency & Deduplication

- Metric snapshots compute a canonical `rawHash` over normalized fields (unless caller supplies `rawHash`). Re-importing overlapping CSV exports or identical JSON bundles skips duplicates and records `skipped` counts without corrupting totals.
- Comments deduplicate against existing `commentInsights` for the same episode by normalized text.

## Supported CSV Aliases (Chinese & English)

- Identity: `itemId` / `episodeId`, `externalId`, `platformPostId` / `postId` / `作品ID` / `笔记ID` / `稿件ID` / `视频ID`, `url` / `链接` / `视频链接`, `issueCode` / `期号`, `title` / `标题`, `platform` / `平台`
- Counts: `impressions` / `曝光`, `views` / `播放` / `播放量` / `阅读`, `likes` / `点赞`, `comments` / `评论` / `评论数`, `saves` / `收藏`, `shares` / `分享` / `转发`, `follows` / `涨粉` / `新增关注`, `danmaku` / `弹幕`, `coins` / `投币`
- Video Funnel & Retention: `ctr` / `点击率`, `twoSecExitRate` / `2s跳出率`, `fiveSecCompletion` / `5s完播率` / `5秒完播率`, `retention30s` / `30s留存` / `30秒留存率`, `completionRate` / `完播率`, `avgWatchSec` / `均播时长` / `平均播放时长`, `dropOffTimeSec` / `掉线秒数`, `retentionNotes` / `复盘备注`, `observedAt` / `观测时间` / `日期`
