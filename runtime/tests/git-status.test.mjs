// Git 状态:porcelain 解析计数/列表/分支,不是仓库明说,只读。
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { gitStatus, parseGitStatus } from '../bridge/dsh-go-bridge/lib/control/git-status.js';

test('解析分支、领先落后与分类计数', () => {
  const out = parseGitStatus([
    '## main...origin/main [ahead 2, behind 1]',
    ' M app/lib/a.dart',
    'M  app/lib/b.dart',
    'A  app/lib/c.dart',
    ' D app/lib/d.dart',
    'R  old.dart -> new.dart',
    '?? notes.md',
    'UU conflict.dart',
    '!! ignored.log',
    '',
  ].join('\n'));
  assert.equal(out.isRepo, true);
  assert.equal(out.branch, 'main');
  assert.equal(out.ahead, 2);
  assert.equal(out.behind, 1);
  assert.deepEqual(out.counts, { modified: 2, added: 1, deleted: 1, renamed: 1, untracked: 1, conflicted: 1 });
  assert.equal(out.total, 7);
  const renamed = out.files.find((f) => f.category === 'renamed');
  assert.equal(renamed.path, 'new.dart');
  assert.equal(renamed.origPath, 'old.dart');
});

test('干净仓库与无提交分支', () => {
  const clean = parseGitStatus('## main...origin/main\n');
  assert.equal(clean.total, 0);
  assert.equal(clean.branch, 'main');
  const fresh = parseGitStatus('## No commits yet on main\n?? a.txt\n');
  assert.equal(fresh.branch, 'main');
  assert.equal(fresh.counts.untracked, 1);
});

test('不是仓库明说,相对路径拒绝', async () => {
  const exec = (cmd, args, opts, cb) => {
    assert.equal(cmd, 'git');
    assert.deepEqual(args.slice(0, 2), ['-C', '/tmp/x']);
    cb(Object.assign(new Error('exit 128'), { code: 128 }), '', 'fatal: not a git repository (or any of the parent directories): .git');
  };
  assert.deepEqual(await gitStatus({ path: '/tmp/x' }, { exec }), { isRepo: false, path: '/tmp/x' });
  await assert.rejects(() => gitStatus({ path: 'relative/dir' }, { exec }), /绝对路径/);
  await assert.rejects(() => gitStatus({}, { exec }), /绝对路径/);
});

test('宿主没 git 明说', async () => {
  const exec = (cmd, args, opts, cb) => cb(Object.assign(new Error('spawn git ENOENT'), { code: 'ENOENT' }), '', '');
  await assert.rejects(() => gitStatus({ path: '/tmp/x' }, { exec }), /没有 git/);
});
