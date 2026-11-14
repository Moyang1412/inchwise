# handoff.v1

工作台 UI、Claude Code、Codex 和 Grok 使用同一份交接格式。

## Manifest

`GET /media-desk/handoff/export?id=<itemId>` 返回只读 manifest。它包含当前 state 的 `stateId`、`revision`、`hash`，以及被选中的内容对象。manifest 不包含 settings、密钥、完整 chat 或 Monid 凭证。

## Proposal

第一版只允许一个操作：`save_draft`。

proposal 必须包含：

- `schemaVersion: "handoff.v1"`
- `kind: "proposal"`
- `action: "save_draft"`
- `id`
- `actor.id`
- `createdAt`
- `correlationId`
- `idempotencyKey`
- `base.objectId`
- `base.revision`
- `base.hash`
- 一个 `ops` 项

Agent 只写 staging。正式导入必须经过 DSH 鉴权、显式批准、base revision/hash 检查和 Store.mutate。

## Receipt

导入成功、重复、冲突或拒绝都会写入 `handoff/receipts.ndjson`。同一个 `idempotencyKey` 重放时返回 duplicate，不创建第二次状态变化。
