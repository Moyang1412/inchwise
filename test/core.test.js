import assert from 'node:assert/strict'
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import test from 'node:test'
import { applyProposal, makeManifest, stateSnapshot, validateProposal } from '../core/handoff.js'
import { makeNotionProjection, makeObsidianProjection } from '../core/projection.js'
import { applyOps } from '../src/ops.js'
import { Store } from '../src/store.js'
import { buildSeed } from '../src/seed.js'

function proposalFrom(base, itemId, text, idempotencyKey = `key:${itemId}:${text}`) {
  return {
    schemaVersion: 'handoff.v1',
    kind: 'proposal',
    action: 'save_draft',
    id: `proposal:${idempotencyKey}`,
    actor: { kind: 'agent', id: 'codex' },
    createdAt: new Date().toISOString(),
    correlationId: `task:${itemId}`,
    idempotencyKey,
    base: { stateId: base.stateId, objectId: itemId, revision: base.revision, hash: base.stateHash },
    ops: [{ op: 'save_draft', id: itemId, format: 'script', text, by: 'ai', engine: 'test' }],
    provenance: [{ sourceRef: 'test', confidence: 'fixture' }],
    requiresApproval: true,
  }
}

async function withStore(fn) {
  const root = await mkdtemp(join(tmpdir(), 'media-workbench-'))
  try {
    return await fn(new Store(root), root)
  } finally {
    await rm(root, { recursive: true, force: true })
  }
}

test('handoff proposal validates and exports a bounded manifest', async () => {
  await withStore(async store => {
    const state = await store.read()
    const item = state.items[0]
    const base = await store.snapshot()
    const proposal = proposalFrom(base, item.id, '一段可回放的脚本')
    assert.equal(validateProposal(proposal).ok, true)
    const manifest = makeManifest(state, { itemId: item.id, target: 'codex' })
    assert.equal(manifest.schemaVersion, 'handoff.v1')
    assert.equal(manifest.items.length, 1)
    assert.equal(manifest.items[0].id, item.id)
    assert.equal(Object.hasOwn(manifest, 'settings'), false)
    const notion = makeNotionProjection(state, { itemId: item.id })
    assert.equal(notion.target, 'notion')
    assert.equal(notion.records.items[0].core_id, item.id)
    const obsidian = makeObsidianProjection(state, { itemId: item.id })
    assert.equal(obsidian.target, 'obsidian')
    assert.match(obsidian.markdown, new RegExp(item.id))
  })
})

test('accepted handoff advances revision and replay is idempotent', async () => {
  await withStore(async (store, root) => {
    const state = await store.read()
    const item = state.items[0]
    const base = await store.snapshot()
    const proposal = proposalFrom(base, item.id, '第一次保存')
    const first = await store.mutate('test handoff', draft => ({
      ...applyProposal(draft, proposal, applyOps),
      state: draft,
    }), { actor: { kind: 'agent', id: 'codex' }, source: { kind: 'handoff', ref: proposal.id } })
    assert.equal(first.status, 'accepted')
    const after = await store.snapshot()
    assert.equal(after.revision, base.revision + 1)
    assert.match(after.stateHash, /^sha256:/)
    const duplicate = await store.mutate('duplicate handoff', draft => ({
      ...applyProposal(draft, proposal, applyOps),
      state: draft,
    }))
    assert.equal(duplicate.status, 'duplicate')
    assert.equal((await store.snapshot()).revision, after.revision)
    const persisted = JSON.parse(await readFile(join(root, 'state.json'), 'utf8'))
    assert.equal(persisted.items[0].drafts.script.text, '第一次保存')
    const events = await readFile(join(root, 'events.ndjson'), 'utf8')
    assert.match(events, /state\.mutated/)
  })
})

test('stale handoff is rejected without changing accepted state', async () => {
  await withStore(async store => {
    const state = await store.read()
    const item = state.items[0]
    const base = await store.snapshot()
    const stale = proposalFrom(base, item.id, '旧版本', 'stale-key')
    await store.mutate('advance state', draft => {
      applyOps(draft, [{ op: 'update_item', id: item.id, title: '已更新' }])
      return draft
    })
    const current = await store.snapshot()
    const result = await store.mutate('stale handoff', draft => ({
      ...applyProposal(draft, stale, applyOps),
      state: draft,
    }))
    assert.equal(result.status, 'conflict')
    assert.equal((await store.snapshot()).revision, current.revision)
    assert.equal((await store.read()).items[0].title, '已更新')
  })
})

test('legacy state receives persistent core metadata on first read', async () => {
  await withStore(async (store, root) => {
    const legacy = buildSeed(new Date())
    await writeFile(join(root, 'state.json'), JSON.stringify(legacy), { mode: 0o600 })
    const state = await store.read()
    assert.equal(typeof state.coreMeta.stateId, 'string')
    const persisted = JSON.parse(await readFile(join(root, 'state.json'), 'utf8'))
    assert.equal(typeof persisted.coreMeta.stateId, 'string')
    assert.equal(persisted.coreMeta.revision, 0)
  })
})

test('state snapshot separates schema version and revision', async () => {
  await withStore(async store => {
    const state = await store.read()
    const snapshot = stateSnapshot(state)
    assert.equal(snapshot.schemaVersion, 1)
    assert.equal(Number.isInteger(snapshot.revision), true)
    assert.match(snapshot.stateHash, /^sha256:/)
  })
})
