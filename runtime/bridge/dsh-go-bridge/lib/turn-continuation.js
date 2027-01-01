// A turn must not end on a preamble. The agent loop ends a turn when a
// step carries no tool call, so a model that only says 「我查一下…」 (or
// gets a tool result back and then says nothing) leaves her to催一句
// before anything happens. This watches each turn's committed events and,
// at the engine's own `agent/turn-stopping` boundary, injects one
// synthetic continuation into the same turn when it is unfinished:
// tool results with no assistant text after them, a failed tool with no
// follow-up, or a short preamble that promised work and did none.
// At most MAX_CONTINUATIONS per turn; the last one tells the model to
// answer or state the blocker plainly. Waiting on approval/a question
// never reaches turn-stopping (the step is still open), a user stop
// aborts the signal, and queued user messages keep their own semantics:
// the loop only reaches turn-stopping with an empty next-step inbox,
// and a queued next-turn message still runs after this turn.

import { randomUUID } from "node:crypto";

// One rescue only: a second synthetic continuation is 空转烧 token —
// if the model still will not answer after being told once, end the turn.
export const MAX_CONTINUATIONS = 1;

// Short promise-to-work openers, Chinese and English. Length-capped so a
// real short answer that merely mentions checking is not second-guessed.
const PREAMBLE = [
  /^(好[的呀]?[，,]?)?\s*(我|让(我|咱)|稍等|等我|马上|正在|先)/,
];
const PREAMBLE_INTENT =
  /(查一下|查查|看看|看一下|核实|确认一下|搜一下|搜索|找一下|问一下|了解一下|处理一下|弄一下|试一下|想一下|让我想|稍等|等我一下|马上就来|正在(查|看|搜|处理)|check|look (it|that) up|search|let me (check|see|look)|one moment|hang on)/i;

export function isPreamble(text) {
  const t = String(text ?? "").trim();
  if (t.length === 0 || t.length > 60) return false;
  if (/[?？]$/.test(t)) return false; // a question back is an answer
  return PREAMBLE_INTENT.test(t) && PREAMBLE.some((re) => re.test(t));
}

function textOf(content) {
  if (!Array.isArray(content)) return "";
  return content
    .filter((b) => b && b.type === "text" && typeof b.text === "string")
    .map((b) => b.text)
    .join("");
}

function toolCallsOf(content) {
  if (!Array.isArray(content)) return 0;
  return content.filter((b) => b && b.type === "tool-call").length;
}

/** Per-session turn tracker; pure over committed session events. */
export class TurnTracker {
  constructor() {
    this.turn = null;
    this.continuations = 0;
    this.lastText = "";
    this.lastTextHadToolCall = false;
    this.resultsSinceText = 0;
    this.failedSinceText = false;
    this.sawAssistant = false;
    this.sawSubstantiveText = false;
  }

  observe(event) {
    const data = event?.data ?? {};
    switch (event?.type) {
      case "turn/start":
        this.turn = data.turn ?? null;
        this.continuations = 0;
        this.lastText = "";
        this.lastTextHadToolCall = false;
        this.resultsSinceText = 0;
        this.failedSinceText = false;
        this.sawAssistant = false;
        this.sawSubstantiveText = false;
        break;
      case "assistant/message": {
        if (data.turn !== undefined && this.turn !== null && data.turn !== this.turn) break;
        const content = data.message?.content;
        const text = textOf(content).trim();
        this.sawAssistant = true;
        if (text.length > 0) {
          // A real answer already given this turn (not a promise-to-work
          // preamble): a later successful tool result with no new text is
          // a finished turn, not an unfinished one.
          if (!isPreamble(text)) this.sawSubstantiveText = true;
          this.lastText = text;
          this.lastTextHadToolCall = toolCallsOf(content) > 0;
          this.resultsSinceText = 0;
          this.failedSinceText = false;
        }
        break;
      }
      case "tool/result":
        if (data.turn !== undefined && this.turn !== null && data.turn !== this.turn) break;
        this.resultsSinceText += 1;
        if (data.isError === true || data.message?.isError === true) this.failedSinceText = true;
        break;
      case "turn/end":
        this.turn = null;
        break;
      default:
        break;
    }
  }

