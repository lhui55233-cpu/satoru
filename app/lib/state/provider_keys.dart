import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../secrets/secure_storage.dart';
import 'provider_backend.dart';

/// The API keys of custom providers created on the **local** engine, kept in
/// the Android Keystore-backed secure storage under `provider_key_<id>`.
///
/// The engine's own credential store (`$DSH_HOME/.credentials.yaml`) is what
/// serves requests; this copy only exists so a key that went missing there
/// (a reset runtime, a restored profile) can be put back on the next connect
/// ([healProviderKeys]), the way the DeepSeek key is re-pushed. Keys typed
/// while a remote host is active go to that host only and are never kept here:
/// its credential store is as durable as ours, and a copy here could end up
/// pushed to the wrong engine.
abstract class ProviderKeyVault {
  static const prefix = 'provider_key_';

  /// Every stored key by provider id.
  Future<Map<String, String>> readAll();

  Future<void> write(String id, String key);

  Future<void> delete(String id);
}

class SecureProviderKeyVault implements ProviderKeyVault {
  const SecureProviderKeyVault([this._injected]);

  final FlutterSecureStorage? _injected;
  AppSecureStorage get _storage => AppSecureStorage(_injected);

  /// True when backed by the app's default [AppSecureStorage] (no test
  /// injection), so callers reading other keys from the same store can reuse
  /// one `readAll()` call.
  bool get sharesAppSecureStorage => _injected == null;

  /// Extracts non-empty custom provider keys from a raw secure-storage map.
  static Map<String, String> extractProviderKeys(Map<String, String> all) => {
    for (final entry in all.entries)
      if (entry.key.startsWith(ProviderKeyVault.prefix) && entry.value.isNotEmpty)
        entry.key.substring(ProviderKeyVault.prefix.length): entry.value,
  };

  @override
  Future<Map<String, String>> readAll() async => extractProviderKeys(await _storage.readAll());

  @override
  Future<void> write(String id, String key) => _storage.write(key: '${ProviderKeyVault.prefix}$id', value: key);

  @override
  Future<void> delete(String id) => _storage.delete(key: '${ProviderKeyVault.prefix}$id');
}

final providerKeyVaultProvider = Provider<ProviderKeyVault>((ref) => const SecureProviderKeyVault());

/// Puts saved custom-provider keys back into a freshly connected **local**
/// engine, but only where they are missing: a key that is present (maybe
/// replaced in the web Models page since) is left alone, and keys of providers
/// the engine no longer declares are not pushed anywhere.
///
/// Returns the credential references that were written.
Future<List<String>> healProviderKeys(ProviderBackend backend, ProviderKeyVault vault) async {
  final keys = await vault.readAll();
  if (keys.isEmpty) return const [];
  final settings = await backend.read();
  if (settings == null) return const [];
  final wanted = <String, String>{};
  for (final MapEntry(key: id, value: key) in keys.entries) {
    final ref = settings.byRoute(id)?.apiKeyEnv;
    if (ref != null && ref.isNotEmpty) wanted[ref] = key;
  }
  if (wanted.isEmpty) return const [];
  final status = await backend.credentials(wanted.keys.toList());
  final written = <String>[];
  for (final MapEntry(key: ref, value: key) in wanted.entries) {
    final s = status[ref];
    if (s != null && (s.configured || !s.writable)) continue;
    await backend.storeKey(ref, key);
    written.add(ref);
  }
  return written;
}

/// A confirmed AI request can restore one existing local binding. Neither
/// a destination reference nor a secret may come from the model.
Future<void> restoreProviderKey(ProviderBackend backend, ProviderKeyVault vault, String provider) async {
  if (!backend.isLocal) throw StateError('只能为本机引擎补填密钥');
  final ref = (await backend.read())?.byRoute(provider)?.apiKeyEnv;
  if (ref == null || ref.isEmpty) throw StateError('没有找到这个提供商的凭据位置');
  final status = (await backend.credentials([ref]))[ref];
  if (status == null || !status.writable || status.configured) throw StateError('凭据不可写或已有密钥，未覆盖');
  final key = (await vault.readAll())[provider];
  if (key == null || key.isEmpty) throw StateError('本机没有保存这个提供商的密钥');
  await backend.storeKey(ref, key);
}
