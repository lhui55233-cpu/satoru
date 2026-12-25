import 'dart:convert';

import 'package:dsh_client/dsh_client.dart' show PluginBundle;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../plugins_state.dart';

/// Satoru's own plugins, bundled into the app because the official market
/// is upstream's server. tooling/sync_builtin_plugins.py packs each source
/// checkout into an npm tarball under assets/plugins/builtin/ and writes
/// the manifest this reads; installing stages that tarball through the
/// same local-archive pipeline as a picked .tgz, so nothing downloads.
const builtinPluginsAssetDir = 'assets/plugins/builtin';

class BuiltinPlugin {
  const BuiltinPlugin({
    required this.name,
    required this.version,
    required this.title,
    required this.description,
    required this.permissions,
    required this.icon,
    required this.archive,
  });

  final String name;
  final String version;
  final Map<String, String> title;
  final Map<String, String> description;
  final String permissions;
  final String icon;

  /// Tarball file name inside [builtinPluginsAssetDir].
  final String archive;

  String titleIn(String locale) => title[locale] ?? title['zh'] ?? name;
  String descriptionIn(String locale) => description[locale] ?? description['zh'] ?? '';

  String get assetPath => '$builtinPluginsAssetDir/$archive';

  static BuiltinPlugin? fromJson(Object? json) {
    if (json is! Map) return null;
    Map<String, String> localized(Object? value) => value is Map
        ? {
            for (final e in value.entries)
              if (e.value is String) '${e.key}': e.value as String,
          }
        : const {};
    final name = json['name'];
    final version = json['version'];
    final archive = json['archive'];
    if (name is! String || name.isEmpty || version is! String || archive is! String) return null;
    // The archive name comes from our own manifest; refuse anything that
    // could walk out of the asset directory anyway.
    if (archive.contains('/') || archive.contains(r'\') || !archive.endsWith('.tgz')) return null;
    return BuiltinPlugin(
      name: name,
      version: version,
      title: localized(json['title']),
      description: localized(json['description']),
      permissions: json['permissions'] is String ? json['permissions'] as String : '',
      icon: json['icon'] is String ? json['icon'] as String : '',
      archive: archive,
    );
  }
}

List<BuiltinPlugin> parseBuiltinManifest(String text) {
  final decoded = jsonDecode(text);
  if (decoded is! Map || decoded['plugins'] is! List) return const [];
  return [for (final entry in decoded['plugins'] as List) ?BuiltinPlugin.fromJson(entry)];
}

final builtinPluginsProvider = FutureProvider<List<BuiltinPlugin>>((ref) async {
  final text = await rootBundle.loadString('$builtinPluginsAssetDir/manifest.json');
  return parseBuiltinManifest(text);
});

/// Same verdict as a market entry: installed, or the bundled copy is newer
/// than the installed one and offers an update.
MarketInstallStatus builtinInstallStatus(BuiltinPlugin plugin, List<PluginBundle>? bundles) =>
    installStatusFor(name: plugin.name, version: plugin.version, bundles: bundles);
