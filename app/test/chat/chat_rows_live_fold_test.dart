// 生成中思考行与命令组交替刷屏:还在跑的那一片也要收成一行,
// 摘要露步数 + 最新一步;失败/重试带计数和红点判定;等授权的行不收。
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_app/ui/chat/chat_rows.dart';
import 'package:dsh_app/ui/chat/widgets/turn_process.dart';
import 'package:flutter_test/flutter_test.dart';

UserChatItem _user(int seq, String text) =>
    UserChatItem(seq: seq, time: DateTime.utc(2026), text: text, images: const [], files: const []);

AssistantChatItem _thinking(int seq, String reasoning) =>
    AssistantChatItem(id: 'a$seq', seq: seq, text: '', reasoning: reasoning);

AssistantChatItem _assistant(int seq, String text, {bool streaming = false}) =>
    AssistantChatItem(id: 'a$seq', seq: seq, text: text, reasoning: '', streaming: streaming);

ToolChatItem _bash(int seq, {ToolStatus status = ToolStatus.succeeded, ApprovalRequest? approval}) => ToolChatItem(
  callId: 'c$seq',
  name: 'bash',
  arguments: jsonEncode({'command': 'ls'}),
  status: status,
  seq: seq,
  callSeq: seq,
  pendingApproval: approval,
);

TurnTrace _runningTurn(int start) => TurnTrace(turn: 1, startSeq: start, start: DateTime.utc(2026), spans: const []);

TurnTrace _doneTurn(int start, int end, String kind) => TurnTrace(
  turn: 1,
  startSeq: start,
  start: DateTime.utc(2026),
  spans: const [],
  endSeq: end,
  end: DateTime.utc(2026),
  endReason: TurnEndReason(kind),
);

void main() {
  test('running turn folds thinking and commands into one live row', () {
    final rows = deriveRows(
      items: [
        _user(1, '改'),
        _thinking(2, '先看目录'),
        _bash(3),
        _bash(4),
        _thinking(5, '再看文件'),
        _bash(6, status: ToolStatus.running),
        _bash(7, status: ToolStatus.running),
      ],
      turns: [_runningTurn(1)],
      running: true,
      foldTurns: true,
      compactTools: true,
    );
    final processes = rows.whereType<TurnProcessRow>().toList();
    expect(processes, hasLength(1), reason: '生成中只露一行过程');
    expect(processes.single.live, isTrue);
    expect(rows.whereType<ToolGroupRow>(), isEmpty);
    expect(rows.whereType<AssistantRow>(), isEmpty);
    final label = turnProcessLabel(processes.single);
    expect(label, contains('思考并执行了 6 步'));
    expect(label, contains('执行 2 条命令'), reason: '最新一步露在摘要上');
    expect(label, isNot(contains('已完成')));
  });

  test('streaming reply stays outside the live fold, latest thinking is masked', () {
    final rows = deriveRows(
      items: [
        _user(1, '改'),
        _bash(2),
        _thinking(3, 'key is sk-1234567890abcdefghij done'),
        _assistant(4, '正在写回答', streaming: true),
      ],
      turns: [_runningTurn(1)],
      running: true,
      foldTurns: true,
      compactTools: true,
    );
    final process = rows.whereType<TurnProcessRow>().single;
    expect(rows.whereType<AssistantRow>().map((r) => r.item.text), contains('正在写回答'));
    final label = turnProcessLabel(process);
    expect(label, isNot(contains('sk-1234567890abcdefghij')), reason: '思考摘要密钥打码保留');
  });

  test('failure and retry stay counted on the folded row', () {
    final rows = deriveRows(
      items: [
        _user(1, '改'),
        _bash(2, status: ToolStatus.failed),
        const NoticeChatItem(seq: 3, kind: 'retry', text: 'Retrying (2/5)'),
        const NoticeChatItem(seq: 4, kind: 'error', text: 'The turn failed'),
      ],
      turns: [_doneTurn(1, 4, 'error')],
      foldTurns: true,
      compactTools: true,
    );
    final process = rows.whereType<TurnProcessRow>().single;
    expect(turnProcessFailures(process), greaterThan(0), reason: '红点判定');
    final label = turnProcessLabel(process);
    expect(label, contains('本轮出错了'));
    expect(label, contains('重试 1 次'));
    expect(process.rows.whereType<NoticeRowData>(), hasLength(2), reason: '点开能定位失败与重试');
  });

  test('a call waiting for approval is not folded away', () {
    const approval = ApprovalRequest(eventId: 'e1', sessionId: 's1', toolName: 'bash', callId: 'c5');
    final rows = deriveRows(
      items: [
        _user(1, '改'),
        _thinking(2, '先看'),
        _bash(3),
        _thinking(4, '要跑命令'),
        _bash(5, status: ToolStatus.awaitingApproval, approval: approval),
      ],
      approvals: const [approval],
      turns: [_runningTurn(1)],
      running: true,
      foldTurns: true,
      compactTools: true,
    );
    expect(rows.whereType<TurnProcessRow>(), hasLength(1));
    final outside = rows.where((r) => r is! TurnProcessRow).toList();
    final exposed = outside.any(
      (r) =>
          (r is ToolCallRow && r.item.pendingApproval != null) ||
          (r is ToolGroupRow && r.tools.any((t) => t.pendingApproval != null)),
    );
    expect(exposed, isTrue, reason: '授权行留在折叠外面');
    expect(rows.whereType<ApprovalRow>(), isEmpty, reason: '不重复出游离授权卡');
  });

  test('clean Chat hides the live process but keeps the talk', () {
    final rows = deriveRows(
      items: [_user(1, '改'), _assistant(2, '先说一句'), _bash(3), _thinking(4, '想想')],
      turns: [_runningTurn(1)],
      running: true,
      foldTurns: true,
      compactTools: true,
      cleanChat: true,
    );
    expect(rows.whereType<TurnProcessRow>(), isEmpty);
    expect(rows.whereType<AssistantRow>().map((r) => r.item.text), contains('先说一句'));
  });
}
