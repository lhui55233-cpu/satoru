// Exercise admission and stopping together on the native controller. Only
// model output is gated, so all three messages arrive in the same open turn.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { fixture, events, userRequests } from './fixtures/input-receipts-runtime.mjs';
import { mountSteerReply } from '../bridge/dsh-go-bridge/lib/steer-reply.js';
import { mountTurnContinuation } from '../bridge/dsh-go-bridge/lib/turn-continuation.js';

for (const mode of ['steer', 'followup']) {
  test(`three ${mode} inputs during a reply are consumed in order and stop at idle`, { timeout: 30000 }, async t => {
    const engine = await fixture(t);
    const { agent, adapter, ctx, submit } = await engine.open();
    mountSteerReply(ctx);
    mountTurnContinuation(ctx);
    const entered = Promise.withResolvers(), release = Promise.withResolvers();
    const stream = adapter.stream.bind(adapter);
    adapter.stream = async function* (options) {
      entered.resolve();
      await release.promise;
      yield* stream(options);
    };
    const ids = ['one', 'two', 'three'];
    try {
      await submit('opening');
      await entered.promise;
      const receipts = await Promise.all(ids.map(id => submit(id, { mode })));
      assert.ok(receipts.every(r => r.accepted));
      const pending = messages => messages.map(m => m.source.rpcId).filter(Boolean);
      assert.deepEqual(pending(agent.inbox.nextStep), mode === 'steer' ? ids : []);
      assert.deepEqual(pending(agent.inbox.nextTurn), mode === 'followup' ? ids : []);
    } finally {
      release.resolve();
    }
    await agent.whenIdle();
    const all = events(agent);
    assert.deepEqual(userRequests(agent).map(m => m.requestId).filter(Boolean), ['opening', ...ids]);
    const expectedTurns = mode === 'steer' ? 1 : 1 + ids.length;
    assert.equal(all.filter(e => e.type === 'turn/start').length, expectedTurns);
    assert.equal(all.filter(e => e.type === 'turn/end').length, expectedTurns);
    assert.ok(!all.some(e => e.type === 'user/message' && e.data.source.kind === 'turn-continuation'));
    assert.equal(adapter.requests.length, mode === 'steer' ? 2 : 1 + ids.length);
    assert.equal(agent.inbox.nextTurn.length + agent.inbox.nextStep.length, 0);
  });
}
