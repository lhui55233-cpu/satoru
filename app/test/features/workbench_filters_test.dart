import 'package:clock/clock.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/work_account_runtime.dart';
import 'package:dsh_app/state/work_accounts.dart';
import 'package:dsh_app/state/work_services.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:dsh_app/ui/workbench/work_accounts_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('both countdowns tick, platform, state and search restrict the refresh batch', (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final hits = <String>[];
    final runtime = WorkAccountRuntime(
      MockClient((req) async {
        hits.add(req.url.path);
        return http.Response('{}', 200);
      }),
    );
    addTearDown(runtime.close);
    final container = ProviderContainer(
      overrides: [workBridgeProvider.overrideWithValue(null), workRuntimeProvider.overrideWithValue(runtime)],
    );

    await container.read(workAccountsProvider.future);
    var now = DateTime(2027, 1, 1, 12);
    WorkAccount account(String id, String provider, int primary) => WorkAccount(
      id: id,
      provider: provider,
      label: '账号$id',
      instanceLabel: '项目$id',
      apiKey: 'fixture',
      baseUrl: 'https://example.invalid/$id',
      weeklyRemainingPercent: 70,
      primaryRemainingPercent: primary,
      primaryResetAt: now.add(const Duration(minutes: 15)),
      resetAt: now.add(const Duration(minutes: 45)),
    );
    await container.read(workAccountsProvider.notifier).importAccounts([
      account('1', 'Hark', 5),
      account('2', 'Hark', 50),
      account('3', 'Muse', 8),
      account('4', 'Hark', 9),
    ]);
    await withClock(Clock(() => now), () async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            theme: buildLightTheme(),
            home: const WorkAccountsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Hark · 3'), findsOneWidget);
      expect(find.text('Muse · 1'), findsOneWidget);
      expect(find.text('每周 · 45分钟后重置'), findsWidgets);
      expect(find.text('5小时 · 15分钟后重置'), findsWidgets);
      now = now.add(const Duration(minutes: 1));
      await tester.pump(const Duration(minutes: 1));
      await tester.pump();
      expect(find.text('每周 · 44分钟后重置'), findsWidgets);
      expect(find.text('5小时 · 14分钟后重置'), findsWidgets);
      await tester.tap(find.text('全部平台').hitTestable().first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hark').last);
      await tester.pumpAndSettle();
      expect(find.text('Muse · 1'), findsNothing);
      await tester.tap(find.text('全部状态').hitTestable().first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('低额度').last);
      await tester.pumpAndSettle();
      expect(find.text('筛选结果 2/4'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, '项目1');
      await tester.pumpAndSettle();
      expect(find.text('筛选结果 1/4'), findsOneWidget);
      await tester.tap(find.text('批量刷新'));
      await tester.pumpAndSettle();
      expect(hits, ['/1/models']);
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    });
  });
}
