// 主对话抽屉置顶:平时在抽屉顶部独立一行,列表里抽掉不重复;
// 多选/只读回列表最前;Chat/Work 都露面;状态筛选符合条件时排第一。
import 'package:dsh_app/state/chat_mode.dart';
import 'package:dsh_app/state/drawer_view_state.dart';
import 'package:dsh_client/dsh_client.dart' show SessionProjections, SessionSummary;
import 'package:flutter_test/flutter_test.dart';

SessionSummary session(String id, DateTime updatedAt, {String? preset, bool running = false}) => SessionSummary(
  sessionId: id,
  updatedAt: updatedAt,
  running: running,
  blank: false,
  agentAvailable: true,
  projections: preset == null ? SessionProjections.empty : SessionProjections(0, {'agentPreset': preset}),
);

List<DrawerBlock> blocks({
  required List<SessionSummary> sessions,
  List<String> pinnedIds = const [],
  DrawerView view = const DrawerView(loaded: true),
  DrawerFilter filter = DrawerFilter.all,
  Set<String> unread = const {},
  ChatMode mode = ChatMode.work,
  String? mainSessionId = 'main',
  bool mainAtDrawerTop = true,
}) => drawerBlocks(
  sessions: sessions,
  pinnedIds: pinnedIds,
  view: view,
  filter: filter,
  pending: const {},
  unread: unread,
  createdAt: const {},
  now: DateTime(2026, 12, 24, 16),
  mode: mode,
  mainSessionId: mainSessionId,
  mainAtDrawerTop: mainAtDrawerTop,
);

List<String> idsOf(List<DrawerBlock> blocks) => [
  for (final b in blocks)
    for (final s in b.items) s.sessionId,
];

void main() {
  final today = DateTime(2026, 12, 24, 15);
  final yesterday = DateTime(2026, 12, 23, 15);

  test('main lives at the drawer top, not repeated in the list', () {
    final result = blocks(
      sessions: [
        session('newer', today),
        session('main', yesterday),
        session('filed', today),
        session('pinned', today),
      ],
      pinnedIds: ['pinned'],
      view: const DrawerView(
        loaded: true,
        folders: [
          DrawerFolder(id: 'f1', name: '破甲测试', sessionIds: ['filed']),
        ],
      ),
    );
    expect(result.map((b) => b.runtimeType), [PinnedBlock, FolderBlock, DayBlock]);
    expect(idsOf(result), ['pinned', 'filed', 'newer']);

    // 多选/只读时回列表最前,排在置顶与文件夹之前。
    final inList = blocks(
      sessions: [
        session('newer', today),
        session('main', yesterday),
        session('filed', today),
        session('pinned', today),
      ],
      pinnedIds: ['pinned'],
      mainAtDrawerTop: false,
      view: const DrawerView(
        loaded: true,
        folders: [
          DrawerFolder(id: 'f1', name: '破甲测试', sessionIds: ['filed']),
        ],
      ),
    );
    expect(inList.map((b) => b.runtimeType), [MainBlock, PinnedBlock, FolderBlock, DayBlock]);
    expect(idsOf(inList), ['main', 'pinned', 'filed', 'newer']);
  });

  test('main in a folder or pinned is extracted to the top block', () {
    final result = blocks(
      sessions: [session('main', yesterday), session('other', today)],
      pinnedIds: ['main'],
      view: const DrawerView(
        loaded: true,
        folders: [
          DrawerFolder(id: 'f1', name: '只装主对话', sessionIds: ['main']),
        ],
      ),
    );
    // 文件夹只剩空壳不显示,主对话去顶部、列表里不重复。
    expect(result.whereType<FolderBlock>(), isEmpty);
    expect(result.whereType<MainBlock>(), isEmpty);
    expect(idsOf(result).where((id) => id == 'main'), isEmpty);
  });

  test('main is extracted in both Chat and Work', () {
    // 主对话是 Work 预设,顶部行在 Chat 模式也露面;列表两边都不重复。
    final sessions = [
      session('main', yesterday),
      session('work-other', today),
      session('chat-other', today, preset: 'chat'),
    ];
    final chat = blocks(sessions: sessions, mode: ChatMode.chat);
    expect(idsOf(chat), ['chat-other']);
    final work = blocks(sessions: sessions, mode: ChatMode.work);
    expect(idsOf(work), ['work-other']);
  });

  test('status filters put a matching main first and hide a non-matching one', () {
    final sessions = [
      session('runner', today, running: true),
      session('main', yesterday, running: true),
      session('idle', today),
    ];
    final running = blocks(sessions: sessions, filter: DrawerFilter.running);
    expect(idsOf(running), ['main', 'runner']);

    final unread = blocks(sessions: sessions, filter: DrawerFilter.unread, unread: {'idle'});
    expect(idsOf(unread), ['idle']);

    final unreadMain = blocks(sessions: sessions, filter: DrawerFilter.unread, unread: {'idle', 'main'});
    expect(idsOf(unreadMain), ['main', 'idle']);
  });

  test('no main set keeps the old order', () {
    final result = blocks(sessions: [session('a', yesterday), session('b', today)], mainSessionId: null);
    expect(result.whereType<MainBlock>(), isEmpty);
    expect(idsOf(result), ['b', 'a']);
  });
}
