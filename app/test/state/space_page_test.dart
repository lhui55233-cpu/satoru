import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/spaces_state.dart';
import 'package:dsh_app/ui/spaces/space_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _FailOnce extends InMemorySharedPreferencesStore {
  _FailOnce() : super.empty();
  bool first = true;

  @override
  Future<Map<String, Object>> getAll() async {
    if (first) {
      first = false;
      throw StateError('injected read failure');
    }
    return super.getAll();
  }
}

Widget host(Widget child) => MaterialApp(
  locale: const Locale('zh'),
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  home: child,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('storage error can retry into the empty state', (tester) async {
    SharedPreferencesStorePlatform.instance = _FailOnce();
    await tester.pumpWidget(
      host(
        const SpacePage(
          space: SpaceEntry(id: 'a', name: 'test'),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('重试'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.byType(ListView), findsOneWidget);
    expect(find.text('重试'), findsNothing);
  });

  testWidgets('both forms retain the body until a trimmed title is entered', (tester) async {
    await tester.pumpWidget(
      host(
        Builder(
          builder: (context) =>
              TextButton(onPressed: () => showCreateSpaceDialog(context), child: const Text('create')),
        ),
      ),
    );
    await tester.tap(find.text('create'));
    final store = SpacesStore();
    for (final create in [true, false]) {
      await tester.pumpAndSettle();
      final body = '正文' * (create ? 10 : 800);
      final fields = find.byType(EditableText);
      await tester.enterText(fields.last, body);
      for (final invalid in ['', '   ']) {
        await tester.enterText(fields.first, invalid);
        await tester.tap(find.byType(FilledButton));
        await tester.pumpAndSettle();
        expect(find.text('必填'), findsOneWidget);
        expect(tester.widget<EditableText>(fields.last).controller.text, body);
      }
      await tester.enterText(fields.first, ' 标题 ');
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      final entry = (await store.load()).$1.single;
      expect(entry.name, '标题');
      if (create) {
        await tester.pumpWidget(host(SpacePage(space: entry)));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('space-add-doc')));
      } else {
        expect((await store.loadItems(entry.id)).single.source, body);
      }
    }
  });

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
