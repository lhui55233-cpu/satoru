// Unknown quota is not 100%: it only passes a zero floor and sorts last,
// so a quota floor never routes to an account whose quota was never read.
function remaining(account) {
  const quota = account?.quota?.rateLimit;
  const primary = quota?.primaryWindow?.remainingPercent;
  const secondary = quota?.secondaryWindow?.remainingPercent;
  const values = [primary, secondary].filter(value => Number.isFinite(value));
  return values.length === 0 ? undefined : Math.min(...values);
}

function enabled(account) {
  return account && account.disabled !== true && account.quotaError?.code !== 'forbidden'
    && !['cooldown', 'error', 'forbidden', 'auth-required'].includes(account.health);
}

export function eligiblePoolAccounts(accounts, pool, { excludedIds = [] } = {}) {
  const ids = Array.isArray(pool?.accountIds) ? pool.accountIds : [];
  const floor = Number.isFinite(pool?.quotaFloor) ? pool.quotaFloor : 0;
  const excluded = new Set(excludedIds);
  return ids
    .filter(id => !excluded.has(id))
    .map(id => accounts.get(id))
    .filter(account => enabled(account) && (remaining(account) ?? (floor > 0 ? -1 : floor)) >= floor);
}

export function selectPoolAccount(accounts, pool, { random = Math.random, excludedIds = [] } = {}) {
  const eligible = eligiblePoolAccounts(accounts, pool, { excludedIds });
  if (eligible.length === 0) return { account: undefined, candidates: [] };
  const strategy = pool?.routingStrategy ?? 'auto';
  if (strategy === 'single_account') {
    const preferred = pool.priorityAccountIds?.find(id => eligible.some(account => account.id === id));
    return { account: eligible.find(account => account.id === preferred) ?? eligible[0], candidates: eligible };
  }
  if (strategy === 'random') {
    return { account: eligible[Math.floor(random() * eligible.length)], candidates: eligible };
  }
  const ranked = [...eligible].sort((a, b) => {
    const priorityA = pool.priorityAccountIds?.indexOf(a.id) ?? -1;
    const priorityB = pool.priorityAccountIds?.indexOf(b.id) ?? -1;
    if (priorityA >= 0 || priorityB >= 0) return (priorityA < 0 ? Infinity : priorityA) - (priorityB < 0 ? Infinity : priorityB);
    return (remaining(b) ?? -1) - (remaining(a) ?? -1);
  });
  return { account: ranked[0], candidates: ranked };
}
