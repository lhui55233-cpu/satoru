import io
import json
import tarfile
import tempfile
import unittest
from pathlib import Path

import sync_builtin_plugins as sync


def make_plugin(root: Path, dir_name: str, name: str) -> Path:
    source = root / dir_name
    (source / "lib").mkdir(parents=True)
    (source / "data").mkdir()
    (source / "package.json").write_text(
        json.dumps(
            {
                "name": name,
                "version": "0.1.0",
                "files": ["index.js", "lib", "data", "state.json", "api.key", ".env"],
                "dsh": {"bundle": {"patch": "./cordis.patch.yml"}, "permissions": "本地读写"},
                "dshGo": {"icon": "note", "title": {"zh": "测试", "en": "Test"}},
            }
        ),
        encoding="utf-8",
    )
    (source / "index.js").write_text("export {}\n", encoding="utf-8")
    (source / "lib" / "core.js").write_text("export {}\n", encoding="utf-8")
    (source / "lib" / "secret.js").write_text("nope\n", encoding="utf-8")
    (source / "data" / "memory.json").write_text("{}\n", encoding="utf-8")
    (source / "state.json").write_text('{"keys": []}\n', encoding="utf-8")
    (source / "api.key").write_text("nope\n", encoding="utf-8")
    (source / ".env").write_text("nope\n", encoding="utf-8")
    return source


class SyncBuiltinPluginsTest(unittest.TestCase):
    def test_excludes_data_and_secrets(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for dir_name, spec in sync.PLUGINS.items():
                make_plugin(root, dir_name, spec["name"])
            assets = root / "assets"
            entries = sync.sync(root, assets, check=False)
            self.assertEqual(len(entries), len(sync.PLUGINS))
            for entry in entries:
                blob = (assets / entry["archive"]).read_bytes()
                with tarfile.open(fileobj=io.BytesIO(blob), mode="r:gz") as tar:
                    names = tar.getnames()
                self.assertIn("package/package.json", names)
                self.assertIn("package/index.js", names)
                for forbidden in ("data/", "state.json", "api.key", ".env", "secret"):
                    self.assertFalse(
                        any(forbidden in name for name in names),
                        f"{entry['name']} leaked {forbidden}: {names}",
                    )
            manifest = json.loads((assets / "manifest.json").read_text(encoding="utf-8"))
            self.assertEqual([p["name"] for p in manifest["plugins"]], [e["name"] for e in entries])
            # Deterministic: a second sync is byte-identical and --check passes.
            sync.sync(root, assets, check=True)

    def test_check_detects_stale_bundle(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for dir_name, spec in sync.PLUGINS.items():
                make_plugin(root, dir_name, spec["name"])
            assets = root / "assets"
            sync.sync(root, assets, check=False)
            (root / "satoru-memory-plugin" / "index.js").write_text("changed\n", encoding="utf-8")
            with self.assertRaises(SystemExit):
                sync.sync(root, assets, check=True)


if __name__ == "__main__":
    unittest.main()
