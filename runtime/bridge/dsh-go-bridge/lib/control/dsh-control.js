import { secretName, secretValue } from '../agents/acp-policy.js';
// dsh_control: the AI asks, the person authorizes, the Satoru shell executes.
//
// The tool itself changes nothing. It validates the request, then puts it on
// the existing `approval/request` waterfall; the shell shows the authorization
// card (what changes, to what), executes the operation itself only after the
// person agrees, and only then answers `allowed-once`. A rejection (or an
// execution failure, which the shell answers as a rejection) fails the call.
// If some other answerer allows the request, nothing here executes: the result
// text says so, and the shell's own receipt in the conversation is the proof.
export const DSH_CONTROL_ACTIONS = [
  'switch_model',
  'set_plugin_enabled',
  'set_engine_setting',
  'set_plugin_config',
  'set_shell_setting',
  'restart_engine',
  'stop_engine',
  'fill_api_key',
  'create_session',
  'delete_session',
  'rename_session',
  'switch_session',
  // 装/升级插件:AI 自己找,授权卡弹给她、她同意才装,逐次确认。
  'install_plugin',
  // 同任务多步:一张卡同意一次;危险/装插件/开旁聊/切对话不进批量。
  'task',
  // AI 操作内置浏览器(后台模式):壳里一个带她登录态的 WebView,聊天页有
  // 状态标记写清正在操作哪个站,可点开看、可随时叫停。只读动作壳免卡执行,
  // 打开/点击/填写依照权限和会话放行;选择器点击、提交类点击与
  // 敏感字段填写永远逐次;密码框拒绝代填。结果经 /v1/browser-result 交回。
  'browser_open',
  'browser_read',
  'browser_click',
  'browser_fill',
  'browser_list_environments',
  'browser_close',
];

export const BROWSER_ACTIONS = DSH_CONTROL_ACTIONS.filter((a) => a.startsWith('browser_'));
// 只读:读的是 AI 自己经授权打开的后台页(不是她手动开的页),列的是环境名。
export const BROWSER_READONLY = ['browser_read', 'browser_list_environments', 'browser_close'];

const str = (v, max = 512) => (typeof v === 'string' && v.trim() !== '' && v.length <= max ? v.trim() : undefined);
const fmt = (v) => {
  if (v === undefined) return '（未填）';
  const text = typeof v === 'string' ? v : JSON.stringify(v);
  return text.length > 120 ? `${text.slice(0, 120)}…` : text;
};


// 壳设置白名单:字段 → [给人看的名字, 值类型]。密钥、自动批准命令永远不在名单里;
// 壳执行器有一份同样的名单复核,桥先拦、授权卡说明才写得准。
const SHELL_SETTINGS = {
  autoStartLocal: ['打开应用时自动启动引擎', 'bool'],
  foldCompletedTurns: ['已完成的回合折叠成一行', 'bool'],
  visualReplies: ['允许 AI 用图文卡片回复', 'bool'],
  hardwareEnterSends: ['硬件键盘回车发送', 'bool'],
  webPhoneLayout: ['网页版适配手机', 'bool'],
  phoneStorage: ['把手机存储挂进 Linux 环境', 'bool'],
  automaticDiagnostics: ['自动发送故障诊断', 'bool'],
  hiveAcross: ['设备间 Agent 互通', 'bool'],
  themeMode: ['主题', 'theme'],
  chatTextScale: ['聊天字号倍数', 'scale'],
};

function shellChange(change) {
  const field = str(change?.field, 64);
  const spec = field ? SHELL_SETTINGS[field] : undefined;
  if (!spec) throw new Error(`set_shell_setting 不许改 ${field ?? '(空)'};可改:${Object.keys(SHELL_SETTINGS).join(', ')}`);
  const [label, kind] = spec;
  const value = change.value;
  if (kind === 'bool' && typeof value !== 'boolean') throw new Error(`${field} 需要 true/false`);
  if (kind === 'theme' && !['system', 'light', 'dark'].includes(value)) throw new Error('themeMode 需要 system/light/dark');
  if (kind === 'scale' && (typeof value !== 'number' || value < 0.5 || value > 2)) throw new Error('chatTextScale 需要 0.5–2 的数字');
  return { field, value, text: `把「${label}」改成 ${fmt(value)}` };
}

