#!/usr/bin/env python3
"""Content hash of the dsh-go-bridge source tree.

The bridge version alone does not identify its contents: 0.5.0 shipped
both before and after sendFile landed, and a runtime bundle built from
the older tree kept being reused because nothing compared contents.
build-runtime.sh stamps this hash into the runtime manifest;
tooling/check_runtime_bundle.py recomputes it and refuses a stale
bundle, so packaging can never silently reuse an old bridge.
"""
import hashlib
import os
from pathlib import Path
import sys


def bridge_hash(root):
    root = Path(root)
    digest = hashlib.sha256()
    paths = []
    for path in root.rglob("*"):
        if not path.is_file() or path.is_symlink():
            continue
        relative = path.relative_to(root)
        if "node_modules" in relative.parts:
            continue
        paths.append(relative.as_posix())
    for name in sorted(paths, key=os.fsencode):
        digest.update(name.encode())
        digest.update(b"\0")
        digest.update(hashlib.sha256((root / name).read_bytes()).digest())
    return digest.hexdigest()


if __name__ == "__main__":
    default = Path(__file__).resolve().parents[1] / "bridge/dsh-go-bridge"
    print(bridge_hash(sys.argv[1] if len(sys.argv) > 1 else default))
