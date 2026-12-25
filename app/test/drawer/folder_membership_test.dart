// 文件夹里的会话不许自己掉出来:清单一时缺了它(归档还没落地、重连
// 快照、分区读)不等于它被删了,归属留着,清单回来它还在文件夹里;
// 并发更新按序落盘,重启后归属不丢。
import 'dart:convert';

import 'package:dsh_app/state/drawer_view_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_client/dsh_client.dart' show SessionProjections, SessionSummary;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

SessionSummary session(String id) => SessionSummary(
  sessionId: id,
  updatedAt: DateTime(2026, 12, 25, 15),
  running: false,
  blank: false,
  agentAvailable: true,
  projections: SessionProjections.empty,
);

List<DrawerBlock> blocks(List<SessionSummary> sessions, DrawerView view) => drawerBlocks(
  sessions: sessions,
  pinnedIds: const [],
  view: view,
  filter: DrawerFilter.all,
  pending: const {},
  unread: const {},
  createdAt: const {},
  now: DateTime(2026, 12, 25, 16),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final key = DrawerViewController.keyFor(HostRef.local);

  test('a session missing from one list is back in its folder on the next', () {
    const view = DrawerView(
      loaded: true,
      folders: [
        DrawerFolder(id: 'f1', name: '破甲测试', sessionIds: ['filed']),
      ],
    );
    // 归档/重连时清单里暂时没有 filed:文件夹还在,别的会话照常。
    final partial = blocks([session('other')], view);
    expect(partial.whereType<FolderBlock>().single.folder.sessionIds, ['filed']);
    // 清单回来:filed 还在文件夹里,不掉到日期组。
    final full = blocks([session('filed'), session('other')], view);
    expect(full.whereType<FolderBlock>().single.items.map((s) => s.sessionId), ['filed']);
    expect(full.whereType<DayBlock>().expand((b) => b.items).map((s) => s.sessionId), ['other']);
  });

  test('concurrent updates land in order and survive a restart', () async {
    SharedPreferences.setMockInitialValues({
      key: jsonEncode({
        'folders': [
          {'id': 'f1', 'name': '旧名', 'sessions': <String>[]},
        ],
        'sort': 'activity',
      }),
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(drawerViewProvider.notifier);
    // 不等彼此:移入、折叠、改名连发,谁也不许盖掉谁。
    final moves = Future.wait([
      controller.moveSessions(['s1'], 'f1'),
      controller.setCollapsed('f1', true),
      controller.updateFolder('f1', name: '新名'),
      controller.moveSessions(['s2'], 'f1'),
    ]);
    await moves;
    final view = container.read(drawerViewProvider);
    expect(view.folders.single.name, '新名');
    expect(view.folders.single.collapsed, isTrue);
    expect(view.folders.single.sessionIds, containsAll(['s1', 's2']));

    // 重启:新容器从 prefs 读回,归属都在。
    final restarted = ProviderContainer();
    addTearDown(restarted.dispose);
    await restarted.read(drawerViewProvider.notifier).ready();
    final restored = restarted.read(drawerViewProvider);
    expect(restored.folders.single.sessionIds, containsAll(['s1', 's2']));
    expect(restored.folders.single.name, '新名');
  });

  test('only a confirmed deletion unfiles a session', () async {
    SharedPreferences.setMockInitialValues({
      key: jsonEncode({
        'folders': [
          {
            'id': 'f1',
            'name': '破甲测试',
            'sessions': ['gone', 'kept'],
          },
        ],
        'sort': 'activity',
      }),
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(drawerViewProvider.notifier);
    await controller.ready();
    await controller.forgetSessions({'gone'}, isCurrent: () => true);
    expect(container.read(drawerViewProvider).folders.single.sessionIds, ['kept']);
  });
}
