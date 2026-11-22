# Native architecture

## Boundary

The native app is an AppKit application. It does not import DSH modules, load the DSH Client runtime, call `/media-desk/`, or start DeepSeek Harness. The old DSH state is an import source only.

## Local source of truth

```text
~/Library/Application Support/MediaWorkbench/
  state.json
  events.ndjson
  backups/*.json
  avatars/  covers/  comments/  logs/
  inbox/            (follower snapshots dropped in by agents)
```

`state.json` holds accounts, account snapshots, platform bindings, cached works, work reviews and settings. `events.ndjson` records accepted local mutations. A write creates a backup, checks the disk hash under a state lock, updates `coreMeta.revision`, recomputes the canonical `stateHash`, writes through an atomic replacement, and appends an event. A pending event marker allows startup recovery when a process stops between the state write and event append.

The canonical hash uses sorted UTF-16 object keys and JSON-compatible escaping, so the same payload always gets the same `sha256:` value.

## Data boundary

- Accounts and account snapshots: follower counts by day. A snapshot is `active`, `pending` or `rejected`. Agent writes (`--source agent:*`) wait in pending until the user accepts them.
- Platform works: fetched per account from TikHub or read by the browser helper, cached in `followerWorks`, and shown on 今天, 排期 and 复盘.
- Work reviews and comments: the user's notes on a work, and comments the browser helper saved under `comments/`.
- Legacy releases: before 3.0 the app managed content items. Their published records (`items` id / title / tags, `releases`, `metricSnapshots`) are kept read-only so 排期 and 复盘 still show them. Nothing writes them any more.

## Integration boundary

TikHub and DeepSeek are called only from user actions or the daily account refresh, with credentials in the login Keychain (or environment variables). A `--root` workspace never touches the Keychain. The browser helper (`sidecar/`) talks to the app only through its CLI: `account snapshot add` and the read-only `--export widget-summary | accounts | account-works`.

## Evidence boundary

A feature is accepted only when it has:

1. a raw input fixture;
2. a migration or replay test;
3. a visible user action;
4. a persisted revision/event;
5. a backup or recovery check;
6. an independent review path.
