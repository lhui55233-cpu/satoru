// 选区手柄与浮条预览:纯白与深色各渲染一份真组件,看水滴手柄、
// 柔和选区色和胶囊浮条在两种底上是否都干净。
import 'dart:io';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/themes/theme_pack.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:dsh_app/ui/theme/selection_chrome.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _panel(ThemeData theme, Color ground) {
  final themed = theme.copyWith(textTheme: theme.textTheme.apply(fontFamily: 'NotoSansCJK'));
  return DefaultTextStyle.merge(
    style: const TextStyle(fontFamily: 'NotoSansCJK'),
    child: Theme(
      data: themed,
      child: ColoredBox(
        color: ground,
        child: Builder(
          builder: (context) {
            final selection = Theme.of(context).textSelectionTheme.selectionColor!;
            final ink = Theme.of(context).colorScheme.onSurface;
            return Stack(
              children: [
                Positioned(
                  left: 36,
                  top: 120,
                  right: 36,
                  child: RichText(
                    text: TextSpan(
                      style: TextStyle(fontSize: 17, height: 1.55, color: ink, fontFamily: 'NotoSansCJK'),
                      children: [
                        const TextSpan(text: '所以得看你是在哪里看到这个词的。'),
                        TextSpan(
                          text: '如果是在软件破解论坛里看到的，那大概率指的就是注册机。',
                          style: TextStyle(backgroundColor: selection),
                        ),
                      ],
                    ),
                  ),
                ),
                // 左右手柄:尖端落在选区两端,圆头垂在字下。
                Positioned(
                  left: 150,
                  top: 150,
                  child: glassSelectionControls.buildHandle(context, TextSelectionHandleType.left, 24),
                ),
                Positioned(
                  left: 300,
                  top: 202,
                  child: glassSelectionControls.buildHandle(context, TextSelectionHandleType.right, 24),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  top: 10,
                  height: 90,
                  child: glassSelectionToolbar(
                    context,
                    const TextSelectionToolbarAnchors(primaryAnchor: Offset(187, 78)),
                    [
                      for (final label in ['复制', '引用', '分享', '朗读', '更多', '全选'])
                        ContextMenuButtonItem(label: label, onPressed: () {}),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

void main() {
  setUpAll(() async {
    final dir = Platform.environment['DSH_TEST_FONT_DIR'] ?? '';
    final loader = FontLoader('NotoSansCJK');
    for (final name in ['NotoSansCJK-Regular.ttc', 'NotoSansCJK-Bold.ttc']) {
      final file = File('$dir/$name');
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        loader.addFont(Future.value(ByteData.view(bytes.buffer)));
      }
    }
    await loader.load();
  });

  test('handle touch size stays 26 while the painted drop is smaller', () {
    expect(glassSelectionControls.getHandleSize(24), const Size(26, 26));
    expect(glassSelectionControls.getHandleAnchor(TextSelectionHandleType.right, 24), Offset.zero);
    expect(glassSelectionControls.getHandleAnchor(TextSelectionHandleType.left, 24), const Offset(26, 0));
  });

  testWidgets('selection chrome preview', (tester) async {
    tester.view.physicalSize = const Size(1500, 640);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: AppLocale.zhCN,
        supportedLocales: AppLocale.supported,
        localizationsDelegates: L10n.localizationsDelegates,
        home: Scaffold(
          body: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _panel(buildLightTheme(themePack: ThemePack.pureWhite), Colors.white)),
              Expanded(child: _panel(buildDarkTheme(themePack: ThemePack.pureWhite), const Color(0xFF141518))),
            ],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('复制'), findsNWidgets(2));
    await expectLater(find.byType(Scaffold), matchesGoldenFile('selection_chrome_preview.png'));
  });
}