function engineChange(change, action) {
  const namespace = str(change?.namespace, 256);
  const path = Array.isArray(change?.path) ? change.path.map((seg) => str(seg, 128)) : undefined;
  if (!namespace || !path?.length || path.some((seg) => seg === undefined) || !('value' in (change ?? {}))) {
    throw new Error(`dsh_control ${action} 需要 namespace、path(字符串数组)和 value;密钥类字段不许走这里`);
  }
  if (path.some(segment => secretName.test(segment)) || secretValue.test(JSON.stringify(change.value))
      || /"(?:api[-_]?key|secret|token|password|credential|private[-_]?key)"\s*:/i.test(JSON.stringify(change.value))) {
    throw new Error('密钥字段不能通过普通配置填写，请单独请求 fill_api_key');
  }
  const what = action === 'set_engine_setting' ? '引擎参数' : '插件配置';
  return { namespace, path, value: change.value, text: `把${what} ${namespace} 的 ${path.join('.')} 改成 ${fmt(change.value)}` };
}

// 同一个任务的全部改动放一次调用的 changes 里:一张授权卡写清全部,同意一次全执行。
function settingChanges(args, action) {
  const raw = Array.isArray(args?.changes) ? args.changes : [args];
  if (raw.length === 0 || raw.length > 20) throw new Error(`dsh_control ${action} 的 changes 需要 1–20 处改动`);
  return raw.map((change) => (action === 'set_shell_setting' ? shellChange(change) : engineChange(change, action)));
}

// 提交/不可逆类点击:授权卡逐次问,同会话放行不覆盖。壳侧有一份同样的判定。
const SUBMIT_CLICK = /(提交|发送|发布|发表|确认支付|立即支付|付款|购买|下单|删除|注销|退出登录|保存|submit|send|publish|post|pay|buy|checkout|delete|confirm)/i;
// 敏感字段:填写逐次问,卡上不回显值。密码框壳侧直接拒绝代填。
const SENSITIVE_FIELD = /(密码|口令|验证码|校验码|身份证|银行卡|卡号|密钥|秘钥|私钥|令牌|api[-_ ]?key|private[-_ ]?key|access[-_ ]?key|credential|authorization|auth\b|cookie|one-time-code|password|passwd|otp|cvv|secret|token)/i;
const SENSITIVE_VALUE = /\b(?:(?:sk|msk)-|ghp_|github_pat_|AIza|glpat-|npm_|hf_|AKIA|ASIA|xoxb-|sk_live_)[A-Za-z0-9_-]{8,}|\bbearer\s+\S+|(?:api[-_ ]?key|password|token|secret)\s*[:=]/i;

export function browserDanger(action, args) {
  if (action === 'browser_click') {
    const text = str(args?.text, 256);
    return !!args?.selector || (text !== undefined && SUBMIT_CLICK.test(text));
  }
  if (action === 'browser_fill') {
    const field = str(args?.field, 256);
    return (field !== undefined && (SENSITIVE_FIELD.test(field) || secretName.test(field))) ||
      (typeof args?.value === 'string' && (secretValue.test(args.value) || SENSITIVE_VALUE.test(args.value)));
  }
  return false;
}

function browserUrl(raw) {
  const text = str(raw, 4096);
  if (!text) throw new Error('dsh_control browser_open 需要 url');
  let url;
  try {
    url = new URL(text.includes('://') ? text : `https://${text}`);
  } catch {
    throw new Error(`browser_open 的地址读不懂:${fmt(text)}`);
  }
  if (url.protocol !== 'http:' && url.protocol !== 'https:') {
    throw new Error('browser_open 只打开 http/https 地址');
  }
  if (url.username || url.password) throw new Error('browser_open 的地址不许带账号密码');
  return url;
}

