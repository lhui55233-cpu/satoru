// file_push / file_pull:素材交换箱。AI 只能读写专属目录
// (SATORU_DROP_DIR 或 ~/Satoru_Drop)里的相对路径,绝对路径、..、
// 符号链接越界一律拒绝;目录外文件不读不写。
import { lstatSync, mkdirSync, readFileSync, readdirSync, realpathSync, renameSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, isAbsolute, join, relative, resolve, sep } from 'node:path';

export const FILE_DROP_MAX_BYTES = 4 * 1024 * 1024;

export function fileDropRoot(env = process.env) {
  const custom = env.SATORU_DROP_DIR?.trim();
  return resolve(custom || join(homedir(), 'Satoru_Drop'));
}

function ensureRoot(root) {
  mkdirSync(root, { recursive: true });
  return realpathSync(root);
}

function inside(rootReal, target) {
  const rel = relative(rootReal, target);
  return rel === '' || (!rel.startsWith(`..${sep}`) && rel !== '..' && !isAbsolute(rel));
}

/** 校验箱内相对名;返回规范化相对路径,非法抛错。 */
export function parseDropName(name) {
  if (typeof name !== 'string' || name.trim() === '' || name.length > 512 || name.includes('\0')) {
    throw new Error('file_drop: name 必须是箱内相对路径,如 笔记.md 或 素材/图.png');
  }
  const raw = name.trim().replaceAll('\\', '/');
  if (raw.startsWith('/') || /^[A-Za-z]:/.test(raw)) {
    throw new Error('file_drop: 不许绝对路径,只能用素材箱内的相对路径');
  }
  const parts = raw.split('/');
  if (parts.some((p) => p === '' || p === '.' || p === '..')) {
    throw new Error('file_drop: 路径不许含空段、. 或 ..,不能越出素材箱');
  }
  return parts.join('/');
}

function targetFor(rootReal, rel) {
  const target = resolve(rootReal, ...rel.split('/'));
  if (!inside(rootReal, target) || target === rootReal) {
    throw new Error('file_drop: 路径越出素材箱,已拒绝');
  }
  return target;
}

/** 已存在的最近祖先 realpath 必须在箱内,堵符号链接目录越界。 */
function checkAncestors(rootReal, target) {
  let cur = dirname(target);
  while (true) {
    try {
      const real = realpathSync(cur);
      if (!inside(rootReal, real)) throw new Error('file_drop: 路径经符号链接越出素材箱,已拒绝');
      return;
    } catch (err) {
      if (err?.code !== 'ENOENT') throw err;
      if (cur === rootReal) return;
      cur = dirname(cur);
    }
  }
}

export function filePush(args, { root = fileDropRoot() } = {}) {
  const rel = parseDropName(args?.name);
  const hasContent = typeof args?.content === 'string';
  const hasBase64 = typeof args?.bodyBase64 === 'string' && args.bodyBase64 !== '';
  if (hasContent === hasBase64) {
    throw new Error('file_push: content(文本)与 bodyBase64(二进制)二选一');
  }
  const bytes = hasContent ? Buffer.from(args.content, 'utf8') : Buffer.from(args.bodyBase64, 'base64');
  if (bytes.length === 0 || bytes.length > FILE_DROP_MAX_BYTES) {
    throw new Error(`file_push: 文件须为 1..${FILE_DROP_MAX_BYTES} 字节(4 MiB)`);
  }
  const rootReal = ensureRoot(root);
  const target = targetFor(rootReal, rel);
  checkAncestors(rootReal, target);
  mkdirSync(dirname(target), { recursive: true });
  checkAncestors(rootReal, target);
  try {
    const st = lstatSync(target);
    if (st.isSymbolicLink()) throw new Error('file_push: 目标是符号链接,已拒绝');
    if (!st.isFile()) throw new Error('file_push: 目标不是文件,已拒绝');
    if (args?.overwrite !== true) throw new Error(`file_push: 素材箱里已有 ${rel},要覆盖传 overwrite:true`);
  } catch (err) {
    if (err?.code !== 'ENOENT') throw err;
  }
  const tmp = join(dirname(target), `.satoru-drop-${process.pid}-${Date.now()}.tmp`);
  try {
    writeFileSync(tmp, bytes, { flag: 'wx' });
    renameSync(tmp, target);
  } catch (err) {
    rmSync(tmp, { force: true });
    throw err;
  }
  return `已存入素材箱:${rel}(${bytes.length} 字节,${target})`;
}

