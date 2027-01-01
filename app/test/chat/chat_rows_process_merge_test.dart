// 一条用户消息后面跟了几个引擎轮次(自动续跑、后台回调)时,每一轮
// 各折一行「已完成」,中间还夹轨迹图标和改动卡——一轮看着刷三行。
// 中间没有用户/助手正文的过程行只留一行汇总;不同用户消息之间不合并。
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_app/ui/chat/chat_rows.dart';
import 'package:flutter_test/flutter_test.dart';

UserChatItem _user(int seq, String text) =>
    UserChatItem(seq: seq, time: DateTime.utc(2026), text: text, images: const [], files: const []);

AssistantChatItem _assistant(int seq, String text) =>
    AssistantChatItem(id: 'a$seq', seq: seq, text: text, reasoning: '');

ToolChatItem _bash(int seq) => ToolChatItem(
  callId: 'c$seq',
  name: 'bash',
  arguments: jsonEncode({'command': 'ls'}),
  status: ToolStatus.succeeded,
  seq: seq,
  callSeq: seq,
);

ToolChatItem _write(int seq, String content) => ToolChatItem(
  callId: 'c$seq',
  name: 'write',
  arguments: jsonEncode({'path': '/root/a.txt', 'content': content}),
  status: ToolStatus.succeeded,
  seq: seq,
  callSeq: seq,
);

TurnTrace _turn(int turn, int start, int end) => TurnTrace(
  turn: turn,
  startSeq: start,
  start: DateTime.utc(2026),
  spans: const [],
  endSeq: end,
  end: DateTime.utc(2026),
  endReason: const TurnEndReason('completed'),
);

void main() {
  test('consecutive process rows under one prompt merge into one', () {
    final rows = deriveRows(
      items: [
        _user(1, '改'),
        _assistant(2, '先改一下'),
        _bash(3),
        _write(4, 'hi\n'),
        // 自动续跑的第二轮:没有新用户消息,也没有正文。
        _bash(6),
        _write(7, 'hi\nyo\n'),
        // 回调的第三轮:只有一条命令。
        _bash(9),
      ],
      turns: [_turn(1, 1, 5), _turn(2, 6, 8), _turn(3, 9, 10)],
      foldTurns: true,
      compactTools: true,
    );
    final processes = rows.whereType<TurnProcessRow>().toList();
    expect(processes, hasLength(1), reason: '「已完成」只出现一次');
    expect(processes.single.toolCalls, 5);
    expect(processes.single.messages, 0, reason: '正文不进过程行');
    expect(rows.whereType<AssistantRow>().map((r) => r.item.text), ['先改一下'], reason: '中间正文留在外面');
    expect(rows.whereType<TurnFootnoteRow>(), hasLength(1), reason: '轨迹图标只留一个');
    final cards = rows.whereType<ChangeCardRow>().toList();
    expect(cards, hasLength(1), reason: '改动卡只留一张');
    expect(cards.single.files, hasLength(1));
    expect(cards.single.files.single.edits, 2);
  });

  test('process rows of different prompts do not merge', () {
    final rows = deriveRows(
      items: [_user(1, '改'), _bash(2), _assistant(3, '改好了'), _user(5, '再改'), _bash(6), _assistant(7, '也好了')],
      turns: [_turn(1, 1, 4), _turn(2, 5, 8)],
      foldTurns: true,
      compactTools: true,
    );
    expect(rows.whereType<TurnProcessRow>(), hasLength(2));
  });

  test('clean Chat still hides the merged process entirely', () {
    final rows = deriveRows(
      items: [_user(1, '改'), _assistant(2, '先改一下'), _bash(3), _bash(5), _assistant(6, '好了')],
      turns: [_turn(1, 1, 4), _turn(2, 5, 7)],
      foldTurns: true,
      compactTools: true,
      cleanChat: true,
    );
    expect(rows.whereType<TurnProcessRow>(), isEmpty);
    expect(rows.whereType<TurnFootnoteRow>(), isEmpty);
    expect(rows.whereType<AssistantRow>().map((row) => row.item.text), containsAll(['先改一下', '好了']));
  });
}