function browserParams(action, args) {
  const p = {};
  let summary;
  const bg = '（后台操作，不切走聊天页；聊天页有状态标记，可点开看、可随时叫停）';
  switch (action) {
    case 'browser_open': {
      const url = browserUrl(args.url);
      p.url = url.toString();
      p.environment = str(args.environment, 128);
      summary = `在内置浏览器后台打开 ${url.host}${p.environment ? `（环境「${p.environment}」，用那个环境的登录态）` : '（当前环境，用你的登录态）'}${bg}。同意后这一次浏览器会话里的打开/点击/填写不再逐个弹卡，选择器点击、提交类点击和敏感字段仍逐次问`;
      break;
    }
    case 'browser_read':
      summary = '读取 AI 后台打开的浏览器页的标题、地址和正文（只读这页，不读你手动打开的页，不读 cookie/密码）';
      break;
    case 'browser_click': {
      p.text = str(args.text, 256);
      p.selector = str(args.selector, 512);
      if ((p.text === undefined) === (p.selector === undefined)) {
        throw new Error('dsh_control browser_click 需要 text（按钮/链接文字）或 selector，二选一');
      }
      summary = `在内置浏览器后台页点「${p.text ?? p.selector}」${browserDanger(action, args) ? '（选择器或提交类操作，每次都要你同意）' : ''}${bg}`;
      break;
    }
    case 'browser_fill': {
      p.field = str(args.field, 256);
      if (!p.field || typeof args.value !== 'string' || args.value.length > 2000) {
        throw new Error('dsh_control browser_fill 需要 field（输入框的标签/占位文字）和 value（2000 字内）；密码框不许代填');
      }
      p.value = args.value;
      const shown = browserDanger(action, args) ? `•••（${args.value.length} 字，不回显）` : fmt(args.value);
      summary = `在内置浏览器后台页把「${p.field}」填成 ${shown}${browserDanger(action, args) ? '（敏感字段，每次都要你同意）' : ''}${bg}`;
      break;
    }
    case 'browser_list_environments':
      summary = '列出内置浏览器的环境名（只看名字，不读登录信息）';
      break;
    case 'browser_close':
      summary = '关掉 AI 后台打开的浏览器页';
      break;
  }
  return { params: p, summary };
}

