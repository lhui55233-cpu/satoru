import { readFileSync } from 'node:fs';

export function androidSource(name) {
  const path = new URL('../../../app/android/app/src/main/kotlin/app/satoru/' + name, import.meta.url);
  return readFileSync(path, 'utf8');
}
