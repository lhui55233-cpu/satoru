import { fetchCodexUsage, refreshCodexAccessToken, CockpitUsageHttpError } from './quota.js';
import { selectPoolAccount } from './pool.js';
import { createWakeupScheduler } from './wakeup.js';

export const COCKPIT_ROOT = '/dsh-go/v1/cockpit';

function isObject(value) {
  return value !== null && typeof value === 'object' && !Array.isArray(value);
}

function errorBody(code, message, details) {
  return { error: { code, message, ...(details === undefined ? {} : { details }) } };
}

function accountView(account) {
  const { accessToken: _accessToken, refreshToken: _refreshToken, ...safe } = account;
  return safe;
}

function readAccount(input) {
  if (!isObject(input) || typeof input.id !== 'string' || input.id.trim() === '') return undefined;
  return {
    id: input.id.trim(),
    email: typeof input.email === 'string' ? input.email : undefined,
    name: typeof input.name === 'string' ? input.name : input.id,
    provider: typeof input.provider === 'string' && input.provider.trim() ? input.provider.trim().toLowerCase() : 'codex',
    accountId: typeof input.accountId === 'string' ? input.accountId : undefined,
    disabled: input.disabled === true,
    tags: Array.isArray(input.tags) ? input.tags.filter(item => typeof item === 'string').slice(0, 32) : [],
    health: typeof input.health === 'string' && input.health ? input.health : 'available',
    quota: isObject(input.quota) ? input.quota : undefined,
    quotaError: undefined,
  };
}

async function bodyOf(req, readBody) {
  try {
    const raw = await readBody(req, 512 * 1024);
    const value = JSON.parse(raw.toString('utf8'));
    return isObject(value) ? value : undefined;
  } catch {
    return undefined;
  }
}

function lockFor(locks, key, operation) {
  const previous = locks.get(key) ?? Promise.resolve();
  const current = previous.then(operation, operation);
  const queued = current.finally(() => {
    if (locks.get(key) === queued) locks.delete(key);
  });
  locks.set(key, queued);
  return current;
}

