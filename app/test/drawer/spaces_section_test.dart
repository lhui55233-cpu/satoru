// 抽屉空间书架:默认收起只留一行、点开看书架、书脊横排名、点抽出封面、再点打开、标题加号创建、空状态。
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/spaces_state.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child) {
  return MaterialApp(
    locale: const Locale('zh'),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    theme: buildLightTheme().copyWith(scaffoldBackgroundColor: Colors.white),
    home: Scaffold(
      body: Padding(padding: const EdgeInsets.fromLTRB(20, 24, 10, 8), child: child),
    ),
  );
}

void main() {
  testWidgets('点书抽出封面,再点封面打开空间', (tester) async {
    SpaceEntry? opened;
    var created = 0;
    await tester.pumpWidget(
      _host(
        DrawerSpacesSection(
          spaces: const [
            SpaceEntry(id: 'a', name: '毕业论文', description: '开题与正文'),
            SpaceEntry(id: 'b', name: '小未来手机'),
          ],
          selectedId: 'a',
          onOpen: (space) => opened = space,
          onCreate: () => created++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('空间'), findsOneWidget);
    // 默认不展开:书架不在,点一行入口才看。
    expect(find.text('毕业论文'), findsNothing);
    expect(find.byKey(const ValueKey('drawer-space-b')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('drawer-spaces-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('毕业论文'), findsOneWidget);
    expect(find.byKey(const ValueKey('drawer-space-cover-b')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('drawer-space-b')));
    await tester.pumpAndSettle();
    expect(opened, isNull);
    expect(find.byKey(const ValueKey('drawer-space-cover-b')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('drawer-space-b')));
    await tester.pumpAndSettle();
    expect(opened?.id, 'b');

    await tester.tap(find.byKey(const ValueKey('drawer-space-create')));
    expect(created, 1);
  });

  testWidgets('多空间横滑不溢出,无虚线创建书脊', (tester) async {
    var created = 0;
    final spaces = [for (var i = 0; i < 9; i++) SpaceEntry(id: '$i', name: '空间$i')];
    await tester.pumpWidget(
      _host(DrawerSpacesSection(spaces: spaces, selectedId: null, onOpen: (_) {}, onCreate: () => created++)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('drawer-space-0')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('drawer-spaces-toggle')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.drag(find.byKey(const ValueKey('drawer-space-0')), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('drawer-space-new-book')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('drawer-space-create')));
    expect(created, 1);
  });

  testWidgets('空状态只有标题行加号创建', (tester) async {
    var created = 0;
    await tester.pumpWidget(
      _host(DrawerSpacesSection(spaces: const [], selectedId: null, onOpen: (_) {}, onCreate: () => created++)),
    );
    await tester.pumpAndSettle();
    expect(find.text('空间'), findsOneWidget);
    expect(find.byKey(const ValueKey('drawer-space-new-book')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('drawer-spaces-toggle')));
    await tester.pumpAndSettle();
    // 空空间展开是一行空状态,不是一整块空白书架。
    expect(find.byKey(const ValueKey('drawer-spaces-empty')), findsOneWidget);
    expect(find.text('这里还空着'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('drawer-space-create')));
    expect(created, 1);
  });

  testWidgets('抽屉关开重置展开', (tester) async {
    Widget host(bool enabled) => _host(
      TickerMode(
        enabled: enabled,
        child: DrawerSpacesSection(
          spaces: const [SpaceEntry(id: 'a', name: '毕业论文')],
          selectedId: null,
          onOpen: (_) {},
          onCreate: () {},
        ),
      ),
    );
    await tester.pumpWidget(host(true));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('drawer-spaces-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('毕业论文'), findsOneWidget);
    await tester.pumpWidget(host(false));
    await tester.pumpWidget(host(true));
    await tester.pumpAndSettle();
    expect(find.text('毕业论文'), findsNothing, reason: '关抽屉后重开收起');
  });
}
