// Exercise both carriers without a live CLI. The first operation is held by a
// gate rather than a timing assumption, so an out-of-order write is observable.
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { AgentHub as Host } from '../agent-host/lib/agents/hub.js';
import { serve as hostServe } from '../agent-host/lib/agents/routes.js';
import { AgentHub as Bridge } from '../bridge/dsh-go-bridge/lib/agents/hub.js';
import { serve as bridgeServe } from '../bridge/dsh-go-bridge/lib/agents/routes.js';
import { createAgentRemote } from '../bridge/dsh-go-bridge/lib/agents/remote.js';
import { gate, ownerContext, tick } from './agent-remote-fixture.mjs';

async function fixture(t, Hub, beforeOpen, catalog) {
  const dataRoot = await mkdtemp(join(tmpdir(), 'agent-channel-'));
  const sessions = [];
  const backend = id => ({
    id, descriptor: { label: id }, catalog,
    async open(target, host) {
      await beforeOpen?.(host);
      const session = {
        ref: { backendId: id, sessionId: String(sessions.length) }, cwd: dataRoot, status: 'running',
        capabilities: {}, history: async () => [], inputs: [],
        subscribe(fn) { this.emit = fn; return () => {}; },
        async submit(input) { this.inputs.push(input.text); return { accepted: true }; },
        async dispose() { this.status = 'disposed'; },
      };
      sessions.push(session);
      return session;
    },
  });
  const hub = new Hub({
    dataRoot, maxLive: 1, slotTimeoutMs: 200,
    onSessionEvent: async () => { throw Error('rejected event callback'); },
    load: async () => ({
      claudeBackend: backend('claude'), codexBackend: backend('codex'),
      ACP_PRESETS: [{ key: 'test' }], createAcpBackend: spec => backend('acp:' + spec.key),
    }),
  });
  t.after(async () => {
    await hub.dispose();
    await rm(dataRoot, { recursive: true, force: true });
  });
  const open = { backendId: 'acp:test', target: { kind: 'create', cwd: dataRoot } };
  return { hub, sessions, open };
}

for (const [name, Hub, serve] of [['host', Host, hostServe], ['bridge', Bridge, bridgeServe]]) {
  test(name + ': writes stay ordered per session across failures without blocking a cancel', async () => {
    const ws = new EventEmitter(), held = gate(), calls = [], replies = [];
    ws.send = raw => replies.push(JSON.parse(raw));
    serve(ws, {
      async submit(key, input) {
        calls.push(input.text);
        if (input.text === 'first') { await held.promise; throw Error('refused'); }
        return { accepted: true };
      },
      async cancel() { calls.push('cancel'); return {}; },
    });
    const send = (key, text) => ws.emit('message', JSON.stringify({
      op: 'submit', key, id: text, input: { text, clientMessageId: text },
    }));
    send('a', 'first'); send('a', 'second'); send('a', 'third'); send('b', 'independent');
    ws.emit('message', JSON.stringify({ op: 'cancel', key: 'a', id: 'stop' }));
    await tick();
    assert.deepEqual(calls, ['first', 'independent', 'cancel']);
    held.resolve();
    await tick();
    assert.deepEqual(calls.slice(3), ['second', 'third']);
    assert.deepEqual(replies.filter(r => ['first','second','third'].includes(r.id)).map(r => [r.id, r.ok]),
      [['first', false], ['second', true], ['third', true]]);
    ws.emit('close');
  });

  test(name + ': a socket closed while staging does not send its undispatched tail', async () => {
    const ws = new EventEmitter(), held = gate(), calls = [];
    ws.send = () => {};
    serve(ws, { async submit(key, input) { calls.push(input.text); await held.promise; return {}; } });
    for (const text of ['one', 'two']) ws.emit('message', JSON.stringify({
      op: 'submit', key: 'a', id: text, input: { text, clientMessageId: text },
    }));
    ws.emit('close');
    held.resolve();
    await tick();
    assert.deepEqual(calls, ['one']);
  });

  test(name + ': close-all invalidates only the specified backend’s pending writes', async () => {
    const ws = new EventEmitter(), held = gate(), calls = [], replies = [];
    ws.send = raw => replies.push(JSON.parse(raw));
    serve(ws, {
      async submit(key, input) { calls.push(input.text); await held.promise; return {}; },
      async closeAll() { return { closed: 1 }; },
    });
    for (const key of ['a/1', 'b/1']) {
      for (const text of [key, key + '-next']) ws.emit('message', JSON.stringify({
        op: 'submit', key, id: text, input: { text, clientMessageId: text },
      }));
    }
    ws.emit('message', JSON.stringify({ op: 'close-all', backend: 'a', id: 'close' }));
    held.resolve();
    await tick();
    assert.deepEqual(calls, ['a/1', 'b/1', 'b/1-next']);
    assert.equal(replies.find(r => r.id === 'a/1-next').error.code, 'not-live');
    ws.emit('close');
  });

  test(name + ': throwing and rejecting subscribers cannot suppress events, receipts or close', async t => {
    const { hub, sessions, open } = await fixture(t, Hub);
    const key = await hub.start(open), received = [];
    hub.attach(key, () => { throw Error('bad listener'); });
    hub.attach(key, async () => { throw Error('rejected'); });
    hub.attach(key, frame => received.push(frame.op));
    sessions[0].emit([{ type: 'session.status', status: 'running' }]);
    assert.equal((await hub.submit(key, { text: 'a', clientMessageId: 'a' })).accepted, true);
    await hub.close(key);
    assert.deepEqual(received, ['events', 'events', 'events', 'closed']);
    assert.equal(sessions[0].status, 'disposed');
  });

  test(name + ': a peer behind a stalled open times out without starting later', { timeout: 10000 }, async t => {
    const held = gate(), entered = gate();
    const { hub, sessions, open } = await fixture(t, Hub, async () => {
      entered.resolve();
      await held.promise;
    });
    const first = hub.start(open);
    await entered.promise;
    try {
      await assert.rejects(hub.start({ ...open, waitForSlot: true }), { code: 'peer-slot-timeout' });
    } finally { held.resolve(); }
    await first;
    await tick();
    assert.equal(sessions.length, 1);
  });

  test(name + ': peer slot timeout and abort leave no late opener, a fresh waiter can still wake', { timeout: 5000 }, async t => {
    const { hub, sessions, open } = await fixture(t, Hub);
    const key = await hub.start(open);
    const wait = { ...open, waitForSlot: true, requesterKey: 'other/key' };
    await assert.rejects(hub.start(wait), { code: 'peer-slot-timeout' });
    const stop = new AbortController();
    const aborted = hub.start({ ...wait, signal: stop.signal });
    await tick();
    stop.abort();
    await assert.rejects(aborted, { name: 'AbortError' });
    const next = hub.start(wait);
    await tick();
    await hub.close(key);
    assert.equal(await next, 'acp:test/1');
    assert.equal(sessions.length, 2);
  });
}