  /** Why this turn is unfinished, or null when it may end. */
  unfinished() {
    if (this.turn === null || !this.sawAssistant) return null;
    if (this.resultsSinceText > 0) {
      // A tool result (failed or not) after a substantive reply is part of
      // a completed answer. Rescue only when the latest text is empty or
      // still a preamble promising work.
      if (this.lastText && !isPreamble(this.lastText)) return null;
      return this.failedSinceText ? "tool-failed" : "tool-result";
    }
    if (!this.lastTextHadToolCall && isPreamble(this.lastText)) return "preamble";
    return null;
  }
}

const INSTRUCTIONS = {
  preamble:
    "你刚才只说了要去查/去做，还没有真的做，也没有给出回答。现在在同一轮里直接完成：需要工具就调用工具，拿到结果后给出正式回答；不要只说开场白就停下。",
  "tool-result":
    "工具结果已经回来了，你还没有接着给出正式回答。现在基于上面的工具结果直接回答，不要停在开场白，也不要等用户再催。",
  "tool-failed":
    "刚才的工具调用失败了，你还没有说明。现在主动明说失败了什么、原因是什么、下一步打算怎么办；能换个办法继续就继续，不要沉默停下。",
};

export function continuationText(reason, attempt) {
  const base = INSTRUCTIONS[reason] ?? INSTRUCTIONS.preamble;
  if (attempt >= MAX_CONTINUATIONS) {
    return `${base} 这是本轮最后一次自动续跑：这次必须给出正式回答，或者明说卡在哪里、缺什么，不要再只说要去查。`;
  }
  return base;
}

export function continuationMessage(reason, attempt) {
  return {
    id: randomUUID(),
    role: "user",
    source: { kind: "turn-continuation", form: "notice", attempt },
    content: [{ type: "text", text: continuationText(reason, attempt) }],
  };
}

/**
 * Mount on the bridge ctx: track committed events per session and inject
 * at turn-stopping. `skips(agent)` excludes companion sessions.
 */
export function mountTurnContinuation(ctx, { skips = () => false } = {}) {
  const trackers = new Map(); // session -> TurnTracker
  const trackerFor = (session) => {
    let tracker = trackers.get(session);
    if (!tracker) {
      tracker = new TurnTracker();
      trackers.set(session, tracker);
    }
    return tracker;
  };
  ctx.on("session/event", (session, event) => {
    if (event?.type === "turn/start" || trackers.has(session)) trackerFor(session).observe(event);
    if (event?.type === "turn/end") trackers.delete(session);
  });
  ctx.on("session/disposed", (session) => trackers.delete(session));
  ctx.on("agent/turn-stopping", ({ agent, turn, signal }) => {
    if (signal?.aborted) return; // she stopped it: never continue
    if (skips(agent)) return;
    // Her queued words outrank a synthetic continuation: let this turn
    // end so her next message runs in its own turn, in order.
    const queued = [...(agent.inbox?.nextStep ?? []), ...(agent.inbox?.nextTurn ?? [])];
    if (queued.some((m) => m?.source?.kind === "user")) return;
    const tracker = trackers.get(agent.session);
    if (!tracker || tracker.turn !== turn) return;
    const reason = tracker.unfinished();
    if (reason === null) return;
    if (tracker.continuations >= MAX_CONTINUATIONS) return;
    tracker.continuations += 1;
    // Reset the unfinished markers: the next step must produce its own
    // text/tool work before this can fire again.
    tracker.resultsSinceText = 0;
    tracker.failedSinceText = false;
    tracker.lastText = "";
    tracker.lastTextHadToolCall = false;
    agent.inject(continuationMessage(reason, tracker.continuations));
  });
  return { trackers };
}
