// 消息下方小三点入口:旧消息(非最后一轮)点开与长按同一套菜单——
// 用户消息编辑/复制/转发/删除,助手回复复制/转发/删除(编辑不适用)。
// 最后一轮回复已有操作行 ⋯,不叠第二个;没落盘/只读消息不露三点。
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/chat/widgets/assistant_message.dart';
import 'package:dsh_app/ui/chat/widgets/user_bubble.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Widget child) => ProviderScope(child: MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: buildLightTheme(),
  locale: AppLocale.zhCN,
  supportedLocales: AppLocale.supported,
  localizationsDelegates: L10n.localizationsDelegates,
  home: Scaffold(
    body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: child),
  ),
));

Finder get _more => find.byKey(const ValueKey('message-more'));

void main() {
  testWidgets('old user message: dots open edit/copy/forward/delete menu', (tester) async {
    var edited = 0;
    var forwarded = 0;
    var deleted = 0;
    await tester.pumpWidget(
      _app(
        UserBubble(
          text: '很久以前问的那句',
          onEdit: () => edited++,
          onForward: () => forwarded++,
          onDelete: () => deleted++,
        ),
      ),
    );
    expect(_more, findsOneWidget);

    await tester.tap(_more);
    await tester.pumpAndSettle();
    expect(find.text('复制'), findsOneWidget);
    expect(find.text('编辑后重发'), findsOneWidget);
    expect(find.text('转发'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);

    await tester.tap(find.text('转发'));
    await tester.pumpAndSettle();
    expect(forwarded, 1);
    expect(edited, 0);
    expect(deleted, 0);
  });

  testWidgets('old user message: delete goes through confirm', (tester) async {
    var deleted = 0;
    await tester.pumpWidget(_app(UserBubble(text: '删掉这句', onDelete: () => deleted++)));
    await tester.tap(_more);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('删除'));
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.text('删除这条消息？'), findsOneWidget);
    expect(deleted, 0);
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(deleted, 1);
  });

  testWidgets('user bubble without actions has no dots', (tester) async {
    await tester.pumpWidget(_app(const UserBubble(text: '只读预览')));
    expect(_more, findsNothing);
  });

  testWidgets('old assistant reply: dots open copy/forward/delete, no edit', (tester) async {
    String? forwarded;
    var deleted = 0;
    await tester.pumpWidget(
      _app(
        AssistantMessage(
          item: const AssistantChatItem(id: 'a1', seq: 7, text: '很久以前的回复', reasoning: ''),
          onForward: (markdown) => forwarded = markdown,
          onDelete: () => deleted++,
        ),
      ),
    );
    expect(_more, findsOneWidget);

    await tester.tap(_more);
    await tester.pumpAndSettle();
    expect(find.text('复制'), findsOneWidget);
    expect(find.text('转发'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
    expect(find.text('编辑后重发'), findsNothing);

    await tester.tap(find.text('转发'));
    await tester.pumpAndSettle();
    expect(forwarded, '很久以前的回复');
    expect(deleted, 0);
  });

  testWidgets('last reply keeps only its action row, no extra dots', (tester) async {
    await tester.pumpWidget(
      _app(
        AssistantMessage(
          item: const AssistantChatItem(id: 'a2', seq: 9, text: '最后一轮回复', reasoning: ''),
          showActions: true,
          onForward: (_) {},
          onDelete: () {},
        ),
      ),
    );
    expect(_more, findsNothing);
  });

  testWidgets('streaming reply has no dots', (tester) async {
    await tester.pumpWidget(
      _app(
        AssistantMessage(
          item: const AssistantChatItem(id: 'd1', text: '还在写', reasoning: '', streaming: true),
          onForward: (_) {},
          onDelete: () {},
        ),
      ),
    );
    expect(_more, findsNothing);
  });

  testWidgets('last reply menu drops actions already in the outside row', (tester) async {
    await tester.pumpWidget(
      _app(
        AssistantMessage(
          item: const AssistantChatItem(id: 'a3', seq: 11, text: '最后一轮回复', reasoning: ''),
          showActions: true,
          onQuote: (_) {},
          onForward: (_) {},
          onSecondLook: () {},
          onTurnDetail: () {},
          footnote: const SizedBox(width: 20, height: 20),
          onBranch: () {},
          onRegenerate: () {},
          onEdit: () {},
          onDelete: () {},
        ),
      ),
    );
    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    for (final label in ['复制', '分享', '朗读', '本轮轨迹', '重新回答', '从这里分叉']) {
      expect(find.text(label), findsNothing, reason: '$label 已在外面');
    }
    for (final label in ['选择文字', '翻译', '引用', '转发', '叫别的 Agent 看看', '编辑后重发', '删除']) {
      expect(find.text(label), findsOneWidget, reason: '$label 是菜单独有');
    }
  });

  testWidgets('old reply menu keeps actions with no outside row', (tester) async {
    await tester.pumpWidget(
      _app(
        AssistantMessage(
          item: const AssistantChatItem(id: 'a4', seq: 12, text: '旧回复', reasoning: ''),
          onForward: (_) {},
          onTurnDetail: () {},
          footnote: const SizedBox(width: 20, height: 20),
          onBranch: () {},
          onRegenerate: () {},
          onDelete: () {},
        ),
      ),
    );
    await tester.tap(_more);
    await tester.pumpAndSettle();
    for (final label in ['复制', '分享', '本轮轨迹', '重新回答', '从这里分叉']) {
      expect(find.text(label), findsOneWidget, reason: '旧回复外面没有 $label');
    }
  });
}
