// 删除单条消息 = 本地隐藏 seq:派生时滤掉(Chat/Work 都不露面),
// 隐藏记录落盘、重启读回,绑主机+会话不串。

import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_app/state/chat_state.dart' show PendingPrompt, engineNoteSources;
import 'package:dsh_app/state/hidden_messages_state.dart';
import 'package:dsh_app/state/proactive_greetings.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/chat/chat_rows.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

UserChatItem _user(int seq, String text, {String sourceKind = 'user'}) => UserChatItem(
  seq: seq,
  time: DateTime.utc(2026),
  text: text,
  images: const [],
  files: const [],
  sourceKind: sourceKind,
);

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
    final legacy =
        '内置设置：请依次调用 3 次 schedule_create，参数原样使用；\n'
        '${ProactiveSlot.morning.marker} ${ProactiveSlot.noon.marker} ${ProactiveSlot.evening.marker}';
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

  test('engine restart continuation never shows, landed or pending, Work or Chat', () {
    const restart =
        'The Harness was restarted while you were working in this session. '
        'The user wants you to continue the previous work.';
    final items = [
      _user(1, '继续干活'),
      _assistant(2, '干到一半'),
      _user(3, restart, sourceKind: 'session-auto-resume'),
      _user(4, 'compacted summary', sourceKind: 'compact-checkpoint'),
      _assistant(5, '接着干完了'),
      // 真人消息哪怕原样引用这句英文也不藏;助手正文更不藏。
      _user(6, restart),
      _user(7, 'sdk 那边发的', sourceKind: 'sdk-user'),
      _user(8, '未知来源', sourceKind: 'some-future-client'),
      _assistant(9, '他说 The Harness was restarted 是续跑提示'),
    ];
    final pending = [
      PendingPrompt(
        requestId: 'r1',
        text: restart,
        time: DateTime.utc(2026),
        sourceKind: 'session-auto-resume',
      ),
      PendingPrompt(requestId: 'r2', text: '排队中的真人消息', time: DateTime.utc(2026)),
    ];
    for (final cleanChat in [false, true]) {
      final rows = deriveRows(
        items: items,
        pending: pending,
        foldTurns: true,
        compactTools: true,
        cleanChat: cleanChat,
      );
      expect(
        _texts(rows),
        ['继续干活', '干到一半', '接着干完了', restart, 'sdk 那边发的', '未知来源', '他说 The Harness was restarted 是续跑提示'],
        reason: 'cleanChat=$cleanChat',
      );
      expect(
        rows.whereType<PendingRow>().map((r) => r.prompt.text),
        ['排队中的真人消息'],
        reason: 'cleanChat=$cleanChat',
      );
    }
    // 判定边界:已知合成来源才藏,真人与未知来源不在集合里。
    expect(engineNoteSources, contains('session-auto-resume'));
    expect(engineNoteSources, isNot(contains('user')));
    expect(engineNoteSources, isNot(contains('sdk-user')));
    expect(engineNoteSources, isNot(contains('tool-jobs')));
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

  test('edit in place: range hides edited segment, new resend stays, no branch', () {
    final items = [_user(1, '第一问'), _assistant(2, '第一答'), _user(3, '原消息'), _assistant(4, '旧回复'), _user(9, '编辑版'), _assistant(10, '新回复')];
    for (final cleanChat in [false, true]) {
      final rows = deriveRows(items: items, foldTurns: true, compactTools: true, cleanChat: cleanChat, hiddenRanges: [(3, 4)]);
      expect(_texts(rows), ['第一问', '第一答', '编辑版', '新回复'], reason: 'cleanChat=$cleanChat');
    }
  });

  test('edited range persists and survives a restart', () async {
    SharedPreferences.setMockInitialValues({});
    var container = ProviderContainer();
    addTearDown(container.dispose);
    final host = container.read(activeHostProvider);
    container.read(editedRangesProvider.notifier).hideRange('s1', 3, 8);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    container.dispose();
    container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(editedRangesProvider);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(container.read(editedRangesProvider)[HiddenMessagesController.keyFor(host, 's1')], [(3, 8)]);
    // 发送失败回滚:区间可撤,旧历史回来。
    container.read(editedRangesProvider.notifier).removeRange('s1', 3, 8);
    expect(container.read(editedRangesProvider)[HiddenMessagesController.keyFor(host, 's1')], isEmpty);
  });
}
