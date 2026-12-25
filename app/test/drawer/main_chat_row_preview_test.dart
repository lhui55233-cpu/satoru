// 主对话顶部行预览:名字 + 主对话独立行 + 空间卡,照抽屉顶部真排版出图。
import 'dart:io';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() async {
    final dir = Platform.environment['DSH_TEST_FONT_DIR'] ?? '';
    final file = File('$dir/NotoSansCJK-Regular.ttc');
    if (await file.exists()) {
      final bytes = await file.readAsBytes();
      final loader = FontLoader('NotoSansCJK')..addFont(Future.value(ByteData.view(bytes.buffer)));
      await loader.load();
    }
  });

  testWidgets('drawer main chat row preview', (tester) async {
    tester.view.physicalSize = const Size(720, 900);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final base = buildLightTheme();
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('zh'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: base.copyWith(
          textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK'),
          scaffoldBackgroundColor: Colors.white,
          colorScheme: base.colorScheme.copyWith(surface: Colors.white),
        ),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 10, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Satoru',
                  style: base.textTheme.headlineMedium?.copyWith(
                    fontFamily: 'NotoSansCJK',
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                DrawerMainChatRow(title: 'ds破甲助手', sideCount: 2, current: true, onTap: () {}),
                const SizedBox(height: 12),
                DrawerSpacesSection(spaces: const [], selectedId: null, onOpen: (_) {}, onCreate: () {}),
                const Divider(height: 20),
                DrawerMainChatRow(title: 'ds破甲助手', running: true, onTap: () {}),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('drawer-main-chat')), findsNWidgets(2));
    await expectLater(find.byType(Scaffold), matchesGoldenFile('main_chat_row_preview.png'));
  });
}
