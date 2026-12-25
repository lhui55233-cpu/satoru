// 删环境真清数据:历史/上次地址随账号清掉;profile 使用中重试到删成;
// 不支持隔离不重试;删最后一个环境留下的是新建的空默认环境。

import 'package:dsh_app/ui/web/browser_accounts.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dsh/web_profile');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('purgeAccount clears history and last address', () async {
    SharedPreferences.setMockInitialValues({});
    final store = BrowserAccountStore();
    const a = BrowserAccount(id: 'a', name: 'A');
    await store.recordHistory(a, Uri.parse('https://github.com/x'));
    await store.saveLastUrl(a, Uri.parse('https://github.com/x'));

    await store.purgeAccount(a.id);

    expect(await store.loadHistory(a), isEmpty);
    expect(await store.loadLastUrl(a), isNull);
  });

  test('delete retries while profile in use, then reports deleted', () async {
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'deleteProfile');
      calls++;
      return calls < 3 ? 'inUse' : 'deleted';
    });

    final result = await WebProfileChannel.deleteProfileWithRetry('satoru-browser-a', delay: Duration.zero);

    expect(result, ProfileDeleteResult.deleted);
    expect(calls, 3);
  });

  test('unsupported isolation is reported once, not retried', () async {
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls++;
      expect((call.arguments as Map)['clearSharedIfUnsupported'], isTrue);
      return 'unsupported';
    });

    final result = await WebProfileChannel.deleteProfileWithRetry(
      'satoru-browser-a',
      clearSharedIfUnsupported: true,
      delay: Duration.zero,
    );

    expect(result, ProfileDeleteResult.unsupported);
    expect(calls, 1);
  });

  test('removing the last account leaves a fresh empty default', () {
    const state = BrowserAccounts(
      accounts: [BrowserAccount(id: 'a', name: 'A', signedIn: true)],
      activeId: 'a',
    );
    final next = state.remove('a', fallbackId: 'fresh');
    expect(next.accounts.single.id, 'fresh');
    expect(next.accounts.single.name, isEmpty);
    expect(next.accounts.single.signedIn, isFalse);
    expect(next.activeId, 'fresh');
  });

  test('markSignedOut resets only that account', () {
    const state = BrowserAccounts(
      accounts: [
        BrowserAccount(id: 'a', name: 'A', signedIn: true),
        BrowserAccount(id: 'b', name: 'B', signedIn: true),
      ],
      activeId: 'a',
    );
    final next = state.markSignedOut('a');
    expect(next.accounts[0].signedIn, isFalse);
    expect(next.accounts[1].signedIn, isTrue);
  });
}
