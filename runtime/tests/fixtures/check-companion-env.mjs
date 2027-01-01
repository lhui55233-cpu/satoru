// The task suite needs real local locking and directory sync semantics.
import {readFile, statfs, access} from 'node:fs/promises';
import {constants} from 'node:fs';
import {tmpdir} from 'node:os';
import {join, resolve} from 'node:path';
import {createHash} from 'node:crypto';

const pins = JSON.parse(await readFile(new URL('companion-task-source-pins.json', import.meta.url))).engine030.sources;
for (const key of ['COMPANION_TASK_HARNESS', 'COMPANION_TASK_STORAGE_HARNESS']) {
  const root = process.env[key];
  if (!root) throw new Error('Not run: prepare the whole-module fixture for ' + key);
  const evidence = JSON.parse(await readFile(join(root, 'source-evidence.json')));
  const required = key === 'COMPANION_TASK_HARNESS' ? pins :
    Object.fromEntries(Object.entries(pins).filter(([path]) => /\/(?:cordis|dsh-storage[^/]*|dsh-atomic-write)\//.test(path)));
  for (const [path, hash] of Object.entries(required)) {
    const data = await readFile(join(evidence.prefix, 'node_modules', path));
    if (hash !== evidence.sources[path] || hash !== createHash('sha256').update(data).digest('hex')) {
      throw new Error('Not run: mismatched fixture ' + path);
    }
  }
  await access(join(root, 'companion/task-store.js'));
  console.log(key, 'verified');
}

for (const root of new Set([tmpdir(), process.env.DSH_COMPANION_TASK_IO_ROOT ?? tmpdir()])) {
  const type = (await statfs(resolve(root), {bigint:true})).type;
  await access(root, constants.W_OK);
  if (process.platform !== 'linux' || ![0xef53n, 0x58465342n, 0x9123683en].includes(type)) {
    throw new Error('Not run: companion storage needs Linux ext4, XFS or Btrfs. Check TMPDIR and DSH_COMPANION_TASK_IO_ROOT: ' + root + ' (0x' + type.toString(16) + ')');
  }
}
