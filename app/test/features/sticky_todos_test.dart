import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/sticky_todos.dart';
import 'package:dsh_app/ui/sticky_todos/sticky_todos_entry.dart';
import 'package:dsh_app/ui/sticky_todos/sticky_todos_page.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  StickyTodo makeTodo({
    required String id,
    required String title,
    DateTime? date,
    int? timeMinutes,
    bool done = false,
    DateTime? createdAt,
    int sortOrder = 0,
  }) {
    final now = createdAt ?? DateTime(2026, 12, 26, 9);
    return StickyTodo(
      id: id,
      title: title,
      description: '',
      category: StickyTodoCategory.personal,
      date: date ?? stickyTodoToday(),
      timeMinutes: timeMinutes,
      reservedMinutes: null,
      done: done,
      completedAt: done ? now : null,
      createdAt: now,
      sortOrder: sortOrder,
    );
  }

  Future<void> seedTodos(List<StickyTodo> todos) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      kStickyTodosPrefsKey: jsonEncode(todos.map((todo) => todo.toJson()).toList()),
    });
  }

  Widget buildApp(WidgetTester tester) {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return ProviderScope(
      child: MaterialApp(
        locale: AppLocale.zhCN,
        supportedLocales: AppLocale.supported,
        localizationsDelegates: L10n.localizationsDelegates,
        theme: buildLightTheme(),
        home: const StickyTodosPage(),
      ),
    );
  }

  test('storage survives repository reload', () async {
    final todo = makeTodo(id: 'todo-1', title: '重启后还在', timeMinutes: 9 * 60 + 30);
    await seedTodos(<StickyTodo>[todo]);

    final firstRepository = StickyTodosRepository();
    final loaded = await firstRepository.load();
    expect(loaded, hasLength(1));
    expect(loaded.single.title, '重启后还在');
    expect(loaded.single.timeMinutes, 570);

    final updated = loaded.single.copyWith(done: true, completedAt: DateTime(2026, 12, 26, 10));
    await firstRepository.save(<StickyTodo>[updated]);

    final secondRepository = StickyTodosRepository();
    final reloaded = await secondRepository.load();
    expect(reloaded, hasLength(1));
    expect(reloaded.single.done, isTrue);
    expect(reloaded.single.completedAt, DateTime(2026, 12, 26, 10));
  });

  test('today sorting puts timed items before untimed items', () {
    final today = stickyTodoToday();
    final untimed = makeTodo(id: 'untimed', title: '无时间', date: today, createdAt: DateTime(2026, 12, 26, 8));
    final later = makeTodo(
      id: 'later',
      title: '十点',
      date: today,
      timeMinutes: 10 * 60,
      createdAt: DateTime(2026, 12, 26, 7),
    );
    final earlier = makeTodo(
      id: 'earlier',
      title: '九点',
      date: today,
      timeMinutes: 9 * 60,
      createdAt: DateTime(2026, 12, 26, 11),
    );

    final sorted = stickyTodosForDay(<StickyTodo>[untimed, later, earlier], today);

    expect(sorted.map((todo) => todo.id).toList(), <String>['earlier', 'later', 'untimed']);
  });

  testWidgets('page indicator and arrows disable at both ends', (tester) async {
    await seedTodos(<StickyTodo>[
      makeTodo(id: '1', title: '第一项', timeMinutes: 9 * 60),
      makeTodo(id: '2', title: '第二项', timeMinutes: 10 * 60),
      makeTodo(id: '3', title: '第三项', timeMinutes: 11 * 60),
    ]);

    await tester.pumpWidget(buildApp(tester));
    await tester.pumpAndSettle();

    expect(find.text('1/3'), findsWidgets);

    final previousButton = tester.widget<IconButton>(find.byKey(const ValueKey<String>('sticky_todo_previous_button')));
    final nextButton = tester.widget<IconButton>(find.byKey(const ValueKey<String>('sticky_todo_next_button')));
    expect(previousButton.onPressed, isNull);
    expect(nextButton.onPressed, isNotNull);

    await tester.tap(find.byKey(const ValueKey<String>('sticky_todo_next_button')));
    await tester.pumpAndSettle();
    expect(find.text('2/3'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey<String>('sticky_todo_next_button')));
    await tester.pumpAndSettle();
    expect(find.text('3/3'), findsWidgets);

    final lastNextButton = tester.widget<IconButton>(find.byKey(const ValueKey<String>('sticky_todo_next_button')));
    final lastPreviousButton = tester.widget<IconButton>(
      find.byKey(const ValueKey<String>('sticky_todo_previous_button')),
    );
    expect(lastNextButton.onPressed, isNull);
    expect(lastPreviousButton.onPressed, isNotNull);
  });

  testWidgets('complete shows stamp and undo restores it', (tester) async {
    await seedTodos(<StickyTodo>[makeTodo(id: '1', title: '盖章测试')]);

    await tester.pumpWidget(buildApp(tester));
    await tester.pumpAndSettle();

    expect(find.text('已完成 0 / 1'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('sticky_todo_done_button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey<String>('sticky_todo_done_stamp')), findsOneWidget);
    expect(find.text('已完成 1 / 1'), findsOneWidget);

    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(kStickyTodosPrefsKey);
    expect(raw, isNotNull);
    final decoded = jsonDecode(raw!) as List<dynamic>;
    final first = decoded.first as Map<String, dynamic>;
    expect(first['done'], isTrue);
    expect(first['completedAt'], isNotNull);

    await tester.tap(find.byKey(const ValueKey<String>('sticky_todo_done_button')));
    await tester.pumpAndSettle();

    expect(find.text('已完成 0 / 1'), findsOneWidget);

    final rawAfterUndo = preferences.getString(kStickyTodosPrefsKey);
    final decodedAfterUndo = jsonDecode(rawAfterUndo!) as List<dynamic>;
    final firstAfterUndo = decodedAfterUndo.first as Map<String, dynamic>;
    expect(firstAfterUndo['done'], isFalse);
    expect(firstAfterUndo['completedAt'], isNull);
  });

  testWidgets('progress counts only today todos', (tester) async {
    final today = stickyTodoToday();
    final yesterday = today.subtract(const Duration(days: 1));

    await seedTodos(<StickyTodo>[
      makeTodo(id: 'today-done', title: '今日已完成', date: today, done: true),
      makeTodo(id: 'today-open', title: '今日未完成', date: today, timeMinutes: 12 * 60),
      makeTodo(id: 'yesterday-open', title: '昨日未完成', date: yesterday),
    ]);

    await tester.pumpWidget(buildApp(tester));
    await tester.pumpAndSettle();

    expect(find.text('共 2 项'), findsOneWidget);
    expect(find.text('已完成 1 / 2'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
  });

  testWidgets('empty state is shown when there are no todos', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});

    await tester.pumpWidget(buildApp(tester));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey<String>('sticky_todo_empty_state')), findsOneWidget);
    expect(find.text('今天还没有待办'), findsOneWidget);
    expect(find.text('已完成 0 / 0'), findsOneWidget);
  });

  testWidgets('overdue unfinished todo can be moved to today', (tester) async {
    final today = stickyTodoToday();
    final yesterday = today.subtract(const Duration(days: 1));

    await seedTodos(<StickyTodo>[makeTodo(id: 'old', title: '跨天未完成', date: yesterday)]);

    await tester.pumpWidget(buildApp(tester));
    await tester.pumpAndSettle();

    expect(find.text('今天还没有待办'), findsOneWidget);

    await tester.tap(find.text('整理'));
    await tester.pumpAndSettle();

    expect(find.text('跨天未完成'), findsOneWidget);

    await tester.tap(find.byIcon(AppIcons.more));
    await tester.pumpAndSettle();

    await tester.tap(find.text('挪到今天'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('今日'));
    await tester.pumpAndSettle();

    expect(find.text('跨天未完成'), findsWidgets);
    expect(find.text('共 1 项'), findsOneWidget);
  });

  testWidgets('delete asks first; cancel keeps, confirm removes', (tester) async {
    await seedTodos(<StickyTodo>[makeTodo(id: '1', title: '删我试试')]);
    await tester.pumpWidget(buildApp(tester));
    await tester.pumpAndSettle();

    await tester.tap(find.text('整理'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(AppIcons.more));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.text('删除这项待办？'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('删我试试'), findsOneWidget);

    await tester.tap(find.byIcon(AppIcons.more));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(find.text('还没有待办'), findsOneWidget);

    final preferences = await SharedPreferences.getInstance();
    expect(jsonDecode(preferences.getString(kStickyTodosPrefsKey)!), isEmpty);
  });

  testWidgets('add flow requires a title and persists the new note', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.pumpWidget(buildApp(tester));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('sticky_todo_add_button')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('sticky_todo_save_button')));
    await tester.pumpAndSettle();
    expect(find.text('请输入标题'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey<String>('sticky_todo_title_field')), '贴一张新的');
    await tester.tap(find.byKey(const ValueKey<String>('sticky_todo_save_button')));
    await tester.pumpAndSettle();

    expect(find.text('贴一张新的'), findsWidgets);
    expect(find.text('共 1 项'), findsOneWidget);
    final preferences = await SharedPreferences.getInstance();
    final decoded = jsonDecode(preferences.getString(kStickyTodosPrefsKey)!) as List<dynamic>;
    expect((decoded.single as Map<String, dynamic>)['title'], '贴一张新的');
  });

  testWidgets('account entry subtitle counts open items due today', (tester) async {
    final today = stickyTodoToday();
    await seedTodos(<StickyTodo>[
      makeTodo(id: 'a', title: '甲'),
      makeTodo(id: 'b', title: '乙', done: true),
      makeTodo(id: 'c', title: '丙', date: today.subtract(const Duration(days: 1))),
    ]);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          theme: buildLightTheme(),
          home: const Scaffold(body: StickyTodosEntry()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('便利贴待办'), findsOneWidget);
    expect(find.text('今日还剩 1 项'), findsOneWidget);
  });
}
