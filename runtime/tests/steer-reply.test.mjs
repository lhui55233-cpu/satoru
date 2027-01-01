// node --test runtime/tests/steer-reply.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { mountSteerReply, STEER_REPLY_TEXT } from "../bridge/dsh-go-bridge/lib/steer-reply.js";

function harness({ skips } = {}) {
  const handlers = new Map();
  const ctx = { on: (name, fn) => handlers.set(name, fn) };
  mountSteerReply(ctx, skips ? { skips } : {});
  const session = { id: "s1" };
  const injected = [];
  const agent = {
    session,
    inbox: { nextStep: [] },
    inject: (m) => {
      injected.push(m);
      agent.inbox.nextStep.push(m);
      // 引擎注入也会触发 inserted:合成消息不能再触发提醒(防递归)。
      handlers.get("agent/inbox/inserted")({ agent, message: m });
    },
  };
  const userMsg = (id, text = "在吗") => ({ id, role: "user", source: { kind: "user" }, content: [{ type: "text", text }] });
  return {
    injected,
    agent,
    emit: (event) => handlers.get("session/event")(session, event),
    steer: (id, text) => {
      const message = userMsg(id, text);
      agent.inbox.nextStep.push(message);
      handlers.get("agent/inbox/inserted")({ agent, message });
    },
    queue: (id) => handlers.get("agent/inbox/inserted")({ agent, message: userMsg(id) }),
  };
}

test("mid-turn steer gets reply-first reminder, every steer", () => {
  const h = harness();
  h.emit({ type: "turn/start", data: { turn: 1 } });
  h.steer("m1");
  assert.equal(h.injected.length, 1);
  assert.equal(h.injected[0].source.kind, "steer-reply");
  assert.equal(h.injected[0].content[0].text, STEER_REPLY_TEXT);
  assert.match(STEER_REPLY_TEXT, /第一句必须先直接回她/);
  assert.match(STEER_REPLY_TEXT, /调用任何工具或继续原活之前先回/);
  assert.match(STEER_REPLY_TEXT, /接着把原来的任务做完/);
  h.steer("m2");
  assert.equal(h.injected.length, 2, "连发第二条插话也先回");
});

test("opening message and queued followup get no reminder", () => {
  const h = harness();
  h.steer("m0"); // 回合未开
  assert.equal(h.injected.length, 0);
  h.emit({ type: "turn/start", data: { turn: 1 } });
  h.queue("m1"); // 不在 next-step:是排队下一轮
  assert.equal(h.injected.length, 0);
});

test("next turn can be reminded again; companion sessions skipped", () => {
  const h = harness();
  h.emit({ type: "turn/start", data: { turn: 1 } });
  h.steer("m1");
  h.emit({ type: "turn/end", data: { turn: 1 } });
  h.emit({ type: "turn/start", data: { turn: 2 } });
  h.steer("m2");
  assert.equal(h.injected.length, 2);

  const c = harness({ skips: () => true });
  c.emit({ type: "turn/start", data: { turn: 1 } });
  c.steer("m1");
  assert.equal(c.injected.length, 0);
});

test("companion inject note gets no reminder", () => {
  const h = harness();
  h.emit({ type: "turn/start", data: { turn: 1 } });
  h.steer("m1", "[satoru-companion]\n前台已回过她");
  assert.equal(h.injected.length, 0);
  h.steer("m2", "在吗");
  assert.equal(h.injected.length, 1);
});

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
