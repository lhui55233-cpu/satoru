// 自选主对话:设置/替换/取消/持久化,重启默认打开主对话。

import 'dart:convert';

import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/main_session_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('restart opens the main session over the last-session slot', () async {
    const hostKey = 'local:local';
    SharedPreferences.setMockInitialValues({
      'last_session_selection': jsonEncode({'host': hostKey, 'sessionId': 'last-one'}),
      MainSessionController.prefsKey: jsonEncode({'host': hostKey, 'sessionId': 'main-one'}),
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(currentSessionProvider);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(container.read(currentSessionProvider), 'main-one');
    container.read(mainSessionProvider);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(container.read(mainSessionProvider), 'main-one');
  });

  test('set, replace and clear the main session, persisted host-bound', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final main = container.read(mainSessionProvider.notifier);
    expect(container.read(mainSessionProvider), isNull);

    main.setMain('s1');
    expect(container.read(mainSessionProvider), 's1');
    await Future<void>.delayed(Duration.zero);
    var prefs = await SharedPreferences.getInstance();
    var saved = jsonDecode(prefs.getString(MainSessionController.prefsKey)!);
    expect(saved['sessionId'], 's1');
    expect(saved['host'], MainSessionController.hostKey(container.read(activeHostProvider)));

    // 再设别的自动替换,同一时间只有一个。
    main.setMain('s2');
    expect(container.read(mainSessionProvider), 's2');
    await Future<void>.delayed(Duration.zero);
    prefs = await SharedPreferences.getInstance();
    saved = jsonDecode(prefs.getString(MainSessionController.prefsKey)!);
    expect(saved['sessionId'], 's2');

    main.clearMain();
    expect(container.read(mainSessionProvider), isNull);
    // 等异步落盘真落完,免得晚到的清除盖掉下一测试的存档。
    await Future<void>.delayed(const Duration(milliseconds: 100));
    prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(MainSessionController.prefsKey), isNull);
  });

  test('a main session from another host is not adopted', () async {
    SharedPreferences.setMockInitialValues({
      MainSessionController.prefsKey: jsonEncode({'host': 'ssh:other', 'sessionId': 'foreign'}),
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(mainSessionProvider);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(container.read(mainSessionProvider), isNull);
  });
}
