import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mountSteerReply } from '../bridge/dsh-go-bridge/lib/steer-reply.js';

function liveAside() {
  const handlers = new Map(), injected = [];
  const { openTurns } = mountSteerReply({ on: (name, fn) => handlers.set(name, fn) });
  const session = { id: 'main' };
  const gate = Promise.withResolvers();
  const calls = [];
  const llm = {
    async prepareCompanionAuxiliaryCall(config, signal, { guard }) {
      guard();
      return { async *stream({ input }) {
        calls.push({ input, signal, config });
        await gate.promise;
        yield { type: 'text-delta', text: '在呢' };
        yield { type: 'finish', reason: { kind: 'stop' } };
      } };
    },
  };
  const agent = {
    session, inbox: { nextStep: [] }, model: { current: () => ({ provider: 'provider', model: 'selected' }) },
    ctx: { get: key => key === 'llm' ? llm : null },
    inject: m => { injected.push(m); agent.inbox.nextStep.push(m); },
  };
  handlers.get('session/event')(session, { type: 'turn/start', data: { turn: 1 } });
  function steer(text) {
    const message = { id: 'msg', source: { kind: 'user', rpcId: 'r1' }, content: [{ type: 'text', text }] };
    agent.inbox.nextStep.push(message);
    handlers.get('agent/inbox/inserted')({ agent, message });
    return message;
  }
  return { handlers, injected, calls, gate, steer, agent, session, openTurns };
}
const tick = () => new Promise(resolve => setImmediate(resolve));

test('social aside replies immediately without replacing the steer, waking or changing the turn', async () => {
  const h = liveAside();
  const original = h.steer('在吗？');
  await tick();
  assert.equal(h.calls.length, 1);
  assert.equal(h.calls[0].config.model, 'selected');
  h.gate.resolve();
  await tick();
  assert.equal(h.agent.inbox.nextStep[0], original);
  assert.equal(h.openTurns.get(h.session), 1);
  assert.equal(h.injected.length, 2);
  const reply = h.injected[1];
  assert.equal(reply.source.kind, 'satoru-companion-reply');
  assert.equal(JSON.parse(reply.content[0].text).requestId, 'r1');
  assert.equal(JSON.parse(reply.content[0].text).reply, '在呢');
});

for (const event of ['session/disposed', 'turn/end', 'agent/inbox/discarded', 'agent/inbox/claimed']) {
  test(event + ' cancels the auxiliary call and drops late replies', async () => {
    const h = liveAside();
    const message = h.steer('在吗');
    await tick();
    if (event === 'turn/end') h.handlers.get('session/event')(h.session, { type: event });
    else if (event === 'session/disposed') h.handlers.get(event)(h.session);
    else h.handlers.get(event)({ agent: h.agent, message });
    assert.ok(h.calls[0].signal.aborted);
    h.gate.resolve();
    await tick();
    assert.equal(h.injected.length, 1);
  });
}

test('work instructions never start auxiliary requests and a failed aside leaves the reminder', async () => {
  const h = liveAside();
  h.steer('改成红色');
  await tick();
  assert.equal(h.calls.length, 0);
  h.steer('抱抱');
  await tick();
  h.gate.reject(new Error('provider failed'));
  await tick();
  assert.equal(h.injected.length, 2);
  assert.ok(h.injected.every(m => m.source.kind === 'steer-reply'));
});

test('a model switch or bridge disposal cannot publish an obsolete companion reply', async () => {
  for (const dispose of [true, false]) {
    const h = liveAside();
    h.steer('你还在吗？');
    await tick();
    assert.equal(h.calls.length, 1);
    if (dispose) h.handlers.get('dispose')();
    else h.agent.model.current = () => ({ provider: 'provider', model: 'replacement' });
    h.gate.resolve();
    await tick();
    assert.equal(h.injected.length, 1);
  }
});
