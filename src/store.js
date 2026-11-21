// 持久化：$DSH_HOME/media-desk/state.json。桌面端和 Web 端读同一份数据。
// 两个 Host 进程可能同时运行，所以每次写入前都按 mtime 判断是否需要重读。
import { chmod, mkdir, open, readFile, rename, rm, stat, unlink, writeFile } from 'node:fs/promises'
import { homedir } from 'node:os'
import { join } from 'node:path'
import { appendJsonLine, ensureCoreMeta, stampState, stateHash, stateSnapshot } from '../core/handoff.js'
import { buildSeed, migrateState } from './seed.js'

const MAX_UNDO = 30
const LOCK_WAIT_MS = 25
const LOCK_TIMEOUT_MS = 15_000
const STALE_LOCK_MS = 60_000

const same = (a, b) => JSON.stringify(a) === JSON.stringify(b)

function conflictError(message = '工作台状态已被另一个进程更新，请重新读取后再试') {
  return Object.assign(new Error(message), { code: 'MEDIA_CORE_CONFLICT', status: 409 })
}

function delay(ms) {
  return new Promise(resolve => setTimeout(resolve, ms))
}
const isObject = value => value !== null && typeof value === 'object' && !Array.isArray(value)
const keyed = list => list.every(row => isObject(row) && typeof row.id === 'string')

function revertList(before, after, current) {
  const was = new Map(before.map(row => [row.id, row]))
  const now = new Map(after.map(row => [row.id, row]))
  // 这一步新增的行撤掉（之后被手改过的保留，连同手改），两边都有的行逐字段撤回，其余（之后才加的）原样保留
  const result = current
    .filter(row => !(now.has(row.id) && !was.has(row.id) && same(row, now.get(row.id))))
    .map(row => (was.has(row.id) && now.has(row.id) ? revertChange(was.get(row.id), now.get(row.id), row) : row))
  // 这一步删掉的行放回原来的位置
  const present = new Set(result.map(row => row.id))
  before.forEach((row, index) => {
    if (now.has(row.id) || present.has(row.id)) return
    result.splice(Math.min(index, result.length), 0, structuredClone(row))
    present.add(row.id)
  })
  return result
}

/**
 * 三方合并式撤销：只撤回这一步改过、之后又没被别的操作改动的部分。
 * 撤销「切换风格」不会抹掉之后生成的成稿；撤销「对话改标题」不会把之后画好的图退回去。
 * @param {*} before - 这一步之前的值。
 * @param {*} after - 这一步之后的值。
 * @param {*} current - 现在的值。
 * @returns {*} 撤销后的值。
 */
export function revertChange(before, after, current) {
  if (same(before, after)) return current
  if (same(current, after)) return before === undefined ? undefined : structuredClone(before)
  if (isObject(before) && isObject(after) && isObject(current)) {
    const result = { ...current }
    for (const key of new Set([...Object.keys(before), ...Object.keys(after)])) {
      const value = revertChange(before[key], after[key], current[key])
      if (value === undefined) delete result[key]
      else result[key] = value
    }
    return result
  }
  if (Array.isArray(before) && Array.isArray(after) && Array.isArray(current)) {
    if (keyed(before) && keyed(after) && keyed(current) && (before.length || after.length)) return revertList(before, after, current)
    if (before.length === after.length && after.length === current.length) return current.map((row, index) => revertChange(before[index], after[index], row))
  }
  // 之后又被改过且无法逐项合并时，保留现在的值
  return current
}

export function dshHome(env = process.env) {
  return env.DSH_HOME || join(homedir(), '.dsh')
}

export class Store {
  constructor(root = join(dshHome(), 'media-desk')) {
    this.root = root
    this.file = join(root, 'state.json')
    this.filesDir = join(root, 'files')
    this.eventsFile = join(root, 'events.ndjson')
    this.lockFile = `${this.file}.lock`
    this.state = null
    this.mtimeMs = 0
    this.loadedHash = null
    this.needsCorePersist = false
    this.undo = []
    this.queue = Promise.resolve()
  }

  async refresh() {
    await mkdir(this.filesDir, { recursive: true })
    let info = null
    try {
      info = await stat(this.file)
    } catch (err) {
      if (err.code !== 'ENOENT') throw err
    }
    if (!info) {
      if (this.state) {
        ensureCoreMeta(this.state)
        this.needsCorePersist = false
        return
      }
      this.state = buildSeed(new Date())
      ensureCoreMeta(this.state)
      this.loadedHash = null
      this.needsCorePersist = false
      this.mtimeMs = 0
      return
    }
    if (this.state && info.mtimeMs === this.mtimeMs) return
    const text = await readFile(this.file, 'utf8')
    const parsed = JSON.parse(text)
    // The baseline for the next write is the file as it is on disk — what diskHash() will compare against. Hashing
    // the migrated copy instead made every write after a migration (an old file without sampleLang…) a 409 conflict.
    const onDisk = stateHash(JSON.parse(text))
    this.needsCorePersist = !isObject(parsed.coreMeta)
    this.state = migrateState(parsed)
    ensureCoreMeta(this.state)
    this.loadedHash = onDisk
    this.state.coreMeta.stateHash = stateHash(this.state)
    this.mtimeMs = info.mtimeMs
  }

