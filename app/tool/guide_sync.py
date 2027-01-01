"""Build the bundled Satoru guides from the bilingual source trees."""
import argparse
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TARGET = ROOT / 'app/assets/skills/dsh-go-guide'


def build():
    manifest = {'name': TARGET.name}
    files = {}
    for section, prefix in [('files', ''), ('harmony', 'harmony')]:
        root = ROOT / 'docs/guide' / prefix
        zh = sorted(p.name for p in (root / 'zh').glob('*.md'))
        if not zh or zh != sorted(p.name for p in (root / 'en').glob('*.md')):
            raise ValueError(f'Inconsistent bilingual guide pages in {root}')
        mapping = {}
        for path in ['SKILL.md', 'README.md', *(f'{lang}/{name}' for lang in ('zh', 'en') for name in zh)]:
            key = ('harmony-' if prefix else '') + path.replace('/', '-')
            mapping[key] = path
            files[key] = (root / path).read_bytes()
        manifest[section] = mapping
    files['manifest.json'] = (json.dumps(manifest, ensure_ascii=False, indent=2) + '\n').encode()
    return files


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true')
    check = parser.parse_args().check
    expected = build()
    stale = {p.name for p in TARGET.glob('*.md')} - expected.keys()
    if stale:
        raise SystemExit(f'Unknown bundled guide files: {sorted(stale)}')
    mismatches = []
    for name, content in expected.items():
        target = TARGET / name
        if not target.exists() or target.read_bytes() != content:
            if check:
                mismatches.append(name)
            else:
                target.write_bytes(content)
    if mismatches:
        raise SystemExit(f'Out of date: {mismatches}')
    print(f'Guide assets verified: {len(expected)}')
