import 'package:dsh_app/ui/chat/widgets/long_text_envelope.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('拆信:撕开动画后展开全文', (tester) async {
    final text = '标题行\n${'正文内容。' * 300}';
    await tester.pumpWidget(MaterialApp(
      theme: buildLightTheme(),
      home: Scaffold(body: SingleChildScrollView(child: LongTextEnvelope(text: text))),
    ));
    expect(find.byKey(const ValueKey('long-text-envelope')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('long-text-envelope')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('long-text-letter')), findsNothing);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('long-text-letter')), findsOneWidget);
  });
}
