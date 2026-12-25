import 'dart:convert';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/ui/chat/widgets/attachments.dart';
import 'package:dsh_app/ui/chat/widgets/photo_deck.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// A 1x1 transparent PNG; the deck only needs decodable bytes.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=',
);

List<DraftAttachment> _drafts(int count) => [
  for (var i = 0; i < count; i++) DraftAttachment(name: 'p$i.png', bytes: _png, mediaType: 'image/png'),
];

Future<void> _pump(WidgetTester tester, List<DraftAttachment> drafts) async {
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

String _deckValue(WidgetTester tester) => tester.getSemantics(find.byKey(const ValueKey('sent-image-stack'))).value;

void main() {
  testWidgets('several pictures form a big deck, no count in the message', (tester) async {
    await _pump(tester, _drafts(4));

    final deck = find.byKey(const ValueKey('sent-image-stack'));
    expect(deck, findsOneWidget);
    expect(tester.getSize(deck).width, greaterThan(200));
    // Hark keeps the count for the viewer, not the message.
    expect(find.text('1 / 4'), findsNothing);
    expect(_deckValue(tester), '1 / 4');
  });

  testWidgets('two pictures stand side by side, left higher (Hark)', (tester) async {
    await _pump(tester, _drafts(2));
    final deck = tester.getRect(find.byKey(const ValueKey('sent-image-stack')));
    final pictures = find.byType(Image);
    expect(pictures, findsNWidgets(2));
    // Stack order: back card first, front card last.
    final back = tester.getRect(pictures.first);
    final front = tester.getRect(pictures.last);
    // Side by side, both mostly visible, overlapping by a strip; the
    // front (left) card sits higher than the right one.
    expect(back.center.dx - front.center.dx, greaterThan(80));
    expect(back.center.dy - front.center.dy, greaterThan(10));
    final overlap = front.right - back.left;
    expect(overlap, lessThan(front.width * 0.4));
    expect(overlap, greaterThan(0));
    for (final rect in [back, front]) {
      expect(rect.left, greaterThanOrEqualTo(deck.left - 10));
      expect(rect.right, lessThanOrEqualTo(deck.right + 10));
      expect(rect.top, greaterThanOrEqualTo(deck.top - 10));
      expect(rect.bottom, lessThanOrEqualTo(deck.bottom + 10));
    }
  });

  testWidgets('swiping flips cards and cycles past the last', (tester) async {
    await _pump(tester, _drafts(2));
    final deck = find.byKey(const ValueKey('sent-image-stack'));

    await tester.drag(deck, const Offset(-140, 30));
    await tester.pumpAndSettle();
    expect(_deckValue(tester), '2 / 2');

    await tester.drag(deck, const Offset(-140, 30));
    await tester.pumpAndSettle();
    expect(_deckValue(tester), '1 / 2');

    await tester.drag(deck, const Offset(140, -20));
    await tester.pumpAndSettle();
    expect(_deckValue(tester), '2 / 2');
  });

  testWidgets('tapping a peeking back card brings it forward', (tester) async {
    await _pump(tester, _drafts(3));
    final deck = find.byKey(const ValueKey('sent-image-stack'));
    final rect = tester.getRect(deck);

    // The second card fans out to the left; tap its exposed edge.
    await tester.tapAt(Offset(rect.left + 24, rect.center.dy));
    await tester.pumpAndSettle();
    expect(_deckValue(tester), '2 / 3');
  });

  testWidgets('the front card is remembered across remounts', (tester) async {
    final drafts = _drafts(3);
    await _pump(tester, drafts);
    await tester.drag(find.byKey(const ValueKey('sent-image-stack')), const Offset(-140, 0));
    await tester.pumpAndSettle();
    expect(_deckValue(tester), '2 / 3');

    // Scroll away (unmount) and back: same deck id, same front card.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await _pump(tester, drafts);
    expect(_deckValue(tester), '2 / 3');
  });

  testWidgets('tapping the deck opens the viewer, no count or name (Hark)', (tester) async {
    await _pump(tester, _drafts(3));
    final deck = find.byKey(const ValueKey('sent-image-stack'));

    await tester.drag(deck, const Offset(-140, 0));
    await tester.pumpAndSettle();
    expect(_deckValue(tester), '2 / 3');
    await tester.tapAt(tester.getCenter(find.byType(Image).last));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('attachment-gallery-page')), findsNothing);
    expect(find.text('2 / 3'), findsNothing);
    expect(find.byKey(const ValueKey('attachment-gallery-image-1')), findsOneWidget);

    // The viewer loops: swipe left past the last card back to the first.
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1200);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('attachment-gallery-image-2')), findsOneWidget);
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1200);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('attachment-gallery-image-0')), findsOneWidget);
  });

  // The deck is shared by sent, assistant tool and generated pictures, so
  // its sizing is the one long-image rule for all of them.
  Future<Size> frontCardSize(WidgetTester tester, double frontAspect) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        locale: AppLocale.zhCN,
        supportedLocales: AppLocale.supported,
        localizationsDelegates: L10n.localizationsDelegates,
        home: Scaffold(
          body: PhotoDeck(
            count: 2,
            aspectAt: (index) => index == 0 ? frontAspect : 0.75,
            pictureAt: (index, size) => SizedBox.fromSize(key: ValueKey('deck-card-$index'), size: size),
            onOpen: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.getSize(find.byKey(const ValueKey('deck-card-0')));
  }

  testWidgets('a super-long front card folds to the small footprint', (tester) async {
    final size = await frontCardSize(tester, 120 / 720);
    expect(size.height, lessThan(130));
    expect(size.width, greaterThan(180));
  });

  testWidgets('an ordinary portrait front card keeps its tall card', (tester) async {
    final size = await frontCardSize(tester, 9 / 16);
    expect(size.height, greaterThan(250));
  });

  testWidgets('long-press lifts the picture upper-left, narrow menu under it', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pump(tester, _drafts(1));
    await tester.longPress(find.byType(Image).first);
    await tester.pumpAndSettle();

    expect(find.text('分享'), findsOneWidget);
    expect(find.text('保存到相册'), findsOneWidget);
    // The lifted card itself, shrunk into the upper left (Hark), its
    // menu a narrow card under the left edge.
    final lifted = tester.getRect(find.byType(Image).last);
    expect(lifted.width, greaterThan(80));
    expect(lifted.width, lessThan(160));
    expect(lifted.left, lessThan(60));
    expect(tester.getRect(find.text('分享')).left, lessThan(120));
  });

  // The Hark forms by count, at phone width.
  Future<List<Rect>> formRects(WidgetTester tester, int count, List<double> aspects) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        locale: AppLocale.zhCN,
        supportedLocales: AppLocale.supported,
        localizationsDelegates: L10n.localizationsDelegates,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: PhotoDeck(
              count: count,
              aspectAt: (index) => aspects[index % aspects.length],
              pictureAt: (index, size) => SizedBox.fromSize(
                key: ValueKey('form-card-$index'),
                size: size,
                child: const ColoredBox(color: Colors.teal),
              ),
              onOpen: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return [for (var i = 0; i < count.clamp(0, 3); i++) tester.getRect(find.byKey(ValueKey('form-card-$i')))];
  }

  testWidgets('one square card takes most of the width', (tester) async {
    final rects = await formRects(tester, 1, [1]);
    expect(rects.single.width, greaterThan(280));
  });

  testWidgets('one portrait card stands tall', (tester) async {
    final rects = await formRects(tester, 1, [0.56]);
    expect(rects.single.height, greaterThan(360));
    expect(rects.single.width, greaterThan(180));
  });

  testWidgets('three fan out, middle highest, each mostly visible', (tester) async {
    final rects = await formRects(tester, 3, [0.75]);
    // Stack order in the tree is back-to-front; keys carry the picture.
    final front = rects[0], left = rects[1], right = rects[2];
    expect(front.center.dy, lessThan(left.center.dy));
    expect(front.center.dy, lessThan(right.center.dy));
    expect(left.center.dx, lessThan(front.center.dx - 60));
    expect(right.center.dx, greaterThan(front.center.dx + 60));
    expect(front.width, greaterThan(130));
  });

  testWidgets('four or more show three, the rest in the pile', (tester) async {
    final rects = await formRects(tester, 5, [0.75]);
    expect(rects, hasLength(3));
    expect(find.byKey(const ValueKey('form-card-3')), findsNothing);
    expect(rects[0].width, greaterThan(160));
  });

  testWidgets('mixed aspects keep their own shapes in one fan', (tester) async {
    final rects = await formRects(tester, 3, [0.56, 1.5, 1]);
    expect(rects[0].height, greaterThan(rects[0].width));
    expect(rects[1].width, greaterThan(rects[1].height));
    final square = tester.getSize(find.byKey(const ValueKey('form-card-2')));
    expect(square.width, closeTo(square.height, 2));
  });

  testWidgets('a steep diagonal drag still grabs and flips the card', (tester) async {
    await _pump(tester, _drafts(3));
    await tester.drag(find.byKey(const ValueKey('sent-image-stack')), const Offset(-90, 120));
    await tester.pumpAndSettle();
    expect(_deckValue(tester), '2 / 3');
  });
}
