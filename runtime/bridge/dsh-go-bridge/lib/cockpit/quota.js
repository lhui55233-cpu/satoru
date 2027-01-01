export const COCKPIT_CODEX_USAGE_URL = 'https://chatgpt.com/backend-api/wham/usage';
export const COCKPIT_CODEX_TOKEN_URL = 'https://auth.openai.com/oauth/token';
const COCKPIT_CODEX_CLIENT_ID = 'app_EMoamEEZ73f0CkXaXp7hrann';

export class CockpitUsageHttpError extends Error {
  constructor(status, code, detailCode) {
    super(`Codex usage request failed with HTTP ${status}`);
    this.name = 'CockpitUsageHttpError';
    this.status = status;
    this.code = code;
    this.detailCode = detailCode;
  }
}

function decodeJwtPayload(token) {
  const parts = typeof token === 'string' ? token.split('.') : [];
  if (parts.length < 2) return undefined;
  try {
    const text = Buffer.from(parts[1], 'base64url').toString('utf8');
    const value = JSON.parse(text);
    return value && typeof value === 'object' ? value : undefined;
  } catch {
    return undefined;
  }
}

export function accountIdFromAccessToken(token) {
  const auth = decodeJwtPayload(token)?.['https://api.openai.com/auth'];
  if (!auth || typeof auth !== 'object') return undefined;
  for (const key of ['chatgpt_account_id', 'account_id']) {
    if (typeof auth[key] === 'string' && auth[key].trim()) return auth[key].trim();
  }
  return undefined;
}

function detailCode(body) {
  if (!body || typeof body !== 'object') return undefined;
  if (typeof body.detail?.code === 'string') return body.detail.code;
  if (typeof body.error?.code === 'string') return body.error.code;
  if (typeof body.code === 'string') return body.code;
  return undefined;
}

export function classifyUsageFailure(status, body) {
  const code = detailCode(body);
  if (status === 401) return { code: 'auth-required', detailCode: code };
  if (status === 403) return { code: 'forbidden', detailCode: code };
  if (status === 429) return { code: 'rate-limited', detailCode: code };
  if (status >= 500) return { code: 'upstream-failure', detailCode: code };
  return { code: 'upstream-http', detailCode: code };
}

function windowView(window, nowMs) {
  if (!Number.isFinite(window?.used_percent)) return undefined;
  const used = Math.max(0, Math.min(100, Math.trunc(window.used_percent)));
  const seconds = Number.isFinite(window.limit_window_seconds) && window.limit_window_seconds > 0
    ? Math.trunc(window.limit_window_seconds)
    : undefined;
  let resetAt = Number.isFinite(window.reset_at) ? Math.trunc(window.reset_at) : undefined;
  if (resetAt === undefined && Number.isFinite(window.reset_after_seconds) && window.reset_after_seconds >= 0) {
    resetAt = Math.trunc(nowMs / 1000) + Math.trunc(window.reset_after_seconds);
  }
  return {
    usedPercent: used,
    remainingPercent: 100 - used,
    windowMinutes: seconds === undefined ? undefined : Math.ceil(seconds / 60),
    resetAt,
  };
}

export function normalizeCodexUsage(body, nowMs = Date.now()) {
  const rateLimit = body?.rate_limit && typeof body.rate_limit === 'object' ? body.rate_limit : undefined;
  const codeReview = body?.code_review_rate_limit && typeof body.code_review_rate_limit === 'object'
    ? body.code_review_rate_limit
    : undefined;
  return {
    planType: typeof body?.plan_type === 'string' ? body.plan_type : undefined,
    rateLimit: rateLimit == null ? undefined : {
      allowed: typeof rateLimit.allowed === 'boolean' ? rateLimit.allowed : undefined,
      limitReached: typeof rateLimit.limit_reached === 'boolean' ? rateLimit.limit_reached : undefined,
      primaryWindow: windowView(rateLimit.primary_window, nowMs),
      secondaryWindow: windowView(rateLimit.secondary_window, nowMs),
    },
    codeReviewRateLimit: codeReview == null ? undefined : {
      allowed: typeof codeReview.allowed === 'boolean' ? codeReview.allowed : undefined,
      limitReached: typeof codeReview.limit_reached === 'boolean' ? codeReview.limit_reached : undefined,
      primaryWindow: windowView(codeReview.primary_window, nowMs),
      secondaryWindow: windowView(codeReview.secondary_window, nowMs),
    },
    fetchedAt: Math.trunc(nowMs / 1000),
  };
}

export async function fetchCodexUsage({ accessToken, accountId, fetchImpl = fetch, now = Date.now }) {
  if (typeof accessToken !== 'string' || accessToken.trim() === '') {
    throw new CockpitUsageHttpError(400, 'missing-credential');
  }
  const headers = {
    Authorization: `Bearer ${accessToken}`,
    Accept: 'application/json',
  };
  const headerAccountId = typeof accountId === 'string' && accountId.trim()
    ? accountId.trim()
    : accountIdFromAccessToken(accessToken);
  if (headerAccountId) headers['ChatGPT-Account-Id'] = headerAccountId;
  const response = await fetchImpl(COCKPIT_CODEX_USAGE_URL, { method: 'GET', headers });
  const text = await response.text();
  let body;
  try { body = text === '' ? undefined : JSON.parse(text); } catch { body = undefined; }
  if (!response.ok) {
    const failure = classifyUsageFailure(response.status, body);
    throw new CockpitUsageHttpError(response.status, failure.code, failure.detailCode);
  }
  if (!body || typeof body !== 'object' || Array.isArray(body)) {
    throw new CockpitUsageHttpError(502, 'invalid-upstream-payload');
  }
  return normalizeCodexUsage(body, now());
}

export async function refreshCodexAccessToken({ refreshToken, fetchImpl = fetch, now = Date.now }) {
  if (typeof refreshToken !== 'string' || refreshToken.trim() === '') {
    throw new CockpitUsageHttpError(400, 'missing-refresh-credential');
  }
  const response = await fetchImpl(COCKPIT_CODEX_TOKEN_URL, {
    method: 'POST',
    headers: {
      Accept: 'application/json',
      'Content-Type': 'application/json',
      originator: 'Codex Desktop',
      'User-Agent': 'Codex Desktop',
    },
    body: JSON.stringify({
      client_id: COCKPIT_CODEX_CLIENT_ID,
      grant_type: 'refresh_token',
      refresh_token: refreshToken,
    }),
  });
  const text = await response.text();
  let body;
  try { body = text === '' ? undefined : JSON.parse(text); } catch { body = undefined; }
  if (!response.ok) {
    const failure = classifyUsageFailure(response.status, body);
    throw new CockpitUsageHttpError(response.status, `token-${failure.code}`, detailCode(body));
  }
  const accessToken = typeof body?.access_token === 'string' ? body.access_token : undefined;
  if (!accessToken) throw new CockpitUsageHttpError(502, 'invalid-token-payload');
  return {
    accessToken,
    refreshToken: typeof body.refresh_token === 'string' && body.refresh_token ? body.refresh_token : refreshToken,
    ...(Number.isFinite(body.expires_in) && body.expires_in > 0 ? { expiresAt: now() + body.expires_in * 1000 } : {}),
    ...(typeof body.id_token === 'string' && body.id_token ? { idToken: body.id_token } : {}),
  };
}
