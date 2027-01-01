import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

void main() {
  late DshClient client;
  late HttpServer server;
  late (int, Object) Function(String, Map<String, Object?>) respond;
  late List<String> calls;

  setUp(() async {
    calls = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    client = DshClient(
      DshConnection(
        Uri.parse('http://127.0.0.1:${server.port}'),
        cookie: DshCookie(name: 'fixture', value: 'test', authority: '127.0.0.1:${server.port}'),
      ),
    );
    server.listen((req) async {
      final path = req.uri.path;
      expect(req.cookies.single.name, 'fixture');
      expect(req.uri.query, isEmpty);
      expect(path, startsWith('/dsh-go/v1/cockpit/'));
      final body = await utf8.decoder.bind(req).join();
      final args = body.isEmpty ? <String, Object?>{} : jsonDecode(body) as Map<String, Object?>;
      final operation = path.substring('/dsh-go/v1/cockpit/'.length);
      calls.add('${req.method} $operation');
      final (status, data) = respond(operation, args);
      req.response.statusCode = status;
      if (status == 307) req.response.headers.set('Location', '/dsh-go/v1/cockpit/elsewhere');
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(data));
      await req.response.close();
    });
  });
  tearDown(() async {
    await client.close();
    await server.close(force: true);
  });

  test('switch confirms the selected target and preserves revision conflicts', () async {
    respond = (path, args) {
      if (path == 'accounts/switch') {
        if (args['expectedRevision'] != 3) {
          return (
            409,
            {
              'error': {'code': 'revision-conflict'},
            },
          );
        }
        return (
          200,
          {
            'currentByTarget': {'codex': args['accountId']},
            'revision': 4,
          },
        );
      }
      return (200, {'currentByTarget': {}, 'revision': 3});
    };
    final snapshot = await client.snapshotCockpitAccounts([
      {'id': 'a'},
    ]);
    expect(snapshot.revision, 3);
    await expectLater(
      client.switchCockpitAccount(accountId: 'a', target: 'codex', expectedRevision: 0),
      throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'cockpit/revision-conflict')),
    );
    final current = await client.cockpitAccounts();
    await client.switchCockpitAccount(accountId: 'a', target: 'codex', expectedRevision: current.revision);
    expect(calls, ['POST accounts/snapshot', 'POST accounts/switch', 'GET accounts', 'POST accounts/switch']);
  });

  test('quota maps both independent windows and renewal reports the server expiry', () async {
    respond = (path, args) {
      if (path == 'accounts/a%2Fb/quota') {
        expect(args, {'accessToken': 'test', 'accountId': 'team'});
        return (
          200,
          {
            'account': {
              'id': 'a/b',
              'health': 'available',
              'quota': {
                'planType': 'pro',
                'rateLimit': {
                  'primaryWindow': {'remainingPercent': 22, 'resetAt': 100},
                  'secondaryWindow': {'remainingPercent': 55, 'resetAt': 200},
                },
              },
            },
          },
        );
      }
      expect(path, 'accounts/a%2Fb/token/refresh');
      expect(args.keys, ['refreshToken']);
      return (
        200,
        {
          'tokens': {'accessToken': 'new', 'refreshToken': 'rotated', 'expiresAt': 45000},
        },
      );
    };
    final a = await client.refreshCodexQuota(accountId: 'a/b', accessToken: 'test', chatgptAccountId: 'team');
    expect(a.quota?.primaryWindow, (remainingPercent: 22, resetAt: 100));
    expect(a.quota?.secondaryWindow, (remainingPercent: 55, resetAt: 200));
    final result = await client.refreshCodexTokens(accountId: 'a/b', refreshToken: 'old');
    expect(result.expiresAt?.millisecondsSinceEpoch, 45000);
    expect(result.refreshToken, 'rotated');
  });

  test('wake and pool use their own endpoints and preserve outcomes', () async {
    respond = (path, args) => switch (path) {
      'pools/p' => (
        200,
        {
          'pool': {...args, 'id': 'p'},
        },
      ),
      'gateway/route' => (200, {'accountId': 'a'}),
      'wakeup/state' => (200, {'revision': 1, 'enabled': true, 'tasks': args['tasks'] ?? []}),
      'wakeup/tasks/w/run' => (200, {'status': 'already-completed'}),
      'wakeup/tasks/w/cancel' => (200, {'id': 'w', 'status': 'cancelled'}),
      _ => (404, {}),
    };
    await client.saveCockpitPool(
      id: 'p',
      accountIds: ['a'],
      priorityAccountIds: [],
      routingStrategy: 'auto',
      quotaFloor: 0,
    );
    expect(await client.routeCockpitGateway('p'), 'a');
    final state = await client.cockpitWakeupState();
    final next = await client.saveCockpitWakeupState(
      CockpitWakeupState(
        enabled: true,
        revision: state.revision,
        tasks: [
          {'id': 'w'},
        ],
      ),
    );
    expect(next.tasks.single['id'], 'w');
    expect((await client.runCockpitWakeupTask('w', credential: {}))['status'], 'already-completed');
    await client.cancelCockpitWakeupTask('w');
  });

  test('refuses redirects, malformed token replies and unconfirmed switches', () async {
    respond = (path, args) => (307, {});
    await expectLater(
      client.refreshCodexTokens(accountId: 'a', refreshToken: 'test'),
      throwsA(isA<DshRemoteException>()),
    );
    expect(calls.length, 1);
    respond = (path, args) => (200, {'revision': 1, 'currentByTarget': {}});
    await expectLater(
      client.refreshCodexTokens(accountId: 'a', refreshToken: 'test'),
      throwsA(isA<DshProtocolException>()),
    );
    await expectLater(
      client.switchCockpitAccount(accountId: 'a', target: 'codex', expectedRevision: 1),
      throwsA(isA<DshProtocolException>()),
    );
  });
}
