import assert from 'node:assert/strict';
import test from 'node:test';
import { createCockpitRoutes } from '../bridge/dsh-go-bridge/lib/cockpit/routes.js';

function harness(fetchImpl) {
  const responses = [];
  const send = (_res, status, body) => {
    responses.push({ status, body });
    return responses.at(-1);
  };
  const readBody = async req => Buffer.from(JSON.stringify(req.body ?? {}));
  const routes = createCockpitRoutes({ send, readBody, fetchImpl, now: () => 1000000 });
  return { routes, responses };
}

test('bridge never persists or returns credentials', async () => {
  let seenHeaders;
  const { routes, responses } = harness(async (_url, init) => {
    seenHeaders = init.headers;
    return new Response(JSON.stringify({ plan_type: 'pro', rate_limit: {} }), { status: 200 });
  });
  await routes.handle({ method: 'POST', body: { accounts: [{ id: 'a', name: 'A' }] } }, {}, '/dsh-go/v1/cockpit/accounts/snapshot', new URL('http://x'));
  await routes.handle({ method: 'POST', body: { accessToken: 'secret-token' } }, {}, '/dsh-go/v1/cockpit/accounts/a/quota', new URL('http://x'));
  await routes.handle({ method: 'GET' }, {}, '/dsh-go/v1/cockpit/accounts', new URL('http://x'));
  assert.equal(seenHeaders.Authorization, 'Bearer secret-token');
  const serialized = JSON.stringify(responses.at(-1).body);
  assert.doesNotMatch(serialized, /secret-token/);
});

test('token refresh keeps credentials request-only', async () => {
  let refreshBody;
  const { routes, responses } = harness(async (_url, init) => {
    refreshBody = JSON.parse(init.body);
    return new Response(JSON.stringify({ access_token: 'new-access', refresh_token: 'new-refresh' }), { status: 200 });
  });
  await routes.handle({ method: 'POST', body: { accounts: [{ id: 'a' }] } }, {}, '/dsh-go/v1/cockpit/accounts/snapshot', new URL('http://x'));
  await routes.handle({ method: 'POST', body: { refreshToken: 'old-refresh' } }, {}, '/dsh-go/v1/cockpit/accounts/a/token/refresh', new URL('http://x'));
  assert.equal(refreshBody.refresh_token, 'old-refresh');
  assert.deepEqual(responses.at(-1).body, { tokens: { accessToken: 'new-access', refreshToken: 'new-refresh' } });
  await routes.handle({ method: 'GET' }, {}, '/dsh-go/v1/cockpit/accounts', new URL('http://x'));
  assert.doesNotMatch(JSON.stringify(responses.at(-1).body), /old-refresh|new-access|new-refresh/);
});

test('account switch uses revision compare-and-set', async () => {
  const { routes, responses } = harness(async () => new Response('{}', { status: 200 }));
  await routes.handle({ method: 'POST', body: { accounts: [{ id: 'a' }, { id: 'b' }] } }, {}, '/dsh-go/v1/cockpit/accounts/snapshot', new URL('http://x'));
  await routes.handle({ method: 'POST', body: { accountId: 'a', target: 'codex' } }, {}, '/dsh-go/v1/cockpit/accounts/switch', new URL('http://x'));
  await routes.handle({ method: 'POST', body: { accountId: 'b', target: 'codex', expectedRevision: 0 } }, {}, '/dsh-go/v1/cockpit/accounts/switch', new URL('http://x'));
  assert.equal(responses.at(-1).status, 409);
  assert.equal(responses.at(-1).body.error.code, 'revision-conflict');
});

test('concurrent account switches serialize per target and expose a monotonic revision', async () => {
  const { routes, responses } = harness(async () => new Response('{}', { status: 200 }));
  await routes.handle({ method: 'POST', body: { accounts: [{ id: 'a' }, { id: 'b' }] } }, {}, '/dsh-go/v1/cockpit/accounts/snapshot', new URL('http://x'));
  const results = await Promise.all([
    routes.handle({ method: 'POST', body: { accountId: 'a', target: 'codex', expectedRevision: 0 } }, {}, '/dsh-go/v1/cockpit/accounts/switch', new URL('http://x')),
    routes.handle({ method: 'POST', body: { accountId: 'b', target: 'codex', expectedRevision: 0 } }, {}, '/dsh-go/v1/cockpit/accounts/switch', new URL('http://x')),
  ]);
  assert.deepEqual(results.map(result => result.status).sort(), [200, 409]);
  const current = responses.find(response => response.status === 200 && response.body.currentByTarget?.codex)?.body;
  assert.equal(current.revision, 1);
});

