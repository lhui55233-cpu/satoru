import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

void main() {
  test('quota uses account id, returns both reset windows and handles denied refresh', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client = DshClient(DshConnection(Uri.parse('http://127.0.0.1:${server.port}')));
    addTearDown(() async {
      await client.close();
      await server.close(force: true);
    });
    server.listen((request) async {
      expect(request.method, 'POST');
      expect(request.uri.path, '/dsh-go/v1/cockpit/accounts/a/quota');
      final body = jsonDecode(await utf8.decoder.bind(request).join());
      expect(body['accountId'], 'acct');
      final denied = body['accessToken'] == 'expired';
      request.response
        ..statusCode = denied ? 401 : 200
        ..headers.contentType = ContentType.json
        ..write(
          jsonEncode(
            denied
                ? {
                    'error': {'code': 'unauthorized', 'message': 'denied'},
                  }
                : {
                    'account': {
                      'id': 'a',
                      'health': 'available',
                      'quota': {
                        'planType': 'test',
                        'rateLimit': {
                          'primaryWindow': {'remainingPercent': 61, 'resetAt': 100},
                          'secondaryWindow': {'remainingPercent': 25, 'resetAt': 200},
                        },
                      },
                    },
                  },
          ),
        );
      await request.response.close();
    });
    Future<CockpitAccount> refresh(String token) =>
        client.refreshCodexQuota(accountId: 'a', accessToken: token, chatgptAccountId: 'acct');
    final quota = (await refresh('fixture')).quota!;
    expect(quota.primaryWindow, (remainingPercent: 61, resetAt: 100));
    expect(quota.secondaryWindow, (remainingPercent: 25, resetAt: 200));
    await expectLater(refresh('expired'), throwsA(isA<DshRemoteException>()));
  });

  test('remote hosts are rejected before sending account credentials', () async {
    final client = DshClient(DshConnection(Uri.parse('https://example.invalid')));
    addTearDown(client.close);
    await expectLater(
      client.refreshCodexTokens(accountId: 'a', refreshToken: 'fixture'),
      throwsA(isA<DshProtocolException>()),
    );
  });
}