/** Validates raw tool args; returns { action, params, summary } or throws with a model-readable reason. */
export function parseDshControl(args) {
  const action = str(args?.action, 64);
  if (!DSH_CONTROL_ACTIONS.includes(action)) {
    throw new Error(`dsh_control: action 必须是 ${DSH_CONTROL_ACTIONS.join(' / ')} 之一`);
  }
  const p = {};
  let summary;
  switch (action) {
    case 'switch_model': {
      p.provider = str(args.provider, 128);
      p.model = str(args.model, 256);
      p.reasoningEffort = str(args.reasoningEffort, 64);
      if (!p.provider || !p.model) throw new Error('dsh_control switch_model 需要 provider 和 model');
      summary = `把本对话的模型切到 ${p.provider} / ${p.model}${p.reasoningEffort ? `（思考深度 ${p.reasoningEffort}）` : ''}，下一条回复起生效`;
      break;
    }
    case 'set_plugin_enabled': {
      p.plugin = str(args.plugin, 256);
      if (!p.plugin || typeof args.enabled !== 'boolean') {
        throw new Error('dsh_control set_plugin_enabled 需要 plugin（插件包名）和 enabled（true/false）');
      }
      p.enabled = args.enabled;
      summary = `${p.enabled ? '打开' : '关闭'}插件 ${p.plugin}`;
      break;
    }
    case 'set_engine_setting':
    case 'set_plugin_config':
    case 'set_shell_setting': {
      const changes = settingChanges(args, action);
      p.changes = changes.map(({ text, ...change }) => change);
      summary = changes.length === 1
        ? changes[0].text
        : `一次改 ${changes.length} 处:${changes.map((c) => c.text).join(';')}`;
      break;
    }
    case 'restart_engine':
      summary = '重启本机引擎（正在跑的回合会被打断，会话和排队消息靠快照恢复）';
      break;
    case 'fill_api_key':
      p.provider = str(args.provider, 128);
      if (!p.provider || Object.keys(args).some(key => !['provider', 'action'].includes(key)) || secretValue.test(p.provider)) {
        throw new Error('fill_api_key 只能指定本机已有的 provider，不接收密钥内容');
      }
      summary = `用本机凭据库为 ${p.provider} 补填缺失的密钥，每次都需要你同意`;
      break;
    case 'stop_engine':
      summary = '关闭本机引擎（关掉后对话停摆，要手动或下次打开 App 才拉起）';
      break;
    case 'create_session': {
      // 真旁聊:带标题/任务新建独立会话派活,结论回带主对话。单次只开一个,
      // 不进 changes/steps 批量;她已定默认允许,壳不弹卡直接开并留回执。
      if (args.changes !== undefined || args.steps !== undefined) {
        throw new Error('dsh_control create_session 一次只开一个旁聊,不进批量;逐个调用');
      }
      const opt = (key, max) => {
        if (args[key] === undefined) return undefined;
        const value = str(args[key], max);
        if (value === undefined) throw new Error(`dsh_control create_session 的 ${key} 需要 ${max} 字内的非空字符串`);
        return value;
      };
      p.title = opt('title', 120);
      p.task = opt('task', 8000);
      p.mode = opt('mode', 16);
      if (p.mode !== undefined && p.mode !== 'background' && p.mode !== 'goto') {
        throw new Error('dsh_control create_session 的 mode 只能是 background 或 goto');
      }
      p.agentPreset = opt('agentPreset', 128);
      p.provider = opt('provider', 128);
      p.model = opt('model', 256);
      p.reasoningEffort = opt('reasoningEffort', 64);
      if ((p.provider === undefined) !== (p.model === undefined)) {
        throw new Error('dsh_control create_session 的 provider 和 model 要一起给');
      }
      if (p.reasoningEffort !== undefined && p.provider === undefined) {
        throw new Error('dsh_control create_session 的 reasoningEffort 要跟 provider 和 model 一起给');
      }
      // 任务说明里不许夹密钥字段赋值,防把密钥塞进旁聊任务绕逐次确认。
      if (secretValue.test(p.title ?? '') || secretValue.test(p.task ?? '') || p.task !== undefined && /(api[-_]?key|secret|token|password|passwd|credential|private[-_]?key)\s*[:=]/i.test(p.task)) {
        throw new Error('dsh_control create_session 的 task 里不许带密钥字段;填密钥永远逐次确认,不能塞进旁聊任务');
      }
      for (const key of Object.keys(p)) if (p[key] === undefined) delete p[key];
      const mode = p.mode ?? (p.task !== undefined ? 'background' : undefined);
      if (p.title === undefined && p.task === undefined) {
        summary = '新建一个对话';
      } else if (mode === 'goto') {
        summary = `开旁聊「${p.title ?? '旁聊'}」并带你过去${p.task !== undefined ? `，任务说明已发进去：${fmt(p.task)}` : ''}`;
      } else {
        summary = `开旁聊「${p.title ?? '旁聊'}」${p.task !== undefined ? `，派活：${fmt(p.task)}` : ''}，后台跑，跑完结论汇总回主对话`;
      }
      break;
    }
    case 'rename_session': {
      p.sessionId = str(args.sessionId, 256);
      p.title = str(args.title, 120);
      if (!p.sessionId || !p.title) throw new Error('dsh_control rename_session 需要 sessionId 和 title');
      summary = `把对话 ${p.sessionId} 改名为「${p.title}」`;
      break;
    }
    case 'switch_session': {
      p.sessionId = str(args.sessionId, 256);
      if (!p.sessionId) throw new Error('dsh_control switch_session 需要 sessionId');
      summary = `切到对话 ${p.sessionId}（她眼前的对话会换过去）`;
      break;
    }
    case 'install_plugin': {
      p.plugin = str(args.plugin, 256);
      // 卡面露全来源:超长直接拒,不截断隐藏来源。
      if (args.spec !== undefined && (typeof args.spec !== 'string' || args.spec.trim() === '' || args.spec.trim().length > 240)) {
        throw new Error('dsh_control install_plugin 的 spec 来源需要 240 字内,授权卡要露全来源,超长拒绝');
      }
      p.spec = str(args.spec, 240);
      p.title = str(args.title, 120);
      if (args.title !== undefined && p.title === undefined) throw new Error('dsh_control install_plugin 的 title 需要 120 字内');
      if (!p.plugin) throw new Error('dsh_control install_plugin 需要 plugin（插件包名）');
      if (args.replaceInstalled !== undefined) {
        if (typeof args.replaceInstalled !== 'boolean') throw new Error('dsh_control install_plugin 的 replaceInstalled 需要 true/false');
        p.replaceInstalled = args.replaceInstalled;
      }
      if (args.integrity !== undefined) {
        const raw = args.integrity;
        const version = typeof raw === 'object' && raw !== null ? str(raw.version, 64) : str(args.version, 64);
        const value = typeof raw === 'string' ? raw.trim() : (typeof raw === 'object' && raw !== null ? str(raw.integrity, 256) : undefined);
        if (!version || !value || !/^sha(256|384|512)-[A-Za-z0-9+/=_-]+$/.test(value)) {
          throw new Error('dsh_control install_plugin 的 integrity 需要 {version, integrity: sha256/384/512-...}');
        }
        p.integrity = { version, integrity: value };
      }
      for (const key of Object.keys(p)) if (p[key] === undefined) delete p[key];
      summary = `安装/升级插件 ${p.plugin}（来源 ${p.spec ?? p.plugin}${p.replaceInstalled ? '，替换已装版本' : ''}${p.integrity ? `，完整性 ${p.integrity.version}` : ''}），她同意才装`;
      break;
    }
    case 'task': {
      const raw = args.steps;
      if (!Array.isArray(raw) || raw.length === 0 || raw.length > 10) {
        throw new Error('dsh_control task 的 steps 需要 1–10 步');
      }
      const banned = ['delete_session', 'stop_engine', 'restart_engine', 'task', 'create_session', 'install_plugin', 'switch_session'];
      p.steps = raw.map((step, i) => {
        if (!step || typeof step !== 'object' || Array.isArray(step)) throw new Error(`task 第 ${i + 1} 步需要对象`);
        const name = str(step.action, 64);
        if (banned.includes(name) || ['browser_click', 'browser_fill', 'fill_api_key'].includes(name)) {
          throw new Error(`task 第 ${i + 1} 步 ${step.action} 永远逐次确认，不能进同任务批量`);
        }
        if (/(api[-_]?key|secret|token|password|passwd|credential|private[-_]?key)/i.test(JSON.stringify([Object.keys(step), step.path ?? [], step.field ?? '']))) {
          throw new Error(`task 第 ${i + 1} 步含密钥字段，填密钥永远逐次确认，不能进同任务批量`);
        }
        const parsed = parseDshControl(step);
        if (parsed.danger) throw new Error(`task 第 ${i + 1} 步需要逐次确认，不能进同任务批量`);
        return { ...parsed.params, action: parsed.action, summary: parsed.summary };
      });
      summary = `一次做 ${p.steps.length} 步:${p.steps.map((step) => step.summary).join(';')}`;
      break;
    }
    case 'delete_session': {
      p.sessionId = str(args.sessionId, 256);
      if (!p.sessionId) throw new Error('dsh_control delete_session 需要 sessionId');
      summary = `永久删除对话 ${p.sessionId}（删了找不回来）`;
      break;
    }
    default: {
      // browser_* 六个动作。
      const browser = browserParams(action, args);
      Object.assign(p, browser.params);
      summary = browser.summary;
    }
  }
  return { action, params: p, summary, danger: ['delete_session', 'stop_engine', 'install_plugin', 'fill_api_key'].includes(action) || browserDanger(action, args) };
}