/** 箱内文件清单(递归,最多 200 条);符号链接不列。文件页入口用。 */
export function listDropEntries({ root = fileDropRoot() } = {}) {
  const rootReal = ensureRoot(root);
  const entries = [];
  const walk = (dir, prefix) => {
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
      if (entries.length >= 200) return;
      const rel = prefix ? `${prefix}/${entry.name}` : entry.name;
      if (entry.isDirectory()) walk(join(dir, entry.name), rel);
      else if (entry.isFile()) {
        const st = statSync(join(dir, entry.name));
        entries.push({ name: rel, size: st.size, modified: Math.round(st.mtimeMs) });
      }
    }
  };
  walk(rootReal, '');
  entries.sort((a, b) => a.name.localeCompare(b.name));
  return { root: rootReal, entries };
}

function listDrop(rootReal) {
  const { entries } = listDropEntries({ root: rootReal });
  return entries.length
    ? `素材箱 ${rootReal} 里有:\n${entries.map((e) => `${e.name}(${e.size} 字节)`).join('\n')}`
    : `素材箱 ${rootReal} 是空的。把素材放进这个目录,再用 file_pull {name} 取。`;
}

/** 读箱内一个文件:文本给 text,二进制给 bodyBase64。校验与 file_pull 同一套。 */
export function readDropEntry(args, { root = fileDropRoot() } = {}) {
  const rootReal = ensureRoot(root);
  const rel = parseDropName(args?.name);
  const target = targetFor(rootReal, rel);
  let st;
  try {
    st = lstatSync(target);
  } catch {
    throw new Error(`file_pull: 素材箱里没有 ${rel};不带 name 调用可看清单`);
  }
  if (st.isSymbolicLink() || !inside(rootReal, realpathSync(target))) {
    throw new Error('file_pull: 路径经符号链接越出素材箱,已拒绝');
  }
  if (!st.isFile()) throw new Error(`file_pull: ${rel} 不是文件`);
  if (st.size > FILE_DROP_MAX_BYTES) {
    throw new Error(`file_pull: ${rel} 有 ${st.size} 字节,超过 4 MiB 上限,取不了`);
  }
  const bytes = readFileSync(target);
  const base = { name: rel, size: bytes.length, modified: Math.round(st.mtimeMs) };
  const text = bytes.toString('utf8');
  if (!bytes.includes(0) && Buffer.from(text, 'utf8').equals(bytes)) return { ...base, text };
  return { ...base, bodyBase64: bytes.toString('base64') };
}

export function filePull(args, { root = fileDropRoot() } = {}) {
  if (args?.name === undefined || args?.name === '') return listDrop(ensureRoot(root));
  const entry = readDropEntry(args, { root });
  if (entry.text !== undefined) return entry.text;
  return `[二进制文件 ${entry.name},${entry.size} 字节,base64]\n${entry.bodyBase64}`;
}

const PUSH_DESC = [
  'Save a finished file into the locked material drop box (~/Satoru_Drop, or SATORU_DROP_DIR).',
  'name is a relative path inside the box only — absolute paths, .. and symlinks out are refused;',
  'nothing outside the box is read or written. Give content for text or bodyBase64 for binary (max 4 MiB).',
  'Existing files need overwrite:true.',
].join(' ');
const PULL_DESC = [
  'Read a material file from the locked drop box (~/Satoru_Drop, or SATORU_DROP_DIR) by relative name;',
  'call without name to list what is in the box. Absolute paths, .. and symlinks out are refused (max 4 MiB).',
].join(' ');

/** 与 dsh_control 同一注册缝:普通会话才有,子代理/伙伴会话不注册。 */
export function mountFileDrop(ctx, { skips = () => false, root } = {}) {
  ctx.on('agent/created', ({ agent }) => {
    if (agent.session.header.origin === 'subagent' || skips(agent)) return;
    agent.ctx.plugin({
      name: 'satoru-file-drop',
      inject: ['tools'],
      apply(scope) {
        scope.tools.register({
          name: 'file_push',
          host: 'independent',
          description: PUSH_DESC,
          parameters: {
            type: 'object',
            properties: {
              name: { type: 'string' },
              content: { type: 'string' },
              bodyBase64: { type: 'string' },
              overwrite: { type: 'boolean' },
            },
            required: ['name'],
          },
          output: { schema: { type: 'string' }, render: (_args, value) => [{ type: 'text', text: value }] },
          isConcurrencySafe: () => false,
          async execute(args) { return filePush(args, { root }); },
        });
        scope.tools.register({
          name: 'file_pull',
          host: 'independent',
          description: PULL_DESC,
          parameters: {
            type: 'object',
            properties: { name: { type: 'string' } },
          },
          output: { schema: { type: 'string' }, render: (_args, value) => [{ type: 'text', text: value }] },
          isConcurrencySafe: () => true,
          async execute(args) { return filePull(args, { root }); },
        });
      },
    });
  });
}
