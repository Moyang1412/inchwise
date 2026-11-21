import assert from 'node:assert/strict'
import { mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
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

// A save that fails (disk full, a folder in the way) must not linger in memory and ride along with the next save,
// and an undo that fails stays available.
test('a failed save is not carried into the next one, and a failed undo can be retried', async () => {
  const root = await mkdtemp(join(tmpdir(), 'store-failed-save-'))
  try {
    const store = new Store(root)
    await store.read()
    await store.mutate('first', (s) => { s.keptProbe = 1 })
    const blocker = join(root, `state.json.${process.pid}.tmp`)
    await mkdir(blocker)
    await assert.rejects(store.mutate('lost', (s) => { s.lostProbe = 1 }))
    await assert.rejects(store.undoLast())
    await rm(blocker, { recursive: true })
    await store.mutate('second', (s) => { s.secondProbe = 1 })
    const onDisk = JSON.parse(await readFile(join(root, 'state.json'), 'utf8'))
    assert.equal(onDisk.lostProbe, undefined)
    assert.equal(onDisk.keptProbe, 1)
    assert.equal(await store.undoLast(), 'second')
    assert.equal(await store.undoLast(), 'first')
  } finally {
    await rm(root, { recursive: true, force: true })
  }
})
