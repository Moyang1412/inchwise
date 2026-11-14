# Revision and single-writer rules

- `schemaVersion` describes the shape of the state.
- `coreMeta.revision` increases after every successful state mutation.
- `coreMeta.stateHash` hashes the state payload without `coreMeta`.
- A mutation loads the current hash while holding the state lock.
- Before rename, the writer compares the disk hash with the loaded hash.
- A mismatch returns `MEDIA_CORE_CONFLICT` / HTTP 409 and does not write the candidate state.
- `state.json` is replaced through a temporary file and rename.
- `events.ndjson` records accepted state mutations and undo operations.
- The current DSH Host remains the only accepted-state writer. External Agents write proposals to staging and never write `state.json` directly.
