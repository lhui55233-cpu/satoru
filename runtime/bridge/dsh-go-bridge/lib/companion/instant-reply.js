// A social aside may finish while a long tool is still running. The original
// human steer stays in next-step. Never wake the agent to deliver a late reply.
import { randomUUID } from 'node:crypto';

const casual = /^(?:你?(?:还?在吗|在不在|在干嘛|在做什么)|好?想你了?|抱抱|陪我(?:说说话|聊聊|聊天|聊会儿?)|聊聊天|你好|嗨|早安|晚安|hello|hi|are you there)[呀啊呢嘛啦吗~～！!？?。\s]*$/iu;
const system = '你是正在后台处理任务的助手。只用一两句自然回应这句闲聊，不报告任务进度、不承诺操作、不使用工具。';

export function mountCompanionReplies(ctx) {
  const flights = new Map();
  function stop(session, id) {
    const active = flights.get(session);
    if (active && (id === undefined || id === active.message.id)) {
      flights.delete(session);
      active.controller.abort();
    }
  }
  for (const event of ['agent/inbox/claimed', 'agent/inbox/discarded']) {
    ctx.on(event, ({ agent, message }) => stop(agent.session, message.id));
  }
  ctx.on('dispose', () => { for (const session of flights.keys()) stop(session); });

  async function reply(agent, message, text) {
    const session = agent.session;
    const requestId = message.source.rpcId;
    if (typeof requestId !== 'string' || !requestId || message.content.length !== 1 || message.content[0].type !== 'text' ||
        !casual.test(text.trim()) || flights.has(session) || session.header?.origin === 'subagent') return;
    const selected = agent.model?.current();
    const llm = (agent.loopCtx ?? agent.ctx)?.get?.('llm');
    if (!selected || !llm?.prepareCompanionAuxiliaryCall) return;
    const controller = new AbortController();
    const signal = AbortSignal.any([controller.signal, AbortSignal.timeout(15_000)]);
    const active = { message, controller };
    flights.set(session, active);
    const guard = () => {
      signal.throwIfAborted();
      const current = agent.model.current();
      if (agent.session !== session || agent.dshGoDeleting || current?.provider !== selected.provider ||
          current?.model !== selected.model || !agent.inbox.nextStep.some(m => m.id === message.id)) {
        throw new Error('stale interjection');
      }
    };
    try {
      const call = await llm.prepareCompanionAuxiliaryCall({
        provider: selected.provider, model: selected.model, maxTokens: 128,
        ...(llm.companionAuxiliaryCapability?.(selected.provider)?.rawUsage === 'deepseek-messages-cumulative'
          ? { reasoningEffort: 'off' } : {}),
      }, signal, { guard, observe() {} });
      guard();
      let response = '', finished = false;
      for await (const chunk of call.stream({ system, input: text })) {
        guard();
        if (chunk.type === 'text-delta') response += chunk.text;
        if (chunk.type === 'finish') finished = chunk.reason.kind === 'stop';
      }
      guard();
      if (!finished || !response.trim()) return;
      agent.inject({
        id: randomUUID(), role: 'user', source: { kind: 'satoru-companion-reply', form: 'notice' },
        content: [{ type: 'text', text: JSON.stringify({
          requestId, reply: response.trim(),
          note: '前台已经向用户显示了这句闲聊回复。无需再答这句，继续原任务，其他插话照常处理。',
        }) }],
      });
    } finally {
      if (flights.get(session) === active) flights.delete(session);
    }
  }
  return { stop, reply };
}
