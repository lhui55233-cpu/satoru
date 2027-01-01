import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';
import { AgentHub as Host } from '../agent-host/lib/agents/hub.js';
import { AgentHub as Bridge } from '../bridge/dsh-go-bridge/lib/agents/hub.js';
import { createAgentCommands } from '../bridge/dsh-go-bridge/lib/agents/commands.js';
import { AgentActivity } from '../bridge/dsh-go-bridge/lib/agents/agent-activity.js';
import { approvalAction, isAutoApprovablePermission } from '../agent-host/lib/agents/session-modes.js';

function directory(t) {
  const dir = mkdtempSync(join(tmpdir(), 'acp-policy-'));
  t.after(() => rmSync(dir, { recursive: true, force: true, maxRetries: 5 }));
  return dir;
}

async function until(condition) {
  for (let i = 0; i < 300; i++) {
    if (condition()) return;
    await delay(10);
  }
  assert.fail('ACP fixture did not reach the expected state');
}

const agent = String.raw`
const fs = require('node:fs');
let prompt;
const answer = (id, result) => console.log(JSON.stringify({ jsonrpc: '2.0', id, result }));
require('node:readline').createInterface({input: process.stdin}).on('line', line => {
  const { id, method, params, result } = JSON.parse(line);
  if (method === 'initialize') {
    fs.writeFileSync('hello', JSON.stringify({
      client: params.clientCapabilities, inherited: 'SATORU_TEST_SECRET' in process.env, home: process.env.HOME,
    }));
    answer(id, { protocolVersion: 1, agentCapabilities: { promptCapabilities: { image: true }, loadSession: true } });
  } else if (method === 'session/new' || method === 'session/load') {
    fs.appendFileSync('opened', 'x');
    answer(id, { sessionId: 'demo' });
  } else if (method === 'session/prompt') {
    prompt = id;
    console.log(JSON.stringify({ jsonrpc: '2.0', id: 'permission', method: 'session/request_permission', params: {
      sessionId: 'demo', toolCall: { toolCallId: 'c', title: '操作', rawInput: { action: 'install_plugin' } },
      options: [{ optionId: 'yes', kind: 'allow_once', name: 'yes' }, { optionId: 'always', kind: 'allow_always', name: 'always' },
        { optionId: 'no', kind: 'reject_once', name: 'no' }],
    }}));
  } else if (id === 'permission') {
    fs.appendFileSync('answer', result.outcome.optionId);
    answer(prompt, { stopReason: 'end_turn' });
  }
});
`;

for (const Hub of [Host, Bridge]) {
  const name = Hub === Host ? 'host' : 'bridge';
  test(name + ': real ACP negotiation, sandbox, decisions, durable receipt and resume', async t => {
    const root = directory(t);
    const cwd = directory(t);
    const script = join(cwd, 'demo.cjs');
    const hello = join(cwd, 'hello');
    const answer = join(cwd, 'answer');
    const store = join(root, 'agent-activity.json');
    writeFileSync(script, agent);
    process.env.SATORU_TEST_SECRET = 'parent-only';
    t.after(() => { delete process.env.SATORU_TEST_SECRET; });
    let hub = new Hub({ dataRoot: root });
    t.after(async () => hub.dispose());
    const ops = createAgentCommands(hub);
    const { id: backend } = await hub.addCustomAgent({ label: 'Agent', command: process.execPath, args: [script] });
    const target = { kind: 'create', cwd };
    await assert.rejects(ops.open({ backend, target, requireAcp: ['list'] }), { code: 'unsupported' });
    assert.equal(existsSync(join(cwd, 'opened')), false);
    const info = JSON.parse(readFileSync(hello));
    assert.equal(info.inherited, false);
    assert.equal(info.client.terminal, false);
    assert.equal(info.client.fs.writeTextFile, false);
    assert.ok(info.home.startsWith(join(root, 'backends')));
    if (process.platform !== 'win32') assert.equal(statSync(info.home).mode & 0o777, 0o700);
    const { key, capabilities } = await ops.open({ backend, target, requireAcp: ['image', 'resume'], mode: 'bypassPermissions' });
    assert.equal(capabilities.acp.protocolVersion, 1);
    assert.equal(capabilities.acp.image, true);
    assert.equal(capabilities.acp.list, false);
    const resume = { kind: 'resume', sessionId: 'demo', cwd };
    await assert.rejects(ops.open({ backend, target: resume, requireAcp: ['filesystem'] }), { code: 'unsupported' });
    const events = [];
    hub.attach(key, message => events.push(...message.events ?? []));
    const input = { text: 'never-persist-this', clientMessageId: 'private-id' };
    await hub.submit(key, input);
    await until(() => events.some(e => e.type === 'permission.request'));
    const request = events.find(e => e.type === 'permission.request').request;
    assert.deepEqual(request.options.map(o => o.kind), ['allow-once', 'reject']);
    assert.equal(request.singleUse, true);
    assert.equal(existsSync(answer), false);
    assert.throws(() => hub.respondPermission(key, request.requestId, { kind: 'allow-always' }), { code: 'approval-once-required' });
    hub.respondPermission(key, request.requestId, { kind: 'allow-once' });
    await until(() => events.some(e => e.type === 'turn.end'));
    assert.equal(readFileSync(answer, 'utf8'), 'yes');
    const { entries } = await ops['agent-activity']({ key });
    assert.equal(entries.find(row => row.type === 'task').state, 'completed');
    assert.equal(entries.find(row => row.action === 'install_plugin').state, 'allow-once');
    assert.doesNotMatch(readFileSync(store, 'utf8'), /private-id|never-persist-this|parent-only/);
    if (process.platform !== 'win32') assert.equal(statSync(store).mode & 0o777, 0o600);
    await hub.dispose();
    hub = new Hub({ dataRoot: root });
    const restored = await hub.start({ backendId: backend, target: resume });
    assert.deepEqual(hub.activity.list(restored), entries);
    await assert.rejects(hub.submit(restored, input), { code: 'input-id-conflict' });
  });

  test(name + ': credentials stay out of argv, env overrides and custom headers', async t => {
    const root = directory(t);
    const hub = new Hub({ dataRoot: root });
    t.after(() => hub.dispose());
    await assert.rejects(hub.addCustomAgent({ label: 'unsafe', command: 'cli', args: ['--api-key', 'dummy'] }), { code: 'bad-request' });
    for (const overrides of [{ headers: { Authorization: 'dummy' } }, { extraEnv: { OPENAI_API_KEY: 'dummy' } },
      { extraEnv: { NODE_OPTIONS: '--require=module' } }]) {
      await assert.rejects(hub.saveChannel({ name: 'unsafe', key: 'fixture-only', endpoints: { openai: 'https://example.org/v1' },
        models: ['example'], ...overrides }), { code: 'bad-request' });
    }
    assert.equal(existsSync(join(root, 'model-channels.json')), false);
  });
}

