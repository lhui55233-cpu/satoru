import 'dart:math';

String localDay(DateTime now) => '${now.year}-${now.month}-${now.day}';

bool quietAt(int hour, int from, int until) => from == until
    ? false
    : from < until
    ? hour >= from && hour < until
    : hour >= from || hour < until;

DateTime nextCandidate(DateTime now, Random random) => now.add(Duration(minutes: 45 + random.nextInt(61)));

bool candidateDue(
  DateTime now, {
  required int from,
  required int until,
  required int limit,
  required int sent,
  required int checks,
  required int lastSent,
  required int due,
  required bool unread,
}) =>
    !unread &&
    !quietAt(now.hour, from, until) &&
    sent < limit &&
    checks < limit * 2 &&
    now.millisecondsSinceEpoch >= due &&
    now.millisecondsSinceEpoch - lastSent >= 120 * 60000;
