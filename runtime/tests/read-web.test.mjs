// read_web 工具:逐次授权、壳交文字才返回、拒绝/没文字明确失败。
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createReadWebStore, formatReadWeb, mountReadWeb } from '../bridge/dsh-go-bridge/lib/control/read-web.js';

function fakeCtx(decision, onRequest) {
  const handlers = {};
  const seen = [];
  return {
    seen,
    on(name, fn) { handlers[name] = fn; },
    waterfall(name, request, fallback) {
      seen.push({ name, request });
      onRequest?.(request);
      return Promise.resolve(decision ?? fallback());
    },
    fire(agent) { handlers['agent/created']({ agent }); },
  };
}

function fakeAgent() {
  const registered = [];
  return {
    registered,
    session: { header: {} },
    ctx: {
      plugin({ apply }) {
        apply({ tools: { register: (tool) => registered.push(tool) } });
      },
    },
  };
}

test('授权后壳交文字,工具返回标题/地址/正文', async () => {
  const store = createReadWebStore();
  const ctx = fakeCtx('allowed-once', (request) => {
    assert.equal(store.deliver({
      callId: request.callId,
      url: 'https://example.com/post/1',
      title: '帖子',
      account: '小红书',
      text: '评论一\n评论二',
    }), true);
  });
  mountReadWeb(ctx, { store });
  const agent = fakeAgent();
  ctx.fire(agent);
  assert.equal(agent.registered.length, 1);
  const tool = agent.registered[0];
  assert.equal(tool.name, 'read_web');
  const result = await tool.execute({}, { agent, callId: 'c1', signal: new AbortController().signal });
  assert.match(result, /标题:帖子/);
  assert.match(result, /https:\/\/example\.com\/post\/1/);
  assert.match(result, /评论一/);
  assert.equal(ctx.seen[0].name, 'approval/request');
  assert.equal(ctx.seen[0].request.toolName, 'read_web');
  assert.match(ctx.seen[0].request.reason, /每次都要你同意/);
});

test('拒绝不读,过期交文字不收', async () => {
  const store = createReadWebStore();
  const ctx = fakeCtx('rejected');
  mountReadWeb(ctx, { store });
  const agent = fakeAgent();
  ctx.fire(agent);
  await assert.rejects(
    agent.registered[0].execute({}, { agent, callId: 'c2' }),
    /没有授权/,
  );
  assert.equal(store.deliver({ callId: 'c2', text: '迟到的文字' }), false);
  assert.equal(store.deliver({ callId: 'nope', text: 'x' }), false);
  assert.equal(store.deliver({ text: 'x' }), false);
});

test('别处答允许却没交文字,超时明说失败', async () => {
  const store = createReadWebStore();
  const ctx = fakeCtx('allowed-once');
  mountReadWeb(ctx, { store, resultTimeoutMs: 20 });
  const agent = fakeAgent();
  ctx.fire(agent);
  await assert.rejects(
    agent.registered[0].execute({}, { agent, callId: 'c3' }),
    /没拿到页面文字/,
  );
});

test('子代理会话不注册 read_web,空页面说清', () => {
  const ctx = fakeCtx('allowed-once');
  mountReadWeb(ctx, { store: createReadWebStore() });
  const agent = fakeAgent();
  agent.session.header.origin = 'subagent';
  ctx.fire(agent);
  assert.equal(agent.registered.length, 0);
  assert.match(formatReadWeb({ url: '', title: '', account: '', text: '  ', truncated: false }), /没有可读文字/);
  assert.match(formatReadWeb({ url: '', title: '', account: '', text: 'x', truncated: true }), /只取了前面一部分/);
});