for (const cause of ['request', 'owner']) {
  test('Remote ACP: ' + cause + ' cancellation returns promptly and disposes a late open', { timeout: 5000 }, async t => {
    const held = gate(), entered = gate();
    let backendSignal;
    const { hub, sessions, open } = await fixture(t, Bridge, async host => {
      backendSignal = host.signal; entered.resolve(); await held.promise;
    });
    const ctx = ownerContext(), stop = new AbortController();
    const remote = createAgentRemote(ctx, { getHub: () => hub });
    const pending = remote.call({ op: 'open', backend: open.backendId, target: open.target }, stop.signal);
    await entered.promise;
    (cause === 'request' ? stop : ctx.lifetime).abort();
    try {
      assert.equal((await pending).error.code, 'cancelled');
      assert.equal(backendSignal.aborted, true);
    } finally { held.resolve(); }
    await tick();
    assert.equal(sessions[0].status, 'disposed');
    assert.deepEqual(hub.liveSessions(), []);
  });
}

test('Remote abort before delivery never sends or cancels another turn', async t => {
  const { hub, sessions, open } = await fixture(t, Bridge);
  const key = await hub.start(open);
  const remote = createAgentRemote(ownerContext(), { getHub: () => hub });
  const abort = new AbortController();
  const result = remote.call({ op: 'submit', key, input: { text: 'x', clientMessageId: 'x' } }, abort.signal);
  abort.abort();
  assert.equal((await result).error.code, 'cancelled');
  await tick();
  assert.deepEqual(sessions[0].inputs, []);
  assert.equal(sessions[0].status, 'running');
});

test('Remote ACP: an uncached catalog read receives the owner disconnect', async t => {
  const entered = gate(), ctx = ownerContext();
  let catalogSignal;
  const { hub, open } = await fixture(t, Bridge, undefined, {
    async list({ signal }) {
      catalogSignal = signal;
      entered.resolve();
      return new Promise(resolve => signal.addEventListener('abort', () => resolve([]), { once: true }));
    },
  });
  const remote = createAgentRemote(ctx, { getHub: () => hub });
  const pending = remote.call({ op: 'sessions', backend: open.backendId }, new AbortController().signal);
  await entered.promise;
  ctx.lifetime.abort();
  assert.equal((await pending).error.code, 'cancelled');
  assert.equal(catalogSignal.aborted, true);
});
