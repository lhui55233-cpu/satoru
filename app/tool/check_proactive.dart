import 'dart:math';

import '../lib/state/proactive_policy.dart';

void main() {
  final now = DateTime(2027, 1, 1, 14);
  void check(bool pass, String name) {
    if (!pass) throw StateError(name);
    print('PASS $name');
  }

  check(quietAt(0, 23, 8) && quietAt(23, 23, 8) && !quietAt(8, 23, 8), 'overnight quiet hours');
  check(!quietAt(8, 8, 8) && quietAt(13, 12, 14) && !quietAt(14, 12, 14), 'daytime boundaries');
  bool due({int checks = 0, int sent = 0, int age = 120, bool unread = false, int delay = 0}) => candidateDue(
    now,
    from: 23,
    until: 8,
    limit: 3,
    sent: sent,
    checks: checks,
    unread: unread,
    lastSent: now.subtract(Duration(minutes: age)).millisecondsSinceEpoch,
    due: now.add(Duration(minutes: delay)).millisecondsSinceEpoch,
  );
  check(due() && !due(age: 119) && !due(delay: 1), 'cooldown and due time');
  check(!due(checks: 6) && !due(sent: 3) && !due(unread: true), 'attempt, delivery and unread limits');
  final random = Random(1);
  check(
    List.generate(1000, (_) => nextCandidate(now, random).difference(now).inMinutes).every((n) => n >= 45 && n <= 105),
    '1000 candidate windows',
  );
}
