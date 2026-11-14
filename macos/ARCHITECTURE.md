# Native architecture

## Boundary

The native app is an AppKit application. It does not import DSH modules, load the DSH Client runtime, call `/media-desk/`, or start DeepSeek Harness. The old DSH state is an import source only.

## Local source of truth

```text
~/Library/Application Support/MediaWorkbench/
  state.json
  events.ndjson
  backups/*.json
  exports/
  assets/
```

`state.json` is a Core Envelope v2 snapshot. It keeps the legacy item/metric arrays for migration compatibility and adds typed `episodes`, `releases`, `metricSnapshots`, `assets`, `draftVersions`, `generationRuns`, `proposals` and `decisions` arrays. `events.ndjson` records accepted local mutations. A write creates a backup, checks the disk hash under a state lock, updates `coreMeta.revision`, recomputes the canonical `stateHash`, writes through an atomic replacement, and appends an event. A pending event marker allows startup recovery when a process stops between the state write and event append.

The canonical hash uses sorted UTF-16 object keys and JSON-compatible escaping so that Swift and the existing JavaScript handoff core produce the same `sha256:` value for the same payload.

## Domain boundary

The current vertical slice preserves the old item shape while adding a native boundary. The native v2 envelope separates:

- Episode: the creative work;
- PlatformRelease: one platform/account publication fact;
- MetricSnapshot: an observed metric with null-aware semantics;
- Asset: a content-addressed local file;
- AgentRun: an input/output/tool/provenance record;
- Decision and HumanApproval: a durable gate for external actions.

An item status must not be used as a substitute for platform publication status.

## Generation boundary

`NativeGeneration.swift` defines the provider contract. The deterministic template provider is the default and is replayable in tests. An optional OpenAI-compatible provider uses endpoint, model and API key environment variables, writes a queued/running/succeeded/failed `GenerationRun`, and stores only provider/model and input/prompt hashes in the local envelope.

## Agent boundary

Agents receive a manifest and write a `handoff.v1` proposal to staging. The native app validates schema, base state/revision/hash, actor, target entity, operation shape, length limits and idempotency key. The native UI shows a confirmation step before applying a valid `save_draft`; accepted, duplicate and rejected outcomes are written as receipts. Schedule, metric and generation operations remain preview-only until their typed command contracts are added.

## Platform boundary

`NativePlatform.swift` defines a platform adapter contract. The current local adapter prepares a reviewable, platform-labeled staging package and records a publication receipt with `remoteWrite: false`. Platform credentials and API calls can be added behind this boundary without changing Episode or PlatformRelease storage.

## Projection boundary

Notion receives non-sensitive structured projections. Obsidian receives human-readable Markdown handoff packages. Neither is a transaction database, and the native app does not directly overwrite either destination.

## Evidence boundary

A feature is accepted only when it has:

1. a raw input fixture;
2. a migration or replay test;
3. a visible user action;
4. a persisted revision/event;
5. a backup or recovery check;
6. an independent review path.
