import test from 'node:test';
import assert from 'node:assert/strict';
import { resolve, join } from 'node:path';
import { pathToFileURL } from 'node:url';

// A file block makes projection walk the whole history; a bare-string
// content stored earlier crashed it with blocks.entries. createMessage
// normalizes at the source and projections tolerate pre-guard history.
let loaded;
async function api() {
  if (!loaded) {
    const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
    if (!prefix) throw new Error('Set DSH_TEST_PREFIX or DSH_PREFIX');
    loaded = import(pathToFileURL(join(resolve(prefix), 'node_modules/@deepseek-ai/dsh-llm/lib/index.js')));
  }
  return loaded;
}

test('createMessage wraps bare-string content', async () => {
  const { createToolResultMessage } = await api();
  const message = createToolResultMessage({ callId: 'c1', content: '工具结果', isError: false });
  assert.deepEqual(message.content, [{ type: 'text', text: '工具结果' }]);
});

test('projectFilesToText survives string content beside a file block', async () => {
  const { projectFilesToText, contentHasFile, contentHasImage } = await api();
  const messages = [
    { role: 'tool', content: '旧历史字符串' },
    { role: 'user', content: [{ type: 'file', attachment: { attachmentId: 'sha256:0123456789abcdef', name: '262项测试.md', bytes: 32768 } }] },
  ];
  assert.equal(contentHasFile(messages[0].content), false);
  assert.equal(contentHasImage(messages[0].content), false);
  const projected = projectFilesToText(messages, () => '/tmp/262项测试.md');
  assert.deepEqual(projected[0].content, [{ type: 'text', text: '旧历史字符串' }]);
  assert.equal(projected[1].content[0].type, 'text');
  assert.match(projected[1].content[0].text, /262项测试\.md/);
});
