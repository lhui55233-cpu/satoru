// The bundled guide and the tool description share a single contract.
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { SIDE_CHAT_GUIDE } from '../runtime/bridge/dsh-go-bridge/lib/control/dsh-control.js';

const name = 'satoru-side-chat';
const dir = new URL(`../app/assets/skills/${name}/`, import.meta.url);
const manifest = { name, files: { 'SKILL.md': 'SKILL.md' } };
const guide = `---
name: ${name}
description: 在 Satoru 中选择旁聊或子代理，派发任务并把结论带回主对话。
---

# 旁聊派活

用 dsh_control 的 create_session 动作。标题写任务名，任务说明写清目标、必要上下文和验收条件。等旁聊回传结果后，再向主对话汇报完成情况。

${SIDE_CHAT_GUIDE}
`;

for (const [file, text] of [['SKILL.md', guide], ['manifest.json', JSON.stringify(manifest, null, 2) + '\n']]) {
  const path = new URL(file, dir);
  if (process.argv.includes('--check')) {
    if (readFileSync(path, 'utf8') !== text) throw new Error(`Stale ${name}/${file}`);
  } else {
    mkdirSync(dir, { recursive: true });
    writeFileSync(path, text);
  }
}
