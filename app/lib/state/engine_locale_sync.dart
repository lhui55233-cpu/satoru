// The engine's `locale.preference` is what Timeline (and the web client)
// read to decide which language the model writes task titles, descriptions
// and reports in; unset, it delegates to the browser, and this app is the
// client — without a value the engine falls back to its own process locale,
// which on the phone is English, so a Chinese app got English task trees.
// Seed it once from the app language; a preference already set (in the web
// client or a home patch) is the user's and stays.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'connection_state.dart' show activeConnectionProvider;
import 'locale_state.dart' show appLanguageProvider;

/// The language code to write into `locale.preference`, or null when the
/// engine has no locale entry, the profile is read-only, or a preference is
/// already set.
String? engineLocaleToSeed(SettingsDescription described, String appLanguageCode) {
  final view = described.namespaces['locale'];
  if (view == null || !described.writable || !view.writable) return null;
  final preference = view.value['preference'];
  if (preference is String && preference.isNotEmpty) return null;
  return appLanguageCode;
}

/// Writes the app language into the engine's locale preference when unset.
/// Best-effort: a failure leaves it unset and the next connect tries again.
Future<void> seedEngineLocale(DshClient client, String appLanguageCode) async {
  try {
    final described = await client.describeSettings();
    final code = engineLocaleToSeed(described, appLanguageCode);
    if (code == null) return;
    await client.mutateSettingsView('locale', [
      SettingsOp.set(const ['preference'], code),
    ], expectedRevision: described.namespaces['locale']!.revision);
  } catch (_) {
    // Read-only profile, an older host without the entry, a lost race with
    // the web client: none of these should surface in the chat UI.
  }
}

/// Seeds the engine locale from the app language on each connection.
/// Mounted by the app root.
final engineLocaleSyncProvider = Provider<void>((ref) {
  final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
  if (client == null) return;
  final locale = AppLocale.resolve(
    ref.watch(appLanguageProvider).locale,
    WidgetsBinding.instance.platformDispatcher.locales,
  );
  unawaited(seedEngineLocale(client, locale.languageCode));
});
