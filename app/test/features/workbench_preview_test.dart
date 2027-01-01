// 工作台账号卡预览:照 cockpit 信息密度出图验收。
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/agent_live_state.dart';
import 'package:dsh_app/state/work_accounts.dart';
import 'package:dsh_app/state/workbench.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:dsh_app/ui/workbench/work_accounts_page.dart';
import 'package:dsh_app/ui/workbench/workbench_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() async {
    final dir = Platform.environment['DSH_TEST_FONT_DIR'] ?? '/usr/share/fonts/opentype/noto';
    for (final (family, path) in [
      ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
      ('DshIcons', 'assets/fonts/DshIcons.ttf'),
    ]) {
      final loader = FontLoader(family)..addFont(rootBundle.load(path));
      await loader.load();
    }
    final loaders = [FontLoader('Roboto'), FontLoader('Noto Sans CJK SC')];
    for (final name in ['NotoSansCJK-Regular.ttc', 'NotoSansCJK-Bold.ttc']) {
      final file = File('$dir/$name');
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        for (final loader in loaders) {
          loader.addFont(Future.value(ByteData.view(bytes.buffer)));
        }
      }
    }
    for (final loader in loaders) {
      await loader.load();
    }
  });

  testWidgets('workbench account cards preview', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final now = DateTime(2027, 1, 1, 12);
    final accounts = [
      WorkAccount(
        id: '1',
        provider: 'ChatGPT',
        label: '便宜号',
        plan: 'BUSINESS',
        workspace: '11-28',
        weeklyRemainingPercent: 95,
        primaryRemainingPercent: 62,
        primaryResetAt: now.add(const Duration(hours: 2, minutes: 30)),
        resetAt: now.add(const Duration(days: 6, hours: 14)),
        subscriptionEndsAt: now.add(const Duration(days: 29)),
        isActive: true,
        inApiPool: true,
        resetCount: 0,
      ),
      WorkAccount(
        id: '2',
        provider: 'Gemini',
        label: 'Pro 号',
        plan: 'PRO',
        workspace: '个人',
        weeklyRemainingPercent: 42,
        resetAt: now.add(const Duration(days: 2, hours: 3)),
        subscriptionEndsAt: now.add(const Duration(days: 12)),
        inApiPool: true,
      ),
      WorkAccount(
        id: '3',
        provider: 'Hark',
        label: '备用号',
        weeklyRemainingPercent: 8,
        resetAt: now.add(const Duration(hours: 5)),
        subscriptionEndsAt: now.add(const Duration(days: 1)),
      ),
    ];
    final tasks = [
      WorkTask(
        id: 't1',
        title: '验收 GPT 回件',
        detail: '',
        lane: WorkLane.feature,
        route: DispatchRoute.web,
        repo: 'satoru',
        status: WorkTaskStatus.review,
        reviewNote: '',
        createdAt: now,
        updatedAt: now,
      ),
      WorkTask(
        id: 't2',
        title: '修连发',
        detail: '',
        lane: WorkLane.feature,
        route: DispatchRoute.api,
        repo: 'satoru',
        status: WorkTaskStatus.running,
        reviewNote: '',
        createdAt: now,
        updatedAt: now,
      ),
    ];

    final base = buildLightTheme();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          workAccountsProvider.overrideWith(() => _FakeAccounts(accounts)),
          workbenchProvider.overrideWith(() => _FakeTasks(tasks)),
          workbenchLiveProvider.overrideWith((ref) => const AsyncData([])),
          workGatewayKeyProvider.overrideWith((ref) async => ''),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: const Locale('zh'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          theme: base.copyWith(
            textTheme: base.textTheme.apply(fontFamily: 'Roboto'),
            filledButtonTheme: FilledButtonThemeData(
              style: FilledButton.styleFrom(
                textStyle: const TextStyle(fontFamily: 'Roboto', fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ),
            textButtonTheme: TextButtonThemeData(
              style: TextButton.styleFrom(
                textStyle: const TextStyle(fontFamily: 'Roboto', fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ),
            chipTheme: base.chipTheme.copyWith(
              labelStyle: TextStyle(
                fontFamily: 'Roboto',
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: base.colorScheme.onSurface,
              ),
            ),
            segmentedButtonTheme: SegmentedButtonThemeData(
              style: SegmentedButton.styleFrom(
                textStyle: const TextStyle(fontFamily: 'Roboto', fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ),
          ),
          home: const WorkbenchPage(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // 首页只做总览+入口;二级页才有功能。
    expect(find.text('派活验收'), findsOneWidget);
    expect(find.text('网关与 ACP'), findsOneWidget);
    expect(find.text('自动化与 MFA'), findsOneWidget);
    await tester.tap(find.text('派活验收'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('员工'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await withClock(Clock.fixed(now), () async {
      await tester.tap(find.text('账号额度'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    });
    expect(find.text('5小时 · 2小时30分后重置'), findsOneWidget);
    expect(find.text('95%'), findsOneWidget);
    expect(find.text('切换'), findsWidgets);
    await expectLater(find.byType(WorkAccountsPage), matchesGoldenFile('workbench_preview.png'));
    // 账号卡 -> 详情(三级);返回后首页 -> 网关/自动化二级页均真跳转。
    await tester.tap(find.text('95%'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('删除登记'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('网关与 ACP'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('启网关'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('自动化与 MFA'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('自动唤醒'), findsWidgets);
  });
  testWidgets('work account create page preview', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final base = buildLightTheme();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [workAccountsProvider.overrideWith(() => _FakeAccounts(const []))],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: const Locale('zh'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          theme: base.copyWith(
            textTheme: base.textTheme.apply(fontFamily: 'Roboto'),
            filledButtonTheme: FilledButtonThemeData(
              style: FilledButton.styleFrom(
                textStyle: const TextStyle(fontFamily: 'Roboto', fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ),
            listTileTheme: ListTileThemeData(
              titleTextStyle: base.textTheme.bodyLarge?.copyWith(fontFamily: 'Roboto'),
              subtitleTextStyle: base.textTheme.bodySmall?.copyWith(fontFamily: 'Roboto'),
            ),
          ),
          home: const WorkAccountCreatePage(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    for (final title in ['基本信息', '额度', '连接', '高级']) {
      expect(find.text(title), findsOneWidget);
    }
    expect(find.text('登记账号'), findsWidgets);
    await expectLater(find.byType(WorkAccountCreatePage), matchesGoldenFile('work_account_create_preview.png'));
    await tester.tap(find.text('高级'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.ensureVisible(find.text('代理备注'));
    await tester.pump();
    expect(find.text('代理备注'), findsOneWidget);
    expect(find.text('Codex refresh token'), findsOneWidget);
  });
}

class _FakeAccounts extends WorkAccountsNotifier {
  _FakeAccounts(this.initial);
  final List<WorkAccount> initial;
  @override
  Future<List<WorkAccount>> build() async => initial;
}

class _FakeTasks extends WorkbenchNotifier {
  _FakeTasks(this.tasks);
  final List<WorkTask> tasks;
  @override
  Future<List<WorkTask>> build() async => tasks;
}
