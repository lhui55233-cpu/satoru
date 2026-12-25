// 已删对话的旧通知不能再点进去:resync 发现会话没了要撤通知,
// 点开已删会话不选中、不进残影。

import 'dart:async';

import 'package:dsh_app/notify/chat_alerts.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

SessionSummary _row(String id) => SessionSummary(
  sessionId: id,
  updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
  running: false,
  blank: false,
  agentAvailable: false,
);

class _FakeSource implements AlertSource {
  _FakeSource(this.rows);

  List<SessionSummary> rows;
  bool failListing = false;
  final _events = StreamController<HostEvent>.broadcast();

  @override
  Stream<HostEvent> get events => _events.stream;

  @override
  List<HostEvent> get pendingRequests => const [];

  @override
  bool get connected => true;

  @override
  Future<List<SessionSummary>> listSessions() async {
    if (failListing) throw StateError('offline');
    return rows;
  }

  @override
  Future<TurnOutcome?> lastTurn(String sessionId) async => null;

  @override
  Future<ToolCallPart?> approvalCall(ApprovalRequest request) async => null;
}

void main() {
  test('resync reports a vanished session gone exactly once', () async {
    final source = _FakeSource([_row('s1'), _row('s2')]);
    final gone = <String>[];
    final tracker = HostAlertTracker(
      host: HostRef.local,
      source: source,
      onAlert: (_) {},
      onWithdraw: (_, _, _) {},
      onSessionGone: (_, id) => gone.add(id),
      announceDelay: Duration.zero,
    );
    addTearDown(tracker.dispose);

    await tracker.resync();
    expect(tracker.seeded, isTrue);
    expect(tracker.knowsSession('s1'), isTrue);
    expect(gone, isEmpty);

    // Deleted elsewhere / removal edge missed: the next landed list is truth.
    source.rows = [_row('s2')];
    await tracker.resync();
    expect(gone, ['s1']);
    expect(tracker.knowsSession('s1'), isFalse);
    expect(tracker.knowsSession('s2'), isTrue);

    await tracker.resync();
    expect(gone, ['s1'], reason: 'no repeat withdrawal for an already-gone chat');
  });

  test('a failed listing never declares sessions gone', () async {
    final source = _FakeSource([_row('s1')]);
    final gone = <String>[];
    final tracker = HostAlertTracker(
      host: HostRef.local,
      source: source,
      onAlert: (_) {},
      onWithdraw: (_, _, _) {},
      onSessionGone: (_, id) => gone.add(id),
      announceDelay: Duration.zero,
    );
    addTearDown(tracker.dispose);

    await tracker.resync();
    source.failListing = true;
    await tracker.resync();
    expect(gone, isEmpty);
    expect(tracker.knowsSession('s1'), isTrue);
  });
}
