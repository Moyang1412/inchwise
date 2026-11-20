import assert from 'node:assert/strict'
import { mkdtemp, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import test from 'node:test'
import { ensureCoreMeta } from '../core/handoff.js'
import { buildSeed } from '../src/seed.js'
import { Store } from '../src/store.js'

// An older state file (no sampleLang) is migrated on read. The next write compares against the file on disk, so
// the baseline has to be the disk's hash, not the migrated copy's — or every write after a migration was a 409.
test('a write after migrating an old state file is not a conflict', async () => {
  const root = await mkdtemp(join(tmpdir(), 'store-migration-'))
  try {
    const old = buildSeed(new Date('2026-01-01T00:00:00Z'))
    ensureCoreMeta(old)
    delete old.sampleLang
    await writeFile(join(root, 'state.json'), JSON.stringify(old, null, 2))
    const store = new Store(root)
    const state = await store.read()
    assert.equal(state.sampleLang, 'zh')
    await store.mutate('touch', (s) => { s.migrationProbe = 1 })
    assert.equal((await store.read()).migrationProbe, 1)
  } finally {
    await rm(root, { recursive: true, force: true })
  }
})
