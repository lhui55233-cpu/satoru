import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

import 'support/fake_dsh.dart';

void main() {
  test('create targets the session and sends the timing change once', () async {
    final host = await FakeDsh.start();
    addTearDown(host.close);
    host.handlers['schedule/create'] = (_) => {
      'ok': true,
      'value': {
        'id': 'task',
        'target': {'kind': 'session', 'sessionId': 's'},
      },
    };
    final client = await DshClient.connect(baseUri: host.baseUri, token: FakeDsh.token);
    addTearDown(client.close);
    final task = await client.createSchedule(
      title: 'title',
      prompt: 'body',
      timing: const EveryTiming(3600),
      targetSessionId: 's',
    );
    expect(task.sessionId, 's');
    final envelope = host.rpcCalls.single;
    expect(envelope['method'], 'schedule/create');
    expect(((envelope['payload'] as Map)['args'] as Map)['request'], {
      'title': 'title',
      'prompt': 'body',
      'timing': {'kind': 'every', 'every_seconds': 3600},
      'target': {'kind': 'session', 'sessionId': 's'},
    });
  });
}
