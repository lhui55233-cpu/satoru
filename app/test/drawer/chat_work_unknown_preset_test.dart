// Chat/Work 模式误判藏会话:预设缺失/未知(冷会话投影降级)不能默认
// 判 Work 把整批藏进 Work;未知两边都露,已知 chat/standard 仍只露
// 自己那边。切模式选会话已知优先、未知兜底;显示层未知按记住的模式。
import 'package:dsh_app/state/chat_mode.dart';
import 'package:dsh_app/state/drawer_view_state.dart';
import 'package:dsh_app/state/session_modes.dart';
import 'package:dsh_client/dsh_client.dart' show SessionProjections, SessionSummary;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

SessionSummary session(String id, DateTime updatedAt, {String? preset}) => SessionSummary(
  sessionId: id,
  updatedAt: updatedAt,
  running: false,
  blank: false,
  agentAvailable: true,
  projections: preset == null ? SessionProjections.empty : SessionProjections(0, {'agentPreset': preset}),
);

List<String> idsInMode(
  List<SessionSummary> sessions,
  ChatMode mode, {
  DrawerView view = const DrawerView(loaded: true),
}) => [
  for (final b in drawerBlocks(
    sessions: sessions,
    pinnedIds: const [],
    view: view,
    filter: DrawerFilter.all,
    pending: const {},
    unread: const {},
    createdAt: const {},
    now: DateTime(2026, 12, 26, 16),
    mode: mode,
    mainSessionId: null,
  ))
    for (final s in b.items) s.sessionId,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final t = DateTime(2026, 12, 26, 15);

  test('knownFromPreset only decides chat/standard', () {
    expect(ChatMode.knownFromPreset('chat'), ChatMode.chat);
    expect(ChatMode.knownFromPreset('standard'), ChatMode.work);
    expect(ChatMode.knownFromPreset(null), isNull);
    expect(ChatMode.knownFromPreset(''), isNull);
    expect(ChatMode.knownFromPreset('custom-x'), isNull);
  });

  test('unknown-preset sessions show on both sides, known only on theirs', () {
    final sessions = [
      session('chat-one', t, preset: 'chat'),
      session('work-one', t, preset: 'standard'),
      session('cold', t),
      session('custom', t, preset: 'custom-x'),
    ];
    expect(idsInMode(sessions, ChatMode.chat), containsAll(['chat-one', 'cold', 'custom']));
    expect(idsInMode(sessions, ChatMode.chat), isNot(contains('work-one')));
    expect(idsInMode(sessions, ChatMode.work), containsAll(['work-one', 'cold', 'custom']));
    expect(idsInMode(sessions, ChatMode.work), isNot(contains('chat-one')));
  });

  test('folder of unknown sessions is not hidden as other-side shell', () {
    final sessions = [session('cold', t), session('work-one', t, preset: 'standard')];
    const view = DrawerView(
      loaded: true,
      folders: [
        DrawerFolder(id: 'f-cold', name: '冷会话', sessionIds: ['cold']),
        DrawerFolder(id: 'f-work', name: 'Work', sessionIds: ['work-one']),
      ],
    );
    expect(idsInMode(sessions, ChatMode.chat, view: view), ['cold']);
    expect(idsInMode(sessions, ChatMode.work, view: view), containsAll(['cold', 'work-one']));
  });

  test('latestSessionIdForMode prefers known, falls back to unknown', () {
    final newer = t.add(const Duration(hours: 1));
    final sessions = [
      session('cold-newer', newer),
      session('chat-known', t, preset: 'chat'),
      session('work-known', t, preset: 'standard'),
    ];
    expect(latestSessionIdForMode(sessions, ChatMode.chat), 'chat-known');
    expect(latestSessionIdForMode(sessions, ChatMode.work), 'work-known');
    // 这边没有已知会话时选最近的未知,不停空状态。
    expect(latestSessionIdForMode([session('cold', t)], ChatMode.chat), 'cold');
    expect(latestSessionIdForMode([session('cold', t)], ChatMode.work), 'cold');
    // 只有另一边已知会话时仍是 null。
    expect(latestSessionIdForMode([session('work-known', t, preset: 'standard')], ChatMode.chat), isNull);
  });

  test('isChatModeProvider: unknown preset follows remembered mode', () {
    for (final remembered in ChatMode.values) {
      final container = ProviderContainer(
        overrides: [
          sessionModesProvider('s').overrideWithValue(const SessionModes(agentPreset: 'custom-x')),
        ],
      );
      addTearDown(container.dispose);
      container.read(chatModeProvider.notifier).select(remembered);
      expect(container.read(isChatModeProvider('s')), remembered == ChatMode.chat);
    }
    // 已知预设说了算,不看记住的模式。
    final container = ProviderContainer(
      overrides: [sessionModesProvider('s').overrideWithValue(const SessionModes(agentPreset: 'standard'))],
    );
    addTearDown(container.dispose);
    container.read(chatModeProvider.notifier).select(ChatMode.chat);
    expect(container.read(isChatModeProvider('s')), isFalse);
  });
}
