import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/chat/widgets/assistant_message.dart';
import 'package:dsh_app/ui/chat/widgets/thinking_pill.dart';
import 'package:dsh_app/ui/common/typing_indicator.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final bubble in [true, false]) {
    for (final reasoning in ['', '   ', '实际推理']) {
      testWidgets('bubble=$bubble reasoning="$reasoning"', (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            locale: AppLocale.zhCN,
            theme: buildLightTheme(),
            supportedLocales: AppLocale.supported,
            localizationsDelegates: L10n.localizationsDelegates,
            home: Scaffold(
              body: AssistantMessage(
                bubble: bubble,
                item: AssistantChatItem(id: 'a', text: '', reasoning: reasoning, streaming: true),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        final thinking = !bubble && reasoning.trim().isNotEmpty;
        expect(find.byType(ThinkingPill), thinking ? findsOneWidget : findsNothing);
        expect(find.byType(TypingIndicator), thinking ? findsNothing : findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