test('a crash interrupts queued/running tasks and approvals without replay, corruption fails closed', t => {
  const root = directory(t);
  const log = new AgentActivity(root);
  log.update(log.task('session', 'queued'), 'queued');
  log.update(log.task('session', 'active'), 'running');
  log.approval('dsh/1', 'dsh', 'delete_session');
  const next = new AgentActivity(root);
  assert.deepEqual(next.list().map(r => r.state), ['interrupted', 'interrupted', 'interrupted']);
  assert.throws(() => next.task('session', 'active'), { code: 'input-id-conflict' });
  const file = join(root, 'agent-activity.json');
  writeFileSync(file, '{broken');
  assert.throws(() => new AgentActivity(root).task('a', 'b'), { code: 'activity-unavailable' });
  assert.equal(readFileSync(file, 'utf8'), '{broken');
});

test('neither native nor nested dangerous actions are eligible for bypass', () => {
  for (const action of ['delete_session', 'stop_engine', 'fill_api_key', 'install_plugin', 'browser_click', 'browser_fill', 'submit_form']) {
    for (const request of [{ toolName: action }, { toolName: '操作', input: { action } }]) {
      assert.notEqual(approvalAction(request), 'tool');
      assert.equal(isAutoApprovablePermission({ ...request, requestId: 'a' }), false);
    }
  }
});

test('strict filesystem requests never fall back to an unconstrained launch', async t => {
  const root = directory(t);
  const cwd = directory(t);
  const hub = new Host({ dataRoot: root });
  t.after(() => hub.dispose());
  const script = join(cwd, 'demo.cjs');
  writeFileSync(script, agent);
  const { id: backendId } = await hub.addCustomAgent({ label: 'Test', command: process.execPath, args: [script] });
  // Mounting the credential store as the working directory is always invalid.
  await assert.rejects(hub.start({ backendId, target: { kind: 'create', cwd: root }, requireAcp: ['filesystem'] }));
  assert.equal(existsSync(join(root, 'hello')), false);
});

test('a selected custom channel with missing credentials cannot inherit a fallback key', async t => {
  const root = directory(t);
  const hub = new Host({ dataRoot: root });
  t.after(() => hub.dispose());
  const { id: backendId } = await hub.addCustomAgent({ label: 'Agent', command: process.execPath, args: [] });
  writeFileSync(join(root, 'model-channels.json'), JSON.stringify({
    bindings: { [backendId]: 'missing' },
    channels: [{ id: 'missing', name: 'Missing', endpoints: { openai: 'https://example.org/v1' }, models: ['example'] }],
  }));
  await assert.rejects(hub.start({ backendId, target: { kind: 'create', cwd: root } }), { code: 'missing-key' });
});
