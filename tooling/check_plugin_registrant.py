#!/usr/bin/env python3
"""Check GeneratedPluginRegistrant registers every Android plugin that has a plugin class.

Invoked before release builds by build-apk.sh. Upstream dsh-go 2.3.1 shipped
an APK missing Flutter plugin registration code and crashed on launch; this
gate refuses to seal a release whose registrant is empty, stale or partial.

The expected set is not "every entry in .flutter-plugins-dependencies":
ffi-only packages (sherpa_onnx_android_*) and dartPluginClass-only packages
(path_provider_android) legitimately never appear in the registrant. A plugin
is expected exactly when its own pubspec.yaml declares an Android
``pluginClass`` under ``flutter.plugin.platforms.android`` (or the legacy
``flutter.plugin.pluginClass``), which is the same declaration the Flutter
tool generates the registrant from.
"""

import argparse
import json
from pathlib import Path
import re
import sys


ROOT = Path(__file__).resolve().parent.parent
DEFAULT_DEPENDENCIES = ROOT / "app/.flutter-plugins-dependencies"
DEFAULT_REGISTRANT = ROOT / "app/android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java"
REGENERATE = "run `flutter pub get` in app/ to regenerate it; do not hand-edit GeneratedPluginRegistrant.java"


class PluginRegistrantError(ValueError):
    pass


def android_plugin_class(pubspec_text):
    """Return (package, pluginClass) a plugin pubspec declares for Android, or None.

    Minimal indentation walk over the flutter.plugin subtree; plugin pubspecs
    are machine-checked by pub, so no general YAML parser is needed here.
    """
    stack = []  # (indent, key) of mapping keys enclosing the current line
    package = plugin_class = legacy_package = legacy_class = None
    for line in pubspec_text.splitlines():
        match = re.match(r"^(\s*)([A-Za-z_][\w-]*):[ \t]*(.*?)[ \t]*$", line)
        if not match:
            continue
        indent, key, value = len(match.group(1)), match.group(2), match.group(3).strip("'\"")
        while stack and stack[-1][0] >= indent:
            stack.pop()
        path = [item[1] for item in stack] + [key]
        if path == ["flutter", "plugin", "platforms", "android", "package"]:
            package = value
        elif path == ["flutter", "plugin", "platforms", "android", "pluginClass"]:
            plugin_class = value
        elif path == ["flutter", "plugin", "androidPackage"]:
            legacy_package = value
        elif path == ["flutter", "plugin", "pluginClass"]:
            legacy_class = value
        if not value:
            stack.append((indent, key))
    if plugin_class:
        return package, plugin_class
    if legacy_class:
        return legacy_package, legacy_class
    return None


def expected_plugins(dependencies_path):
    """Map plugin name -> fully qualified class that must be registered."""
    try:
        data = json.loads(dependencies_path.read_text(encoding="utf-8"))
        android = data["plugins"]["android"]
    except (OSError, ValueError, KeyError, TypeError) as error:
        raise PluginRegistrantError(
            f"cannot read Android plugins from {dependencies_path}: {error}; {REGENERATE}") from error
    expected, without_class = {}, []
    for plugin in android:
        name, path = plugin["name"], plugin["path"]
        if plugin.get("dev_dependency"):
            continue
        pubspec = Path(path) / "pubspec.yaml"
        try:
            declared = android_plugin_class(pubspec.read_text(encoding="utf-8"))
        except OSError as error:
            raise PluginRegistrantError(
                f"Android plugin {name}: cannot read {pubspec}: {error}; {REGENERATE}") from error
        if declared is None:
            without_class.append(name)
            continue
        package, plugin_class = declared
        if name in expected:
            raise PluginRegistrantError(f"Android plugin {name} is listed twice in {dependencies_path}")
        expected[name] = f"{package}.{plugin_class}" if package else plugin_class
    return expected, without_class


def registered_plugins(registrant_path):
    """Map plugin name -> class actually added by GeneratedPluginRegistrant."""
    try:
        text = registrant_path.read_text(encoding="utf-8")
    except OSError as error:
        raise PluginRegistrantError(f"missing plugin registrant {registrant_path}: {error}; {REGENERATE}") from error
    added = re.findall(r"flutterEngine\.getPlugins\(\)\.add\(new\s+([\w.]+)\s*\(", text)
    logged = re.findall(r'Error registering plugin\s+([\w-]+),\s*([\w.]+)', text)
    if not added:
        raise PluginRegistrantError(
            f"plugin registrant {registrant_path} registers no plugins (empty or truncated); {REGENERATE}")
    if len(added) != len(logged) or sorted(added) != sorted(cls for _, cls in logged):
        raise PluginRegistrantError(
            f"plugin registrant {registrant_path} is inconsistent: {len(added)} plugin(s) added but "
            f"{len(logged)} registration log line(s); {REGENERATE}")
    registered = dict(logged)
    if len(registered) != len(logged):
        raise PluginRegistrantError(f"plugin registrant {registrant_path} registers a plugin twice; {REGENERATE}")
    return registered


def check_plugin_registrant(dependencies_path=DEFAULT_DEPENDENCIES, registrant_path=DEFAULT_REGISTRANT):
    expected, without_class = expected_plugins(Path(dependencies_path))
    if not expected:
        raise PluginRegistrantError(
            f"no Android plugin with a plugin class in {dependencies_path}; refusing to seal a release "
            f"that would register nothing; {REGENERATE}")
    registered = registered_plugins(Path(registrant_path))
    missing = sorted(set(expected) - set(registered))
    unexpected = sorted(set(registered) - set(expected))
    mismatched = sorted(name for name in set(expected) & set(registered)
                          if registered[name] != expected[name]
                          and not registered[name].endswith("." + expected[name]))
    problems = []
    if missing:
        problems.append("missing registration for " + ", ".join(
            f"{name} ({expected[name]})" for name in missing))
    if unexpected:
        problems.append("stale registration for " + ", ".join(
            f"{name} ({registered[name]})" for name in unexpected))
    if mismatched:
        problems.append("wrong class registered for " + ", ".join(
            f"{name} (registrant {registered[name]}, pubspec {expected[name]})" for name in mismatched))
    if problems:
        raise PluginRegistrantError(
            f"plugin registrant does not match Android plugins "
            f"({len(registered)} registered, {len(expected)} expected): "
            + "; ".join(problems) + f"; {REGENERATE}")
    print(f"plugin registrant verified: {len(registered)} Android plugins registered "
          f"({len(without_class)} without a plugin class: {', '.join(sorted(without_class)) or 'none'})")
    return registered


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dependencies", type=Path, default=DEFAULT_DEPENDENCIES,
                        help="app/.flutter-plugins-dependencies to expect registrations from")
    parser.add_argument("--registrant", type=Path, default=DEFAULT_REGISTRANT,
                        help="GeneratedPluginRegistrant.java to verify")
    args = parser.parse_args()
    try:
        check_plugin_registrant(args.dependencies, args.registrant)
    except PluginRegistrantError as error:
        print(f"build-apk: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
