// Exercise the installed fork provider, live AgentLoop and JSONL through the public activation API.
import assert from 'node:assert/strict';
import test from 'node:test';
import { events, fixture, load, message } from './fixtures/input-recovery-runtime.mjs';

async function setup(t) {
  const f = await fixture(t);
  f.ctx.provide('workingDirectory', { ensure: async () => f.root, set: async () => {} });
  await f.ctx.plugin((await load('dsh-subagent')).default).await();
  await f.ctx.plugin(await load('dsh-subagent-fork-in-process'), { providerName: 'fork' }).await();
  const { agent: parent } = await f.create();
  async function fork() {
    const run = await f.ctx.subagents.startActivation({
      parent, provider: 'fork', name: 'reader', label: 'Read context', delivery: 'caller',
      signal: new AbortController().signal, prompt: [{ type: 'text', text: 'Child request' }],
    });
    try {
      const result = await run.result;
      assert.equal(result.stopReason, 'completed');
    } finally { await run.dispose(); }
    return f.storedEvents(run.childId);
  }
  return { ...f, parent, fork };
}

test('a fork inherits a finished tool step and leaves the active batch and queue with its parent',
  { timeout: 10000 }, async t => {
    const { ctx, parent, fork, adapter } = await setup(t);
    const { defineTool } = await load('dsh-tools');
    let child;
    ctx.tools.register(defineTool({
      name: 'probe', description: 'Read a value, then delegate', parameters: {},
      output: { schema: { type: 'string' }, render: (_, value) => [{ type: 'text', text: value }] },
      async execute(_, { callId }) {
        if (callId === 'lookup') {
          parent.followup(message('queued'));
          return 'first step result';
        }
        child = await fork();
        return 'delegated';
      },
    }));
    const complete = adapter.stream.bind(adapter);
    const calls = ['lookup', 'delegate'];
    adapter.stream = async function* (options) {
      const id = calls.shift();
      if (!id) return yield* complete(options);
      this.requests.push(options);
      yield { type: 'block-start', index: 0, blockType: 'tool-call' };
      yield { type: 'tool-call-delta', index: 0, id, name: 'probe', argumentsDelta: '{}' };
      yield { type: 'block-end', index: 0, block: { type: 'tool-call', id, name: 'probe', arguments: '{}' } };
      yield { type: 'finish', reason: { kind: 'tool-calls' } };
    };
    parent.followup(message('parent-task'));
    await parent.whenIdle();
    const source = events(parent);
    const cut = source.find(event => event.type === 'step/start' && event.data.step === 2).seq;
    assert.ok(child, 'the delegation completed');
    assert.deepEqual(child.slice(0, cut), source.slice(0, cut));
    assert.equal(child[cut].type, 'session/end-seed');
    assert.equal(child[cut + 1].data.reason.kind, 'forked');
    const sent = JSON.stringify(adapter.requests[2].messages);
    assert.match(sent, /first step result/);
    assert.match(sent, /Child request/);
    assert.doesNotMatch(sent, /"id":"delegate"|queued/);
    assert.equal(source.filter(event => event.type === 'user/message' && event.data.source.rpcId === 'request-queued').length, 1);
  });

test('a fork outside a step captures the latest events before asynchronous setup', async t => {
  const { parent, fork } = await setup(t);
  parent.session.append('turn/start', { turn: 1 });
  const pending = fork();
  parent.session.append('turn/end', { turn: 1, reason: { kind: 'blocked' } });
  const child = await pending;
  assert.equal(child[0].type, 'turn/start');
  assert.equal(child[1].type, 'session/end-seed');
  assert.equal(child[2].data.reason.kind, 'forked');
});

test('an empty parent starts a fresh child', async t => {
  const { fork } = await setup(t);
  const child = await fork();
  assert.equal(child.some(event => event.type === 'session/end-seed' && event.data.inherited), false);
});
