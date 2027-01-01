import { spawn } from 'node:child_process';
import { existsSync, mkdirSync, realpathSync } from 'node:fs';
import { isAbsolute, join, parse, sep } from 'node:path';
import { AgentError } from './errors.js';

const inherited = /^(?:PATH|PATHEXT|SystemRoot|ComSpec|WINDIR|TEMP|TMP|TMPDIR|LANG|LC_\w+|TZ|TERM|USER|LOGNAME|SHELL|HOME|USERPROFILE|LOCALAPPDATA|APPDATA|PROGRAMFILES|PROGRAMFILES\(X86\)|SSL_CERT_FILE|SSL_CERT_DIR|ANDROID_ROOT|ANDROID_DATA|PREFIX|IS_SANDBOX|MCP_TOOL_TIMEOUT)$/i;
const ownKeys = {
  'acp:agy': ['GEMINI_API_KEY'],
  'acp:gemini': ['GEMINI_API_KEY', 'GOOGLE_API_KEY'],
  'acp:qwen': ['OPENAI_API_KEY'],
  'acp:dsh': ['DSH_HOME'],
};

export const secretName = /(?:api[-_ ]?key|access[-_ ]?key|token(?!s)|auth(?:orization)?$|password|passwd|credential|cookie|secret|private[-_ ]?key|密钥|秘钥|令牌)/i;
export const secretValue = /(?:\b(?:sk|msk)-[\w-]{8,}|\bBearer\s+\S+|(?:api[-_ ]?key|password|token|secret)\s*[:=]\s*\S+)/i;

export function requireAcp(required, available) {
  if (!Array.isArray(required) || required.some(k => typeof k !== 'string')) {
    throw new AgentError('bad-request', 'requireAcp must be an array of feature names');
  }
  if (required.some(k => available?.[k] !== true)) {
    throw new AgentError('unsupported', 'the agent did not negotiate all required ACP capabilities');
  }
}

const advertised = v => !!v && typeof v === 'object' && !Array.isArray(v);

// Optional strict mount namespace for callers requiring filesystem confinement.
// Never silently retry the launch outside it, including on PRoot.
function confined(file, args, cwd, home, dataRoot) {
  const bwrap = '/usr/bin/bwrap';
  if (process.platform !== 'linux' || !existsSync(bwrap) || !isAbsolute(file)) {
    throw new AgentError('unsupported', 'ACP filesystem sandbox is unavailable');
  }
  const project = realpathSync(cwd);
  const root = realpathSync(dataRoot);
  if (project === parse(project).root || root === project || root.startsWith(project + sep) || project.startsWith(root + sep)) {
    throw new AgentError('bad-request', 'select a project separate from the agent data directory');
  }
  const flags = ['--die-with-parent', '--unshare-all', '--share-net', '--proc', '/proc', '--dev', '/dev', '--tmpfs', '/tmp'];
  for (const path of ['/usr', '/bin', '/sbin', '/lib', '/lib64', '/etc/ssl', '/etc/resolv.conf', '/etc/hosts', '/etc/ld.so.cache']) {
    if (existsSync(path)) flags.push('--ro-bind', path, path);
  }
  flags.push('--bind', home, home, '--bind', project, project, '--chdir', project, '--', file, ...args);
  return [bwrap, flags];
}

export function acpPolicy(backendId, dataRoot, dataDir, required = [], logger) {
  const filesystem = required.includes('filesystem');
  const custom = backendId.startsWith('acp:custom-');
  const home = join(dataDir, 'home');
  return {
    filesystem,
    // Catalog processes start long after detection. Read current environment
    // bindings at launch, preserving the adapter's snapshot for live sessions.
    get base() {
      const base = {};
      for (const [name, value] of Object.entries(process.env)) {
        if (inherited.test(name) || ownKeys[backendId]?.includes(name)) base[name] = value;
      }
      if (custom || filesystem) {
        Object.assign(base, { HOME: home, USERPROFILE: home, APPDATA: home, LOCALAPPDATA: home,
          TMPDIR: home, TMP: home, TEMP: home, XDG_CONFIG_HOME: join(home, '.config'), XDG_CACHE_HOME: join(home, '.cache') });
      }
      return base;
    },
    negotiate({ protocolVersion, agentCapabilities: caps }) {
      const features = {
        protocolVersion,
        image: caps?.promptCapabilities?.image === true,
        list: advertised(caps?.sessionCapabilities?.list),
        load: caps?.loadSession === true,
        resume: advertised(caps?.sessionCapabilities?.resume) || caps?.loadSession === true,
        filesystem,
        terminal: false, readTextFile: false, writeTextFile: false,
      };
      requireAcp(required, features);
      return features;
    },
    spawn(file, args, options) {
      if (custom || filesystem) mkdirSync(home, { recursive: true, mode: 0o700 });
      if (filesystem) [file, args] = confined(file, args, options.cwd, home, dataRoot);
      const group = process.platform !== 'win32';
      const child = spawn(file, args, { ...options, shell: false, detached: group });
      // The adapter terminates the leader on close/timeout. Reap remaining
      // workers even when the leader exits spontaneously with pipes open.
      if (group && child.pid) child.once('exit', () => {
        try { process.kill(-child.pid, 'SIGKILL'); }
        catch (error) { if (error.code !== 'ESRCH') logger?.warn?.('ACP process group cleanup failed: ' + error.code); }
      });
      return child;
    },
  };
}
