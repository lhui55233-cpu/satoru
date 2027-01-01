"""Restore only the pinned, omitted upstream test inputs. Never overwrite local work."""
import argparse
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
ORIGIN = 'https://github.com/ccch1mneyyy/dsh-go.git'
REVISION = '89e66cfa3ea76d04e7e6995f0e6804e3b9d70a02'
INPUTS = [
    'examples/plugins',
    'app/test/media/fixtures/header_grammar_v1.json',
    'app/test/plugins/islands/support/island_page_harness.mjs',
    'app/test/plugin_config/fixtures/schemas',
]


def restore(repo, check):
    def git(*args):
        return subprocess.check_output(['git', '-C', repo, *args])

    missing = {}
    count = 0
    for source in INPUTS:
        tree = git('ls-tree', '-rz', REVISION, '--', source).split(b'\0')
        if not tree[0]:
            raise SystemExit(f'Missing upstream test inputs: {source}')
        for row in tree[:-1]:
            meta, name = row.decode().split('\t', 1)
            mode, kind, blob = meta.split()
            target = ROOT / name
            if (kind != 'blob' or mode not in ('100644', '100755') or
                    target.resolve() != target or not target.is_relative_to(ROOT)):
                raise SystemExit(f'Unexpected test path: {name}')
            data = git('cat-file', 'blob', blob)
            if not target.exists():
                missing[target] = data
            elif target.read_bytes() != data:
                raise SystemExit(f'Local test input differs, refusing to overwrite: {name}')
            count += 1
    if check and missing:
        raise SystemExit(f'{len(missing)} missing test inputs. Run python3 tooling/prepare_test_sources.py')
    for path, data in missing.items():
        path.parent.mkdir(exist_ok=True, parents=True)
        with path.open('xb') as out:
            out.write(data)
    print(f'Checked {count} test inputs at {REVISION}, restored {len(missing)}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--repo', type=Path, help='Local Git mirror containing the pinned commit')
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        if not args.repo:
            subprocess.run(['git', 'init', '-q', '--bare', tmp], check=True)
            subprocess.run(['git', '-C', tmp, 'fetch', '-q', '--depth=1', ORIGIN, REVISION], check=True)
        restore(args.repo or tmp, args.check)
