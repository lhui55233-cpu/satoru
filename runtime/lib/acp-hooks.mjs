// Keep the host policy out of the generated dsh-TUI bundle. Fail a refresh
// if upstream moves a hook instead of silently running an unguarded adapter.
export function acpHooks(source) {
  function hook(from, to, count = 1) {
    if (source.split(from).length !== count + 1) throw new Error('ACP integration point changed: ' + from);
    source = source.replaceAll(from, to);
  }
  hook('this.child = spawn2(file, args, {', 'this.child = (launch.acp?.spawn ?? spawn2)(file, args, {');
  hook('const launch = { command: resolved, args: spec.args, cwd: host.cwd,',
    'const launch = { acp: host.acp, command: resolved, args: spec.args, cwd: host.cwd,');
  hook('const launch = { command, args: spec.args, cwd,',
    'const launch = { acp: host.acp, command, args: spec.args, cwd,');
  hook('return openAgyAuthenticationProcess({ command, args: spec.args,',
    'return openAgyAuthenticationProcess({ acp: host.acp, command, args: spec.args,');
  hook('init = await initialize(connection);\n    discovery.init = init;',
    'init = await initialize(connection);\n    host.acp?.negotiate(init);\n    discovery.init = init;');
  hook('const candidateInit = await initialize(candidate);',
    'const candidateInit = await initialize(candidate);\n        host.acp?.negotiate(candidateInit);');
  hook('const allow = config.bypassed ?', 'const allow = !host.acp && config.bypassed ?');
  hook('native: {},\n    // Startup confirms which servers',
    'native: {},\n    get acp() { return host.acp?.negotiate(init); },\n    // Startup confirms which servers');
  hook('normalizeEnv(process.env, launch.env)', 'normalizeEnv(launch.acp?.base ?? process.env, launch.env)');
  hook('const env = { ...process.env, ...launch.env };', 'const env = { ...(launch.acp?.base ?? process.env), ...launch.env };');
  hook('function snapshotLaunchEnv(overlay) {\n  const merged = normalizeEnv(process.env, overlay);',
    'function snapshotLaunchEnv(overlay, acp) {\n  const merged = normalizeEnv(acp?.base ?? process.env, overlay);');
  for (const name of ['selectedLaunch', 'next']) {
    hook('snapshotLaunchEnv(' + name + '.env)', 'snapshotLaunchEnv(' + name + '.env, host.acp)');
  }
  hook('const withHost = host.env === void 0 ? normalizeEnv(process.env) : normalizeEnv(process.env, host.env);',
    'const withHost = normalizeEnv(host.acp?.base ?? process.env, host.env);');
  // Version probing launches an executable too. A strict open must not
  // probe outside the mount namespace before the real child starts.
  hook('if (detected?.command !== command && spec.versionArgs !== void 0)',
    'if (!host.acp?.filesystem && detected?.command !== command && spec.versionArgs !== void 0)');
  return Buffer.from(source);
}
