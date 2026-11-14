import { createHash, randomUUID } from 'node:crypto'
import { appendFile, mkdir, rename, writeFile } from 'node:fs/promises'
import { dirname, join } from 'node:path'

export const CORE_PROTOCOL = 'media-workbench/core'
export const HANDOFF_PROTOCOL = 'media-workbench/handoff'
export const CORE_SCHEMA_VERSION = 1
export const HANDOFF_SCHEMA_VERSION = 'handoff.v1'

const MAX_ACCEPTED_KEYS = 200
const MAX_TEXT = 200_000

function isRecord(value) {
  return value !== null && typeof value === 'object' && !Array.isArray(value)
}

export function clone(value) {
  return value === undefined ? undefined : structuredClone(value)
}

function sortValue(value) {
  if (Array.isArray(value)) return value.map(sortValue)
  if (!isRecord(value)) return value
  return Object.fromEntries(Object.keys(value).sort().map(key => [key, sortValue(value[key])]))
}

export function stableStringify(value) {
  return JSON.stringify(sortValue(value))
}

export function sha256(value) {
  const input = typeof value === 'string' ? value : stableStringify(value)
  return `sha256:${createHash('sha256').update(input).digest('hex')}`
}

function statePayload(state) {
  const payload = clone(state) ?? {}
  delete payload.coreMeta
  return payload
}

export function stateHash(state) {
  return sha256(statePayload(state))
}

export function ensureCoreMeta(state) {
  if (!isRecord(state.coreMeta)) state.coreMeta = {}
  const meta = state.coreMeta
  if (meta.protocol !== CORE_PROTOCOL) meta.protocol = CORE_PROTOCOL
  if (meta.schemaVersion !== CORE_SCHEMA_VERSION) meta.schemaVersion = CORE_SCHEMA_VERSION
  if (!Number.isInteger(meta.revision) || meta.revision < 0) meta.revision = 0
  if (typeof meta.stateId !== 'string' || !meta.stateId) meta.stateId = randomUUID()
  if (!Array.isArray(meta.acceptedIdempotencyKeys)) meta.acceptedIdempotencyKeys = []
  meta.acceptedIdempotencyKeys = meta.acceptedIdempotencyKeys.filter(key => typeof key === 'string').slice(-MAX_ACCEPTED_KEYS)
  if (typeof meta.stateHash !== 'string' || !meta.stateHash.startsWith('sha256:')) meta.stateHash = stateHash(state)
  return state
}

export function stateSnapshot(state) {
  ensureCoreMeta(state)
  return {
    protocol: CORE_PROTOCOL,
    schemaVersion: CORE_SCHEMA_VERSION,
    stateId: state.coreMeta.stateId,
    revision: state.coreMeta.revision,
    stateHash: state.coreMeta.stateHash || stateHash(state),
    updatedAt: state.coreMeta.updatedAt ?? null,
    updatedBy: state.coreMeta.updatedBy ?? null,
    source: state.coreMeta.source ?? null,
  }
}

export function stampState(state, { actor = { kind: 'system', id: 'dsh-media-workbench' }, source = { kind: 'ui', ref: 'store.mutate' }, at = new Date().toISOString() } = {}) {
  ensureCoreMeta(state)
  const revision = state.coreMeta.revision + 1
  const nextHash = stateHash(state)
  state.coreMeta = {
    ...state.coreMeta,
    revision,
    stateHash: nextHash,
    updatedAt: at,
    updatedBy: actor,
    source,
  }
  return stateSnapshot(state)
}

export function makeManifest(state, { actor = { kind: 'system', id: 'dsh-media-workbench' }, target = 'agent', itemId = null, sourceRefs = [], gaps = [] } = {}) {
  const snapshot = stateSnapshot(state)
  const items = Array.isArray(state.items)
    ? state.items.filter(item => !itemId || item.id === itemId).map(item => clone(item))
    : []
  return {
    protocol: HANDOFF_PROTOCOL,
    schemaVersion: HANDOFF_SCHEMA_VERSION,
    kind: 'manifest',
    id: `manifest:${snapshot.stateId}:${snapshot.revision}:${randomUUID()}`,
    generatedAt: new Date().toISOString(),
    from: { system: 'dsh-media-desk', actor },
    base: { stateId: snapshot.stateId, revision: snapshot.revision, hash: snapshot.stateHash },
    target,
    scope: itemId ? { kind: 'episode', id: itemId } : { kind: 'workspace' },
    items,
    sourceRefs: sourceRefs.filter(ref => typeof ref === 'string'),
    completeness: gaps.length ? 'partial' : 'complete',
    gaps: gaps.filter(gap => typeof gap === 'string'),
  }
}

function validDate(value) {
  return typeof value === 'string' && !Number.isNaN(Date.parse(value))
}

