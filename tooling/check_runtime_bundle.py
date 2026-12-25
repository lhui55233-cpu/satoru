"""Check the exact per-flavor runtime inputs used by Android's sourceSets.

Invoked before release builds by build-apk.sh. This checks file completeness and
manifest digests, not ELF semantics or the contents of the eventual APK.
"""

import argparse
import hashlib
import json
from pathlib import Path
import re
import sys


ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "runtime/lib"))
from bridge_hash import bridge_hash  # noqa: E402
ABIS = {"arm64": "arm64-v8a", "x64": "x86_64"}
REQUIRED_JNI = ("libproot.so", "libproot-loader.so", "libtalloc.so", "libandroid-shmem.so")


def check_file(path, size, digest):
    if not path.is_file():
        raise ValueError(f"missing runtime file: {path}")
    if type(size) is not int or size <= 0:
        raise ValueError(f"invalid manifest byte count for {path}")
    if not isinstance(digest, str) or re.fullmatch(r"[0-9a-f]{64}", digest) is None:
        raise ValueError(f"invalid manifest sha256 for {path}")
    actual_size = path.stat().st_size
    if actual_size != size:
        raise ValueError(f"size mismatch: {path} (got {actual_size}, expected {size})")
    actual = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            actual.update(block)
    if actual.hexdigest() != digest:
        raise ValueError(f"sha256 mismatch: {path}")


def check_bundle(flavor):
    abi = ABIS[flavor]
    bundle = ROOT / "runtime" / "out" / abi
    assets = bundle / "assets" / "runtime"
    manifest_path = assets / "manifest.json"
    if not manifest_path.is_file():
        raise ValueError(f"missing runtime manifest: {manifest_path}")
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    if not isinstance(manifest, dict) or manifest.get("abi") != abi:
        raise ValueError(f"{manifest_path}: expected ABI {abi}")
    schema = manifest.get("schema", 1)
    if type(schema) is not int or schema not in (1, 2):
        raise ValueError(f"{manifest_path}: unsupported runtime schema {schema!r}")
    if schema == 1:
        if "layers" in manifest:
            raise ValueError(f"{manifest_path}: schema 1 must not contain layers")
        archives = [("rootfs", {"asset": manifest["rootfs"],
                     "bytes": manifest["rootfsBytes"], "sha256": manifest["rootfsSha256"]})]
    else:
        if any(key in manifest for key in ("rootfs", "rootfsSha256", "rootfsFormat")):
            raise ValueError(f"{manifest_path}: schema 2 must not contain a single rootfs archive")
        layers = manifest["layers"]
        if not isinstance(layers, dict) or set(layers) != {"base", "engine"}:
            raise ValueError(f"{manifest_path}: schema 2 requires base and engine layers")
        archives = [(name, layers[name]) for name in ("base", "engine")]
    for kind, archive in archives:
        if not isinstance(archive, dict):
            raise ValueError(f"{manifest_path}: invalid {kind} archive record")
        name = archive["asset"]
        if name not in (f"{kind}-{abi}.tar.xz", f"{kind}-{abi}.tar.gz"):
            raise ValueError(f"{manifest_path}: invalid {kind} asset name for {abi}")
        check_file(assets / name, archive["bytes"], archive["sha256"])
    # Bridge contents, not just its version: a bundle built before a
    # same-version bridge edit (0.5.0 before/after sendFile) is stale
    # and must be rebuilt, never packaged as-is.
    stamped = manifest.get("dshGoBridgeSha256")
    current = bridge_hash(ROOT / "runtime/bridge/dsh-go-bridge")
    if stamped != current:
        raise ValueError(
            f"stale dsh-go-bridge in runtime bundle: manifest {stamped!r} != source {current}; "
            "rebuild the runtime so the phone engine gets the current bridge")
    jni = manifest["jniLibs"]
    if not isinstance(jni, dict):
        raise ValueError(f"{manifest_path}: invalid jniLibs record")
    for name in REQUIRED_JNI:
        if name not in jni:
            raise ValueError(f"{manifest_path}: missing required jniLibs entry {name}")
    for name, record in jni.items():
        if Path(name).name != name or not name.startswith("lib") or not name.endswith(".so"):
            raise ValueError(f"{manifest_path}: invalid JNI filename {name!r}")
        if not isinstance(record, dict):
            raise ValueError(f"{manifest_path}: invalid JNI record for {name}")
        check_file(bundle / "jniLibs" / abi / name, record["bytes"], record["sha256"])
    print(f"runtime verified: {flavor} ({abi}), schema {schema}, {len(archives) + len(jni)} files")


def check_bridge_freshness():
    """Every built bundle on disk must carry the current bridge contents."""
    current = bridge_hash(ROOT / "runtime/bridge/dsh-go-bridge")
    checked = 0
    for abi in ABIS.values():
        manifest_path = ROOT / "runtime/out" / abi / "assets/runtime/manifest.json"
        if not manifest_path.is_file():
            continue
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        if manifest.get("dshGoBridgeSha256") != current:
            raise ValueError(
                f"stale dsh-go-bridge in {abi} runtime bundle: "
                f"manifest {manifest.get('dshGoBridgeSha256')!r} != source {current}; "
                f"rebuild first: bash runtime/build-runtime.sh {abi}")
        checked += 1
    print(f"bridge freshness verified: {checked} bundle(s)")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bridge-freshness", action="store_true",
                        help="only verify built bundles carry the current bridge contents")
    parser.add_argument("flavors", nargs="*", choices=ABIS)
    args = parser.parse_args()
    if args.bridge_freshness:
        try:
            check_bridge_freshness()
        except (OSError, ValueError, KeyError, TypeError) as error:
            print(f"build-apk: {error}", file=sys.stderr)
            return 1
        return 0
    if not args.flavors:
        parser.error("flavors are required unless --bridge-freshness")
    return run(args.flavors)


def run(flavors):
    failed = False
    for flavor in flavors:
        try:
            check_bundle(flavor)
        except (OSError, ValueError, KeyError, TypeError) as error:
            failed = True
            print(f"build-apk: {flavor}: {error}", file=sys.stderr)
            print(f"build-apk: rebuild runtime first: bash runtime/build-runtime.sh {ABIS[flavor]}", file=sys.stderr)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
