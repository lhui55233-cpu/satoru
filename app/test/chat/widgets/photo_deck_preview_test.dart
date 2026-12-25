// 照片 Hark 全形态预览:单图方/竖、两图并排、三图扇形、四张轮换摞、
// 占位白卡、混排,真组件渲染。
import 'dart:io';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/chat/widgets/photo_deck.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _colors = [
  (Color(0xFFBFD9EA), Color(0xFF7FA36B)),
  (Color(0xFFF6D8C3), Color(0xFFB07D62)),
  (Color(0xFFD9CDEA), Color(0xFF6B7FA3)),
  (Color(0xFFF3E5B8), Color(0xFFC49A4A)),
  (Color(0xFFCDE8DD), Color(0xFF5E9C84)),
];

Widget _picture(int index, Size size) {
  final (sky, ground) = _colors[index % _colors.length];
  return SizedBox.fromSize(
    size: size,
    child: Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [sky, ground]),
          ),
        ),
        Positioned(
          left: size.width * 0.62,
          top: size.height * 0.14,
          child: Container(
            width: size.width * 0.24,
            height: size.width * 0.24,
            decoration: const BoxDecoration(color: Color(0xFFFFE3A3), shape: BoxShape.circle),
          ),
        ),
        Center(
          child: Text(
            '${index + 1}',
            style: TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );
}

Widget _placeholder(int index, Size size) => SizedBox.fromSize(
  size: size,
  child: const ColoredBox(
    color: Colors.white,
    child: Center(child: Icon(Icons.image_outlined, size: 24, color: Color(0xFFB9BDC4))),
  ),
);

Widget _form(String label, int count, List<double> aspects, {bool placeholders = false}) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  mainAxisSize: MainAxisSize.min,
  children: [
    Text(
      label,
      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Color(0xFF333333)),
    ),
    const SizedBox(height: 8),
    PhotoDeck(
      count: count,
      aspectAt: (index) => aspects[index % aspects.length],
      pictureAt: placeholders
          ? (index, size) => index == 0 ? _picture(index, size) : _placeholder(index, size)
          : _picture,
      onOpen: (_) {},
    ),
    const SizedBox(height: 28),
  ],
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

  Future<void> sheet(WidgetTester tester, List<Widget> forms, String golden) async {
    tester.view.physicalSize = const Size(780, 3000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildLightTheme().copyWith(
          scaffoldBackgroundColor: const Color(0xFFF7F7F8),
          textTheme: buildLightTheme().textTheme.apply(fontFamily: 'NotoSansCJK'),
        ),
        locale: AppLocale.zhCN,
        supportedLocales: AppLocale.supported,
        localizationsDelegates: L10n.localizationsDelegates,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: forms),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await expectLater(find.byType(Scaffold), matchesGoldenFile(golden));
  }

  testWidgets('photo forms preview 1', (tester) async {
    await sheet(tester, [
      _form('单图 · 方图', 1, [1]),
      _form('单图 · 竖图', 1, [0.56]),
      _form('两图 · 并排', 2, [0.75]),
    ], 'photo_deck_preview.png');
  });

  testWidgets('photo forms preview 2', (tester) async {
    await sheet(tester, [
      _form('三图 · 扇形', 3, [0.75]),
      _form('四张以上 · 轮换摞', 5, [0.75]),
      _form('占位 · 白卡逐张填入', 3, [0.75], placeholders: true),
      _form('混排 · 竖横方', 3, [0.56, 1.5, 1]),
    ], 'photo_deck_preview2.png');
  });
}
