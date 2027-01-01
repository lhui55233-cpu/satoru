import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

void main() {
  late HttpServer server;
  late DshClient client;
  late List<(String, Map<String, dynamic>)> seen;
  late int status;
  late Map<String, Object?> reply;

  setUp(() async {
    seen = [];
    status = 200;
    reply = {};
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final text = await utf8.decoder.bind(req).join();
      seen.add((req.uri.path, text.isEmpty ? <String, dynamic>{} : jsonDecode(text) as Map<String, dynamic>));
      req.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(reply));
      await req.response.close();
    });
    final base = Uri.parse('http://127.0.0.1:${server.port}');
    client = DshClient(
      DshConnection(
        base,
        cookie: DshCookie(name: 'fixture', value: 'test', authority: base.authority),
      ),
    );
  });
  tearDown(() async {
    await client.close();
    await server.close(force: true);
  });

  test('snapshot revision, both quota windows and typed refusal', () async {
    reply = {
      'revision': 7,
      'accounts': [
        {'id': 'x'},
      ],
    };
    final accounts = await client.snapshotCockpitAccounts([
      {'id': 'x'},
    ]);
    expect(accounts.revision, 7);
    expect(accounts.accounts.single.id, 'x');
    reply = {
      'account': {
        'id': 'x',
        'quota': {
          'rateLimit': {
            'primaryWindow': {'remainingPercent': 41},
            'secondaryWindow': {'resetAt': 42},
          },
        },
      },
    };
    final quota = await client.refreshCodexQuota(accountId: 'x', accessToken: 'fixture', chatgptAccountId: 'account');
    expect(quota.quota!.primaryWindow!.remainingPercent, 41);
    expect(quota.quota!.secondaryWindow!.resetAt, 42);
    expect(seen.last.$2['accountId'], 'account');
    status = 409;
    reply = {
      'error': {'code': 'revision-conflict', 'message': 'should not echo'},
    };
    await expectLater(
      client.switchCockpitAccount(accountId: 'x', target: 'codex', expectedRevision: 7),
      throwsA(
        isA<DshRemoteException>()
            .having((e) => e.code, 'code', 'cockpit/revision-conflict')
            .having((e) => e.message, 'message', isNot(contains('should not echo'))),
      ),
    );
    expect(seen.last.$2['expectedRevision'], 7);
    expect(seen.length, 3);
  });
  test('wakeup uses request-only credentials, deletion and undo check acknowledgements', () async {
    reply = {'revision': 1, 'enabled': true, 'tasks': []};
    final state = await client.cockpitWakeupState();
    await client.saveCockpitWakeupState(state);
    expect(seen.last.$2.keys, unorderedEquals(['revision', 'enabled', 'tasks']));
    reply = {'status': 'succeeded'};
    await client.runCockpitWakeupTask('t', credential: {'accessToken': 'fixture'});
    expect(seen.last.$1, '/dsh-go/v1/cockpit/wakeup/tasks/t/run');
    expect(seen.last.$2, {'accessToken': 'fixture'});
    reply = {'ok': true};
    await client.registerDeletedMessage('session', 'body');
    await client.registerDeletedMessage('session', 'body', remove: true);
    expect(seen.last.$1, '/dsh-go/v1/deleted-messages');
    expect(seen.last.$2, {'sessionId': 'session', 'text': 'body', 'remove': true});
    reply = {};
    await expectLater(client.registerDeletedMessage('session', 'body'), throwsA(isA<DshProtocolException>()));
  });
}
