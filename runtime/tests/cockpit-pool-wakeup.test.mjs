import assert from 'node:assert/strict';
import test from 'node:test';
import { selectPoolAccount } from '../bridge/dsh-go-bridge/lib/cockpit/pool.js';
import { createWakeupScheduler } from '../bridge/dsh-go-bridge/lib/cockpit/wakeup.js';

test('pool routing respects floor, cooldown and quota-high-first', () => {
  const accounts = new Map([
    ['a', { id: 'a', quota: { rateLimit: { primaryWindow: { remainingPercent: 90 } } } }],
    ['b', { id: 'b', health: 'cooldown', quota: { rateLimit: { primaryWindow: { remainingPercent: 99 } } } }],
    ['c', { id: 'c', quota: { rateLimit: { primaryWindow: { remainingPercent: 20 } } } }],
  ]);
  const selected = selectPoolAccount(accounts, { accountIds: ['a', 'b', 'c'], routingStrategy: 'quota_high_first', quotaFloor: 50 });
  assert.equal(selected.account.id, 'a');
  assert.deepEqual(selected.candidates.map(item => item.id), ['a']);
  assert.equal(selectPoolAccount(accounts, { accountIds: ['a', 'c'], routingStrategy: 'auto', quotaFloor: 0 }, { excludedIds: ['a'] }).account.id, 'c');
});

test('wakeup scheduler leases and idempotency prevent duplicate paid calls', async () => {
  let calls = 0;
  let now = 1000;
  const scheduler = createWakeupScheduler({
    now: () => now,
    runTask: async ({ provider, runKey }) => {
      calls += 1;
      return { provider, runKey };
    },
  });
  scheduler.setState({ enabled: true, tasks: [{ id: 'task', provider: 'codex', enabled: true, nextRunAt: new Date(1000).toISOString() }] });
  const first = await scheduler.run('task');
  const second = await scheduler.run('task');
  assert.equal(first.status, 'succeeded');
  assert.equal(second.status, 'already-completed');
  assert.equal(calls, 1);
  assert.equal(scheduler.snapshot().tasks[0].status, 'succeeded');
  now = 2000;
  scheduler.setState({ enabled: true, tasks: [{ id: 'ag', provider: 'antigravity', enabled: true, nextRunAt: new Date(2000).toISOString() }] });
  assert.equal((await scheduler.run('ag')).result.provider, 'antigravity');
});

test('wakeup cancellation marks a task without replaying it', () => {
  const scheduler = createWakeupScheduler({ now: () => 1000 });
  scheduler.setState({ enabled: true, tasks: [{ id: 'task', provider: 'codex', enabled: true }] });
  assert.equal(scheduler.cancel('task').status, 'cancelled');
});

test('wakeup due and failed runs are leased once and never replay the same paid call', async () => {
  let calls = 0;
  const scheduler = createWakeupScheduler({
    now: () => 1000,
    runTask: async () => {
      calls += 1;
      throw new Error('provider unavailable');
    },
  });
  scheduler.setState({ enabled: true, tasks: [{ id: 'task', provider: 'codex', enabled: true, nextRunAt: new Date(1000).toISOString() }] });
  assert.equal(scheduler.dueTasks(1000)[0].id, 'task');
  const first = await scheduler.run('task');
  const second = await scheduler.run('task');
  assert.equal(first.status, 'failed');
  assert.equal(second.status, 'failed');
  assert.equal(calls, 1);
});

test('unknown quota does not pass a positive floor', () => {
  const accounts = new Map([
    ['a', { id: 'a' }],
    ['b', { id: 'b', quota: { rateLimit: { secondaryWindow: { remainingPercent: 80 } } } }],
  ]);
  const selected = selectPoolAccount(accounts, { accountIds: ['a', 'b'], routingStrategy: 'auto', quotaFloor: 10 });
  assert.equal(selected.account.id, 'b');
  assert.deepEqual(selected.candidates.map(item => item.id), ['b']);
});

test('only new occurrences are due, and cancelled requests cannot be replayed', async () => {
  let calls = 0;
  const scheduler = createWakeupScheduler({now: () => 3000, runTask: async () => { calls++; }});
  const schedule = time => scheduler.setState({tasks:[{id: 'a', enabled: true, nextRunAt: new Date(time).toISOString()}]});
  schedule(1000);
  await scheduler.run('a');
  assert.deepEqual(scheduler.dueTasks(), []);
  schedule(2000);
  assert.equal(scheduler.dueTasks().length, 1);
  scheduler.cancel('a');
  assert.deepEqual(scheduler.dueTasks(), []);
  await assert.rejects(scheduler.run('a'), {code:'task-cancelled'});
  assert.equal(calls, 1);
});
