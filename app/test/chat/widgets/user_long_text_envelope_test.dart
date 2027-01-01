// 用户长文折信纸:短消息照常气泡,超一屏折成标「我发的长文」的信封,
// 点开看全文,长按信封出复制/编辑/转发菜单。
import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/companion_lane.dart' show companionPromptMarker;
import 'package:dsh_app/ui/chat/widgets/long_text_envelope.dart';
import 'package:dsh_app/ui/chat/widgets/user_bubble.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

String _longText() =>
    '这是我发的一篇长文开头。\n'
    '${List.filled(20, '这一段把事情慢慢说清楚,中间的弯路不跳过,结论留到最后才落下来。').join('\n')}\n'
    '这是长文的最后一句。';

Widget _app(Widget child) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: buildLightTheme(),
  locale: AppLocale.zhCN,
  supportedLocales: AppLocale.supported,
  localizationsDelegates: L10n.localizationsDelegates,
  home: Scaffold(
    body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: child),
  ),
);

void main() {
  testWidgets('short user message stays a plain bubble', (tester) async {
    await tester.pumpWidget(_app(const UserBubble(text: '短短一句。')));
    expect(find.byType(LongTextEnvelope), findsNothing);
    expect(find.textContaining('短短一句'), findsOneWidget);
  });

  testWidgets('long user message folds into a labelled envelope, tap opens full text', (tester) async {
    await tester.pumpWidget(_app(UserBubble(text: _longText(), onEdit: () {}, onForward: () {})));
    expect(find.byKey(const ValueKey('long-text-envelope')), findsOneWidget);
    expect(find.textContaining('我发的长文 ·'), findsOneWidget);
    expect(find.textContaining('最后一句'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('long-text-envelope')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('long-text-letter')), findsOneWidget);
    expect(find.textContaining('最后一句'), findsOneWidget);
  });

  testWidgets('companion prompt and synthetic sources never fold as her letter', (tester) async {
    final summary = List.filled(6, '她:${'背景' * 80}').join('\n');
    for (final line in ['她说:在吗', '在吗']) {
      final prompt = '$companionPromptMarker\n$summary\n$line';
      await tester.pumpWidget(_app(UserBubble(text: prompt)));
      expect(find.byType(LongTextEnvelope), findsNothing);
      expect(find.textContaining('我发的长文'), findsNothing);
    }

    UserChatItem item(String sourceKind) => UserChatItem(
      seq: 1,
      time: DateTime.utc(2026),
      text: _longText(),
      images: const [],
      files: const [],
      sourceKind: sourceKind,
    );
    await tester.pumpWidget(_app(UserBubble(text: _longText(), item: item('turn-continuation'))));
    expect(find.byType(LongTextEnvelope), findsNothing);

    // 她真发的长文(落盘回显)照常折信纸。
    await tester.pumpWidget(_app(UserBubble(text: _longText(), item: item('user'))));
    expect(find.byKey(const ValueKey('long-text-envelope')), findsOneWidget);
    expect(find.textContaining('我发的长文 ·'), findsOneWidget);
  });

  testWidgets('long-press envelope opens copy/edit/forward menu', (tester) async {
    await tester.pumpWidget(_app(UserBubble(text: _longText(), onEdit: () {}, onForward: () {})));
    await tester.longPress(find.byKey(const ValueKey('long-text-envelope')));
    await tester.pumpAndSettle();
    expect(find.text('复制'), findsOneWidget);
    expect(find.text('转发'), findsOneWidget);
    expect(find.textContaining('编辑'), findsWidgets);
  });
}
