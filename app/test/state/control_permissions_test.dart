// 操控权限 › 后台浏览器操作:默认开(开关出现前的行为),关掉后持久化且
// 执行层拦下 browser_*(browser_close 除外),重开恢复。

import 'package:dsh_app/state/browser_agent_state.dart';
import 'package:dsh_app/state/control_permissions_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    registerBrowserAgentExecutor((action, args, {required bool confirmed}) async => 'ran:$action');
  });

  test('没存过默认开,执行放行', () async {
    expect(await browserAgentEnabledInPrefs(), isTrue);
    expect(await executeBrowserAction('browser_open', const {'url': 'https://example.com'}), 'ran:browser_open');
  });

  test('关掉后写入 prefs,新容器读回关,执行被拦但 close 放行', () async {
    final first = ProviderContainer();
    addTearDown(first.dispose);
    expect(await first.read(browserAgentEnabledProvider.future), isTrue);
    await first.read(browserAgentEnabledProvider.notifier).set(false);
    expect(first.read(browserAgentEnabledProvider).value, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(browserAgentEnabledKey), isFalse);

    // A fresh container is the next session: the switch is still off.
    final second = ProviderContainer();
    addTearDown(second.dispose);
    expect(await second.read(browserAgentEnabledProvider.future), isFalse);

    await expectLater(executeBrowserAction('browser_click', const {'text': '下一页'}), throwsA(isA<StateError>()));
    await expectLater(executeBrowserAction('browser_read', const {}), throwsA(isA<StateError>()));
    expect(await executeBrowserAction('browser_close', const {}), 'ran:browser_close');
  });

  test('重新打开后持久化为开,执行恢复', () async {
    SharedPreferences.setMockInitialValues({browserAgentEnabledKey: false});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(await container.read(browserAgentEnabledProvider.future), isFalse);
    await container.read(browserAgentEnabledProvider.notifier).set(true);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(browserAgentEnabledKey), isTrue);
    expect(await executeBrowserAction('browser_open', const {'url': 'https://example.com'}), 'ran:browser_open');
  });
}
