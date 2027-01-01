"""Restore only the pinned, omitted upstream test inputs. Never overwrite local work."""
import argparse
from pathlib import Path
import re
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


# The Dart probes use the 2.1 tree. Keep omitted features out of shipped builds.
DART_REVISION = 'f5fd6e51f97ff2f5865395aa455e6e4f0d0717c0'
DART_INPUTS = [
    f'app/lib/companion/companion_{name}.dart'
    for name in ('local', 'light', 'context', 'mind', 'openai_wire', 'adapt_contract', 'signals',
                 'widget')
] + [
    f'app/test/{name}.dart'
    for name in ('desktop/support', 'chat/support/harness', 'chat/support/run_info_fixture',
                 'support/test_fonts', 'hive/hive_sample', 'shell/adaptive/support', 'notify/support',
                 'shell/golden_harness', 'speech/speech_fakes')
]


def adapt_fixture(name, data):
    # Satoru omitted the Hive screen and DS Bot. Their provider overrides have no consumer.
    if name == 'app/test/desktop/support.dart':
        data = data.replace(b"import 'package:dsh_app/ui/hive/hive_page.dart';\n", b'')
        data = data.replace(b'  hiveClockProvider.overrideWithValue(() => hiveNow),\n', b'')
    if name == 'app/test/shell/adaptive/support.dart':
        data = data.replace(b"import 'package:dsh_app/state/bots_state.dart' show dsBotApiFactoryProvider;\n", b'')
        data = data.replace(b'  dsBotApiFactoryProvider.overrideWithValue((_) => null),\n', b'')
        data = re.sub(rb"^(?:import .* show chatClock;|  chatClock = .*;)\n", b'', data, flags=re.M)
    if name == 'app/test/chat/support/harness.dart':
        data = data.replace(b'Future<void> respond(', b'Future<bool> respond(')
        data = data.replace(b'responses.add((request, decision));', b'responses.add((request, decision));\n    return true;')
        data = data.replace(b'forkBeforePrompt(UserChatItem item, {String? action})',
                            b'forkBeforePrompt(UserChatItem item, {String? action, bool edited = false})')
        data = data.replace(b'    edited.add(item.seq);', b'    this.edited.add(item.seq);')
        data = data.replace(b'class FakePicker implements AttachmentPicker {',
                            b'class FakePicker implements AttachmentPicker {\n  @override\n  Future<DraftAttachment?> pickVideo() async => null;')
    if name == 'app/test/shell/golden_harness.dart':
        data = data.replace(b', officialChannelsSeen: true', b'')
        data = re.sub(rb'  @override\n  Future<void> markOfficialChannelsSeen.*?\n\n', b'', data)
    return data


def restore(repo, check, revision, inputs):
    def git(*args):
        return subprocess.check_output(['git', '-C', repo, *args])

    missing = {}
    count = 0
    for source in inputs:
        tree = git('ls-tree', '-rz', revision, '--', source).split(b'\0')
        if not tree[0]:
            raise SystemExit(f'Missing upstream test inputs: {source}')
        for row in tree[:-1]:
            meta, name = row.decode().split('\t', 1)
            mode, kind, blob = meta.split()
            target = ROOT / name
            if (kind != 'blob' or mode not in ('100644', '100755') or
                    target.resolve() != target or not target.is_relative_to(ROOT)):
                raise SystemExit(f'Unexpected test path: {name}')
            data = adapt_fixture(name, git('cat-file', 'blob', blob))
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
    print(f'Checked {count} test inputs at {revision}, restored {len(missing)}')


def verify_probe_inputs():
    # These imports resolve only inside the generated host. Check the original source
    # for every mapping before the probe builders copy it into the temporary project.
    probes = ROOT / 'runtime/tests/ohos'
    fixtures = probes / 'speech-upper/host-fixtures'
    worker = ROOT / 'tooling/phone_task_benchmark/dart/worker.dart'
    files = [*probes.glob('*.dart'), *(probes / 'speech-upper').glob('host-*.dart'), worker,
             *(ROOT / 'tooling/companion').glob('*.dart'),
             *(ROOT / 'packages/dsh_client/test').glob('companion*.dart'),
             ROOT / 'app/integration_test/desktop_tour.dart']
    for path in files:
        for uri in re.findall(r"""^(?:import|export|part) ['"]([^'"]+)['"]""", path.read_text(), re.M):
            if uri in ('package:dsh_app/host_boundary.dart', 'package:dsh_app/platform_boundary.dart'):
                target = fixtures / Path(uri).name
            elif uri.startswith('package:dsh_app/'):
                target = ROOT / 'app/lib' / uri.split('/', 1)[1]
            elif uri.startswith('operator/') and path == worker:
                target = ROOT / 'app/lib/phone' / uri
            elif uri == 'ohos_linux_runtime.dart':
                target = ROOT / 'app/lib/runtime' / uri
            elif ':' not in uri and not uri.startswith('part '):
                target = path.parent / uri
            else:
                continue
            if not target.is_file():
                raise SystemExit(f'Missing probe input: {path.relative_to(ROOT)} -> {uri}')
    print('Dart entry points and host mappings checked')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--repo', type=Path, help='Local Git mirror containing the pinned commit')
    parser.add_argument('--check', action='store_true')
    parser.add_argument('--dart', action='store_true', help='Prepare the Dart probes in a test checkout only')
    args = parser.parse_args()
    revision, inputs = (DART_REVISION, DART_INPUTS) if args.dart else (REVISION, INPUTS)
    with tempfile.TemporaryDirectory() as tmp:
        if not args.repo:
            subprocess.run(['git', 'init', '-q', '--bare', tmp], check=True)
            subprocess.run(['git', '-C', tmp, 'fetch', '-q', '--depth=1', ORIGIN, revision], check=True)
        restore(args.repo or tmp, args.check, revision, inputs)
    if args.dart:
        verify_probe_inputs()
