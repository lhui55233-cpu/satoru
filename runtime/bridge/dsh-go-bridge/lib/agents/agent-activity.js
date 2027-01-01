// Receipt metadata only. A prompt, tool input, reason, or backend error may
// contain credentials. Even user-selected correlation ids stay off disk.
import { createHash, randomUUID } from 'node:crypto';
import { mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { AgentError } from './errors.js';

const digest = (...parts) => createHash('sha256').update(JSON.stringify(parts)).digest('hex');
const active = new Set(['received', 'queued', 'running', 'pending']);
const invalid = () => new AgentError('activity-unavailable', 'agent activity store is unavailable');
const MAX_FINISHED = 500;

export class AgentActivity {
  #file;
  #rows;
  constructor(dataRoot) { this.#file = join(dataRoot, 'agent-activity.json'); }

  #read() {
    if (this.#rows) return this.#rows;
    let snapshot;
    try { snapshot = JSON.parse(readFileSync(this.#file, 'utf8')); }
    catch (error) {
      if (error.code !== 'ENOENT') throw invalid();
      return this.#rows = [];
    }
    if (snapshot?.version !== 1 || !Array.isArray(snapshot.rows) ||
        snapshot.rows.some(r => !['task', 'approval'].includes(r?.type) || typeof r.id !== 'string' || typeof r.state !== 'string')) throw invalid();
    // Neither stdin nor an approval can survive its owning host. Reconcile
    // once and never replay non-idempotent work after a crash.
    if (snapshot.rows.some(row => active.has(row.state))) {
      this.#store(snapshot.rows.map(row => active.has(row.state)
        ? { ...row, state: 'interrupted', updatedAt: Date.now() } : row));
    } else this.#rows = snapshot.rows;
    return this.#rows;
  }

  #store(rows) {
    const path = this.#file;
    let finished = 0;
    rows = rows.filter(row => active.has(row.state) || ++finished <= MAX_FINISHED);
    try {
      mkdirSync(dirname(path), { recursive: true, mode: 0o700 });
      const tmp = path + '.' + randomUUID() + '.tmp';
      writeFileSync(tmp, JSON.stringify({ version: 1, rows }), { mode: 0o600, flush: true });
      renameSync(tmp, path);
      this.#rows = rows;
    } catch { throw invalid(); }
  }

  list(key) {
    const session = key && digest(key);
    return this.#read().filter(row => !session || row.session === session).map(row => ({ ...row }));
  }

  #begin(id, key, fields) {
    const rows = this.#read();
    if (rows.some(row => row.id === id)) {
      throw new AgentError('input-id-conflict', 'this input already has a persisted receipt');
    }
    const now = Date.now();
    this.#store([{ id, session: digest(key), ...fields, createdAt: now, updatedAt: now }, ...rows]);
    return id;
  }

  task(key, message) {
    return this.#begin(digest(key, message), key, { type: 'task', source: 'acp', state: 'received' });
  }

  approval(key, source, action) {
    return this.#begin(randomUUID(), key, { type: 'approval', source, action, state: 'pending' });
  }

  update(id, state, automatic) {
    if (!id) return;
    const rows = this.#read();
    const row = rows.find(item => item.id === id);
    if (!row || !active.has(row.state) || row.state === state) return;
    const next = { ...row, state, updatedAt: Date.now(), ...(automatic === undefined ? {} : { automatic }) };
    this.#store([next, ...rows.filter(item => item !== row)]);
  }

  interrupt(key, tasksOnly = false) {
    const session = digest(key);
    const rows = this.#read();
    const affected = row => row.session === session && active.has(row.state) && (!tasksOnly || row.type === 'task');
    if (rows.some(affected)) this.#store(rows.map(row => affected(row) ? { ...row, state: 'interrupted', updatedAt: Date.now() } : row));
  }
}
