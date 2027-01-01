import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/spaces_state.dart';
import 'package:dsh_app/ui/spaces/space_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget host(Widget child) => MaterialApp(
  locale: const Locale('zh'),
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  home: child,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('confirm or cancel deletion without double submitting', (tester) async {
    final store = SpacesStore();
    final entry = await store.createSpace('test');
    final item = await store.addItem(spaceId: entry.id, title: 'title', source: 'body', kind: SpaceItemKind.doc);
    await tester.pumpWidget(host(SpacePage(space: entry)));
    await tester.pumpAndSettle();
    final delete = find.byKey(const ValueKey('space-delete'));
    await tester.tap(delete);
    await tester.tap(delete, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('test · 1'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect((await store.loadItems(entry.id)).single.id, item.id);
    for (final confirm in [false, true]) {
      await tester.tap(find.byTooltip('删除'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(confirm ? '删除' : '取消').last);
      await tester.pumpAndSettle();
      expect((await store.loadItems(entry.id)).length, confirm ? 0 : 1);
    }
  });
}