export const SIDE_CHAT_GUIDE = [
  'create_session {title?, task?, mode?, agentPreset?, provider?, model?, reasoningEffort?} — open a side chat:',
  'a real independent conversation that shows in her drawer. With title+task it dispatches the task into the',
  'side chat; mode=background (default when task is given) runs it in the background and the shell reports',
  'the conclusion back into the main conversation when done; mode=goto switches her into the side chat.',
  'No title/task just creates a blank conversation. Unless disabled in Permissions, create_session needs no authorization',
  'card, the shell opens it and leaves a receipt — one side chat per call, never batch several. Dangerous actions',
  'inside a side chat still ask every time; a side chat never bypasses authorization, and task must not',
  'carry secret/key fields. Choosing: use a subagent for short parallel lookups/scans/one-off chores;',
  'open a side chat for long work, work she should watch, accept, or continue chatting in, or department-style',
  'division of labor. When unsure, ask her in the main conversation first instead of opening one.',
].join(' ');

const DESCRIPTION = [
  'Operate DSH itself, only with the user\'s authorization. Satoru checks each action against the user\'s grants,',
  'asking for approval when needed. Dangerous actions',
  '(delete_session, stop_engine) always ask. Use this when the user asks you to change DSH settings,',
  'switch the model, toggle a plugin or a family/switch in the plugin config, restart/stop the engine,',
  'or create/delete a session. Actions:',
  'switch_model {provider, model, reasoningEffort?} — switch this conversation\'s model;',
  'set_plugin_enabled {plugin, enabled} — open/close a plugin bundle by package name;',
  'set_engine_setting {namespace, path[], value} — one engine parameter (never secrets/keys);',
  'set_plugin_config {namespace, path[], value} — one plugin config field, e.g. family mode, a switch, or a startup-script/autostart command the plugin exposes (never secrets/keys); never tap the settings UI for these, use this tool;',
  'set_shell_setting {field, value} — one Satoru shell setting; field must be one of: ' + Object.keys(SHELL_SETTINGS).join(', ') + ';',
  'For several changes in one task, pass changes: [{...}, {...}] (max 20) in ONE call of set_engine_setting / set_plugin_config / set_shell_setting: one authorization card lists every change and one approval executes them all. Do not call once per field within a task;',
  'restart_engine {} / stop_engine {} — restart or stop the local engine;',
  SIDE_CHAT_GUIDE,
  'fill_api_key {provider} — restore one missing local provider key from the device vault with individual approval. Never pass a key value.',
  'delete_session {sessionId} — permanently delete one; always asks.',
  'rename_session {sessionId, title} — rename a conversation; asks each time.',
  'switch_session {sessionId} — switch her view to that conversation; asks each time.',
  'install_plugin {plugin, spec?, title?, replaceInstalled?, integrity?: {version, integrity}} — install or upgrade a plugin you found: the card shows the full source (spec over 240 chars is rejected),',
  'where from, and it installs only after she agrees, every time. Never install without this call.',
  'task {steps: [{action, ...}, ...]} — several steps in one task under ONE authorization card listing every',
  'step (max 10). delete/stop/restart/create/install/switch, browser_click, browser_fill and secret fields never enter a task batch;',
  'call those separately. Changing your own config is NOT a permission: no action here edits agent config.',
  'Browser actions operate Satoru\'s built-in browser in the background with the user\'s sign-in state:',
  'the chat page shows a status marker naming the site, tappable to watch, stoppable any time; never silent.',
  'browser_open {url, environment?} — open a page in the background (environment = account name/platform from',
  'browser_list_environments; default current). Approval covers later open/click/fill in the same browser',
  'session; CSS selector clicks, submit-like clicks and sensitive fills still ask every time; password fields are never filled.',
  'browser_read {} — title, address and body text of the page you opened (truncated, cap stated in result);',
  'read-only, no card. It never reads the page she opened by hand, nor cookies/tokens/storage.',
  'browser_click {text} or {selector} — click a button/link by visible text or CSS selector; not found fails',
  'with candidate labels instead of guessing. browser_fill {field, value} — fill an input by its label/',
  'placeholder/name or selector. browser_list_environments {} — environment names only, no card.',
  'browser_close {} — close your background page when done. Typical flow: open, read, click/fill, read again.',
  'After approval the shell executes and shows a receipt in the conversation; if no receipt appears,',
  'the operation did not run — say so instead of claiming success.',
].join(' ');

