// Chat 模式只滤工具/过程,不能把折叠轮里收着的话和失败提示一起丢掉:
// 出错轮的回复在 TurnProcessRow 里,整行丢等于回复没了。
import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_app/ui/chat/chat_rows.dart';
import 'package:flutter_test/flutter_test.dart';

UserChatItem _user(int seq, String text) =>
    UserChatItem(seq: seq, time: DateTime.utc(2026), text: text, images: const [], files: const []);

AssistantChatItem _assistant(int seq, String text) =>
    AssistantChatItem(id: 'a$seq', seq: seq, text: text, reasoning: '');

ToolChatItem _tool(int seq) =>
    ToolChatItem(callId: 'c$seq', name: 'bash', arguments: '{}', status: ToolStatus.failed, seq: seq, callSeq: seq);

TurnTrace _turn(int start, int end, String kind) => TurnTrace(
  turn: 1,
  startSeq: start,
  start: DateTime.utc(2026),
  spans: const [],
  endSeq: end,
  end: DateTime.utc(2026),
  endReason: TurnEndReason(kind),
);

List<String> _texts(List<ChatRow> rows) => [
  for (final row in rows)
    switch (row) {
      UserRow(:final item) => item.text,
      AssistantRow(:final item) => item.text,
      NoticeRowData(:final item) => 'notice:${item.kind}',
      _ => row.runtimeType.toString(),
    },
];

void main() {
  test('clean Chat keeps the reply and failure folded inside an errored turn', () {
    final rows = deriveRows(
      items: [
        _user(1, '问题'),
        _assistant(2, '先说一句'),
        _tool(3),
        const NoticeChatItem(seq: 4, kind: 'error', text: 'The turn failed'),
      ],
      turns: [_turn(1, 4, 'error')],
      foldTurns: true,
      compactTools: true,
      cleanChat: true,
    );
    expect(_texts(rows), ['问题', '先说一句', 'notice:error']);
  });

  test('clean Chat keeps intermediate talk of a completed turn, drops tools', () {
    final rows = deriveRows(
      items: [_user(1, '问题'), _assistant(2, '中间一句'), _tool(3), _assistant(4, '最终回答')],
      turns: [_turn(1, 4, 'completed')],
      foldTurns: true,
      compactTools: true,
      cleanChat: true,
    );
    expect(_texts(rows), ['问题', '中间一句', '最终回答']);
  });

  test('clean Chat carries no Work action row, Work keeps it on the last reply', () {
    final items = [_user(1, '老公'), _assistant(2, '在呢')];
    final chat = deriveRows(
      items: items,
      turns: [_turn(1, 2, 'completed')],
      foldTurns: true,
      compactTools: true,
      cleanChat: true,
    );
    expect(chat.whereType<AssistantRow>().every((row) => !row.showActions), isTrue, reason: 'Chat 只落小三点');

    final work = deriveRows(items: items, turns: [_turn(1, 2, 'completed')], foldTurns: true, compactTools: true);
    expect(work.whereType<AssistantRow>().single.showActions, isTrue);
  });

  test('Work still folds the process into one row', () {
    final rows = deriveRows(
      items: [_user(1, '问题'), _assistant(2, '中间一句'), _tool(3), _assistant(4, '最终回答')],
      turns: [_turn(1, 4, 'completed')],
      foldTurns: true,
      compactTools: true,
    );
    expect(rows.whereType<TurnProcessRow>(), hasLength(1));
    expect(_texts(rows), contains('最终回答'));
  });
}
