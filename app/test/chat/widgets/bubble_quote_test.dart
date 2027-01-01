import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/chat/widgets/quote_chip.dart';
import 'package:dsh_app/ui/chat/widgets/user_bubble.dart';
import 'package:dsh_app/ui/theme/accent.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('BubbleQuote embeds the passage with no floating 引用 label', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: AppLocale.zhCN,
        supportedLocales: AppLocale.supported,
        localizationsDelegates: L10n.localizationsDelegates,
        home: const Scaffold(
          body: Padding(
            padding: EdgeInsets.all(16),
            child: BubbleQuote('被引用的那句话', color: Color(0xFF1A1A1A)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('被引用的那句话'), findsOneWidget);
    // The old separate-bubble design floated a 「引用」 label above the passage.
    expect(find.text('引用'), findsNothing);
    expect(find.byIcon(Icons.reply), findsNothing);
  });

  testWidgets('BubbleQuote folds a long passage to at most three lines', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: AppLocale.zhCN,
        supportedLocales: AppLocale.supported,
        localizationsDelegates: L10n.localizationsDelegates,
        home: Scaffold(body: SizedBox(width: 200, child: BubbleQuote('长' * 200))),
      ),
    );
    await tester.pumpAndSettle();

    final text = tester.widget<Text>(find.byType(Text));
    expect(text.maxLines, 3);
    expect(text.overflow, TextOverflow.ellipsis);
  });

  testWidgets('QuoteAbove sits above the bubble and taps to locate', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(accent: AppAccent.daiqing),
        locale: AppLocale.zhCN,
        supportedLocales: AppLocale.supported,
        localizationsDelegates: L10n.localizationsDelegates,
        home: Scaffold(
          body: UserBubble(text: '> 原消息那句\n\n我知道了', onQuoteTap: () => taps++),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('你回复了阿悟'), findsOneWidget);
    expect(find.text('原消息那句'), findsOneWidget);
    expect(find.text('我知道了'), findsOneWidget);
    expect(tester.getTopLeft(find.text('原消息那句')).dy, lessThan(tester.getTopLeft(find.text('我知道了')).dy));
    await tester.tap(find.text('原消息那句'));
    expect(taps, 1);
  });
}
