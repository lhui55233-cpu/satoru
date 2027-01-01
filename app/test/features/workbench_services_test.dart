import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/state/work_account_runtime.dart';
import 'package:dsh_app/state/work_accounts.dart';
import 'package:dsh_app/state/work_services.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late WorkAccountsNotifier notifier;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(workAccountsProvider.future);
    notifier = container.read(workAccountsProvider.notifier);
  });

  test('Gemini has a default route, other compatible providers use only configured endpoints', () async {
    final calls = <String>[];
    final runtime = WorkAccountRuntime(
      MockClient((req) async {
        calls.add(req.url.toString());
        return http.Response('{}', 200);
      }),
    );
    addTearDown(runtime.close);
    for (final platform in ['Gemini', 'Hark', 'Muse', 'Pickle']) {
      final a = WorkAccount(id: platform, provider: platform, label: platform, model: 'm', apiKey: 'fixture');
      if (platform != 'Gemini') {
        expect(effectiveBaseUrl(a), isEmpty);
        await expectLater(runtime.wakeup(a), throwsStateError);
      }
      final configured = WorkAccount(
        id: platform,
        provider: platform,
        label: platform,
        model: 'm',
        apiKey: 'fixture',
        baseUrl: platform == 'Gemini' ? '' : 'https://example.invalid/$platform',
      );
      await runtime.wakeup(configured);
    }
    expect(calls, [
      'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions',
      for (final provider in ['Hark', 'Muse', 'Pickle']) 'https://example.invalid/$provider/chat/completions',
    ]);
  });

  test('missing windows clear stale reset times and never duplicate a quota', () {
    final previous = WorkAccount(
      id: 'a',
      provider: 'Codex',
      label: 'A',
      weeklyRemainingPercent: 50,
      resetAt: DateTime(2026),
      primaryResetAt: DateTime(2026),
    );
    final a = applyCodexUsage(previous, {
      'rate_limit': {
        'primary_window': {'used_percent': 20},
      },
    });
    expect(a.primaryRemainingPercent, 80);
    expect(a.weeklyRemainingPercent, -1);
    expect(a.primaryResetAt, isNull);
    expect(a.resetAt, isNull);
    final b = applyCockpitQuota(previous, (
      id: previous.id,
      health: 'available',
      quota: (planType: null, primaryWindow: null, secondaryWindow: (remainingPercent: 12, resetAt: 120)),
    ));
    expect(b.primaryRemainingPercent, -1);
    expect(b.primaryResetAt, isNull);
    expect(b.resetAt?.millisecondsSinceEpoch, 120000);
    expect(() => applyCockpitQuota(previous, (id: previous.id, health: 'available', quota: null)), throwsStateError);
  });

  test('import normalizes names, keeps tokens out of preferences and cannot enable paid automation', () async {
    final imported = parseWorkAccountsImport(
      jsonEncode({
        'provider': 'codex',
        'label': 'one',
        'access_token': 'test-access',
        'refresh_token': 'test-refresh',
        'autoWakeup': true,
      }),
      DateTime(2027),
    );
    await notifier.importAccounts(imported);
    final saved = (await WorkAccountsRepository().load()).single;
    expect(saved.provider, 'Codex');
    expect(saved.apiKey, 'test-access');
    expect(saved.refreshToken, 'test-refresh');
    expect(saved.autoWakeup, false);
    final raw = (await SharedPreferences.getInstance()).getString(kWorkAccountsPrefsKey)!;
    expect(raw, isNot(contains('test-access')));
    expect(raw, isNot(contains('test-refresh')));
    expect(() => parseWorkAccountsImport('[{"id":"x"},{"id":"x"}]', DateTime(2027)), throwsFormatException);
  });

  test('reimport isolates quota requests and rejects late responses from the old login', () async {
    final pending = Completer<http.Response>();
    var calls = 0;
    final runtime = WorkAccountRuntime(
      MockClient((req) async {
        calls++;
        if (calls == 1) return pending.future;
        return http.Response('{}', 200);
      }),
    );
    addTearDown(runtime.close);
    const first = WorkAccount(id: 'a', provider: 'Gemini', label: 'first', apiKey: 'old');
    await notifier.add(first);
    final stale = refreshWorkAccount(notifier, runtime, null, first.id);
    await notifier.importAccounts([first.copyWith(apiKey: 'new')]);
    final fresh = refreshWorkAccount(notifier, runtime, null, first.id);
    await Future<void>.delayed(Duration.zero);
    expect(calls, 2);
    expect(await fresh, true);
    final rejected = expectLater(stale, throwsStateError);
    pending.complete(http.Response('{}', 200));
    await rejected;
    await expectLater(notifier.replace(first.copyWith(apiKey: 'late'), renewedFrom: first), throwsStateError);
    expect(notifier.find('a')!.apiKey, 'new');
    expect((await WorkAccountsRepository().load()).single.apiKey, 'new');
  });

  test('foreground schedule claims before sending and does not replay missed or cancelled runs', () async {
    var calls = 0;
    final runtime = WorkAccountRuntime(
      MockClient((request) async {
        calls++;
        expect(request.url.path, '/v1/chat/completions');
        return http.Response('{}', 200);
      }),
    );
    addTearDown(runtime.close);
    await notifier.add(const WorkAccount(id: 'a', provider: 'DeepSeek', label: 'one', apiKey: 'a', model: 'm'));
    await notifier.toggleAutomation('a', wakeup: true);
    final due = notifier.find('a')!.nextAutomationAt!;
    Future<void> tick(DateTime at) => runWorkAutomation(notifier, runtime, null, at);
    await tick(due.subtract(const Duration(seconds: 1)));
    expect(calls, 0);
    await Future.wait([tick(due), tick(due)]);
    expect(calls, 1);
    await tick(due.add(const Duration(days: 2)));
    expect(calls, 2);
    expect((await WorkAccountsRepository().load()).single.nextAutomationAt, due.add(const Duration(days: 2, hours: 1)));
    await notifier.toggleAutomation('a', wakeup: false);
    await tick(due.add(const Duration(days: 4)));
    expect(calls, 2);
  });

  test('gateway pins concurrent instance routes, switches live and fails closed on inactive accounts', () async {
    await HttpOverrides.runZoned(() async {
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final seen = <String>[];
      upstream.listen((req) async {
        seen.add(req.headers.value('authorization')!);
        await req.drain<void>();
        req.response.write('{}');
        await req.response.close();
      });
      final gateway = WorkGateway();
      final client = HttpClient();
      try {
        WorkAccount entry(String id, String instance) => WorkAccount(
          id: id,
          provider: 'Hark',
          label: id,
          apiKey: id,
          model: 'm',
          inApiPool: true,
          instanceLabel: instance,
          baseUrl: 'http://127.0.0.1:${upstream.port}/v1',
        );
        final a = entry('a', '项目 / 一');
        final b = entry('b', '项目 / 一');
        final c = entry('c', 'other');
        await notifier.importAccounts([a, b, c]);
        await notifier.activate('a');
        await notifier.activate('c');
        await gateway.start(() => notifier.accounts, 'gw', port: 0);
        Future<int> send(WorkAccount account, [String key = 'gw']) async {
          final req = await client.postUrl(
            Uri.parse('http://127.0.0.1:${gateway.port}${workInstancePath(account)}/chat/completions'),
          );
          req.headers.set('authorization', 'Bearer $key');
          req.write('{}');
          final response = await req.close();
          await response.drain<void>();
          return response.statusCode;
        }

        expect(await send(a), 200);
        await notifier.activate('b');
        expect(await send(a), 200);
        expect(await send(c), 200);
        gateway.updateKey('changed');
        expect(await send(c), 401);
        expect(await send(c, 'changed'), 200);
        await notifier.togglePool('b', false);
        expect(await send(a, 'changed'), 503);
        expect(seen, ['Bearer a', 'Bearer b', 'Bearer c', 'Bearer c']);
      } finally {
        await gateway.stop();
        client.close(force: true);
        await upstream.close(force: true);
      }
    }, createHttpClient: _Http().createHttpClient);
  });

  test('Codex rotates once on 401, saves before retry and never invents an expiry', () async {
    await HttpOverrides.runZoned(() async {
      final host = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final client = DshClient(
        DshConnection(
          Uri.parse('http://127.0.0.1:${host.port}'),
          cookie: DshCookie(name: 'fixture', value: 'test', authority: '127.0.0.1:${host.port}'),
        ),
      );
      final runtime = WorkAccountRuntime();
      var renewals = 0;
      var quotas = 0;
      var failRenewal = false;
      host.listen((req) async {
        final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map;
        final response = req.response;
        response.headers.contentType = ContentType.json;
        Object result;
        if (req.uri.path.endsWith('/snapshot')) {
          expect(body.toString(), isNot(contains('old-')));
          result = {'currentByTarget': {}, 'revision': 0};
        } else if (req.uri.path.endsWith('/token/refresh')) {
          renewals++;
          if (failRenewal) {
            response.statusCode = 401;
            result = {
              'error': {'code': 'token-auth-required'},
            };
          } else {
            result = {
              'tokens': {'accessToken': 'updated', 'refreshToken': 'rotated'},
            };
          }
        } else {
          quotas++;
          if (quotas == 1) {
            response.statusCode = 401;
            result = {
              'error': {'code': 'auth-required'},
            };
          } else {
            expect(body['accessToken'], 'updated');
            expect((await WorkAccountsRepository().load()).single.refreshToken, 'rotated');
            result = {
              'account': {
                'id': 'a',
                'health': 'available',
                'quota': {
                  'rateLimit': {
                    'primaryWindow': {'remainingPercent': 90},
                  },
                },
              },
            };
          }
        }
        response.write(jsonEncode(result));
        await response.close();
      });
      try {
        await notifier.add(
          WorkAccount(
            id: 'a',
            provider: 'Codex',
            label: 'example',
            apiKey: 'old-access',
            refreshToken: 'old-refresh',
            loginExpiresAt: DateTime(2026),
          ),
        );
        await refreshWorkAccount(notifier, runtime, client, 'a');
        expect(renewals, 1);
        expect(quotas, 2);
        expect(notifier.find('a')!.primaryRemainingPercent, 90);
        expect(notifier.find('a')!.loginExpiresAt, isNull);
        failRenewal = true;
        await expectLater(
          renewWorkLogin(client, notifier.find('a')!, notifier.accounts),
          throwsA(isA<DshRemoteException>()),
        );
        expect(notifier.find('a')!.apiKey, 'updated');
      } finally {
        runtime.close();
        await client.close();
        await host.close(force: true);
      }
    }, createHttpClient: _Http().createHttpClient);
  });
}

class _Http extends HttpOverrides {}
