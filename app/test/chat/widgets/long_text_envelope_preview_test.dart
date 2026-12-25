// 长文信封预览:折叠信封(纯白/浅灰底)+ 拆开的信纸,真组件渲染。
import 'dart:io';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/chat/render/markdown_body.dart';
import 'package:dsh_app/ui/chat/widgets/long_text_envelope.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

String _longText() {
  final body = List.filled(
    14,
    '这一段把事情慢慢说清楚:先看它从哪里来,再看它往哪里去,中间的弯路不跳过,'
    '结论留到最后才落下来。读的时候不用赶,信纸摊开就是给你慢慢看的。',
  ).join('\n\n');
  return '# 关于把长文折成一封信\n\n'
      '长回复不再整屏铺开,而是先折成一封信躺在对话里。\n'
      '信封上露着标题和开头两行,想看再拆。\n\n$body';
}

Widget _app(Widget home) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: buildLightTheme().copyWith(
    textTheme: buildLightTheme().textTheme.apply(fontFamily: 'NotoSansCJK'),
    scaffoldBackgroundColor: Colors.white,
    colorScheme: buildLightTheme().colorScheme.copyWith(surface: Colors.white),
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
  });

  test('fold threshold and envelope face', () {
    expect(shouldFoldLongText('短短一句。'), isFalse);
    expect(shouldFoldLongText(_longText()), isTrue);
    final face = longTextEnvelopeFace(_longText());
    expect(face.title, '关于把长文折成一封信');
    expect(face.preview, contains('长回复不再整屏铺开'));
    expect(face.chars, greaterThan(900));
  });

  testWidgets('tap envelope opens letter, collapse folds back', (tester) async {
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: LongTextEnvelope(text: _longText()),
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('long-text-envelope')), findsOneWidget);
    expect(find.textContaining('长文 ·'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('long-text-envelope')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('long-text-letter')), findsOneWidget);
    await tester.ensureVisible(find.textContaining('收起'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('收起'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('long-text-envelope')), findsOneWidget);
  });

  testWidgets('long text envelope preview', (tester) async {
    tester.view.physicalSize = const Size(1560, 1500);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Column(
                  children: [
                    Expanded(
                      child: ColoredBox(
                        color: Colors.white,
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('A · 浅封口'), const SizedBox(height: 10), LongTextEnvelope(text: _longText())]),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: ColoredBox(
                        color: const Color(0xFFEDEEF0),
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('B · 斜折'), const SizedBox(height: 10), LongTextEnvelope(
                              style: LongTextEnvelopeStyle.fold,
                              text:
                                  '工具输出 · 构建日志\n'
                                  '第 1 步:解析依赖,共 214 个包。\n'
                                  '第 2 步:编译 Dart 源码,无警告。\n'
                                  '${List.filled(40, 'log line: step finished ok').join('\n')}',
                            )]),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ColoredBox(
                  color: Colors.white,
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: SingleChildScrollView(
                        child: LongTextEnvelope(
                          text: _longText(),
                          initiallyExpanded: true,
                          child: MarkdownBody(text: _longText(), selectable: false, replyTypography: true),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await expectLater(find.byType(Scaffold), matchesGoldenFile('long_text_envelope_preview.png'));
  });
}
