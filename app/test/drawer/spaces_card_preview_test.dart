// 空间区预览:渲染真组件出图给人看(纯白底 + 有空间/空状态两态)。
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/spaces_state.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() async {
    final dir = Platform.environment['DSH_TEST_FONT_DIR'] ?? '';
    for (final (family, file) in [('NotoSansCJK', 'NotoSansCJK-Regular.ttc')]) {
      final bytes = await File('$dir/$file').readAsBytes();
      final loader = FontLoader(family)..addFont(Future.value(ByteData.view(bytes.buffer)));
      await loader.load();
    }
  });
  testWidgets('drawer spaces section preview', (tester) async {
    tester.view.physicalSize = const Size(720, 1240);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('zh'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: buildLightTheme().copyWith(
          textTheme: buildLightTheme().textTheme.apply(fontFamily: 'NotoSansCJK'),
          scaffoldBackgroundColor: Colors.white,
          colorScheme: buildLightTheme().colorScheme.copyWith(surface: Colors.white),
        ),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.fromLTRB(20, 24, 10, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DrawerSpacesSection(
                  spaces: const [
                    SpaceEntry(id: 'a', name: '毕业论文'),
                    SpaceEntry(id: 'b', name: '小未来手机'),
                  ],
                  selectedId: 'a',
                  onOpen: (_) {},
                  onCreate: () {},
                ),
                const SizedBox(height: 28),
                DrawerSpacesSection(spaces: const [], selectedId: null, onOpen: (_) {}, onCreate: () {}),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await expectLater(find.byType(Scaffold), matchesGoldenFile('spaces_card_preview.png'));
  });
}
