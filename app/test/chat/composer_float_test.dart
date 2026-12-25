import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/chat/composer_float.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pump(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildLightTheme(),
      locale: AppLocale.zhCN,
      supportedLocales: AppLocale.supported,
      localizationsDelegates: L10n.localizationsDelegates,
      home: Scaffold(
        body: Stack(
          children: [
            const Positioned.fill(child: Text('消息文字')),
            Align(
              alignment: Alignment.bottomCenter,
              child: ComposerFloatActions(
                items: [
                  FloatActionItem(id: 'chat', label: 'Chat', icon: Icons.chat_bubble, onTap: () {}),
                  FloatActionItem(id: 'work', label: 'Work', icon: Icons.handyman, onTap: () {}),
                ],
                child: const SizedBox(height: 64, width: double.infinity, child: Text('输入框')),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('float icons rise over a feathered veil, hidden at rest', (tester) async {
    await _pump(tester);

    // 不浮出时遮罩整层不在,消息一点不遮。
    expect(find.byKey(const ValueKey('composer-float-veil')), findsNothing);
    expect(find.text('Chat'), findsNothing);

    await tester.longPress(find.byKey(const ValueKey('composer-float-strip')));
    await tester.pumpAndSettle();

    expect(find.text('Chat'), findsOneWidget);
    final veil = find.byKey(const ValueKey('composer-float-veil'));
    expect(veil, findsOneWidget);
    expect(find.byKey(const ValueKey('composer-float-blur-top')), findsOneWidget);
    expect(find.byKey(const ValueKey('composer-float-blur-bottom')), findsOneWidget);

    // 遮罩盖满图标行并在上下各伸出一条羽化带。
    final veilRect = tester.getRect(veil);
    final iconRect = tester.getRect(find.byKey(const ValueKey('composer-float-chat')));
    expect(veilRect.top, lessThan(iconRect.top));
    expect(veilRect.bottom, greaterThan(iconRect.bottom));
    expect(veilRect.width, greaterThan(iconRect.width));

    // 中间实心、两端透明:渐变不是一块硬板。
    final box = tester.widget<DecoratedBox>(veil);
    final gradient = (box.decoration as BoxDecoration).gradient! as LinearGradient;
    expect(gradient.colors.first.a, 0);
    expect(gradient.colors.last.a, 0);
    expect(gradient.colors.map((c) => c.a), contains(1.0));
  });
}
