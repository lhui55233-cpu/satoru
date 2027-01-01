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
    dispose: () => handlers.get("session/disposed")(session),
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

test("disposing a running session drops its steer tracking without throwing", () => {
  const h = harness();
  h.emit({ type: "turn/start", data: { turn: 1 } });
  h.dispose();
  h.steer("late");
  assert.deepEqual(h.injected, []);
});
