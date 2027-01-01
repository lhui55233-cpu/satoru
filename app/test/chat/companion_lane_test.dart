// 旧陪聊遗留:生成中新话已改回 steer 进主回合,这里只验明确叫停识别、
// 旧注记隐藏还原、内部提示词不进消息流(不被当她发的长文)。
import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_app/state/chat_state.dart' show PendingPrompt;
import 'package:dsh_app/state/companion_lane.dart';
import 'package:dsh_app/ui/chat/chat_rows.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('只有明确叫停离开 steer,普通新话不算', () {
    expect(isCancelInterjection('停下'), isTrue);
    expect(isCancelInterjection('别做了'), isTrue);
    expect(isCancelInterjection('先停一下'), isTrue);
    expect(isCancelInterjection('请先停下来，换个方案'), isTrue);
    expect(isCancelInterjection('取消当前任务'), isTrue);
    expect(isCancelInterjection('不要停下，继续做'), isFalse);
    expect(isCancelInterjection('请解释“取消任务”会发生什么'), isFalse);
    expect(isCancelInterjection('取消任务按钮改成红色'), isFalse);
    expect(isCancelInterjection('在吗'), isFalse);
    expect(isCancelInterjection('你发的6题我都已经问了，你去看日志吧'), isFalse);
    expect(isCancelInterjection('改成红色'), isFalse);
  });

  test('旧注入注记可识别可还原', () {
    const text = '[satoru-companion]\n刚才她插了一句闲聊。她说:「在吗」;前台回:「在呢」';
    expect(isCompanionInject(text), isTrue);
    expect(parseCompanionInject(text)?.userText, '在吗');
    expect(parseCompanionInject(text)?.reply, '在呢');
  });

  test('陪聊气泡原样成行,注入注记隐藏,主回合照常折叠', () {
    UserChatItem user(int seq, String text, {String sourceKind = 'user'}) => UserChatItem(
      seq: seq,
      time: DateTime.utc(2026),
      text: text,
      images: const [],
      files: const [],
      sourceKind: sourceKind,
    );
    final rows = deriveRows(
      items: [
        user(1, '干活'),
        const AssistantChatItem(id: 'a2', seq: 2, text: '开干', reasoning: ''),
        user(2, '在吗', sourceKind: 'companion-lane'),
        const AssistantChatItem(id: 'companion-lane:r1', text: '在呢，活还在跑', reasoning: ''),
        user(3, '[satoru-companion]\n她说:「在吗」;前台回:「在呢」'),
        const AssistantChatItem(id: 'a4', seq: 4, text: '干完了', reasoning: ''),
      ],
      turns: [
        TurnTrace(
          turn: 1,
          startSeq: 1,
          start: DateTime.utc(2026),
          spans: const [],
          endSeq: 4,
          end: DateTime.utc(2026),
          endReason: const TurnEndReason('completed'),
        ),
      ],
      foldTurns: true,
    );
    final texts = [
      for (final row in rows)
        switch (row) {
          UserRow(:final item) => item.text,
          AssistantRow(:final item) => item.text,
          _ => row.runtimeType.toString(),
        },
    ];
    expect(texts, containsAllInOrder(['干活', '在吗', '在呢，活还在跑', '干完了']));
    expect(texts.any((t) => t.contains(companionInjectMarker)), isFalse);
  });

  test('陪聊提示词带标记,旧版无标记也认,她的话不误判', () {
    final prompt = '$companionPromptMarker\n你是同一位助手的前台陪聊分身。主对话正在后台干活,不要提「陪聊通道」「分身」这些机制词。\n\n她说:在吗';
    expect(prompt, startsWith(companionPromptMarker));
    expect(isCompanionPrompt(prompt), isTrue);
    expect(isCompanionInternalText(prompt), isTrue);
    // 标记出现前已落盘的旧提示词:同文去掉标记行。
    final legacy = prompt.substring(companionPromptMarker.length + 1);
    expect(isCompanionPrompt(legacy), isTrue);
    expect(isCompanionPrompt('你是同一位助手的前台陪聊分身。这句我引用一下'), isFalse);
    expect(isCompanionPrompt('在吗'), isFalse);
  });

  test('陪聊提示词不进消息流,她真发长文照常成行', () {
    UserChatItem user(int seq, String text) =>
        UserChatItem(seq: seq, time: DateTime.utc(2026), text: text, images: const [], files: const []);
    final prompt = '$companionPromptMarker\n你是同一位助手的前台陪聊分身。主对话正在后台干活,不要提「陪聊通道」「分身」这些机制词。\n\n她说:在吗';
    final legacy = prompt.substring(companionPromptMarker.length + 1);
    final herLong = '这是我真发的一篇长文。\n${List.filled(20, '这一段把事情慢慢说清楚,结论留到最后。').join('\n')}';
    final rows = deriveRows(
      items: [
        user(1, prompt),
        const AssistantChatItem(id: 'a2', seq: 2, text: '在呢', reasoning: ''),
        user(3, legacy),
        const AssistantChatItem(id: 'a4', seq: 4, text: '还在跑', reasoning: ''),
        user(5, herLong),
      ],
      pending: [
        PendingPrompt(requestId: 'p1', text: prompt, time: DateTime.utc(2026)),
        PendingPrompt(requestId: 'p2', text: '排队的一句', time: DateTime.utc(2026)),
      ],
    );
    final texts = [
      for (final row in rows)
        switch (row) {
          UserRow(:final item) => item.text,
          AssistantRow(:final item) => item.text,
          PendingRow(:final prompt) => prompt.text,
          _ => row.runtimeType.toString(),
        },
    ];
    expect(texts.any((t) => t.contains('前台陪聊分身')), isFalse);
    expect(texts, containsAllInOrder(['在呢', '还在跑', herLong, '排队的一句']));
  });

}
