// Git 状态(只读):壳的工作区页经 POST /dsh-go/v1/git-status {path} 问,
// 桥在宿主上跑 git status --porcelain 解析回计数与文件列表。不做提交、
// 推送、暂存任何写操作;不是仓库就明说不是仓库。
import { execFile } from 'node:child_process';
import { isAbsolute } from 'node:path';

export const GIT_STATUS_MAX_FILES = 200;

const CATEGORIES = ['modified', 'added', 'deleted', 'renamed', 'untracked', 'conflicted'];

function categoryOf(x, y) {
  if (x === '?' && y === '?') return 'untracked';
  if (x === 'U' || y === 'U' || (x === 'A' && y === 'A') || (x === 'D' && y === 'D')) return 'conflicted';
  if (x === 'R' || y === 'R') return 'renamed';
  if (x === 'A' || y === 'A') return 'added';
  if (x === 'D' || y === 'D') return 'deleted';
  return 'modified';
}

/** `git status --porcelain=v1 -b` 输出 → 分支、领先/落后、分类计数、文件列表。 */
export function parseGitStatus(text) {
  const counts = Object.fromEntries(CATEGORIES.map((c) => [c, 0]));
  const files = [];
  let branch = null;
  let ahead = 0;
  let behind = 0;
  let total = 0;
  for (const line of String(text ?? '').split('\n')) {
    if (line.startsWith('## ')) {
      const head = line.slice(3).trim();
      const bracket = head.match(/\[([^\]]*)\]\s*$/);
      if (bracket) {
        ahead = Number(bracket[1].match(/ahead (\d+)/)?.[1] ?? 0);
        behind = Number(bracket[1].match(/behind (\d+)/)?.[1] ?? 0);
      }
      const name = head.replace(/\s*\[[^\]]*\]\s*$/, '').split('...')[0].trim();
      branch = name === 'HEAD (no branch)' || name.startsWith('No commits yet on ')
        ? name.replace('No commits yet on ', '')
        : name || null;
      continue;
    }
    if (line.length < 4 || line[2] !== ' ') continue;
    const [x, y] = line;
    if (x === '!' && y === '!') continue;
    const rest = line.slice(3);
    const arrow = rest.indexOf(' -> ');
    const category = categoryOf(x, y);
    counts[category] += 1;
    total += 1;
    if (files.length < GIT_STATUS_MAX_FILES) {
      files.push({
        status: `${x}${y}`,
        category,
        path: arrow >= 0 ? rest.slice(arrow + 4) : rest,
        ...(arrow >= 0 ? { origPath: rest.slice(0, arrow) } : {}),
      });
    }
  }
  return { isRepo: true, branch, ahead, behind, counts, total, files, truncated: total > files.length };
}

function runGit(path, exec) {
  return new Promise((resolve, reject) => {
    exec(
      'git',
      ['-C', path, 'status', '--porcelain=v1', '-b', '--untracked-files=normal'],
      { timeout: 10000, maxBuffer: 4 * 1024 * 1024, windowsHide: true },
      (error, stdout, stderr) => {
        if (!error) return resolve(String(stdout ?? ''));
        const errText = String(stderr ?? '');
        if (/not a git repository/i.test(errText)) return resolve(null);
        if (error.code === 'ENOENT') return reject(new Error('宿主上没有 git,看不了 Git 状态'));
        if (error.killed) return reject(new Error('git status 超时了'));
        reject(new Error(`git status 失败:${errText.trim().split('\n')[0] || error.message}`));
      },
    );
  });
}

/** [body] 是 {path};路径必须是宿主上的绝对路径。不是仓库返回 {isRepo:false}。 */
export async function gitStatus(body, { exec = execFile } = {}) {
  const path = typeof body?.path === 'string' ? body.path.trim() : '';
  if (!path || path.length > 4096 || path.includes('\0') || !isAbsolute(path)) {
    throw new Error('git-status 需要工作区的绝对路径');
  }
  const out = await runGit(path, exec);
  if (out === null) return { isRepo: false, path };
  return { ...parseGitStatus(out), path };
}
