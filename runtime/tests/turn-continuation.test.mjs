// node --test runtime/tests/turn-continuation.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { TurnTracker, isPreamble, mountTurnContinuation, MAX_CONTINUATIONS } from "../bridge/dsh-go-bridge/lib/turn-continuation.js";

const ev = (type, data) => ({ type, data });
const assistant = (turn, text, toolCall = false) =>
  ev("assistant/message", { turn, step: 1, message: { content: [
    ...(text ? [{ type: "text", text }] : []),
    ...(toolCall ? [{ type: "tool-call", id: "c1", name: "web_search" }] : []),
  ] } });

function harness() {
  const handlers = new Map();
  const ctx = { on: (name, fn) => handlers.set(name, fn) };
  mountTurnContinuation(ctx);
  const session = { id: "s1" };
  const injected = [];
  const agent = { session, inject: (m) => injected.push(m) };
  return {
    injected,
    emit: (event) => handlers.get("session/event")(session, event),
    stopping: (signal = { aborted: false }) => handlers.get("agent/turn-stopping")({ agent, turn: 1, signal }),
  };
}

test("preamble detection", () => {
  assert.equal(isPreamble("我查一下 GPTfree 当前公开的额度说明。"), true);
  assert.equal(isPreamble("稍等，我看看。"), true);
  assert.equal(isPreamble("额度是每天 100 次。"), false);
  assert.equal(isPreamble("你想查哪一部分？"), false);
  assert.equal(isPreamble("我查过了，结论是额度每天重置，细节如下：" + "x".repeat(60)), false);
});

test("preamble-only turn continues in the same turn", () => {
  const h = harness();
  h.emit(ev("turn/start", { turn: 1 }));
  h.emit(assistant(1, "我查一下 GPTfree 当前公开的额度说明。"));
  h.stopping();
  assert.equal(h.injected.length, 1);
  assert.equal(h.injected[0].source.kind, "turn-continuation");
  assert.match(h.injected[0].content[0].text, /正式回答/);
});

test("tool result with no answer after continues; answered turn does not", () => {
  const h = harness();
  h.emit(ev("turn/start", { turn: 1 }));
  h.emit(assistant(1, "我查一下。", true));
  h.emit(ev("tool/result", { turn: 1, message: { content: [{ type: "text", text: "quota" }] } }));
  h.stopping();
  assert.equal(h.injected.length, 1);
  assert.match(h.injected[0].content[0].text, /工具结果已经回来/);
  // Model then answers: next stopping does nothing.
  h.emit(assistant(1, "查到了：每天 100 次。"));
  h.stopping();
  assert.equal(h.injected.length, 1);
});

test("failed tool with no follow-up says so", () => {
  const h = harness();
  h.emit(ev("turn/start", { turn: 1 }));
  h.emit(assistant(1, "", true));
  h.emit(ev("tool/result", { turn: 1, isError: true, message: { isError: true, content: [] } }));
  h.stopping();
  assert.equal(h.injected.length, 1);
  assert.match(h.injected[0].content[0].text, /失败了什么/);
});

test("substantive answer then failed tool: turn is done, no continuation", () => {
  const h = harness();
  h.emit(ev("turn/start", { turn: 1 }));
  h.emit(assistant(1, "已经查完：结论是每天 100 次，依据在上面。", true));
  h.emit(ev("tool/result", { turn: 1, isError: true, message: { isError: true, content: [] } }));
  h.stopping();
  assert.equal(h.injected.length, 0);
});

test("cap: at most MAX_CONTINUATIONS, last one demands answer or blocker", () => {
  const h = harness();
  h.emit(ev("turn/start", { turn: 1 }));
  for (let i = 0; i < MAX_CONTINUATIONS + 2; i++) {
    h.emit(assistant(1, "我查一下。"));
    h.stopping();
  }
  assert.equal(h.injected.length, MAX_CONTINUATIONS);
  assert.match(h.injected.at(-1).content[0].text, /最后一次自动续跑/);
  assert.match(h.injected.at(-1).content[0].text, /卡在哪里/);
});

test("user stop never continues; normal answer never continues", () => {
  const h = harness();
  h.emit(ev("turn/start", { turn: 1 }));
  h.emit(assistant(1, "我查一下。"));
  h.stopping({ aborted: true });
  assert.equal(h.injected.length, 0);
  const h2 = harness();
  h2.emit(ev("turn/start", { turn: 1 }));
  h2.emit(assistant(1, "好的，额度每天重置。"));
  h2.stopping();
  assert.equal(h2.injected.length, 0);
});

test("tracker resets per turn", () => {
  const t = new TurnTracker();
  t.observe(ev("turn/start", { turn: 1 }));
  t.observe(assistant(1, "我查一下。"));
  assert.equal(t.unfinished(), "preamble");
  t.observe(ev("turn/end", { turn: 1, reason: { kind: "completed" } }));
  t.observe(ev("turn/start", { turn: 2 }));
  assert.equal(t.unfinished(), null);
  assert.equal(t.continuations, 0);
});

test("substantive answer then successful tool result: turn is done, no continuation", () => {
  const h = harness();
  h.emit(ev("turn/start", { turn: 1 }));
  h.emit(assistant(1, "结论已经写好了：额度每天重置，细节都在上面这段里。", true));
  h.emit(ev("tool/result", { turn: 1, message: { content: [{ type: "text", text: "ok" }] } }));
  h.stopping();
  assert.equal(h.injected.length, 0);
});

test("her queued message outranks synthetic continuation", () => {
  const handlers = new Map();
  mountTurnContinuation({ on: (n, fn) => handlers.set(n, fn) });
  const session = { id: "s1" };
  const injected = [];
  const agent = { session, inject: (m) => injected.push(m),
    inbox: { nextStep: [], nextTurn: [{ id: "u1", source: { kind: "user" } }] } };
  handlers.get("session/event")(session, ev("turn/start", { turn: 1 }));
  handlers.get("session/event")(session, assistant(1, "我查一下。"));
  handlers.get("agent/turn-stopping")({ agent, turn: 1, signal: { aborted: false } });
  assert.equal(injected.length, 0);
});

test("at most one continuation per turn", () => {
  assert.equal(MAX_CONTINUATIONS, 1);
});
