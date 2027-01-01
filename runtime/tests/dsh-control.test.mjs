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

test('browser submit and secret fills require single approval and never echo the key', () => {
  for (const step of [
    { action: 'browser_click', selector: 'button[type=submit]' },
    { action: 'browser_fill', field: 'API Key', value: 'test-value' },
    { action: 'browser_fill', field: '密钥', value: 'test-value' },
    { action: 'browser_fill', field: '备注', value: 'sk-sample0000' },
  ]) {
    const request = parseDshControl(step);
    assert.equal(request.danger, true);
    if (step.value) assert.equal(request.summary.includes(step.value), false);
    assert.throws(() => parseDshControl({ action: 'task', steps: [step] }), /逐次确认/);
  }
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

test('create_session 真旁聊:参数透传、卡面人话、拒绝批量与密钥', () => {
  const bg = parseDshControl({ action: 'create_session', title: '终端与文件', task: '把终端入口挪显眼处' });
  assert.equal(bg.params.title, '终端与文件');
  assert.equal(bg.params.task, '把终端入口挪显眼处');
  assert.match(bg.summary, /开旁聊「终端与文件」/);
  assert.match(bg.summary, /派活：把终端入口挪显眼处/);
  assert.match(bg.summary, /后台跑，跑完结论汇总回主对话/);
  const go = parseDshControl({ action: 'create_session', title: 'UI', task: '看布局', mode: 'goto', provider: 'p', model: 'm', reasoningEffort: 'high', agentPreset: 'standard' });
  assert.equal(go.params.mode, 'goto');
  assert.equal(go.params.provider, 'p');
  assert.match(go.summary, /带你过去/);
  assert.match(parseDshControl({ action: 'create_session' }).summary, /新建一个对话/);
  assert.throws(() => parseDshControl({ action: 'create_session', mode: 'later' }), /background 或 goto/);
  assert.throws(() => parseDshControl({ action: 'create_session', provider: 'p' }), /一起给/);
  assert.throws(() => parseDshControl({ action: 'create_session', title: 'x'.repeat(121) }), /120 字内/);
  assert.throws(() => parseDshControl({ action: 'create_session', task: 'x'.repeat(8001) }), /8000 字内/);
  assert.throws(() => parseDshControl({ action: 'create_session', changes: [{ title: 'a' }] }), /不进批量/);
  assert.throws(() => parseDshControl({ action: 'create_session', steps: [{ action: 'create_session' }] }), /不进批量/);
  assert.throws(
    () => parseDshControl({ action: 'create_session', title: 't', task: '用 api_key=abc123 调接口' }),
    /不许带密钥字段/,
  );
  // 任务里正常提 token 用量不误拒。
  assert.equal(parseDshControl({ action: 'create_session', title: 't', task: '查 token 用量统计' }).params.task, '查 token 用量统计');
});

test('install_plugin/task/rename/switch 暴露给 AI,危险与装插件不进批量', () => {
  const install = parseDshControl({ action: 'install_plugin', plugin: 'satoru-xhs-reader', spec: 'npm:x@1' });
  assert.match(install.summary, /安装\/升级插件.*她同意才装/);
  assert.match(install.summary, /来源 npm:x@1/);
  const upgrade = parseDshControl({
    action: 'install_plugin',
    plugin: 'x',
    spec: 'npm:x@2',
    replaceInstalled: true,
    integrity: { version: '2.0.0', integrity: 'sha512-abcDEF123+/=' },
  });
  assert.equal(upgrade.params.replaceInstalled, true);
  assert.deepEqual(upgrade.params.integrity, { version: '2.0.0', integrity: 'sha512-abcDEF123+/=' });
  assert.match(upgrade.summary, /替换已装版本/);
  assert.throws(
    () => parseDshControl({ action: 'install_plugin', plugin: 'x', spec: 'a'.repeat(241) }),
    /露全来源.*超长拒绝/,
  );
  assert.throws(
    () => parseDshControl({ action: 'install_plugin', plugin: 'x', integrity: { version: '1', integrity: 'md5-x' } }),
    /integrity/,
  );
  assert.throws(() => parseDshControl({ action: 'install_plugin' }), /需要 plugin/);
  const rename = parseDshControl({ action: 'rename_session', sessionId: 's1', title: '新名' });
  assert.match(rename.summary, /改名为「新名」/);
  assert.match(parseDshControl({ action: 'switch_session', sessionId: 's1' }).summary, /切到对话 s1/);
  const task = parseDshControl({
    action: 'task',
    steps: [
      { action: 'switch_model', provider: 'p', model: 'm' },
      { action: 'rename_session', sessionId: 's1', title: '新名' },
    ],
  });
  assert.equal(task.params.steps.length, 2);
  assert.equal(task.params.steps[0].provider, 'p');
  for (const action of ['delete_session', 'stop_engine', 'create_session', 'install_plugin', 'switch_session']) {
    assert.throws(
      () => parseDshControl({ action: 'task', steps: [{ action, sessionId: 's', plugin: 'x' }] }),
      /永远逐次确认/,
      action,
    );
  }
  assert.throws(
    () => parseDshControl({ action: 'task', steps: [{ action: 'set_plugin_config', namespace: 'n', path: ['apiKey'], value: 'x' }] }),
    /密钥字段/,
  );
});

test('create_session 请求带 action+params,执行失败原因交回不装没授权', async () => {
  const { createBrowserResultStore } = await import('../bridge/dsh-go-bridge/lib/control/dsh-control.js');
  const store = createBrowserResultStore();
  const ctx = fakeCtx('rejected');
  mountDshControl(ctx, { browserResults: store, resultTimeoutMs: 50 });
  const agent = fakeAgent();
  ctx.fire(agent);
  const failing = agent.registered[0].execute(
    { action: 'create_session', title: '旁聊', task: '干活' },
    { agent, callId: 'cs1' },
  );
  await new Promise((resolve) => setTimeout(resolve, 0));
  assert.equal(ctx.seen[0].request.action, 'create_session');
  assert.equal(ctx.seen[0].request.params.title, '旁聊');
  store.deliver({ callId: 'cs1', error: '同时在跑的旁聊已达 5 个上限' });
  await assert.rejects(failing, /5 个上限/);

  const okCtx = fakeCtx('allowed-once');
  const store2 = createBrowserResultStore();
  mountDshControl(okCtx, { browserResults: store2, resultTimeoutMs: 50 });
  const agent2 = fakeAgent();
  okCtx.fire(agent2);
  const opening = agent2.registered[0].execute(
    { action: 'create_session', title: '旁聊', task: '干活' },
    { agent: agent2, callId: 'cs2' },
  );
  await new Promise((resolve) => setTimeout(resolve, 0));
  store2.deliver({ callId: 'cs2', text: '已开旁聊「旁聊」，后台跑' });
  assert.match(await opening, /已开旁聊/);
});

test('sensitive actions require individual decisions and their summaries omit secrets', () => {
  for (const request of [
    { action: 'delete_session', sessionId: 'a' }, { action: 'stop_engine' },
    { action: 'install_plugin', plugin: 'plugin' }, { action: 'fill_api_key', provider: 'example' },
    { action: 'browser_click', selector: '#continue' },
    { action: 'browser_fill', field: 'API Key', value: 'not-visible' },
    { action: 'browser_fill', field: '密钥', value: 'not-visible' },
    { action: 'browser_fill', field: '备注', value: 'Bearer not-visible' },
  ]) {
    const result = parseDshControl(request);
    assert.equal(result.danger, true);
    assert.doesNotMatch(result.summary, /not-visible/);
    assert.throws(() => parseDshControl({ action: 'task', steps: [request] }), /逐次确认/);
  }
  assert.throws(() => parseDshControl({ action: 'task', steps: [{ action: ' stop_engine ' }] }), /逐次确认/);
  assert.throws(() => parseDshControl({ action: 'fill_api_key', provider: 'example', value: 'secret' }), /不接收/);
  assert.throws(() => parseDshControl({ action: 'set_plugin_config', changes: [
    { namespace: 'x', path: ['options'], value: { apiKey: 'hidden' } },
  ] }), /密钥字段/);
});

test('shell approvals are recorded once, with no parameters, even on rejection', async t => {
  const { AgentActivity } = await import('../bridge/dsh-go-bridge/lib/agents/agent-activity.js');
  const { mkdtempSync, rmSync } = await import('node:fs');
  const { tmpdir } = await import('node:os');
  const { join } = await import('node:path');
  const root = mkdtempSync(join(tmpdir(), 'approval-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const activity = new AgentActivity(root);
  for (const decision of ['allowed-once', 'rejected']) {
    const agent = fakeAgent();
    agent.session.id = 's';
    const ctx = fakeCtx(decision);
    mountDshControl(ctx, { activity, resultTimeoutMs: 1 });
    ctx.fire(agent);
    const run = agent.registered[0].execute({ action: 'fill_api_key', provider: 'private-name' }, { agent, callId: 'one' });
    if (decision === 'allowed-once') await run;
    else await assert.rejects(run, /没有授权/);
  }
  const rows = new AgentActivity(root).list('dsh/s');
  assert.deepEqual(rows.map(row => row.state), ['rejected', 'allow-once']);
  assert.doesNotMatch(JSON.stringify(rows), /private-name/);
});