export function validateProposal(proposal) {
  const errors = []
  if (!isRecord(proposal)) return { ok: false, errors: ['proposal must be an object'] }
  if (proposal.schemaVersion !== HANDOFF_SCHEMA_VERSION) errors.push(`unsupported schemaVersion: ${String(proposal.schemaVersion)}`)
  if (proposal.kind !== 'proposal') errors.push('kind must be proposal')
  if (proposal.action !== 'save_draft') errors.push('action must be save_draft')
  if (typeof proposal.id !== 'string' || !proposal.id) errors.push('id is required')
  if (!isRecord(proposal.actor) || typeof proposal.actor.id !== 'string' || !proposal.actor.id) errors.push('actor.id is required')
  if (!validDate(proposal.createdAt)) errors.push('createdAt must be an ISO date')
  if (typeof proposal.correlationId !== 'string' || !proposal.correlationId) errors.push('correlationId is required')
  if (typeof proposal.idempotencyKey !== 'string' || !proposal.idempotencyKey) errors.push('idempotencyKey is required')
  if (!isRecord(proposal.base)) errors.push('base is required')
  else {
    if (typeof proposal.base.objectId !== 'string' || !proposal.base.objectId) errors.push('base.objectId is required')
    if (!Number.isInteger(proposal.base.revision) || proposal.base.revision < 0) errors.push('base.revision must be a non-negative integer')
    if (typeof proposal.base.hash !== 'string' || !proposal.base.hash.startsWith('sha256:')) errors.push('base.hash is required')
  }
  if (!Array.isArray(proposal.ops) || proposal.ops.length !== 1) errors.push('exactly one op is supported in handoff.v1')
  const input = proposal.ops?.[0]
  let normalized = null
  if (isRecord(input)) {
    if (input.op !== 'save_draft') errors.push('only save_draft is supported in handoff.v1')
    const id = input.id ?? input.itemId ?? proposal.base?.objectId
    const text = input.text ?? input.content
    if (typeof id !== 'string' || !id) errors.push('save_draft.id is required')
    if (typeof text !== 'string' || !text.trim()) errors.push('save_draft.text is required')
    if (typeof text === 'string' && text.length > MAX_TEXT) errors.push(`save_draft.text exceeds ${MAX_TEXT} characters`)
    const format = input.format === 'script' ? 'script' : 'article'
    normalized = {
      op: 'save_draft',
      id,
      format,
      text: typeof text === 'string' ? text : '',
      by: input.by === 'user' ? 'user' : 'ai',
      ...(typeof input.engine === 'string' ? { engine: input.engine.slice(0, 200) } : {}),
    }
  }
  return { ok: errors.length === 0, errors, normalized }
}

export function applyProposal(state, proposal, applyOps) {
  const checked = validateProposal(proposal)
  if (!checked.ok) return { status: 'rejected', errors: checked.errors, changed: false }
  ensureCoreMeta(state)
  const key = proposal.idempotencyKey
  if (state.coreMeta.acceptedIdempotencyKeys.includes(key)) {
    return { status: 'duplicate', proposalId: proposal.id, idempotencyKey: key, changed: false, errors: [] }
  }
  const current = stateSnapshot(state)
  if (proposal.base.stateId && proposal.base.stateId !== current.stateId) return { status: 'rejected', errors: ['base.stateId does not match current state'], changed: false, current }
  if (proposal.base.revision !== current.revision || proposal.base.hash !== current.stateHash) {
    return { status: 'conflict', errors: ['base revision or hash is stale'], changed: false, current }
  }
  if (proposal.base.objectId !== checked.normalized.id) return { status: 'rejected', errors: ['base.objectId and save_draft.id must match'], changed: false, current }
  const applied = applyOps(state, [checked.normalized])
  if (applied.errors.length || applied.receipts.length !== 1) {
    return { status: 'rejected', errors: applied.errors.length ? applied.errors : ['operation did not produce one receipt'], changed: false, current }
  }
  state.coreMeta.acceptedIdempotencyKeys = [...state.coreMeta.acceptedIdempotencyKeys, key].slice(-MAX_ACCEPTED_KEYS)
  return { status: 'accepted', proposalId: proposal.id, idempotencyKey: key, changed: true, current, receipts: applied.receipts, errors: [] }
}

export function makeReceipt({ proposal, result, after = null, actor = { kind: 'system', id: 'dsh-media-workbench' } }) {
  return {
    protocol: HANDOFF_PROTOCOL,
    schemaVersion: HANDOFF_SCHEMA_VERSION,
    kind: 'receipt',
    id: `receipt:${proposal?.id ?? 'unknown'}:${randomUUID()}`,
    proposalId: proposal?.id ?? null,
    idempotencyKey: proposal?.idempotencyKey ?? null,
    status: result?.status ?? 'rejected',
    actor,
    createdAt: new Date().toISOString(),
    base: result?.current ?? null,
    after,
    receipts: result?.receipts ?? [],
    errors: result?.errors ?? [],
  }
}

export async function appendJsonLine(file, value) {
  await mkdir(dirname(file), { recursive: true })
  await appendFile(file, `${JSON.stringify(value)}\n`, { encoding: 'utf8', mode: 0o600 })
}

export async function writeJsonAtomic(file, value) {
  await mkdir(dirname(file), { recursive: true })
  const tmp = `${file}.${process.pid}.tmp`
  await writeFile(tmp, JSON.stringify(value, null, 2), { encoding: 'utf8', mode: 0o600 })
  await rename(tmp, file)
}

export function handoffPaths(root) {
  const dir = join(root, 'handoff')
  return { dir, receipts: join(dir, 'receipts.ndjson'), events: join(root, 'events.ndjson') }
}
