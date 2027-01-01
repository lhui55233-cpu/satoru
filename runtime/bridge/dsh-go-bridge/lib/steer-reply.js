// 干活时插话:steer 本身不取消回合,消息进 next-step 队列,下一步才被
// 模型读到。没有这条提醒时模型常把插话当新任务、丢下原活(她体感
// 「会打断」)。这里在真人插话进 next-step 时,紧跟注入一条合成提醒:
// 先回她一句,再继续原任务;她明确改方向/叫停时以她为准。
// 合成消息 source.kind=steer-reply,壳侧按 engine note 隐藏,不上屏。
// 闲聊可先由无工具的短回复接住；失败仍由主回合回复。

import { mountCompanionReplies } from "./companion/instant-reply.js";
import { randomUUID } from "node:crypto";

export const STEER_REPLY_TEXT =
  "用户在你干活时连着插了话(就是紧挨着这条提醒的上一条用户消息)。" +
  "第一句必须先直接回她这句——答她的问题、或告诉她你听到了——" +
  "在调用任何工具或继续原活之前先回,不要先干活再回。" +
  "回完在同一轮里接着把原来的任务做完,不要因为插话丢下原活,也不要只回话就停。" +
  "只有她明确说改方向、换任务或停下时,才以她的新话为准调整或停下。";

export function steerReplyMessage() {
  return {
    id: randomUUID(),
    role: "user",
    source: { kind: "steer-reply", form: "notice" },
    content: [{ type: "text", text: STEER_REPLY_TEXT }],
  };
}

/**
 * Mount on the bridge ctx. A human message landing in next-step while a
 * turn is open is an interjection; each one gets the
 * reply-then-continue reminder injected right behind it.
 * `skips(agent)` excludes companion sessions.
 */
export function mountSteerReply(ctx, { skips = () => false } = {}) {
  const companion = mountCompanionReplies(ctx);
  const openTurns = new Map(); // session -> turn
  ctx.on("session/event", (session, event) => {
    if (event?.type === "turn/start") openTurns.set(session, event.data?.turn ?? null);
    if (event?.type === "turn/end") {
      companion.stop(session);
      openTurns.delete(session);
    }
  });
  ctx.on("session/disposed", (session) => {
    companion.stop(session);
    openTurns.delete(session);
  });
  ctx.on("agent/inbox/inserted", ({ agent, message }) => {
    if (!agent || message?.source?.kind !== "user") return;
    // 陪聊结论注记([satoru-companion]):前台已回过她,主模型只读上下文,
    // 不再提醒它回一遍。
    const text = (message.content ?? []).filter((c) => c?.type === "text").map((c) => c.text ?? "").join("");
    if (text.startsWith("[satoru-companion]")) return;
    if (skips(agent)) return;
    const session = agent.session;
    if (!openTurns.has(session)) return; // 回合还没开:是开场消息,不是插话
    // 只认进 next-step 的(steer);排队等下一轮的 followup 不提醒。
    const nextStep = agent.inbox?.nextStep;
    if (!Array.isArray(nextStep) || !nextStep.some((m) => m.id === message.id)) return;
    // 连发每条插话都先回:每条都注入提醒,不再一轮只提醒一次。
    agent.inject(steerReplyMessage());
    // A provider failure must not consume the steer or interrupt the main turn.
    void companion.reply(agent, message, text).catch(() => {});
  });
  return { openTurns };
}
