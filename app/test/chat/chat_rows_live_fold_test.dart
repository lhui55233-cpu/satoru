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

AssistantChatItem _assistant(int seq, String text, {bool streaming = false, bool interrupted = false}) =>
    AssistantChatItem(id: 'a$seq', seq: seq, text: text, reasoning: '', streaming: streaming, interrupted: interrupted);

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
    expect(label, startsWith('正在用工具'));
    expect(label, contains('6 步'));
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

  test('intermediate assistant text stays outside, only thinking and tools fold', () {
    final rows = deriveRows(
      items: [
        _user(1, '写脚本'),
        _assistant(2, '[工单] M3 构建'),
        _bash(3),
        _assistant(4, '[阶段] 确定输入格式'),
        _thinking(5, '记录 fd'),
        _bash(6, status: ToolStatus.running),
      ],
      turns: [_runningTurn(1)],
      running: true,
      foldTurns: true,
      compactTools: true,
    );
    // 正文原地露面、顺序不变,不进任何过程行。
    expect(rows.whereType<AssistantRow>().map((r) => r.item.text), ['[工单] M3 构建', '[阶段] 确定输入格式']);
    final processes = rows.whereType<TurnProcessRow>().toList();
    expect(processes, hasLength(2), reason: '正文把过程切成两段');
    expect(processes.map((p) => p.key).toSet(), hasLength(2), reason: '两段 key 不撞');
    for (final process in processes) {
      expect(process.messages, 0);
      expect(
        process.rows.whereType<AssistantRow>().every((r) => r.item.text.trim().isEmpty),
        isTrue,
        reason: '过程里只剩思考',
      );
    }
    // 顺序:工单正文 → 过程 → 阶段正文 → 过程。
    final kinds = rows.skip(1).map((r) => r.runtimeType).toList();
    expect(kinds, [AssistantRow, TurnProcessRow, AssistantRow, TurnProcessRow]);
  });

  test('completed turn keeps intermediate text outside the fold too', () {
    final rows = deriveRows(
      items: [_user(1, '写'), _assistant(2, '先说一句'), _bash(3), _thinking(4, '想想'), _assistant(5, '写完了')],
      turns: [_doneTurn(1, 5, 'completed')],
      foldTurns: true,
      compactTools: true,
    );
    expect(rows.whereType<AssistantRow>().map((r) => r.item.text), containsAll(['先说一句', '写完了']));
    expect(rows.whereType<TurnProcessRow>().single.messages, 0);
  });

  test('missing turn trace still folds live, ended and steered pieces', () {
    // 历史窗口切掉 turn/start:turns 为空也不能整片摊开。
    final live = deriveRows(
      items: [
        _user(1, '改'),
        _thinking(2, '先看'),
        _bash(3),
        _thinking(4, '再看'),
        _bash(5, status: ToolStatus.running),
      ],
      running: true,
      foldTurns: true,
      compactTools: true,
    );
    expect(live.whereType<TurnProcessRow>().single.live, isTrue);
    expect(live.whereType<ToolGroupRow>(), isEmpty);
    expect(live.whereType<ToolCallRow>(), isEmpty);

    final ended = deriveRows(
      items: [_user(1, '改'), _thinking(2, '先看'), _bash(3), _bash(4), _assistant(5, '改完了')],
      foldTurns: true,
      compactTools: true,
    );
    expect(ended.whereType<TurnProcessRow>(), hasLength(1));
    expect(ended.whereType<AssistantRow>().single.item.text, '改完了');
    expect(ended.whereType<AssistantRow>().single.showActions, isTrue, reason: 'Work 操作行还在');

    // 生成中连发插话:插话前一片与当前片各折一行,不摊开、不串片。
    final steered = deriveRows(
      items: [
        _user(1, '改'),
        _thinking(2, '先看'),
        _bash(3),
        _bash(4),
        _user(5, '顺便看看日志'),
        _thinking(6, '看日志'),
        _bash(7, status: ToolStatus.running),
        _bash(8, status: ToolStatus.running),
      ],
      running: true,
      foldTurns: true,
      compactTools: true,
    );
    final processes = steered.whereType<TurnProcessRow>().toList();
    expect(processes, hasLength(2));
    expect(processes.last.live, isTrue);
    expect(steered.whereType<UserRow>().map((r) => r.item.text), ['改', '顺便看看日志']);
  });

  test('expanded process does not repeat interrupted/stopped, lone stop notice stays', () {
    final rows = deriveRows(
      items: [
        _user(1, '改'),
        _assistant(2, '写到一半', interrupted: true),
        _bash(3),
        _bash(4),
        const NoticeChatItem(seq: 5, kind: 'aborted', text: 'Stopped'),
        const NoticeChatItem(seq: 6, kind: 'interrupted', text: 'Turn interrupted'),
      ],
      foldTurns: true,
      compactTools: true,
    );
    final process = rows.whereType<TurnProcessRow>().single;
    expect(process.rows.whereType<NoticeRowData>(), isEmpty, reason: '正文已有已中断标记,展开不重复已停止');
    expect(rows.whereType<AssistantRow>().single.item.interrupted, isTrue);

    final lone = deriveRows(
      items: [
        _user(1, '改'),
        _thinking(2, '先看'),
        _bash(3),
        _bash(4),
        const NoticeChatItem(seq: 5, kind: 'aborted', text: 'Stopped'),
      ],
      foldTurns: true,
      compactTools: true,
    );
    expect(
      lone.whereType<TurnProcessRow>().single.rows.whereType<NoticeRowData>().single.item.kind,
      'aborted',
      reason: '没有中断标记时停止提示保留',
    );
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

  test('连发三条插话:中间已停止不显示,最后停下照常显示', () {
    final rows = deriveRows(
      items: [
        _user(1, '一'),
        _assistant(2, '答一'),
        const NoticeChatItem(seq: 3, kind: 'aborted', text: 'Stopped'),
        _user(4, '二'),
        _user(5, '三'),
        _user(6, '四'),
        _assistant(7, '答完'),
      ],
      foldTurns: true,
      compactTools: true,
    );
    expect(rows.whereType<UserRow>().map((r) => r.item.text), ['一', '二', '三', '四']);
    expect(rows.whereType<NoticeRowData>(), isEmpty, reason: '中间已停止不占行');
    final stopped = deriveRows(
      items: [
        _user(1, '一'),
        const NoticeChatItem(seq: 2, kind: 'aborted', text: 'Stopped'),
      ],
      foldTurns: true,
      compactTools: true,
    );
    expect(stopped.whereType<NoticeRowData>(), hasLength(1), reason: '最后停下照常显示');
  });

  test('连发中间正文已中断标识删掉,最后一条保留', () {
    final rows = deriveRows(
      items: [
        _user(1, '一'),
        _assistant(2, '答一半', interrupted: true),
        _user(3, '接着发'),
        _assistant(4, '答完', interrupted: true),
      ],
      foldTurns: true,
      compactTools: true,
    );
    final assistants = rows.whereType<AssistantRow>().toList();
    expect(assistants.map((r) => r.item.text), containsAll(['答一半', '答完']));
    expect(assistants.firstWhere((r) => r.item.text == '答一半').item.interrupted, isFalse);
    expect(assistants.firstWhere((r) => r.item.text == '答完').item.interrupted, isTrue);
  });
}