test('pool route supports ordered failover after an exhausted account', async () => {
  const { routes, responses } = harness(async () => new Response('{}', { status: 200 }));
  await routes.handle({ method: 'POST', body: { accounts: [{ id: 'a' }, { id: 'b' }] } }, {}, '/dsh-go/v1/cockpit/accounts/snapshot', new URL('http://x'));
  await routes.handle({ method: 'POST', body: { id: 'p', accountIds: ['a', 'b'], routingStrategy: 'single_account' } }, {}, '/dsh-go/v1/cockpit/pools/p', new URL('http://x'));
  await routes.handle({ method: 'POST', body: { poolId: 'p', failedAccountIds: ['a'] } }, {}, '/dsh-go/v1/cockpit/gateway/route', new URL('http://x'));
  assert.equal(responses.at(-1).status, 200);
  assert.equal(responses.at(-1).body.accountId, 'b');
});

test('snapshot replaces accounts so deleted workbench accounts leave routing', async () => {
  const { routes, responses } = harness(async () => new Response('{}', { status: 200 }));
  await routes.handle({ method: 'POST', body: { accounts: [{ id: 'a' }, { id: 'b', provider: 'DeepSeek' }] } }, {}, '/dsh-go/v1/cockpit/accounts/snapshot', new URL('http://x'));
  assert.equal(responses.at(-1).body.accounts.find(a => a.id === 'b').provider, 'deepseek');
  await routes.handle({ method: 'POST', body: { accounts: [{ id: 'a' }] } }, {}, '/dsh-go/v1/cockpit/accounts/snapshot', new URL('http://x'));
  assert.deepEqual(responses.at(-1).body.accounts.map(a => a.id), ['a']);
});

test('wakeup run without credential fails honestly, with Codex token really fetches usage', async () => {
  let usageCalls = 0;
  const { routes, responses } = harness(async () => { usageCalls += 1; return new Response(JSON.stringify({ plan_type: 'pro', rate_limit: {} }), { status: 200 }); });
  await routes.handle({ method: 'POST', body: { accounts: [{ id: 'a', provider: 'codex' }] } }, {}, '/dsh-go/v1/cockpit/accounts/snapshot', new URL('http://x'));
  await routes.handle({ method: 'POST', body: { enabled: true, tasks: [{ id: 't1', provider: 'codex', accountId: 'a', enabled: true, nextRunAt: '2026-12-30T00:00:00.000Z' }, { id: 't2', provider: 'codex', accountId: 'a', enabled: true, nextRunAt: '2026-12-30T00:00:00.000Z' }] } }, {}, '/dsh-go/v1/cockpit/wakeup/state', new URL('http://x'));
  await routes.handle({ method: 'POST', body: {} }, {}, '/dsh-go/v1/cockpit/wakeup/tasks/t1/run', new URL('http://x'));
  assert.equal(responses.at(-1).body.status, 'failed');
  assert.equal(usageCalls, 0);
  await routes.handle({ method: 'POST', body: { accessToken: 'tok' } }, {}, '/dsh-go/v1/cockpit/wakeup/tasks/t2/run', new URL('http://x'));
  assert.equal(responses.at(-1).body.status, 'succeeded');
  assert.equal(usageCalls, 1);
  assert.doesNotMatch(JSON.stringify(responses.at(-1).body), /tok/);
});

test('a removed account no longer appears as current and invalidates old switch revisions', async () => {
  const {routes, responses} = harness();
  const post = (path, body) => routes.handle({method:'POST', body}, {}, '/dsh-go/v1/cockpit/accounts/' + path);
  await post('snapshot', {accounts: [{id:'a'}, {id:'b'}]});
  await post('switch', {accountId:'a', target:'codex', expectedRevision:0});
  await post('snapshot', {accounts: [{id:'b'}]});
  assert.deepEqual(responses.at(-1).body.currentByTarget, {});
  await post('switch', {accountId:'b', target:'codex', expectedRevision:1});
  assert.equal(responses.at(-1).status, 409);
});

test('non-Codex accounts cannot send login renewal to a Codex endpoint', async () => {
  let requests = 0;
  const {routes, responses} = harness(async () => { requests++; });
  await routes.handle({method:'POST', body:{accounts:[{id:'a', provider:'gemini'}]}}, {}, '/dsh-go/v1/cockpit/accounts/snapshot');
  await routes.handle({method:'POST', body:{refreshToken:'fixture'}}, {}, '/dsh-go/v1/cockpit/accounts/a/token/refresh');
  assert.equal(responses.at(-1).status, 409);
  assert.equal(requests, 0);
});
