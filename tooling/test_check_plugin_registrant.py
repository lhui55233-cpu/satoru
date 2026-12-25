"""Exercise the plugin registrant gate with fixture pubspecs; no Flutter build."""

import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from check_plugin_registrant import PluginRegistrantError, check_plugin_registrant


def pubspec(android_lines):
    body = "\n".join(f"        {line}" for line in android_lines)
    return ("name: fixture\nflutter:\n  plugin:\n    platforms:\n"
            f"      android:\n{body}\n      ios:\n        pluginClass: IosOnlyPlugin\n")


# name -> (pubspec android lines, registered class or None when never registered)
PLUGINS = {
    "alpha_plugin": (["package: com.example.alpha", "pluginClass: AlphaPlugin"],
                     "com.example.alpha.AlphaPlugin"),
    "beta_plugin": (["package: com.example.beta", "pluginClass: BetaPlugin",
                     "dartPluginClass: BetaAndroid"],
                    "com.example.beta.BetaPlugin"),
    "ffi_only": (["ffiPlugin: true"], None),
    "dart_only": (["dartPluginClass: DartOnlyAndroid"], None),
}


def registrant(entries):
    blocks = "".join(f"""    try {{
      flutterEngine.getPlugins().add(new {cls}());
    }} catch (Exception e) {{
      Log.e(TAG, "Error registering plugin {name}, {cls}", e);
    }}
""" for name, cls in entries)
    return ("package io.flutter.plugins;\n"
            "public final class GeneratedPluginRegistrant {\n"
            "  public static void registerWith(FlutterEngine flutterEngine) {\n"
            f"{blocks}  }}\n}}\n")


class PluginRegistrantTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="plugin-registrant-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.dependencies = self.root / ".flutter-plugins-dependencies"
        self.registrant = self.root / "GeneratedPluginRegistrant.java"
        self.write_dependencies(PLUGINS)
        self.write_registrant([(name, cls) for name, (_, cls) in PLUGINS.items() if cls])

    def write_dependencies(self, plugins, dev=()):
        entries = []
        for name, (lines, _) in plugins.items():
            package_dir = self.root / "packages" / name
            package_dir.mkdir(parents=True, exist_ok=True)
            (package_dir / "pubspec.yaml").write_text(pubspec(lines))
            entries.append({"name": name, "path": str(package_dir) + "/",
                            "native_build": True, "dependencies": [],
                            "dev_dependency": name in dev})
        self.dependencies.write_text(json.dumps({"plugins": {"android": entries}}))

    def write_registrant(self, entries):
        self.registrant.write_text(registrant(entries))

    def check(self):
        return check_plugin_registrant(self.dependencies, self.registrant)

    def test_complete_registrant_passes_and_ffi_or_dart_only_plugins_are_not_expected(self):
        registered = self.check()
        self.assertEqual(sorted(registered), ["alpha_plugin", "beta_plugin"])

    def test_empty_registrant_blocks_and_names_what_is_missing(self):
        for text in ("", registrant([])):
            with self.subTest(text=text[:20]):
                self.registrant.write_text(text)
                with self.assertRaisesRegex(PluginRegistrantError, "registers no plugins"):
                    self.check()

    def test_missing_plugin_blocks_and_names_it(self):
        self.write_registrant([("alpha_plugin", "com.example.alpha.AlphaPlugin")])
        with self.assertRaisesRegex(PluginRegistrantError,
                                    r"missing registration for beta_plugin \(com\.example\.beta\.BetaPlugin\)"):
            self.check()

    def test_stale_registration_for_a_removed_plugin_blocks(self):
        self.write_registrant([(name, cls) for name, (_, cls) in PLUGINS.items() if cls]
                              + [("gone_plugin", "com.example.gone.GonePlugin")])
        with self.assertRaisesRegex(PluginRegistrantError, "stale registration for gone_plugin"):
            self.check()

    def test_wrong_class_for_a_plugin_blocks(self):
        self.write_registrant([("alpha_plugin", "com.example.alpha.OtherPlugin"),
                               ("beta_plugin", "com.example.beta.BetaPlugin")])
        with self.assertRaisesRegex(PluginRegistrantError, "wrong class registered for alpha_plugin"):
            self.check()

    def test_missing_registrant_or_dependencies_file_blocks(self):
        self.registrant.unlink()
        with self.assertRaisesRegex(PluginRegistrantError, "missing plugin registrant"):
            self.check()
        self.write_registrant([("alpha_plugin", "com.example.alpha.AlphaPlugin"),
                               ("beta_plugin", "com.example.beta.BetaPlugin")])
        self.dependencies.unlink()
        with self.assertRaisesRegex(PluginRegistrantError, "cannot read Android plugins"):
            self.check()

    def test_plugin_whose_pubspec_vanished_blocks_instead_of_being_skipped(self):
        (self.root / "packages/alpha_plugin/pubspec.yaml").unlink()
        with self.assertRaisesRegex(PluginRegistrantError, "alpha_plugin: cannot read"):
            self.check()

    def test_dev_dependency_plugin_is_not_expected_in_a_release(self):
        self.write_dependencies(PLUGINS, dev=("beta_plugin",))
        self.write_registrant([("alpha_plugin", "com.example.alpha.AlphaPlugin")])
        self.assertEqual(sorted(self.check()), ["alpha_plugin"])

    def test_legacy_plugin_class_declaration_is_expected(self):
        legacy = self.root / "packages/legacy_plugin"
        legacy.mkdir(parents=True)
        (legacy / "pubspec.yaml").write_text(
            "name: legacy_plugin\nflutter:\n  plugin:\n"
            "    androidPackage: com.example.legacy\n    pluginClass: LegacyPlugin\n")
        plugins = dict(PLUGINS, legacy_plugin=([], "com.example.legacy.LegacyPlugin"))
        entries = json.loads(self.dependencies.read_text())["plugins"]["android"]
        entries.append({"name": "legacy_plugin", "path": str(legacy) + "/",
                        "native_build": True, "dependencies": [], "dev_dependency": False})
        self.dependencies.write_text(json.dumps({"plugins": {"android": entries}}))
        with self.assertRaisesRegex(PluginRegistrantError, "missing registration for legacy_plugin"):
            self.check()
        self.write_registrant([(name, cls) for name, (_, cls) in plugins.items() if cls])
        self.assertIn("legacy_plugin", self.check())

    def test_cli_exit_codes(self):
        script = Path(__file__).resolve().parent / "check_plugin_registrant.py"
        command = [sys.executable, "-I", str(script),
                   "--dependencies", str(self.dependencies), "--registrant", str(self.registrant)]
        result = subprocess.run(command, capture_output=True, text=True, timeout=15)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("2 Android plugins registered", result.stdout)
        self.registrant.write_text("")
        result = subprocess.run(command, capture_output=True, text=True, timeout=15)
        self.assertEqual(result.returncode, 1)
        self.assertIn("build-apk:", result.stderr)
        self.assertIn("registers no plugins", result.stderr)


if __name__ == "__main__":
    unittest.main()