export function createCockpitRoutes({ send, readBody, fetchImpl = fetch, now = Date.now, runWakeup } = {}) {
  const accounts = new Map();
  const pools = new Map();
  const locks = new Map();
  let currentByTarget = {};
  let accountRevision = 0;
  const scheduler = createWakeupScheduler({ now, runTask: runWakeup ?? (async ({ provider, task, credential }) => {
    // Real wakeup, credential request-only (never stored or logged):
    // Codex/ChatGPT accounts wake through wham/usage; OpenAI-compatible
    // accounts through one minimal chat completion. Anything else fails
    // honestly instead of pretending the account woke up.
    if ((provider === 'codex' || provider === 'chatgpt') && typeof credential?.accessToken === 'string' && credential.accessToken) {
      const quota = await fetchCodexUsage({ accessToken: credential.accessToken, accountId: credential.accountId, fetchImpl, now });
      const account = accounts.get(task.accountId);
      if (account) { account.quota = quota; account.health = 'available'; account.quotaError = undefined; }
      return { provider, quotaFetchedAt: quota.fetchedAt };
    }
    if (typeof credential?.baseUrl === 'string' && credential.baseUrl && typeof credential?.apiKey === 'string' && credential.apiKey
        && typeof credential?.model === 'string' && credential.model) {
      const base = credential.baseUrl.replace(/\/+$/, '');
      const response = await fetchImpl(`${base}/chat/completions`, {
        method: 'POST', redirect: 'error',
        headers: { Authorization: `Bearer ${credential.apiKey}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ model: credential.model, messages: [{ role: 'user', content: 'hi' }], max_tokens: 1 }),
      });
      if (!response.ok) throw Object.assign(new Error(`wakeup upstream HTTP ${response.status}`), { code: 'wakeup-upstream' });
      return { provider, status: response.status };
    }
    throw Object.assign(new Error('wakeup needs a Codex access token or baseUrl+apiKey+model for this request'), { code: 'executor-not-configured' });
  }) });

  async function handle(req, res, path, url) {
    if (path === `${COCKPIT_ROOT}/accounts` && req.method === 'GET') {
      return send(res, 200, { revision: accountRevision, currentByTarget, accounts: [...accounts.values()].map(accountView) });
    }
    if (path === `${COCKPIT_ROOT}/accounts/snapshot` && req.method === 'POST') {
      const body = await bodyOf(req, readBody);
      if (!Array.isArray(body?.accounts)) return send(res, 400, errorBody('bad-request', 'accounts must be an array'));
      const next = new Map();
      for (const input of body.accounts) {
        const account = readAccount(input);
        if (!account) return send(res, 400, errorBody('bad-request', 'account id is required'));
        next.set(account.id, { ...accounts.get(account.id), ...account });
      }
      for (const [target, id] of Object.entries(currentByTarget)) {
        if (!next.has(id)) {
          delete currentByTarget[target];
          accountRevision += 1;
        }
      }
      accounts.clear();
      for (const [id, account] of next) accounts.set(id, account);
      return send(res, 200, { revision: accountRevision, currentByTarget, accounts: [...accounts.values()].map(accountView) });
    }
    const quotaMatch = path.match(new RegExp(`^${COCKPIT_ROOT}/accounts/([^/]+)/quota$`));
    if (quotaMatch && req.method === 'POST') {
      const id = decodeURIComponent(quotaMatch[1]);
      const account = accounts.get(id);
      if (!account) return send(res, 404, errorBody('account-not-found', 'account not found'));
      if (account.provider !== 'codex' && account.provider !== 'chatgpt') return send(res, 409, errorBody('unsupported-provider', 'wham/usage is only defined for Codex accounts'));
      const body = await bodyOf(req, readBody);
      let credential = typeof body?.accessToken === 'string' ? body.accessToken : undefined;
      if (!credential) return send(res, 400, errorBody('missing-credential', 'accessToken is required for this request'));
      try {
        const quota = await fetchCodexUsage({
          accessToken: credential,
          accountId: typeof body.accountId === 'string' ? body.accountId : account.accountId,
          fetchImpl,
          now,
        });
        account.quota = quota;
        account.quotaError = undefined;
        account.health = 'available';
        return send(res, 200, { account: accountView(account) });
      } catch (error) {
        if (error instanceof CockpitUsageHttpError) {
          account.quotaError = { code: error.code, status: error.status, detailCode: error.detailCode };
          account.health = error.code === 'rate-limited' ? 'cooldown' : 'error';
          return send(res, error.status >= 500 ? 502 : error.status, errorBody(error.code, 'Codex usage request failed', {
            status: error.status,
            detailCode: error.detailCode,
          }));
        }
        account.quotaError = { code: 'transport-failure' };
        account.health = 'error';
        return send(res, 502, errorBody('transport-failure', 'Codex usage request failed'));
      } finally {
        credential = undefined;
      }
    }
    const tokenMatch = path.match(new RegExp(`^${COCKPIT_ROOT}/accounts/([^/]+)/token/refresh$`));
    if (tokenMatch && req.method === 'POST') {
      const id = decodeURIComponent(tokenMatch[1]);
      const account = accounts.get(id);
      if (!account) return send(res, 404, errorBody('account-not-found', 'account not found'));
      if (!['codex', 'chatgpt'].includes(account.provider)) return send(res, 409, errorBody('unsupported-provider', 'Only Codex login renewal is supported'));
      const body = await bodyOf(req, readBody);
      let refreshToken = typeof body?.refreshToken === 'string' ? body.refreshToken : undefined;
      if (!refreshToken) return send(res, 400, errorBody('missing-refresh-credential', 'refreshToken is required for this request'));
      try {
        const tokens = await refreshCodexAccessToken({ refreshToken, fetchImpl, now });
        return send(res, 200, { tokens });
      } catch (error) {
        if (error instanceof CockpitUsageHttpError) {
          return send(res, error.status >= 500 ? 502 : error.status, errorBody(error.code, 'Codex token refresh failed', {
            status: error.status,
            detailCode: error.detailCode,
          }));
        }
        return send(res, 502, errorBody('transport-failure', 'Codex token refresh failed'));
      } finally {
        refreshToken = undefined;
      }
    }
    if (path === `${COCKPIT_ROOT}/accounts/switch` && req.method === 'POST') {
      const body = await bodyOf(req, readBody);
      const id = typeof body?.accountId === 'string' ? body.accountId : undefined;
      const target = typeof body?.target === 'string' && body.target.trim() ? body.target.trim() : undefined;
      if (!id || !target) return send(res, 400, errorBody('bad-request', 'accountId and target are required'));
      return lockFor(locks, target, async () => {
        if (!accounts.has(id)) return send(res, 404, errorBody('account-not-found', 'account not found'));
        if (body.expectedRevision !== undefined && body.expectedRevision !== accountRevision) {
          return send(res, 409, errorBody('revision-conflict', 'account revision changed', { revision: accountRevision }));
        }
        currentByTarget = { ...currentByTarget, [target]: id };
        accountRevision += 1;
        return send(res, 200, { revision: accountRevision, currentByTarget, account: accountView(accounts.get(id)) });
      });
    }
    if (path === `${COCKPIT_ROOT}/pools` && req.method === 'GET') {
      return send(res, 200, { pools: [...pools.values()] });
    }
    const poolMatch = path.match(new RegExp(`^${COCKPIT_ROOT}/pools/([^/]+)$`));
    if (poolMatch && req.method === 'POST') {
      const id = decodeURIComponent(poolMatch[1]);
      const body = await bodyOf(req, readBody);
      const accountIds = Array.isArray(body?.accountIds) ? body.accountIds.filter(item => typeof item === 'string') : [];
      const pool = {
        id,
        label: typeof body?.label === 'string' ? body.label : id,
        accountIds,
        priorityAccountIds: Array.isArray(body?.priorityAccountIds) ? body.priorityAccountIds.filter(item => typeof item === 'string') : [],
        routingStrategy: typeof body?.routingStrategy === 'string' ? body.routingStrategy : 'auto',
        quotaFloor: Number.isFinite(body?.quotaFloor) ? body.quotaFloor : 0,
      };
      pools.set(id, pool);
      return send(res, 200, pool);
    }
    if (path === `${COCKPIT_ROOT}/gateway/route` && req.method === 'POST') {
      const body = await bodyOf(req, readBody);
      const pool = pools.get(body?.poolId);
      if (!pool) return send(res, 404, errorBody('pool-not-found', 'pool not found'));
      const excludedIds = Array.isArray(body?.failedAccountIds)
        ? body.failedAccountIds.filter(item => typeof item === 'string')
        : [];
      const selected = selectPoolAccount(accounts, pool, { excludedIds });
      if (!selected.account) return send(res, 503, errorBody('pool-empty', 'no eligible account in pool'));
      return send(res, 200, {
        accountId: selected.account.id,
        candidates: selected.candidates.map(account => account.id),
        strategy: pool.routingStrategy,
      });
    }
    if (path === `${COCKPIT_ROOT}/wakeup/state` && req.method === 'GET') return send(res, 200, scheduler.snapshot());
    if (path === `${COCKPIT_ROOT}/wakeup/state` && req.method === 'POST') {
      const body = await bodyOf(req, readBody);
      try { return send(res, 200, scheduler.setState(body, body?.revision)); }
      catch (error) { return send(res, 409, errorBody(error.code ?? 'revision-conflict', error.message)); }
    }
    const wakeupMatch = path.match(new RegExp(`^${COCKPIT_ROOT}/wakeup/tasks/([^/]+)/(run|cancel)$`));
    if (wakeupMatch && req.method === 'POST') {
      const id = decodeURIComponent(wakeupMatch[1]);
      const body = wakeupMatch[2] === 'run' ? await bodyOf(req, readBody) : undefined;
      try {
        const result = wakeupMatch[2] === 'run' ? await scheduler.run(id, body ?? {}) : scheduler.cancel(id);
        return send(res, 200, result);
      } catch (error) {
        const status = error.code === 'task-not-found' ? 404 : 409;
        return send(res, status, errorBody(error.code ?? 'wakeup-failed', error.message));
      }
    }
    return false;
  }

  return { handle, dispose() {} };
}
