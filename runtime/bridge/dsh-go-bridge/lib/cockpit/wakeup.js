function clone(value) {
  return JSON.parse(JSON.stringify(value));
}

function taskDue(task, nowMs) {
  if (task.enabled !== true) return false;
  if (task.status === 'running' || task.status === 'cancelled' || task.cancelRequested) return false;
  if (task.nextRunAt && Date.parse(task.nextRunAt) <= nowMs) return true;
  if (task.trigger?.kind === 'startup') return task.lastRunAt == null;
  return false;
}

// No executor, no fake success: without an injected provider executor a run
// fails honestly instead of reporting a wakeup that never happened.
export function createWakeupScheduler({ now = Date.now, runTask } = {}) {
  const execute = runTask ?? (async () => { throw Object.assign(new Error('wakeup executor not configured'), { code: 'executor-not-configured' }); });
  let state = { enabled: true, revision: 0, tasks: [] };
  const leases = new Map();
  const completed = new Map();

  const snapshot = () => clone(state);

  function setState(next, expectedRevision) {
    if (expectedRevision !== undefined && expectedRevision !== state.revision) {
      const error = new Error('wakeup revision conflict');
      error.code = 'revision-conflict';
      throw error;
    }
    state = {
      enabled: next?.enabled !== false,
      revision: state.revision + 1,
      tasks: Array.isArray(next?.tasks) ? clone(next.tasks) : [],
    };
    return snapshot();
  }

  function dueTasks(at = now()) {
    return state.enabled ? state.tasks.filter(task => taskDue(task, at)
      && !completed.has(`${task.id}:${task.nextRunAt}`)) : [];
  }

  async function run(id, credential) {
    const task = state.tasks.find(item => item.id === id);
    if (!task) throw Object.assign(new Error('wakeup task not found'), { code: 'task-not-found' });
    if (!state.enabled || task.enabled !== true) throw Object.assign(new Error('wakeup task disabled'), { code: 'task-disabled' });
    if (task.status === 'cancelled' || task.cancelRequested) throw Object.assign(new Error('wakeup task cancelled'), { code: 'task-cancelled' });
    if (leases.has(id)) throw Object.assign(new Error('wakeup task already running'), { code: 'lease-held' });
    const scheduledAt = task.nextRunAt ?? new Date(now()).toISOString();
    const runKey = `${id}:${scheduledAt}`;
    if (completed.has(runKey)) {
      const previous = completed.get(runKey);
      if (previous.status === 'succeeded') {
        return { status: 'already-completed', runKey, task: clone(previous.task), result: previous.result };
      }
      return clone(previous);
    }
    const lease = Symbol(id);
    leases.set(id, lease);
    task.status = 'running';
    task.lastRunAt = new Date(now()).toISOString();
    try {
      const result = await execute({ provider: task.provider, task: clone(task), runKey, credential });
      task.status = 'succeeded';
      task.lastResult = result ?? null;
      const outcome = { status: 'succeeded', runKey, task: clone(task), result: result ?? null };
      completed.set(runKey, outcome);
      return clone(outcome);
    } catch (error) {
      task.status = 'failed';
      task.lastError = error instanceof Error ? error.message : String(error);
      const outcome = { status: 'failed', runKey, task: clone(task), error: task.lastError };
      // A failed provider call is terminal for this run key. A later schedule
      // may use a new nextRunAt, but this invocation is never replayed.
      completed.set(runKey, outcome);
      return clone(outcome);
    } finally {
      if (leases.get(id) === lease) leases.delete(id);
    }
  }

  function cancel(id) {
    const task = state.tasks.find(item => item.id === id);
    if (!task) throw Object.assign(new Error('wakeup task not found'), { code: 'task-not-found' });
    if (task.status === 'running') task.cancelRequested = true;
    else task.status = 'cancelled';
    return clone(task);
  }

  return { snapshot, setState, dueTasks, run, cancel };
}
