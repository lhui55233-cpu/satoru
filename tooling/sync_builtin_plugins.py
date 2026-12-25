#!/usr/bin/env python3
"""Sync the in-house plugins into the app bundle.

The official plugin market is upstream's server, so Satoru's own plugins
ship inside the app instead: each source directory becomes a deterministic
npm-style tarball under app/assets/plugins/builtin/, plus a manifest.json
the market page reads. Installing one stages that tarball through the same
local-archive pipeline as a picked .tgz; nothing is downloaded.

Usage (from the repo root, before packaging):
    python3 tooling/sync_builtin_plugins.py [--source-root DIR] [--check]

Sources default to the sibling checkouts next to this repo
(../satoru-megaseek-pool-plugin etc.). --check verifies the bundled copies
match the sources without writing.
"""
from __future__ import annotations

import argparse
import gzip
import hashlib
import io
import json
import sys
import tarfile
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
ASSET_DIR = REPO / "app" / "assets" / "plugins" / "builtin"

# source dir name -> curated card copy. Descriptions live here, not in the
# plugins' package.json, so the market card never overpromises (the X
# reader depends on the phone's network reaching X).
PLUGINS = {
    "satoru-megaseek-pool-plugin": {
        "name": "satoru-megaseek-pool",
        "description": {
            "zh": "MegaSeek 多账号密钥池：面板填密钥自动轮换，一个限流自动换下一个，带用量统计。",
            "en": "MegaSeek multi-account key pool: paste keys in the panel, rotation and usage stats built in.",
        },
    },
    "satoru-memory-plugin": {
        "name": "satoru-memory",
        "description": {
            "zh": "跨窗口记忆：聊完自动抽取值得记的事存本机，新窗口开聊前注入，默认开可关。",
            "en": "Cross-window memory: keeps what matters locally and recalls it in new chats. On by default, can be turned off.",
        },
    },
    "satoru-x-reader-plugin": {
        "name": "satoru-x-reader",
        "description": {
            "zh": "贴 X 链接读整串公开帖子，免登录只读；能不能读到取决于手机网络。",
            "en": "Paste an X link to read the whole public thread, no login; depends on the phone's network reaching X.",
        },
    },
    "satoru-xhs-reader-plugin": {
        "name": "satoru-xhs-reader",
        "description": {
            "zh": "贴小红书链接读笔记、输关键词搜帖子，纯只读不登录；被小红书拦下时提示走壳内已登录浏览器。",
            "en": "Read Xiaohongshu notes by link and search by keyword, read-only, no login; falls back to the signed-in built-in browser when blocked.",
        },
    },
    "satoru-context-plugin": {
        "name": "satoru-context",
        "description": {
            "zh": "上下文压缩：旧对话分层压成摘要、工具输出回收可按标签取回、重要背景留到下次对话，默认开可关，原文不删。",
            "en": "Context compression: layered summaries of old chats, reclaimable tool output, background carried to the next chat. On by default, originals kept.",
        },
    },
    "satoru-nutrient-plugin": {
        "name": "satoru-nutrient",
        "description": {
            "zh": "Nutrient 文档提取：PDF、图片、Office 文件提成文字，扫描件走 OCR；需自备密钥，面板填多把自动轮换。",
            "en": "Nutrient document extraction: PDFs, images and Office files to text with OCR for scans. Bring your own key; paste several in the panel for rotation.",
        },
    },
}

EXCLUDED_DIRS = {"data", "node_modules", "test", ".git", "__pycache__"}
EXCLUDED_NAMES = {"state.json"}
EXCLUDED_SUFFIXES = (".key", ".pem", ".p12", ".pfx")
EXCLUDED_SUBSTRINGS = ("secret", "credential", ".env")


def is_excluded(rel: Path) -> bool:
    parts = rel.parts
    if any(part in EXCLUDED_DIRS for part in parts[:-1]):
        return True
    name = parts[-1].lower()
    if name in EXCLUDED_NAMES or name.endswith(EXCLUDED_SUFFIXES):
        return True
    return any(token in name for token in EXCLUDED_SUBSTRINGS)


def collect_files(source: Path, manifest: dict) -> tuple[list[Path], list[Path]]:
    """package.json plus the package.json `files` entries, minus exclusions."""
    wanted: list[Path] = [Path("package.json")]
    for entry in manifest.get("files", []):
        path = source / entry
        if path.is_dir():
            wanted.extend(
                p.relative_to(source) for p in sorted(path.rglob("*")) if p.is_file()
            )
        elif path.is_file():
            wanted.append(Path(entry))
        else:
            raise SystemExit(f"{source}: files entry missing: {entry}")
    kept, skipped, seen = [], [], set()
    for rel in wanted:
        if rel in seen:
            continue
        seen.add(rel)
        (skipped if is_excluded(rel) else kept).append(rel)
    return kept, skipped


