import fs from 'node:fs';
import path from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { SIDECAR_ROOT } from './config.mjs';

export const LOCKED_STATES = ['filled', 'awaiting_user', 'scheduled', 'published'];
export const STATE_CN = {
  planned: '计划中',
  pending: '等待',
  running: '进行中',
  filled: '已填好',
  awaiting_user: '待你点发布',
  scheduled: '已定时',
  published: '已发布',
  failed: '异常',
  not_logged_in: '未登录',
  stopped: '已停止',
  skipped: '跳过',
};

const DEFAULT_DB = path.join(SIDECAR_ROOT, 'data', 'hub.db');

export function openSidecarDB(dbPath = process.env.SIDECAR_DB || DEFAULT_DB) {
  if (dbPath !== ':memory:') {
    fs.mkdirSync(path.dirname(dbPath), { recursive: true, mode: 0o700 });
  }
  const db = new DatabaseSync(dbPath);
  db.exec('PRAGMA journal_mode=WAL; PRAGMA busy_timeout=5000;');
  if (dbPath !== ':memory:') restrictToOwner(dbPath, { ownFolder: path.resolve(dbPath) === path.resolve(DEFAULT_DB) });
  db.exec(`
    CREATE TABLE IF NOT EXISTS episodes (
      id TEXT PRIMARY KEY,
      episode TEXT,
      name TEXT,
      brand TEXT,
      dir TEXT,
      schedule TEXT,
      created_at TEXT
    );
    CREATE TABLE IF NOT EXISTS tasks (
      episode_id TEXT,
      platform TEXT,
      state TEXT,
      detail TEXT,
      url TEXT,
      tab_id INTEGER,
      updated_at TEXT,
      PRIMARY KEY (episode_id, platform)
    );
    CREATE TABLE IF NOT EXISTS meta (
      key TEXT PRIMARY KEY,
      value TEXT
    );
    CREATE TABLE IF NOT EXISTS logs (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      ts TEXT,
      episode_id TEXT,
      platform TEXT,
      action TEXT,
      result TEXT
    );
    CREATE TABLE IF NOT EXISTS leases (
      brand_key TEXT PRIMARY KEY,
      owner TEXT,
      acquired_at TEXT,
      expires_at TEXT
    );
  `);

  const now = () => new Date().toISOString();

  return {
    db,
    close: () => db.close(),
    upsertEpisode(e) {
      db.prepare(`
        INSERT INTO episodes (id, episode, name, brand, dir, schedule, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
          episode=excluded.episode,
          name=excluded.name,
          brand=excluded.brand,
          dir=excluded.dir,
          schedule=excluded.schedule
      `).run(e.id, e.episode != null ? String(e.episode) : null, e.name, e.brand || '墨点实验室', e.dir, e.schedule ?? null, now());
    },
    getEpisode: (id) => db.prepare('SELECT * FROM episodes WHERE id=?').get(id),
    episodes: () => db.prepare('SELECT * FROM episodes ORDER BY created_at DESC').all(),
    getTask: (eid, p) => db.prepare('SELECT * FROM tasks WHERE episode_id=? AND platform=?').get(eid, p),
    getTasks: (eid) => db.prepare('SELECT * FROM tasks WHERE episode_id=? ORDER BY rowid').all(eid),
    setTask(eid, p, state, detail = '', extra = {}) {
      const old = db.prepare('SELECT * FROM tasks WHERE episode_id=? AND platform=?').get(eid, p);
      db.prepare(`
        INSERT INTO tasks (episode_id, platform, state, detail, url, tab_id, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(episode_id, platform) DO UPDATE SET
          state=excluded.state,
          detail=excluded.detail,
          url=COALESCE(excluded.url, tasks.url),
          tab_id=COALESCE(excluded.tab_id, tasks.tab_id),
          updated_at=excluded.updated_at
      `).run(eid, p, state, detail, extra.url ?? null, extra.tabId ?? null, now());
      return !old || old.state !== state || old.detail !== detail;
    },
    log(eid, p, action, result = '') {
      db.prepare('INSERT INTO logs (ts, episode_id, platform, action, result) VALUES (?, ?, ?, ?, ?)')
        .run(now(), eid || '', p || '', action, String(result).slice(0, 2000));
    },
    recentLogs: (eid, n = 40) => db.prepare('SELECT * FROM logs WHERE episode_id=? ORDER BY id DESC LIMIT ?').all(eid, n).reverse(),
    getMeta: (k) => (db.prepare('SELECT value FROM meta WHERE key=?').get(k) || {}).value,
    setMeta: (k, v) => db.prepare('INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value=excluded.value').run(k, String(v)),
    /// One statement, so two processes can't both see the brand's Chrome free and both take it.
    acquireLease(brandKey, owner, ttlMs = 15 * 60000) {
      const tNow = new Date();
      const result = db.prepare(`
        INSERT INTO leases (brand_key, owner, acquired_at, expires_at)
        VALUES (?, ?, ?, ?)
        ON CONFLICT(brand_key) DO UPDATE SET
          owner=excluded.owner,
          acquired_at=excluded.acquired_at,
          expires_at=excluded.expires_at
        WHERE leases.owner = excluded.owner OR leases.expires_at <= ?
      `).run(brandKey, owner, tNow.toISOString(), new Date(tNow.getTime() + ttlMs).toISOString(), tNow.toISOString());
      return Number(result.changes) > 0;
    },
    releaseLease(brandKey, owner) {
      db.prepare('DELETE FROM leases WHERE brand_key=? AND owner=?').run(brandKey, owner);
    },
  };
}

/// Run logs, titles, links and error text live here: only this user may read them (the database with its WAL files,
/// fixed for files made before this rule too). The folder too, but only the sidecar's own data folder: a custom
/// SIDECAR_DB may sit in a shared folder whose other files aren't ours to lock.
function restrictToOwner(dbPath, { ownFolder }) {
  const dir = path.dirname(dbPath);
  if (ownFolder) try { fs.chmodSync(dir, 0o700); } catch {}
  for (const file of [dbPath, `${dbPath}-wal`, `${dbPath}-shm`]) {
    try { if (fs.existsSync(file)) fs.chmodSync(file, 0o600); } catch {}
  }
  const thumbs = path.join(dir, 'thumbs');
  if (ownFolder) try { if (fs.existsSync(thumbs)) fs.chmodSync(thumbs, 0o700); } catch {}
}
