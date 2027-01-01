import 'package:dsh_app/state/browser_agent_state.dart';
import 'package:dsh_app/state/dsh_control_state.dart';
import 'package:dsh_app/state/provider_backend.dart';
import 'package:dsh_app/state/provider_keys.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Backend extends Fake implements ProviderBackend {
  @override
  bool isLocal = true;
  final writes = <String>[];
  bool configured = false;

  @override
  Future<ProviderSettings?> read() async => const ProviderSettings(
    revision: 1,
    profiles: [ProviderProfile(route: 'local', apiKeyEnv: 'LOCAL_REF')],
  );

  @override
  Future<Map<String, CredentialStatus>> credentials(List<String> refs) async => {
    'LOCAL_REF': CredentialStatus(configured: configured, writable: true),
  };

  @override
  Future<void> storeKey(String ref, String key) async {
    expect(key, 'fixture');
    writes.add(ref);
    configured = true;
  }
}

class _Vault extends Fake implements ProviderKeyVault {
  @override
  Future<Map<String, String>> readAll() async => {'local': 'fixture', 'unknown': 'not-used'};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('saved credential can only restore its own missing local binding', () async {
    final backend = _Backend();
    final vault = _Vault();
    await expectLater(restoreProviderKey(backend, vault, 'unknown'), throwsStateError);
    backend.isLocal = false;
    await expectLater(restoreProviderKey(backend, vault, 'local'), throwsStateError);
    backend.isLocal = true;
    await restoreProviderKey(backend, vault, 'local');
    await expectLater(restoreProviderKey(backend, vault, 'local'), throwsStateError);
    expect(backend.writes, ['LOCAL_REF']);
  });

  test('sensitive actions cannot acquire timed or browser session grants', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final grants = container.read(dshControlGrantsProvider.notifier);
    BrowserSessionGrant.grant();
    addTearDown(BrowserSessionGrant.revoke);
    for (final (action, args) in <(String, Map<String, Object?>)>[
      ('stop_engine', {}),
      ('delete_session', {}),
      ('install_plugin', {}),
      ('fill_api_key', {'provider': 'local'}),
      ('browser_click', {'selector': '#continue'}),
      ('browser_click', {'text': '提交'}),
      ('browser_fill', {'field': 'API key', 'value': 'input'}),
      ('browser_fill', {'field': '令牌', 'value': 'input'}),
      ('browser_fill', {'field': '备注', 'value': 'Bearer input'}),
    ]) {
      final request = DshControlRequest(action: action, args: args, summary: 'sensitive');
      grants.grant(request, const Duration(days: 1));
      expect(grants.isGranted(request, sessionManageAutoAllow: true), isFalse, reason: action);
      expect(BrowserSessionGrant.covers(action, args), isFalse, reason: action);
      await expectLater(
        executeDshControl(container, request, ownSessionId: 's', setModel: (_) async => true),
        throwsStateError,
      );
    }
    expect(container.read(dshControlGrantsProvider), isEmpty);
  });

  test('a browser confirmation is local to the exact execution', () async {
    var executions = 0;
    registerBrowserAgentExecutor((action, args, {required bool confirmed}) async {
      expect(confirmed, isTrue);
      executions++;
      return 'ok';
    });
    const args = {'field': 'API_KEY', 'value': 'input', 'confirmed': true};
    await executeBrowserAction('browser_fill', args, confirmed: true);
    await expectLater(executeBrowserAction('browser_fill', args), throwsA(isA<BrowserConfirmationRequired>()));
    expect(executions, 1);
  });
}