def build_tarball(source: Path, files: list[Path]) -> bytes:
    """Deterministic npm tarball: package/ prefix, zeroed metadata."""
    tar_buffer = io.BytesIO()
    with tarfile.open(fileobj=tar_buffer, mode="w") as tar:
        for rel in sorted(files):
            data = (source / rel).read_bytes()
            info = tarfile.TarInfo(f"package/{rel.as_posix()}")
            info.size = len(data)
            info.mtime = 0
            info.uid = info.gid = 0
            info.uname = info.gname = ""
            info.mode = 0o644
            tar.addfile(info, io.BytesIO(data))
    out = io.BytesIO()
    with gzip.GzipFile(filename="", mode="wb", fileobj=out, mtime=0) as gz:
        gz.write(tar_buffer.getvalue())
    return out.getvalue()


def read_manifest(source: Path, expected_name: str) -> dict:
    manifest = json.loads((source / "package.json").read_text(encoding="utf-8"))
    name, version = manifest.get("name"), manifest.get("version")
    if name != expected_name:
        raise SystemExit(f"{source}: package name {name!r} != {expected_name!r}")
    if not isinstance(version, str) or not version:
        raise SystemExit(f"{source}: missing version")
    if not isinstance(manifest.get("dsh", {}).get("bundle"), dict):
        raise SystemExit(f"{source}: missing dsh.bundle, the host would refuse it")
    return manifest


def sync(source_root: Path, asset_dir: Path, check: bool) -> list[dict]:
    entries = []
    payloads: dict[str, bytes] = {}
    for dir_name, spec in PLUGINS.items():
        source = source_root / dir_name
        if not source.is_dir():
            raise SystemExit(f"plugin source not found: {source}")
        manifest = read_manifest(source, spec["name"])
        files, skipped = collect_files(source, manifest)
        for rel in skipped:
            print(f"  excluded {dir_name}/{rel.as_posix()}")
        archive = f"{spec['name']}-{manifest['version']}.tgz"
        payloads[archive] = build_tarball(source, files)
        dsh_go = manifest.get("dshGo", {})
        title = dsh_go.get("title") or {}
        entries.append(
            {
                "name": spec["name"],
                "version": manifest["version"],
                "title": {
                    "zh": manifest.get("dsh", {}).get("name") or title.get("zh") or spec["name"],
                    "en": title.get("en") or spec["name"],
                },
                "description": spec["description"],
                "permissions": manifest.get("dsh", {}).get("permissions", ""),
                "icon": dsh_go.get("icon", ""),
                "archive": archive,
                "sha256": hashlib.sha256(payloads[archive]).hexdigest(),
            }
        )
        print(f"{spec['name']} {manifest['version']}: {len(files)} files -> {archive}")
    manifest_json = json.dumps({"plugins": entries}, ensure_ascii=False, indent=2) + "\n"
    payloads["manifest.json"] = manifest_json.encode("utf-8")

    if check:
        stale = [
            name
            for name, data in payloads.items()
            if not (asset_dir / name).is_file() or (asset_dir / name).read_bytes() != data
        ]
        extra = sorted(
            p.name for p in asset_dir.glob("*") if p.is_file() and p.name not in payloads
        ) if asset_dir.is_dir() else []
        if stale or extra:
            raise SystemExit(
                f"builtin plugins out of sync (stale: {stale}, extra: {extra}); "
                "run python3 tooling/sync_builtin_plugins.py"
            )
        print("builtin plugins in sync")
        return entries

    asset_dir.mkdir(parents=True, exist_ok=True)
    for old in asset_dir.glob("*"):
        if old.is_file() and old.name not in payloads:
            old.unlink()
    for name, data in payloads.items():
        (asset_dir / name).write_bytes(data)
    print(f"wrote {len(payloads)} files to {asset_dir}")
    return entries


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--source-root",
        type=Path,
        default=REPO.parent,
        help="directory holding the satoru-*-plugin checkouts (default: repo parent)",
    )
    parser.add_argument("--check", action="store_true", help="verify bundled copies, write nothing")
    args = parser.parse_args()
    sync(args.source_root, ASSET_DIR, args.check)
    return 0


if __name__ == "__main__":
    sys.exit(main())
