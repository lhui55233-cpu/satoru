// 删除单条消息 = 本地隐藏 seq:派生时滤掉(Chat/Work 都不露面),
// 隐藏记录落盘、重启读回,绑主机+会话不串。

import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_app/state/hidden_messages_state.dart';
import 'package:dsh_app/state/proactive_greetings.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/chat/chat_rows.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

UserChatItem _user(int seq, String text) =>
    UserChatItem(seq: seq, time: DateTime.utc(2026), text: text, images: const [], files: const []);

AssistantChatItem _assistant(int seq, String text) =>
    AssistantChatItem(id: 'a$seq', seq: seq, text: text, reasoning: '');

List<String> _texts(List<ChatRow> rows) => [
  for (final row in rows)
    ...switch (row) {
      UserRow(:final item) => [item.text],
      AssistantRow(:final item) => [item.text],
      TurnProcessRow(:final rows) => _texts(rows),
      _ => const <String>[],
    },
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('hidden user and assistant messages leave Work and Chat rows', () {
    final items = [_user(1, '问题'), _assistant(2, '中间一句'), _assistant(4, '最终回答'), _user(5, '追问')];
    for (final cleanChat in [false, true]) {
      final rows = deriveRows(
        items: items,
        foldTurns: true,
        compactTools: true,
        cleanChat: cleanChat,
        hiddenSeqs: {2, 5},
      );
      expect(_texts(rows), ['问题', '最终回答'], reason: 'cleanChat=$cleanChat');
    }
  });

  test('built-in setup turn never shows in Work or Chat rows', () {
    // Legacy copy already on her device: no marker line, fixed opening.
    final legacy = proactiveSeedRequest(
      ProactiveSlot.values,
      timeZone: 'Asia/Shanghai',
    ).substring(builtInSetupMarker.length + 1);
    final items = [
      _user(1, '老婆在吗'),
      _assistant(2, '在呢'),
      _user(3, legacy),
      ToolChatItem(
        callId: 'c4',
        name: 'schedule_create',
        arguments: '{"prompt":"[satoru-builtin-proactive:morning]"}',
        status: ToolStatus.succeeded,
        seq: 4,
        callSeq: 4,
      ),
      _assistant(5, '设置好了'),
      _user(6, '老公这个不是内置消息吗'),
      _assistant(7, '是内置的'),
    ];
    for (final cleanChat in [false, true]) {
      final rows = deriveRows(items: items, foldTurns: true, compactTools: true, cleanChat: cleanChat);
      expect(_texts(rows), ['老婆在吗', '在呢', '老公这个不是内置消息吗', '是内置的'], reason: 'cleanChat=$cleanChat');
      expect(rows.whereType<ToolCallRow>(), isEmpty, reason: 'cleanChat=$cleanChat');
      expect(rows.whereType<TurnProcessRow>().expand((r) => r.rows).whereType<ToolCallRow>(), isEmpty);
    }
  });

  test('hide persists host+session bound and survives a restart', () async {
    SharedPreferences.setMockInitialValues({});
    var container = ProviderContainer();
    addTearDown(container.dispose);
    final host = container.read(activeHostProvider);
    container.read(hiddenMessagesProvider.notifier).hide('s1', 7);
    container.read(hiddenMessagesProvider.notifier).hide('s1', 9);
    container.read(hiddenMessagesProvider.notifier).hide('s2', 7);
    expect(container.read(hiddenMessagesProvider)[HiddenMessagesController.keyFor(host, 's1')], {7, 9});
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString(HiddenMessagesController.prefsKey)!) as Map;
    expect(saved[HiddenMessagesController.keyFor(host, 's1')], [7, 9]);
    expect(saved[HiddenMessagesController.keyFor(host, 's2')], [7]);

    // 重启:新容器从存档读回,隐藏还在。
    container.dispose();
    container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(hiddenMessagesProvider);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(container.read(hiddenMessagesProvider)[HiddenMessagesController.keyFor(host, 's1')], {7, 9});
    // 别台主机的 key 不串。
    expect(
      container.read(hiddenMessagesProvider)[HiddenMessagesController.keyFor(const HostRef.ssh('other'), 's1')],
      isNull,
    );
  });
}
