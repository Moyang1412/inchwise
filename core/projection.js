import { makeManifest, stateSnapshot } from './handoff.js'

function itemProjection(item, snapshot) {
  return {
    core_id: item.id,
    revision: snapshot.revision,
    as_of: snapshot.updatedAt,
    title: item.title || '',
    body: item.body || '',
    kind: item.kind || 'note',
    status: item.status || 'idea',
    tags: Array.isArray(item.tags) ? item.tags : [],
    platform: item.platform || null,
    scheduled_at: item.scheduledAt || null,
    published_at: item.publishedAt || null,
    created_at: item.createdAt || null,
    source: item.source || null,
    source_ref: `core:episode:${item.id}`,
  }
}

export function makeNotionProjection(state, { itemId = null } = {}) {
  const snapshot = stateSnapshot(state)
  const items = (state.items ?? []).filter(item => !itemId || item.id === itemId).map(item => itemProjection(item, snapshot))
  const metrics = (state.metrics ?? []).filter(metric => !itemId || metric.itemId === itemId).map(metric => ({
    core_id: metric.id,
    revision: snapshot.revision,
    as_of: snapshot.updatedAt,
    item_id: metric.itemId || null,
    platform: metric.platform || null,
    date: metric.date || null,
    views: metric.views ?? null,
    likes: metric.likes ?? null,
    comments: metric.comments ?? null,
    shares: metric.shares ?? null,
    saves: metric.saves ?? null,
    source_ref: `core:metric:${metric.id}`,
  }))
  return {
    protocol: 'media-workbench/handoff',
    schemaVersion: 'handoff.v1',
    kind: 'projection',
    target: 'notion',
    generatedAt: new Date().toISOString(),
    base: { stateId: snapshot.stateId, revision: snapshot.revision, hash: snapshot.stateHash },
    records: { items, metrics },
    syncState: 'staged',
    syncReceipt: { result: 'staged', verify: 'not_written', destination: 'notion' },
  }
}

export function makeObsidianProjection(state, { itemId = null } = {}) {
  const snapshot = stateSnapshot(state)
  const items = (state.items ?? []).filter(item => !itemId || item.id === itemId)
  const lines = [
    '# 自媒体工作台交接',
    '',
    `- core state: ${snapshot.stateId}`,
    `- revision: ${snapshot.revision}`,
    `- hash: ${snapshot.stateHash}`,
    `- generated_at: ${new Date().toISOString()}`,
    '- sync_state: staged',
    '',
  ]
  for (const item of items) {
    lines.push(`## ${item.title || item.id}`, '', `- core_id: ${item.id}`, `- status: ${item.status || 'idea'}`, `- source_ref: core:episode:${item.id}`)
    if (item.platform) lines.push(`- platform: ${item.platform}`)
    if (item.scheduledAt) lines.push(`- scheduled_at: ${item.scheduledAt}`)
    lines.push('', item.body || '', '')
  }
  lines.push('## 同步收据', '', '- result: staged', '- verify: not_written', '- destination: obsidian', '')
  return {
    protocol: 'media-workbench/handoff',
    schemaVersion: 'handoff.v1',
    kind: 'projection',
    target: 'obsidian',
    generatedAt: new Date().toISOString(),
    base: { stateId: snapshot.stateId, revision: snapshot.revision, hash: snapshot.stateHash },
    markdown: lines.join('\n'),
    syncState: 'staged',
    syncReceipt: { result: 'staged', verify: 'not_written', destination: 'obsidian' },
  }
}

export function makeTargetProjection(state, { target = 'agent', itemId = null } = {}) {
  if (target === 'notion') return makeNotionProjection(state, { itemId })
  if (target === 'obsidian') return makeObsidianProjection(state, { itemId })
  return makeManifest(state, { target, itemId, actor: { kind: 'human', id: 'dsh-ui' } })
}