  async acquireLock() {
    const started = Date.now()
    while (Date.now() - started < LOCK_TIMEOUT_MS) {
      try {
        const handle = await open(this.lockFile, 'wx', 0o600)
        await handle.writeFile(JSON.stringify({ pid: process.pid, at: new Date().toISOString() }))
        return async () => {
          await handle.close().catch(() => {})
          await unlink(this.lockFile).catch(() => {})
        }
      } catch (err) {
        if (err.code !== 'EEXIST') throw err
        try {
          const info = await stat(this.lockFile)
          if (Date.now() - info.mtimeMs > STALE_LOCK_MS) await unlink(this.lockFile).catch(() => {})
        } catch (statError) {
          if (statError.code !== 'ENOENT') throw statError
        }
        await delay(LOCK_WAIT_MS)
      }
    }
    throw conflictError('工作台写锁等待超时')
  }

  async diskHash() {
    try {
      const info = await stat(this.file)
      if (!info.isFile()) throw conflictError('工作台状态文件不是普通文件')
      return stateHash(JSON.parse(await readFile(this.file, 'utf8')))
    } catch (err) {
      if (err.code === 'ENOENT') return null
      throw err
    }
  }

  async persist({ expectedHash = this.loadedHash, changed = true, event = null, actor = { kind: 'system', id: 'dsh-media-workbench' }, source = { kind: 'ui', ref: 'store.mutate' } } = {}) {
    const currentHash = await this.diskHash()
    if (currentHash !== expectedHash) throw conflictError()
    ensureCoreMeta(this.state)
    const snapshot = changed ? stampState(this.state, { actor, source }) : stateSnapshot(this.state)
    const tmp = `${this.file}.${process.pid}.tmp`
    try {
      await writeFile(tmp, JSON.stringify(this.state, null, 2), { encoding: 'utf8', mode: 0o600 })
      await chmod(tmp, 0o600)
      await rename(tmp, this.file)
    } catch (err) {
      await rm(tmp, { force: true }).catch(() => {})
      throw err
    }
    // From here the state is on disk: a failure to log the event must not make the caller undo a saved change.
    this.mtimeMs = (await stat(this.file)).mtimeMs
    this.loadedHash = stateHash(this.state)
    this.needsCorePersist = false
    if (event) {
      try {
        await appendJsonLine(this.eventsFile, { id: `event:${Date.now().toString(36)}:${process.pid}`, at: new Date().toISOString(), ...event, snapshot })
      } catch (err) {
        console.warn(`[store] 状态已保存，但事件日志写入失败：${err.message}`)
      }
    }
    return snapshot
  }

  /** 串行执行，避免同一进程内的并发写互相覆盖。跨进程写入由 acquireLock + base hash 保护。 */
  run(task) {
    const next = this.queue.then(task, task)
    this.queue = next.catch(() => {})
    return next
  }

  read() {
    return this.run(async () => {
      await this.refresh()
      if (this.needsCorePersist) {
        const release = await this.acquireLock()
        try {
          await this.persist({ expectedHash: this.loadedHash, changed: false, event: { type: 'state.migrated', label: '初始化 core 元数据' } })
        } finally {
          await release()
        }
      }
      return this.state
    })
  }

  snapshot() {
    return this.run(async () => {
      await this.refresh()
      return stateSnapshot(this.state)
    })
  }

  /**
   * @param {string} label - 显示在撤销入口上的说明。
   * @param {(state: object) => any} mutate - 就地修改状态。
   * @param {{undoable?: boolean, actor?: object, source?: object}} [options]
   * @returns {Promise<any>} mutate 的返回值。
   */
  mutate(label, mutate, { undoable = true, actor, source } = {}) {
    return this.run(async () => {
      const release = await this.acquireLock()
      try {
        await this.refresh()
        const beforeState = structuredClone(this.state)
        const before = undoable ? JSON.stringify(this.state) : null
        const expectedHash = this.loadedHash
        let result
        try {
          result = await mutate(this.state)
        } catch (err) {
          this.state = beforeState
          throw err
        }
        const after = JSON.stringify(this.state)
        if (after !== JSON.stringify(beforeState)) {
          try {
            await this.persist({
              expectedHash,
              actor,
              source,
              event: { type: 'state.mutated', label },
            })
          } catch (err) {
            // Not saved: the next write must not carry this edit to disk, and there is nothing to undo.
            this.state = beforeState
            this.mtimeMs = 0
            throw err
          }
        }
        if (undoable && after !== before) {
          this.undo.push({ label, before, after })
          if (this.undo.length > MAX_UNDO) this.undo.shift()
        }
        return result
      } finally {
        await release()
      }
    })
  }

  undoLast() {
    return this.run(async () => {
      const release = await this.acquireLock()
      try {
        const entry = this.undo.at(-1)
        if (!entry) return null
        await this.refresh()
        const expectedHash = this.loadedHash
        const current = this.state
        this.state = revertChange(JSON.parse(entry.before), JSON.parse(entry.after), current)
        try {
          await this.persist({ expectedHash, event: { type: 'state.undo', label: entry.label } })
        } catch (err) {
          // The undo didn't land: keep it on the stack to try again.
          this.state = current
          this.mtimeMs = 0
          throw err
        }
        this.undo.pop()
        return entry.label
      } finally {
        await release()
      }
    })
  }
}