const PARAMETERS = {
  type: 'object',
  properties: {
    action: { type: 'string', enum: DSH_CONTROL_ACTIONS },
    provider: { type: 'string' },
    model: { type: 'string' },
    reasoningEffort: { type: 'string' },
    plugin: { type: 'string' },
    enabled: { type: 'boolean' },
    namespace: { type: 'string' },
    path: { type: 'array', items: { type: 'string' } },
    value: {},
    field: { type: 'string', enum: Object.keys(SHELL_SETTINGS) },
    changes: { type: 'array', items: { type: 'object' }, maxItems: 20 },
    sessionId: { type: 'string' },
    spec: { type: 'string' },
    steps: { type: 'array', items: { type: 'object' }, maxItems: 10 },
    title: { type: 'string', maxLength: 120 },
    task: { type: 'string', maxLength: 8000 },
    mode: { type: 'string', enum: ['background', 'goto'] },
    agentPreset: { type: 'string' },
    url: { type: 'string' },
    environment: { type: 'string' },
    text: { type: 'string' },
    selector: { type: 'string' },
    field: { type: 'string' },
  },
  required: ['action'],
};

export const BROWSER_RESULT_MAX_CHARS = 200000;

/** 待交结果的 browser_* 调用:callId → 等待者。壳执行完经 /v1/browser-result 交。 */
export function createBrowserResultStore() {
  const pending = new Map();
  return {
    wait(callId) {
      let settle;
      const promise = new Promise((resolve) => { settle = resolve; });
      pending.set(callId, settle);
      return promise;
    },
    /** 壳交结果({text} 成功或 {error} 失败);没有等待者返回 false。 */
    deliver(body) {
      const callId = str(body?.callId, 256);
      const text = typeof body?.text === 'string' && body.text.length <= BROWSER_RESULT_MAX_CHARS ? body.text : undefined;
      const error = str(body?.error, 4096);
      if (!callId || (text === undefined && error === undefined)) return false;
      const settle = pending.get(callId);
      if (!settle) return false;
      pending.delete(callId);
      settle({ text, error });
      return true;
    },
    cancel(callId) {
      pending.delete(callId);
    },
  };
}

