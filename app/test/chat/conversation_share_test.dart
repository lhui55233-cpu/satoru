import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_app/ui/chat/widgets/conversation_share.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('shareableMessages 只留她与 AI 正文', () {
    final items = <ChatItem>[
      UserChatItem(seq: 1, time: DateTime(2026), text: '你好', images: const [], files: const []),
      const AssistantChatItem(id: 'a2', text: '在呢', reasoning: '想'),
      const AssistantChatItem(id: 'a3', text: '流式中', reasoning: '', streaming: true),
      const NoticeChatItem(seq: 4, kind: 'error', text: '坏了'),
    ];
    final messages = shareableMessages(items);
    expect(messages.length, 2);
    expect(messages.first.fromAssistant, isFalse);
    expect(messages.last.text, '在呢');
  });

  test('分享正文可解析回卡片', () {
    final text = sharedConversationText(
      title: '旁聊甲',
      messages: const [
        SharedMessage(fromAssistant: false, text: '第一句'),
        SharedMessage(fromAssistant: true, text: '第二句\n多行'),
      ],
    );
    final parsed = parseSharedConversation(text);
    expect(parsed?.title, '旁聊甲');
    expect(parsed?.count, 2);
    expect(parsed?.body, contains('我：第一句'));
    expect(parsed?.body, contains('AI：第二句'));
    expect(parseSharedConversation('普通消息'), isNull);
  });

  testWidgets('卡片点开看全文', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SharedConversationCard(title: '旁聊甲', count: 2, body: '我：第一句\n\nAI：第二句全文'),
        ),
      ),
    );
    expect(find.textContaining('共 2 条'), findsOneWidget);
    await tester.tap(find.textContaining('分享的对话'));
    await tester.pump();
    expect(find.textContaining('第二句全文'), findsWidgets);
  });
}
