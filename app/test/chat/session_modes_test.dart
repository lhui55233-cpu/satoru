import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_app/state/session_modes.dart';
import 'package:flutter_test/flutter_test.dart';

UnknownEvent ev(int seq, String type, Map<String, Object?> data) =>
    UnknownEvent(seq, DateTime.utc(2026), type, data);

void main() {
  test('pending plan entry reads on, so the switch can cancel it', () {
    final modes = foldSessionModes(
      const SessionProjections(10, {
        'plan': {'active': false, 'pending': true},
      }),
      const [],
    );
    expect(modes.plan, isTrue);
  });

  test('pending plan exit reads off', () {
    final modes = foldSessionModes(
      const SessionProjections(10, {
        'plan': {'active': true, 'pending': true},
      }),
      const [],
    );
    expect(modes.plan, isFalse);
  });

  test('mid-turn /plan queues wanted until plan/mode commits it', () {
    final events = [
      ev(11, 'command/run', {'commandId': 'c1', 'name': 'plan', 'args': ''}),
      ev(12, 'command/done', {'commandId': 'c1', 'kind': 'success'}),
    ];
    expect(foldSessionModes(const SessionProjections(10, {}), events).plan, isTrue);
    final cancelled = [
      ...events,
      ev(13, 'command/run', {'commandId': 'c2', 'name': 'plan', 'args': ' off'}),
      ev(14, 'command/done', {'commandId': 'c2', 'kind': 'success'}),
    ];
    expect(foldSessionModes(const SessionProjections(10, {}), cancelled).plan, isFalse);
  });

  test('failed /plan off keeps plan on', () {
    final events = [
      ev(11, 'command/run', {'commandId': 'c1', 'name': 'plan', 'args': ' off'}),
      ev(12, 'command/done', {'commandId': 'c1', 'kind': 'error'}),
    ];
    final modes = foldSessionModes(
      const SessionProjections(10, {
        'plan': {'active': true, 'pending': false},
      }),
      events,
    );
    expect(modes.plan, isTrue);
  });
}
