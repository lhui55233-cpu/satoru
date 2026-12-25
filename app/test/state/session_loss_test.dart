// 记录丢失第二条路径:被动丢失不覆盖上次会话槽,主动新对话才覆盖;
// 归档撤销窗够长;重置默认保留对话记录。

import 'dart:convert';

import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('passive loss keeps the last-session slot, explicit new chat overwrites it', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final current = container.read(currentSessionProvider.notifier);

    current.select('s1');
    await Future<void>.delayed(Duration.zero);
    var prefs = await SharedPreferences.getInstance();
    expect(jsonDecode(prefs.getString('last_session_selection')!)['sessionId'], 's1');

    // 引擎误报 not-found 之类的被动丢失:画面先空着,槽里还是 s1,重启能找回。
    current.loseCurrent();
    expect(container.read(currentSessionProvider), isNull);
    await Future<void>.delayed(Duration.zero);
    prefs = await SharedPreferences.getInstance();
    expect(jsonDecode(prefs.getString('last_session_selection')!)['sessionId'], 's1');

    // 她自己点新对话:这才覆盖槽。
    current.select(null);
    await Future<void>.delayed(Duration.zero);
    prefs = await SharedPreferences.getInstance();
    expect(jsonDecode(prefs.getString('last_session_selection')!)['sessionId'], isNull);
  });

  test('archive undo window is long enough to catch a mis-tap', () {
    expect(SessionsController.archiveUndoWindow, greaterThanOrEqualTo(const Duration(seconds: 10)));
  });

  test('reset keeps conversations by default and wires the choice through', () {
    expect(ResetKeep.suggested.conversations, isTrue);
    expect(ResetKeep.suggested.wire, contains('conversations'));
    expect(const ResetKeep().wire, isNot(contains('conversations')));
    expect(const ResetKeep(conversations: true).copyWith(conversations: false).conversations, isFalse);
  });
}
