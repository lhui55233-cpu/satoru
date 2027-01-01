// Live JSONL durability tail: turn boundaries must not sit in the 200ms
// batching window (a kill right after a reply would lose them), and a failed
// drain must retry on a backoff instead of pausing silently while later
// events pile up behind it.
import assert from 'node:assert/strict';
import test from 'node:test';
import { fixture, load, events } from './fixtures/input-recovery-runtime.mjs';

const { createUserMessage } = await load('dsh-llm');

async function writerFixture(t) {
  const f = await fixture(t);
  const { agent } = await f.create();
  await f.ctx.sessions.flush(agent.session);
  const writer = f.ctx.sessionPersistence.tracker.writers.get(agent.id);
  assert(writer && writer.state.materialized);
  assert.equal(writer.buffered.length, 0);
  return { ...f, agent, writer };
}

async function until(predicate, what) {
  const deadline = Date.now() + 5_000;
  while (!predicate()) {
    assert(Date.now() < deadline, `timed out waiting for ${what}`);
    await new Promise(resolve => setImmediate(resolve));
  }
}

test('turn/end drains immediately instead of waiting out the batching window', async t => {
  const f = await writerFixture(t);
  let persists = 0;
  const persist = f.writer.persistContiguous;
  f.writer.persistContiguous = async function (batch) { persists++; return persist.call(this, batch); };
  f.cleanup.push(() => { f.writer.persistContiguous = persist; });
  t.mock.timers.enable({ apis: ['setTimeout'] });
  try {
    f.agent.session.append('turn/start', { turn: 1 });
    assert.equal(f.writer.buffered.length, 1, 'ordinary events still batch');
    assert.equal(persists, 0);
    f.agent.session.append('turn/end', { turn: 1, reason: { kind: 'completed' } });
    // No timer tick: the 200ms deadline never fires in this test.
    await until(() => f.writer.buffered.length === 0 && f.writer.draining === undefined, 'immediate turn/end drain');
    assert(persists >= 1);
  } finally { t.mock.timers.reset(); }
  assert.deepEqual(await f.storedEvents(), events(f.agent));
  assert.equal(f.adapter.requests.length, 0);
});

test('user/message drains immediately instead of waiting out the batching window', async t => {
  const f = await writerFixture(t);
  t.mock.timers.enable({ apis: ['setTimeout'] });
  try {
    f.agent.session.append('user/message', createUserMessage({
      content: [{ type: 'text', text: 'immediate-input' }],
      source: { kind: 'user', rpcId: 'request-immediate-input' },
    }), { surfaceOp: 'append' });
    await until(() => f.writer.buffered.length === 0 && f.writer.draining === undefined, 'immediate user/message drain');
  } finally { t.mock.timers.reset(); }
  assert.deepEqual(await f.storedEvents(), events(f.agent));
  assert.equal(f.adapter.requests.length, 0);
});

test('a failed drain retries on a backoff and carries events queued while paused', async t => {
  const f = await writerFixture(t);
  const failure = Error('Synthetic storage fault');
  const persist = f.writer.persistContiguous;
  let attempts = 0;
  f.writer.persistContiguous = async function (batch) {
    attempts++;
    if (attempts === 1) throw failure;
    return persist.call(this, batch);
  };
  f.cleanup.push(() => { f.writer.persistContiguous = persist; });
  f.agent.session.append('turn/start', { turn: 1 });
  f.agent.session.append('turn/end', { turn: 1, reason: { kind: 'completed' } });
  await until(() => f.writer.drainPaused, 'failed drain to pause');
  assert.equal(attempts, 1);
  assert.equal(f.writer.buffered.length, 2, 'failed batch retained in order');
  assert(f.writer.batchTimer !== undefined, 'retry stays armed after failure');
  assert.equal(f.writer.batchTimer.hasRef(), false, 'retry must not hold the process open');
  assert.equal(f.writer.drainRetryMs, 1_000);
  // Continued chatting while paused: the new event joins the retained batch
  // behind the same armed retry instead of accumulating silently.
  f.agent.session.append('turn/start', { turn: 2 });
  assert.equal(f.writer.buffered.length, 3);
  assert(f.writer.batchTimer !== undefined);
  await until(() => f.writer.buffered.length === 0 && f.writer.draining === undefined, 'backoff retry to drain');
  assert.equal(attempts, 2, 'exactly one automatic retry was needed');
  assert.equal(f.writer.drainPaused, false);
  assert.equal(f.writer.drainRetryMs, 0, 'backoff resets after a successful drain');
  assert.deepEqual(await f.storedEvents(), events(f.agent));
  assert.equal(f.adapter.requests.length, 0);
});
