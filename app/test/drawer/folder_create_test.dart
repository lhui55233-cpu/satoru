// 文件夹创建入口:空文件夹建完立刻可见(工作区范围里也不藏),
// 抽屉「文件夹」标题行有直接新建的加号,标记区不用 emoji。
import 'package:dsh_app/state/drawer_view_state.dart';
import 'package:dsh_app/ui/shell/drawer/folder_mark.dart';
import 'package:dsh_app/ui/shell/drawer/session_tile.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('just-created empty folder shows even inside a workspace scope', () {
    final blocks = drawerBlocks(
      sessions: const [],
      pinnedIds: const [],
      view: const DrawerView(
        loaded: true,
        folders: [DrawerFolder(id: 'f1', name: '新文件夹')],
      ),
      filter: DrawerFilter.all,
      pending: const {},
      unread: const {},
      createdAt: const {},
      now: DateTime(2026, 12, 24),
      scoped: true,
    );
    expect(blocks.whereType<FolderBlock>().map((b) => b.folder.name), ['新文件夹']);
  });

  testWidgets('文件夹 title row add button fires create', (tester) async {
    var created = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        home: Scaffold(
          body: DrawerEyebrow('文件夹', addLabel: '新建文件夹', onAdd: () => created++),
        ),
      ),
    );
    expect(find.text('文件夹'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('drawer-section-add')));
    expect(created, 1);
  });

  testWidgets('legacy emoji mark renders as a folder glyph, not emoji', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        home: const Scaffold(body: FolderMarkGlyph(emoji: '💼')),
      ),
    );
    expect(find.text('💼'), findsNothing);
    expect(find.byType(Icon), findsOneWidget);
  });
}
