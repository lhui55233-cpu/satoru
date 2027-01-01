import 'dart:convert';

import 'package:dsh_app/state/proactive_messages.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final bad in [
    {'limit': 0},
    {'from': 24},
    {'until': -1},
    {'limit': '3'},
    {'style': false},
    {'session': {}},
    {'pending': []},
  ]) {
    test('invalid saved preferences pause delivery $bad', () {
      final raw = <String, dynamic>{'session': 'abc', ...bad};
      final status = ProactiveStatus(raw, ready: true);
      expect(status.limit, inInclusiveRange(1, 6));
      expect(status.from, inInclusiveRange(0, 23));
      expect(status.until, inInclusiveRange(0, 23));
      expect(status.style, isA<String>());
      expect(status.session, isNull);
      expect(status.note, isNotEmpty);
      expect(raw['session'], bad['session'] ?? 'abc');
    });
  }
  test('old and normal data survive reload', () {
    final old = ProactiveStatus({'session': 'abc'});
    expect([old.from, old.until, old.limit], [23, 8, 3]);
    final raw = {'session': 'abc', 'limit': 6, 'from': 0, 'until': 23};
    expect(ProactiveStatus(jsonDecode(jsonEncode(raw)) as Map<String, dynamic>).values, raw);
  });
}
