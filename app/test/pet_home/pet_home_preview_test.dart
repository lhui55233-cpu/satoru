// 桌宠预览:房间行为(点宠爱心/玩耍追球/卡带开机)出图验收。
import 'dart:io';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/pet_home/pet_home_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    final dir = Platform.environment['DSH_TEST_FONT_DIR'] ?? '';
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

  testWidgets('pet home room alive preview', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final base = buildLightTheme();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          theme: base.copyWith(textTheme: base.textTheme.apply(fontFamily: 'Roboto')),
          home: PetHomePage(clock: () => DateTime(2026, 12, 26, 10)),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await expectLater(find.byType(PetHomePage), matchesGoldenFile('pet_home_preview.png'));

    // 点宠物直接摸:爱心粒子出来。
    await tester.tap(find.byKey(const ValueKey('pet_home_pet_tap')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey('pet_home_hearts')), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));

    // 菜单 -> 玩耍:球出来追。
    await tester.tap(find.byKey(const ValueKey('pet_home_button_1')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('pet_home_button_2')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('pet_home_button_1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const ValueKey('pet_home_ball')), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));

    // 换卡带:开机仪式屏出来,跑完落回宠物画面。
    await tester.tap(find.byKey(const ValueKey('pet_home_cartridge_whale-girl')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('pet_home_boot')), findsOneWidget);
    expect(find.textContaining('正在唤醒'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.byKey(const ValueKey('pet_home_boot')), findsNothing);
    await tester.pump(const Duration(seconds: 7));
  });
}
