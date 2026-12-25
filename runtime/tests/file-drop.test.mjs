// 素材交换箱:锁死专属目录,绝对路径/.. /符号链接越界全拒。
import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, symlinkSync, writeFileSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { filePull, filePush, listDropEntries, mountFileDrop, parseDropName, readDropEntry } from '../bridge/dsh-go-bridge/lib/control/file-drop.js';

function box() {
  const base = mkdtempSync(join(tmpdir(), 'satoru-drop-'));
  return { base, root: join(base, 'box') };
}

test('push/pull 往返,子目录与清单', () => {
  const { root } = box();
  assert.match(filePull({}, { root }), /是空的/);
  assert.match(filePush({ name: '素材/笔记.md', content: '你好' }, { root }), /已存入素材箱:素材\/笔记\.md/);
  assert.equal(filePull({ name: '素材/笔记.md' }, { root }), '你好');
  assert.match(filePull({}, { root }), /素材\/笔记\.md/);
  const bin = Buffer.from([0, 1, 2, 255]).toString('base64');
  filePush({ name: 'a.bin', bodyBase64: bin }, { root });
  assert.match(filePull({ name: 'a.bin' }, { root }), /base64/);
});

test('已有文件不覆盖,overwrite 才覆盖', () => {
  const { root } = box();
  filePush({ name: 'a.txt', content: '1' }, { root });
  assert.throws(() => filePush({ name: 'a.txt', content: '2' }, { root }), /已有/);
  filePush({ name: 'a.txt', content: '2', overwrite: true }, { root });
  assert.equal(filePull({ name: 'a.txt' }, { root }), '2');
});

test('绝对路径、..、盘符全拒,箱外不落文件', () => {
  const { base, root } = box();
  for (const name of ['/etc/passwd', '../evil.txt', 'a/../../evil.txt', 'C:\\evil.txt', '', '.', 'a//b']) {
    assert.throws(() => parseDropName(name), /file_drop/, name);
    assert.throws(() => filePush({ name, content: 'x' }, { root }), /file_drop/, name);
    if (name !== '') assert.throws(() => filePull({ name }, { root }), /file_drop|没有/, name);
  }
  assert.equal(existsSync(join(base, 'evil.txt')), false);
});

test('符号链接目录与文件越界全拒', () => {
  const { base, root } = box();
  mkdirSync(root, { recursive: true });
  writeFileSync(join(base, 'secret.txt'), 'secret');
  symlinkSync(base, join(root, 'link'));
  symlinkSync(join(base, 'secret.txt'), join(root, 'link.txt'));
  assert.throws(() => filePush({ name: 'link/evil.txt', content: 'x' }, { root }), /符号链接/);
  assert.throws(() => filePush({ name: 'link.txt', content: 'x', overwrite: true }, { root }), /符号链接/);
  assert.throws(() => filePull({ name: 'link/secret.txt' }, { root }), /符号链接/);
  assert.throws(() => filePull({ name: 'link.txt' }, { root }), /符号链接/);
  assert.equal(existsSync(join(base, 'evil.txt')), false);
});

test('content 与 bodyBase64 二选一,超限拒', () => {
  const { root } = box();
  assert.throws(() => filePush({ name: 'a.txt' }, { root }), /二选一/);
  assert.throws(() => filePush({ name: 'a.txt', content: 'x', bodyBase64: 'eA==' }, { root }), /二选一/);
  assert.throws(() => filePush({ name: 'a.txt', content: 'x'.repeat(4 * 1024 * 1024 + 1) }, { root }), /4 MiB/);
});

test('普通会话注册两工具,子代理不注册', async () => {
  const { root } = box();
  const handlers = {};
  const ctx = { on: (name, fn) => { handlers[name] = fn; } };
  mountFileDrop(ctx, { root });
  const mk = (origin) => {
    const registered = [];
    return {
      registered,
      session: { header: { origin } },
      ctx: { plugin: ({ apply }) => apply({ tools: { register: (t) => registered.push(t) } }) },
    };
  };
  const agent = mk(undefined);
  handlers['agent/created']({ agent });
  assert.deepEqual(agent.registered.map((t) => t.name), ['file_push', 'file_pull']);
  await agent.registered[0].execute({ name: 'x.txt', content: 'hi' });
  assert.equal(await agent.registered[1].execute({ name: 'x.txt' }), 'hi');
  const sub = mk('subagent');
  handlers['agent/created']({ agent: sub });
  assert.equal(sub.registered.length, 0);
});

test('文件页结构化清单与读取,越界仍拒', () => {
  const { base, root } = box();
  filePush({ name: '素材/笔记.md', content: '你好' }, { root });
  const bin = Buffer.from([0, 1, 2, 255]).toString('base64');
  filePush({ name: 'a.bin', bodyBase64: bin }, { root });
  writeFileSync(join(base, 'secret.txt'), 'secret');
  symlinkSync(join(base, 'secret.txt'), join(root, 'link.txt'));
  const { entries } = listDropEntries({ root });
  assert.deepEqual(entries.map((e) => e.name), ['a.bin', '素材/笔记.md']);
  assert.equal(entries[1].size, Buffer.byteLength('你好'));
  assert.ok(entries[1].modified > 0);
  assert.equal(readDropEntry({ name: '素材/笔记.md' }, { root }).text, '你好');
  assert.equal(readDropEntry({ name: 'a.bin' }, { root }).bodyBase64, bin);
  assert.throws(() => readDropEntry({ name: '../secret.txt' }, { root }), /file_drop/);
  assert.throws(() => readDropEntry({ name: 'link.txt' }, { root }), /符号链接/);
});
