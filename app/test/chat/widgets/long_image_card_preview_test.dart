// 长图纸飞机预览:纯白与浅灰两种底各渲染一份真组件,看透明底是否成立。
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/ui/chat/widgets/attachments.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// A screenshot-like tall PNG: pale page, header band, text lines.
Future<Uint8List> _tallPng() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(const Rect.fromLTWH(0, 0, 270, 600), Paint()..color = const Color(0xFFE8EEF6));
  canvas.drawRect(const Rect.fromLTWH(0, 0, 270, 64), Paint()..color = const Color(0xFF7FA8D9));
  final line = Paint()..color = const Color(0xFF5B718C);
  for (var i = 0; i < 16; i++) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(18, 92.0 + i * 30, i.isEven ? 220 : 170, 9), const Radius.circular(4)),
      line,
    );
  }
  final image = await recorder.endRecording().toImage(270, 600);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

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

  testWidgets('long image paper plane card preview', (tester) async {
    tester.view.physicalSize = const Size(1000, 420);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final bytes = await tester.runAsync(_tallPng);
    final draft = DraftAttachment(name: 'long.png', bytes: bytes!, mediaType: 'image/png');
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildLightTheme().copyWith(
          textTheme: buildLightTheme().textTheme.apply(fontFamily: 'NotoSansCJK'),
          scaffoldBackgroundColor: Colors.white,
          colorScheme: buildLightTheme().colorScheme.copyWith(surface: Colors.white),
        ),
        locale: AppLocale.zhCN,
        supportedLocales: AppLocale.supported,
        localizationsDelegates: L10n.localizationsDelegates,
        home: Scaffold(
          body: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final ground in [Colors.white, const Color(0xFFEDEEF0)])
                Expanded(
                  child: ColoredBox(
                    color: ground,
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Align(alignment: Alignment.topRight, child: SentAttachments.pending([draft])),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();
    await expectLater(find.byType(Scaffold), matchesGoldenFile('long_image_card_preview.png'));
  });
}
