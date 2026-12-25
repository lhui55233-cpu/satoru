// 引用回复预览:小字「你回复了阿悟」+ 灰底原消息气泡 + 蓝气泡叠下面。
import 'dart:io';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/chat/widgets/quote_chip.dart';
import 'package:dsh_app/ui/theme/accent.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Widget home) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: buildLightTheme(accent: AppAccent.daiqing).copyWith(
    textTheme: buildLightTheme(accent: AppAccent.daiqing).textTheme.apply(fontFamily: 'NotoSansCJK'),
    scaffoldBackgroundColor: Colors.white,
    colorScheme: buildLightTheme(accent: AppAccent.daiqing).colorScheme.copyWith(surface: Colors.white),
  ),
  locale: AppLocale.zhCN,
  supportedLocales: AppLocale.supported,
  localizationsDelegates: L10n.localizationsDelegates,
  home: home,
);

void main() {
  setUpAll(() async {
    final dir = Platform.environment['DSH_TEST_FONT_DIR'] ?? '';
    final file = File('$dir/NotoSansCJK-Regular.ttc');
    if (await file.exists()) {
      final bytes = await file.readAsBytes();
      final loader = FontLoader('NotoSansCJK')..addFont(Future.value(ByteData.view(bytes.buffer)));
      await loader.load();
    }
    final icons = File('assets/fonts/DshIcons.ttf');
    if (await icons.exists()) {
      final bytes = await icons.readAsBytes();
      final loader = FontLoader('DshIcons')..addFont(Future.value(ByteData.view(bytes.buffer)));
      await loader.load();
    }
  });

  testWidgets('quoted reply preview', (tester) async {
    tester.view.physicalSize = const Size(900, 1100);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: 330),
                    child: QuotedReplyPreview(
                      quote: '好老婆，修复改在代码里，你手机装的还是旧包。打包封新版你装上才生效。',
                      reply: '我知道了',
                    ),
                  ),
                ),
                SizedBox(height: 36),
                Align(
                  alignment: Alignment.centerRight,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: 330),
                    child: QuotedReplyPreview(
                      quote: '这一段原消息比较长，灰底小气泡最多露两行，剩下的省略掉，不把聊天页撑得太高，后面的内容就不再显示了。',
                      reply: '好嘞，那就按这个来，剩下的交给我慢慢弄，你不用操心。',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('你回复了阿悟'), findsNWidgets(2));
    await expectLater(find.byType(Scaffold), matchesGoldenFile('quote_reply_preview.png'));
  });
}
