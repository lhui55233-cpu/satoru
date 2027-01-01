import assert from 'node:assert/strict';
import test from 'node:test';
import {
  COCKPIT_CODEX_USAGE_URL,
  COCKPIT_CODEX_TOKEN_URL,
  accountIdFromAccessToken,
  classifyUsageFailure,
  fetchCodexUsage,
  normalizeCodexUsage,
  refreshCodexAccessToken,
} from '../bridge/dsh-go-bridge/lib/cockpit/quota.js';

const token = `header.${Buffer.from(JSON.stringify({
  'https://api.openai.com/auth': { chatgpt_account_id: 'workspace-1' },
})).toString('base64url')}.signature`;

test('wham usage request uses the verified endpoint, method and headers', async () => {
  let request;
  const result = await fetchCodexUsage({
    accessToken: token,
    fetchImpl: async (url, init) => {
      request = { url, init };
      return new Response(JSON.stringify({
        plan_type: 'pro',
        rate_limit: {
          allowed: true,
          limit_reached: false,
          primary_window: { used_percent: 25, limit_window_seconds: 18000, reset_at: 2000 },
          secondary_window: { used_percent: 75, reset_after_seconds: 60 },
        },
      }), { status: 200 });
    },
    now: () => 1000000,
  });
  assert.equal(request.url, COCKPIT_CODEX_USAGE_URL);
  assert.equal(request.init.method, 'GET');
  assert.equal(request.init.headers.Authorization, `Bearer ${token}`);
  assert.equal(request.init.headers.Accept, 'application/json');
  assert.equal(request.init.headers['ChatGPT-Account-Id'], 'workspace-1');
  assert.equal(result.planType, 'pro');
  assert.equal(result.rateLimit.primaryWindow.remainingPercent, 75);
  assert.equal(result.rateLimit.primaryWindow.windowMinutes, 300);
  assert.equal(result.rateLimit.secondaryWindow.remainingPercent, 25);
  assert.equal(result.rateLimit.secondaryWindow.resetAt, 1060);
});

test('usage failure classes preserve provider detail codes', () => {
  assert.deepEqual(classifyUsageFailure(401, { detail: { code: 'token_invalidated' } }), { code: 'auth-required', detailCode: 'token_invalidated' });
  assert.deepEqual(classifyUsageFailure(403, { error: { code: 'account_blocked' } }), { code: 'forbidden', detailCode: 'account_blocked' });
  assert.deepEqual(classifyUsageFailure(429, { code: 'rate_limit' }), { code: 'rate-limited', detailCode: 'rate_limit' });
  assert.deepEqual(classifyUsageFailure(503, {}), { code: 'upstream-failure', detailCode: undefined });
});

test('usage normalization clamps used percent and derives reset from seconds', () => {
  const value = normalizeCodexUsage({ rate_limit: { primary_window: { used_percent: 120, reset_after_seconds: 5 } } }, 100000);
  assert.equal(value.rateLimit.primaryWindow.usedPercent, 100);
  assert.equal(value.rateLimit.primaryWindow.remainingPercent, 0);
  assert.equal(value.rateLimit.primaryWindow.resetAt, 105);
  assert.equal(accountIdFromAccessToken(token), 'workspace-1');
});

test('Codex token refresh uses the source-verified OAuth request without persistence', async () => {
  let request;
  const result = await refreshCodexAccessToken({
    refreshToken: 'refresh-secret',
    fetchImpl: async (url, init) => {
      request = { url, init };
      return new Response(JSON.stringify({ access_token: 'access-new', refresh_token: 'refresh-new', id_token: 'id-new' }), { status: 200 });
    },
  });
  assert.equal(request.url, COCKPIT_CODEX_TOKEN_URL);
  assert.equal(request.init.method, 'POST');
  assert.equal(request.init.headers.originator, 'Codex Desktop');
  assert.deepEqual(JSON.parse(request.init.body), {
    client_id: 'app_EMoamEEZ73f0CkXaXp7hrann',
    grant_type: 'refresh_token',
    refresh_token: 'refresh-secret',
  });
  assert.deepEqual(result, { accessToken: 'access-new', refreshToken: 'refresh-new', idToken: 'id-new' });
});

test('an unreported window stays unknown and renewal expiry comes from the server', async () => {
  const quota = normalizeCodexUsage({rate_limit: {primary_window: {reset_at: 123}}});
  assert.equal(quota.rateLimit.primaryWindow, undefined);
  const result = await refreshCodexAccessToken({
    refreshToken: 'fixture',
    now: () => 1000,
    fetchImpl: async () => Response.json({access_token: 'example', expires_in: 1800}),
  });
  assert.equal(result.expiresAt, 1801000);
});
