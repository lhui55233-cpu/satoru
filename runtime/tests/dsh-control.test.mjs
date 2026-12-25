// dsh_control 工具:参数校验、授权瀑布、拒绝不执行。
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { mountDshControl, parseDshControl } from '../bridge/dsh-go-bridge/lib/control/dsh-control.js';

test('parseDshControl 校验动作和必填参数,说明写清改成什么', () => {
  const ok = parseDshControl({ action: 'switch_model', provider: 'p', model: 'm' });
  assert.match(ok.summary, /p \/ m/);
  assert.throws(() => parseDshControl({ action: 'rm_rf' }), /action 必须是/);
  assert.throws(() => parseDshControl({ action: 'switch_model', provider: 'p' }), /需要 provider 和 model/);
  assert.throws(() => parseDshControl({ action: 'delete_session' }), /需要 sessionId/);
  const cfg = parseDshControl({ action: 'set_plugin_config', namespace: 'gojo', path: ['familyMode'], value: 'auto' });
  assert.match(cfg.summary, /familyMode.*auto/);
});

function fakeCtx(decision) {
  const handlers = {};
  const seen = [];
  return {
    seen,
    on(name, fn) { handlers[name] = fn; },
    waterfall(name, request, fallback) {
      seen.push({ name, request });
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

test('工具经 approval/request 授权,同意才返回,拒绝抛错', async () => {
  const ctx = fakeCtx('allowed-once');
  mountDshControl(ctx);
  const agent = fakeAgent();
  ctx.fire(agent);
  assert.equal(agent.registered.length, 1);
  const tool = agent.registered[0];
  assert.equal(tool.name, 'dsh_control');
  const exec = { agent, callId: 'c1', signal: new AbortController().signal };
  const result = await tool.execute({ action: 'create_session' }, exec);
  assert.match(result, /已授权/);
  assert.equal(ctx.seen[0].name, 'approval/request');
  assert.equal(ctx.seen[0].request.toolName, 'dsh_control');
  assert.match(ctx.seen[0].request.reason, /新建一个对话/);

  const denied = fakeCtx('rejected');
  mountDshControl(denied);
  const agent2 = fakeAgent();
  denied.fire(agent2);
  await assert.rejects(
    agent2.registered[0].execute({ action: 'stop_engine' }, { agent: agent2, callId: 'c2' }),
    /没有授权/,
  );
});

test('子代理会话不注册 dsh_control', () => {
  const ctx = fakeCtx('allowed-once');
  mountDshControl(ctx);
  const agent = fakeAgent();
  agent.session.header.origin = 'subagent';
  ctx.fire(agent);
  assert.equal(agent.registered.length, 0);
});

test('set_shell_setting 白名单与同任务一次多处改动', () => {
  const one = parseDshControl({ action: 'set_shell_setting', field: 'autoStartLocal', value: true });
  assert.match(one.summary, /自动启动引擎.*true/);
  const batch = parseDshControl({
    action: 'set_shell_setting',
    changes: [
      { field: 'autoStartLocal', value: false },
      { field: 'themeMode', value: 'dark' },
      { field: 'chatTextScale', value: 1.2 },
    ],
  });
  assert.match(batch.summary, /一次改 3 处/);
  assert.match(batch.summary, /主题.*dark/);
  assert.equal(batch.params.changes.length, 3);
  // 密钥与自动批准命令不在白名单。
  assert.throws(() => parseDshControl({ action: 'set_shell_setting', field: 'apiKey', value: 'x' }), /不许改/);
  assert.throws(() => parseDshControl({ action: 'set_shell_setting', field: 'autoApproveCommands', value: true }), /不许改/);
  assert.throws(() => parseDshControl({ action: 'set_shell_setting', field: 'themeMode', value: 'blue' }), /system\/light\/dark/);
  assert.throws(() => parseDshControl({ action: 'set_shell_setting', field: 'autoStartLocal', value: 'yes' }), /true\/false/);
  // 引擎/插件参数也能一次多处,一张卡写清全部。
  const engine = parseDshControl({
    action: 'set_plugin_config',
    changes: [
      { namespace: 'gojo', path: ['familyMode'], value: 'auto' },
      { namespace: 'gojo', path: ['startupCommand'], value: 'magpie start' },
    ],
  });
  assert.match(engine.summary, /一次改 2 处/);
  assert.match(engine.summary, /startupCommand.*magpie start/);
  assert.throws(() => parseDshControl({ action: 'set_shell_setting', changes: [] }), /1–20/);
});

test('browser_* 参数校验与授权说明', () => {
  const open = parseDshControl({ action: 'browser_open', url: 'github.com' });
  assert.equal(open.params.url, 'https://github.com/');
  assert.match(open.summary, /后台打开 github\.com/);
  assert.match(open.summary, /状态标记/);
  assert.match(open.summary, /叫停/);
  const env = parseDshControl({ action: 'browser_open', url: 'https://x.com', environment: '小红书' });
  assert.match(env.summary, /环境「小红书」/);
  assert.throws(() => parseDshControl({ action: 'browser_open', url: 'file:///etc/passwd' }), /http\/https/);
  assert.throws(() => parseDshControl({ action: 'browser_open', url: 'https://user:pw@example.com' }), /账号密码/);
  assert.throws(() => parseDshControl({ action: 'browser_open' }), /需要 url/);
  assert.throws(() => parseDshControl({ action: 'browser_click' }), /二选一/);
  assert.throws(
    () => parseDshControl({ action: 'browser_click', text: '登录', selector: '#login' }),
    /二选一/,
  );
  assert.throws(() => parseDshControl({ action: 'browser_fill', field: '搜索' }), /需要 field/);
  // 敏感字段卡上不回显值。
  const fill = parseDshControl({ action: 'browser_fill', field: '验证码', value: '123456' });
  assert.doesNotMatch(fill.summary, /123456/);
  assert.match(fill.summary, /不回显/);
  assert.equal(fill.danger, true);
  const plain = parseDshControl({ action: 'browser_fill', field: '搜索', value: '五条悟' });
  assert.match(plain.summary, /五条悟/);
  assert.equal(plain.danger, false);
  // 提交类点击逐次;普通点击不危险。
  assert.equal(parseDshControl({ action: 'browser_click', text: '提交' }).danger, true);
  assert.equal(parseDshControl({ action: 'browser_click', text: '下一页' }).danger, false);
  assert.match(parseDshControl({ action: 'browser_read' }).summary, /只读/);
});

test('browser_* 结果经 store 交回,失败原因不装成没授权', async () => {
  const { createBrowserResultStore } = await import('../bridge/dsh-go-bridge/lib/control/dsh-control.js');
  const store = createBrowserResultStore();
  const ctx = fakeCtx('allowed-once');
  mountDshControl(ctx, { browserResults: store });
  const agent = fakeAgent();
  ctx.fire(agent);
  const tool = agent.registered[0];
  const reading = tool.execute({ action: 'browser_read' }, { agent, callId: 'b1' });
  // 壳执行完先交结果再答允许;这里等一拍让 wait 登记上。
  await new Promise((resolve) => setTimeout(resolve, 0));
  assert.equal(store.deliver({ callId: 'b1', text: '标题:示例\n\n正文' }), true);
  assert.match(await reading, /正文/);
  assert.equal(store.deliver({ callId: '没人等', text: 'x' }), false);

  const denied = fakeCtx('rejected');
  const store2 = createBrowserResultStore();
  mountDshControl(denied, { browserResults: store2, resultTimeoutMs: 50 });
  const agent2 = fakeAgent();
  denied.fire(agent2);
  const failing = agent2.registered[0].execute(
    { action: 'browser_click', text: '登录' },
    { agent: agent2, callId: 'b2' },
  );
  await new Promise((resolve) => setTimeout(resolve, 0));
  store2.deliver({ callId: 'b2', error: '没找到要点的「登录」,没瞎点' });
  await assert.rejects(failing, /没找到要点的「登录」/);
});
