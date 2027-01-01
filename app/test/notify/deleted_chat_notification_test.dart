// 列表缺席不等于删除:引擎 list 会跳过损坏条目、把重复 id 两份全滤、
// 无 cwd 的冷会话不入列,所以 resync 里会话不见了不能撤通知、不能报已删。
// 只有明确删除证据(session/removed 边、本机确认的删除)才报已删;
// 会话重新出现则清掉删除标记。重复 id 入列只保留一份。

import 'dart:async';

import 'package:dsh_app/notify/chat_alerts.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

SessionSummary _row(String id, {int updatedAtMs = 0, bool blank = false}) => SessionSummary(
  sessionId: id,
  updatedAt: DateTime.fromMillisecondsSinceEpoch(updatedAtMs),
  running: false,
  blank: blank,
  agentAvailable: false,
);

class _FakeSource implements AlertSource {
  _FakeSource(this.rows);

  List<SessionSummary> rows;
  bool failListing = false;
  Completer<void>? listGate;
  final _events = StreamController<HostEvent>.broadcast();

  void emit(HostEvent event) => _events.add(event);

  @override
  Stream<HostEvent> get events => _events.stream;

  @override
  List<HostEvent> get pendingRequests => const [];

  @override
  bool get connected => true;

  @override
  Future<List<SessionSummary>> listSessions() async {
    if (failListing) throw StateError('offline');
    await listGate?.future;
    return rows;
  }

  @override
  Future<TurnOutcome?> lastTurn(String sessionId) async => null;

  @override
  Future<ToolCallPart?> approvalCall(ApprovalRequest request) async => null;
}

HostAlertTracker _tracker(_FakeSource source, List<String> gone, {List<String>? present}) {
  final tracker = HostAlertTracker(
    host: HostRef.local,
    source: source,
    onAlert: (_) {},
    onWithdraw: (_, _, _) {},
    onSessionGone: (_, id) => gone.add(id),
    onSessionPresent: (_, id) => present?.add(id),
    announceDelay: Duration.zero,
  );
  addTearDown(tracker.dispose);
  return tracker;
}

void main() {
  test('absence from a landed list never reports a session gone', () async {
    final source = _FakeSource([_row('s1'), _row('s2')]);
    final gone = <String>[];
    final tracker = _tracker(source, gone);

    await tracker.resync();
    expect(tracker.seeded, isTrue);
    expect(tracker.knowsSession('s1'), isTrue);
    expect(gone, isEmpty);

    // Damaged row skipped / duplicated id dropped / cold session omitted:
    // s1 is missing from the list but not deleted. No withdrawal, and the
    // session stays known so its notification tap still opens it.
    source.rows = [_row('s2')];
    await tracker.resync();
    expect(gone, isEmpty, reason: 'absence is not deletion evidence');
    expect(tracker.isExplicitlyGone('s1'), isFalse);
    expect(tracker.knowsSession('s1'), isTrue);
    expect(tracker.knowsSession('s2'), isTrue);

    // It comes back in a later list: still never reported gone.
    source.rows = [_row('s1'), _row('s2')];
    await tracker.resync();
    expect(gone, isEmpty);
    expect(tracker.knowsSession('s1'), isTrue);
  });

  test('a failed listing never declares sessions gone', () async {
    final source = _FakeSource([_row('s1')]);
    final gone = <String>[];
    final tracker = _tracker(source, gone);

    await tracker.resync();
    source.failListing = true;
    await tracker.resync();
    expect(gone, isEmpty);
    expect(tracker.knowsSession('s1'), isTrue);
    expect(tracker.isExplicitlyGone('s1'), isFalse);
  });

  test('only a removal edge reports gone, and reappearing clears the mark', () async {
    final source = _FakeSource([_row('s1'), _row('s2')]);
    final gone = <String>[];
    final present = <String>[];
    final tracker = _tracker(source, gone, present: present);
    tracker.start();
    await tracker.resync();
    present.clear();

    source.emit(const SessionRemovedEvent('s1'));
    await Future<void>.delayed(Duration.zero);
    expect(gone, ['s1']);
    expect(tracker.isExplicitlyGone('s1'), isTrue);
    expect(tracker.knowsSession('s1'), isFalse);

    // Absence in later lists does not repeat the report.
    source.rows = [_row('s2')];
    await tracker.resync();
    expect(gone, ['s1']);
    expect(tracker.isExplicitlyGone('s1'), isTrue);

    // Seen alive again (restored / recreated under the same id): the mark
    // is stale and clears, so a fresh notification tap opens it.
    source.rows = [_row('s1'), _row('s2')];
    await tracker.resync();
    expect(tracker.isExplicitlyGone('s1'), isFalse);
    expect(present, contains('s1'));
    expect(gone, ['s1']);
  });

  test('markSessionGone is explicit evidence a stale list cannot clear', () async {
    final source = _FakeSource([_row('s1')]);
    final gone = <String>[];
    final tracker = _tracker(source, gone);
    await tracker.resync();

    // A list read starts, then this app confirms the deletion on the Host
    // while that read is still out.
    source.listGate = Completer<void>();
    final pending = tracker.resync();
    tracker.markSessionGone('s1');
    expect(tracker.isExplicitlyGone('s1'), isTrue);
    expect(tracker.knowsSession('s1'), isFalse);
    expect(gone, isEmpty, reason: 'the caller already withdrew its notifications');

    // The pre-deletion snapshot lands still carrying the row: the
    // live-event revision guard keeps the deletion mark.
    source.listGate!.complete();
    source.listGate = null;
    await pending;
    expect(tracker.isExplicitlyGone('s1'), isTrue);
  });

  test('duplicate ids keep exactly one row: non-blank, then newest', () {
    final blankNewer = _row('s1', updatedAtMs: 200, blank: true);
    final contentOlder = _row('s1', updatedAtMs: 100);
    final other = _row('s2', updatedAtMs: 50);
    final deduped = dedupSessionRows([blankNewer, other, contentOlder]);
    expect(deduped.map((s) => s.sessionId), ['s1', 's2']);
    expect(identical(deduped.first, contentOlder), isTrue, reason: 'a blank copy must not hide content');

    final older = _row('s1', updatedAtMs: 100);
    final newer = _row('s1', updatedAtMs: 200);
    expect(identical(dedupSessionRows([older, newer]).single, newer), isTrue);
    expect(identical(dedupSessionRows([newer, older]).single, newer), isTrue);

    // Rows without an id are not collapsed into one.
    expect(dedupSessionRows([_row(''), _row('')]), hasLength(2));
  });

  test('a duplicated id in the list is present once, never gone', () async {
    final source = _FakeSource([_row('s1', blank: true), _row('s1')]);
    final gone = <String>[];
    final present = <String>[];
    final tracker = _tracker(source, gone, present: present);

    await tracker.resync();
    expect(gone, isEmpty);
    expect(tracker.knowsSession('s1'), isTrue);
    expect(present.where((id) => id == 's1'), hasLength(1));
  });
}