/** Registers dsh_control in each ordinary session as it is created (same seam as the peer tools). */
export function mountDshControl(ctx, { activity, skips = () => false, browserResults = createBrowserResultStore(), resultTimeoutMs = 15000 } = {}) {
  ctx.on('agent/created', ({ agent }) => {
    if (agent.session.header.origin === 'subagent' || skips(agent)) return;
    agent.ctx.plugin({
      name: 'dsh-go-control',
      inject: ['tools'],
      apply(scope) {
        scope.tools.register({
          name: 'dsh_control',
          host: 'independent',
          description: DESCRIPTION,
          parameters: PARAMETERS,
          output: { schema: { type: 'string' }, render: (_args, value) => [{ type: 'text', text: value }] },
          isConcurrencySafe: () => false,
          async execute(args, exec) {
            const { action, params, summary } = parseDshControl(args);
            const isBrowser = BROWSER_ACTIONS.includes(action);
            const callId = typeof exec?.callId === 'string' && exec.callId !== '' ? exec.callId : undefined;
            if (isBrowser && !callId) throw new Error('dsh_control browser_*: 缺 callId,没法把浏览器结果交回来');
            // 壳先执行、交结果、再答 allowed-once(失败交 error 再答 rejected)。
            // 所有动作都等结果:执行失败的真实原因要给模型,不能装成「没授权」
            // (create_session 默认允许,失败被报成弹卡被拒就是这么来的)。
            const approval = activity?.approval('dsh/' + exec.agent.session.id, 'dsh', action);
            const delivered = callId ? browserResults.wait(callId) : undefined;
            try {
              const decision = await ctx.waterfall('approval/request', {
                agent: exec.agent,
                toolName: 'dsh_control',
                callId: exec.callId,
                // 参数随请求走:壳不必等工具条目进 transcript 再按 callId 反查
                // (pending 审批在快照前转发时反查必然落空,默认允许就没生效)。
                action,
                params,
                reason: summary,
                displayReason: { en: summary, zh: summary },
                signal: exec.signal,
              }, () => Promise.resolve('unavailable'));
              activity?.update(approval, decision === 'allowed-once' ? 'allow-once' : 'rejected');
              // 壳交结果在答复之前,正常已到;没交的(别的答复者放行/旧壳)
              // 只等一小会儿,不把回合挂住。浏览器正文等满 resultTimeoutMs。
              const result = delivered === undefined ? undefined : await Promise.race([
                delivered,
                new Promise((resolve) => setTimeout(
                  () => resolve(undefined),
                  isBrowser ? resultTimeoutMs : Math.min(resultTimeoutMs, 300),
                )),
              ]);
              if (decision !== 'allowed-once') {
                if (result?.error) throw new Error(result.error);
                throw new Error(`用户没有授权，操作未执行：${summary}`);
              }
              if (result?.error) throw new Error(result.error);
              if (result?.text !== undefined) return result.text;
              if (BROWSER_READONLY.includes(action)) {
                throw new Error('已放行但没拿到浏览器结果(可能不是在 Satoru 里答的,或后台页还没打开)');
              }
              return `用户已授权，Satoru 执行：${summary}。以对话里的执行回执为准；没有回执就说明没真正执行，不要声称成功。`;
            } finally {
              if (callId) browserResults.cancel(callId);
              activity?.update(approval, 'cancelled');
            }
          },
        });
      },
    });
  });
  return browserResults;
}
