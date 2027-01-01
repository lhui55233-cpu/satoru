// read_web: AI 读内置浏览器当前页的文字,逐次授权,不免问。
//
// 页面在壳里(内置浏览器 WebView,带她的登录态),桥里没有。工具先把请求
// 放上既有 approval/request 瀑布;她同意后壳提取当前页文字,经
// POST /dsh-go/v1/read-web 按 callId 交回来,再答 allowed-once。拒绝、
// 或别处答了允许却没交文字,工具都明确失败,不编造页面内容。
export const READ_WEB_MAX_CHARS = 200000;

const str = (v, max) => (typeof v === 'string' && v.length <= max ? v : undefined);

/** 待交文字的 read_web 调用:callId → 等待者。壳交文字走 deliver。 */
export function createReadWebStore() {
  const pending = new Map();
  return {
    /** 工具执行前登记;返回等文字的 Promise(壳交了才 resolve)。 */
    wait(callId) {
      let settle;
      const promise = new Promise((resolve) => { settle = resolve; });
      pending.set(callId, settle);
      return promise;
    },
    /** 壳提取完交文字;没有对应等待者(过期/已取消)返回 false。 */
    deliver(body) {
      const callId = str(body?.callId, 256);
      const text = str(body?.text, READ_WEB_MAX_CHARS);
      if (!callId || text === undefined) return false;
      const settle = pending.get(callId);
      if (!settle) return false;
      pending.delete(callId);
      settle({
        url: str(body.url, 4096) ?? '',
        title: str(body.title, 1024) ?? '',
        account: str(body.account, 256) ?? '',
        text,
        truncated: body.truncated === true,
      });
      return true;
    },
    cancel(callId) {
      pending.delete(callId);
    },
  };
}

export function formatReadWeb(page) {
  const head = [
    page.title ? `标题:${page.title}` : '',
    page.url ? `地址:${page.url}` : '',
    page.account ? `浏览器账号:${page.account}` : '',
  ].filter(Boolean).join('\n');
  const body = page.text.trim() === '' ? '(页面上没有可读文字)' : page.text;
  const tail = page.truncated ? '\n(文字太长,只取了前面一部分)' : '';
  return `${head ? `${head}\n\n` : ''}${body}${tail}`;
}

const DESCRIPTION = [
  'Read the text of the page currently open in Satoru\'s built-in browser, with the user\'s sign-in state',
  '(comments, feeds and other signed-in pages web_fetch cannot see). Every call pops an authorization',
  'card and asks the user again — it is never auto-allowed, because the page may be one she is signed',
  'in to. Use it when she asks you to look at the page she is viewing. If no page has been opened in',
  'the built-in browser yet, the call fails and she needs to open one first.',
].join(' ');

const REASON_ZH = '读取内置浏览器当前页的文字（可能是你登录着的页面，每次都要你同意）';
const REASON_EN = 'Read the text of the current page in the built-in browser (it may be a page you are signed in to; asked every time)';

/** 与 dsh_control 同一注册缝:普通会话才有,子代理/伙伴会话不注册。 */
export function mountReadWeb(ctx, { skips = () => false, store = createReadWebStore(), resultTimeoutMs = 15000 } = {}) {
  ctx.on('agent/created', ({ agent }) => {
    if (agent.session.header.origin === 'subagent' || skips(agent)) return;
    agent.ctx.plugin({
      name: 'satoru-read-web',
      inject: ['tools'],
      apply(scope) {
        scope.tools.register({
          name: 'read_web',
          host: 'independent',
          description: DESCRIPTION,
          parameters: { type: 'object', properties: {} },
          output: { schema: { type: 'string' }, render: (_args, value) => [{ type: 'text', text: value }] },
          isConcurrencySafe: () => false,
          async execute(_args, exec) {
            const callId = typeof exec?.callId === 'string' && exec.callId !== '' ? exec.callId : undefined;
            if (!callId) throw new Error('read_web: 缺 callId,没法把页面文字交回来');
            const delivered = store.wait(callId);
            try {
              const decision = await ctx.waterfall('approval/request', {
                agent: exec.agent,
                toolName: 'read_web',
                callId,
                reason: REASON_ZH,
                displayReason: { en: REASON_EN, zh: REASON_ZH },
                signal: exec.signal,
              }, () => Promise.resolve('unavailable'));
              if (decision !== 'allowed-once') {
                throw new Error('用户没有授权,没读当前页');
              }
              // 壳是先交文字再答允许的;别处答的允许没有文字,等一小会就明说失败。
              const page = await Promise.race([
                delivered,
                new Promise((resolve) => setTimeout(() => resolve(undefined), resultTimeoutMs)),
              ]);
              if (!page) throw new Error('已授权但没拿到页面文字(可能不是在 Satoru 里答的,或内置浏览器还没打开页面)');
              return formatReadWeb(page);
            } finally {
              store.cancel(callId);
            }
          },
        });
      },
    });
  });
  return store;
}
