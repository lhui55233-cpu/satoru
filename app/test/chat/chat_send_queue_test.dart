import 'dart:async';

import 'package:dsh_app/state/chat_send_queue.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a slow first attachment cannot be overtaken by two plain prompts', () async {
    final queue = ChatSendQueue();
    final gate = Completer<void>();
    final delivered = <int>[];
    final sends = [
      for (var i = 1; i <= 3; i++)
        queue.run(() async {
          if (i == 1) await gate.future;
          delivered.add(i);
          return true;
        }),
    ];
    await Future<void>.delayed(Duration.zero);
    expect(delivered, isEmpty);
    gate.complete();
    expect(await Future.wait(sends), [true, true, true]);
    expect(delivered, [1, 2, 3]);
  });

  test('a failed preparation releases the next prompt; other sessions remain independent', () async {
    final queue = ChatSendQueue();
    final gate = Completer<void>();
    final first = queue.run(() async {
      await gate.future;
      throw StateError('failed');
    });
    final second = queue.run(() async => true);
    expect(await ChatSendQueue().run(() async => true), isTrue);
    gate.complete();
    await expectLater(first, throwsStateError);
    expect(await second, isTrue);
  });
}
