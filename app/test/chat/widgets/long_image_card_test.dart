import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/ui/chat/widgets/attachments.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A real decodable PNG of [width]×[height], header and all.
Future<Uint8List> _png(int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()), Paint()..color = const Color(0xFF8A6D4B));
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

Future<void> _pump(WidgetTester tester, DraftAttachment draft) => _pumpMany(tester, [draft]);

Future<void> _pumpMany(WidgetTester tester, List<DraftAttachment> drafts) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildLightTheme(),
      locale: AppLocale.zhCN,
      supportedLocales: AppLocale.supported,
      localizationsDelegates: L10n.localizationsDelegates,
      home: Scaffold(
        body: Align(alignment: Alignment.topRight, child: SentAttachments.pending(drafts)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('imagePixelSize reads PNG and JPEG headers without decoding', () async {
    final png = await _png(120, 720);
    expect(imagePixelSize(png), (width: 120, height: 720));
    // Minimal JPEG: SOI, APP0, SOF0 carrying 1080×6000.
    final jpeg = Uint8List.fromList([
      0xFF,
      0xD8,
      0xFF,
      0xE0,
      0x00,
      0x10,
      ...List.filled(14, 0),
      0xFF,
      0xC0,
      0x00,
      0x11,
      0x08,
      0x17,
      0x70,
      0x04,
      0x38,
      0x03,
    ]);
    expect(imagePixelSize(jpeg), (width: 1080, height: 6000));
    expect(imagePixelSize(Uint8List.fromList([1, 2, 3])), isNull);
  });

  testWidgets('a long image folds into a paper plane alone, no card and no label', (tester) async {
    final bytes = await tester.runAsync(() => _png(120, 720));
    final draft = DraftAttachment(name: 'long.png', bytes: bytes!, mediaType: 'image/png');
    await _pump(tester, draft);

    final card = find.byKey(const ValueKey('sent-image-long-card'));
    expect(card, findsOneWidget);
    final size = tester.getSize(card);
    expect(size.width, greaterThan(180));
    expect(size.height, lessThan(130));
    // Only the plane: no 长图 · 尺寸 label, and no decorated ground
    // anywhere in the deck — the white card the deck wraps ordinary
    // pictures in must not stand behind the folded plane.
    expect(find.textContaining('长图'), findsNothing);
    expect(find.textContaining('120×720'), findsNothing);
    final deck = find.byKey(const ValueKey('sent-image-stack'));
    expect(find.descendant(of: deck, matching: find.byType(DecoratedBox)), findsNothing);
  });

  testWidgets('tapping the folded card opens a vertically scrolling full view', (tester) async {
    final bytes = await tester.runAsync(() => _png(120, 720));
    final draft = DraftAttachment(name: 'long.png', bytes: bytes!, mediaType: 'image/png');
    await _pump(tester, draft);

    await tester.tap(find.byKey(const ValueKey('sent-image-long-card')));
    await tester.pumpAndSettle();

    final tall = find.byKey(const ValueKey('attachment-gallery-tall-0'));
    expect(tall, findsOneWidget);
    final image = find.byKey(const ValueKey('attachment-gallery-image-0'));
    final before = tester.getTopLeft(image).dy;
    await tester.drag(tall, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(image).dy, lessThan(before - 100));
  });

  testWidgets('a long image in a deck folds too, the deck stays short', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final long = await tester.runAsync(() => _png(120, 720));
    final normal = await tester.runAsync(() => _png(320, 180));
    await _pumpMany(tester, [
      DraftAttachment(name: 'long.png', bytes: long!, mediaType: 'image/png'),
      DraftAttachment(name: 'photo.png', bytes: normal!, mediaType: 'image/png'),
    ]);

    // The deck must not stand the long card 336 tall over the chat.
    final deck = find.byKey(const ValueKey('sent-image-stack'));
    expect(deck, findsOneWidget);
    expect(tester.getSize(deck).height, lessThan(200));
    expect(find.byKey(const ValueKey('sent-image-long-card')), findsOneWidget);
    expect(find.textContaining('长图'), findsNothing);
    // The ordinary photo keeps its white card and the fullscreen badge
    // its circle; the folded plane gets no ground of its own.
    expect(find.descendant(of: deck, matching: find.byType(DecoratedBox)), findsNWidgets(2));
  });

  testWidgets('a normal phone screenshot does not fold, only a particularly long one does', (tester) async {
    // 9:19.5, aspect ≈ 0.46: an ordinary screenshot, shown normally.
    final shot = await tester.runAsync(() => _png(180, 390));
    await _pump(tester, DraftAttachment(name: 'shot.png', bytes: shot!, mediaType: 'image/png'));
    expect(find.byKey(const ValueKey('sent-image-long-card')), findsNothing);

    // More than three times as tall as wide: the paper plane.
    final long = await tester.runAsync(() => _png(180, 600));
    await _pump(tester, DraftAttachment(name: 'long.png', bytes: long!, mediaType: 'image/png'));
    expect(find.byKey(const ValueKey('sent-image-long-card')), findsOneWidget);
  });

  testWidgets('an ordinary portrait photo does not fold', (tester) async {
    // 9:16, aspect 0.5625: taller than wide, still a normal photo.
    final bytes = await tester.runAsync(() => _png(180, 320));
    final draft = DraftAttachment(name: 'portrait.png', bytes: bytes!, mediaType: 'image/png');
    await _pump(tester, draft);

    expect(find.byKey(const ValueKey('sent-image-long-card')), findsNothing);
    expect(find.textContaining('长图'), findsNothing);
  });

  testWidgets('a normal picture keeps its own aspect, no folded card', (tester) async {
    final bytes = await tester.runAsync(() => _png(240, 180));
    final draft = DraftAttachment(name: 'photo.png', bytes: bytes!, mediaType: 'image/png');
    await _pump(tester, draft);

    expect(find.byKey(const ValueKey('sent-image-long-card')), findsNothing);
    expect(find.textContaining('长图'), findsNothing);
    final image = find.byType(Image);
    expect(image, findsOneWidget);
    final size = tester.getSize(image);
    // A lone landscape card takes most of the width (Hark).
    expect(size.width, greaterThan(400));
    expect(size.height, greaterThan(300));
    expect(size.width / size.height, closeTo(240 / 180, 0.05));
  });
}
