import 'dart:async';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/model_channels_state.dart';
import 'package:dsh_app/ui/remote/channels/channel_form_models.dart';
import 'package:dsh_app/ui/remote/model_channel_page.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _saved = ModelChannel(
  id: 'saved',
  name: 'Lab',
  hasKey: true,
  endpoints: {'anthropic': 'https://first.example', 'openai': 'https://second.example/v1'},
  models: ['kept'],
  authHeader: 'bearer',
  headers: {'X-Test': 'one'},
);

class _Host extends Fake implements ModelChannelActions {
  final requests = <Map<String, String>>[];
  Future<List<String>> Function() list = () async => ['new-model'];
  Future<ModelChannelTestResult> Function() probe = () async => const ModelChannelTestResult(ok: true, latencyMs: 42);
  ModelChannel? saved;

  @override
  Future<List<String>> models(
    Map<String, String> endpoints, {
    String? key,
    String? channelId,
    String? authHeader,
    Map<String, String>? headers,
  }) {
    requests.add({...endpoints, 'id': ?channelId, 'typed': '${key != null}', 'auth': ?authHeader, ...?headers});
    return list();
  }

  @override
  Future<ModelChannelTestResult> test({
    String? channelId,
    String? protocol,
    String? baseUrl,
    String? key,
    String? model,
    String? authHeader,
    Map<String, String>? headers,
  }) {
    requests.add({protocol!: baseUrl!, 'id': ?channelId, 'typed': '${key != null}', 'auth': ?authHeader, ...?headers});
    return probe();
  }

  @override
  Future<ModelChannel> save({
    String? id,
    required String name,
    required Map<String, String> endpoints,
    required List<String> models,
    String? key,
    String? piProvider,
    String note = '',
    Map<String, String> modelSlots = const {},
    String authHeader = 'auto',
    Map<String, String> headers = const {},
    Map<String, String> extraEnv = const {},
    String transport = 'gateway',
    List<String> fallbackIds = const [],
  }) async {
    expect(key, isNull);
    return saved = ModelChannel(id: id!, name: name, endpoints: endpoints, models: models);
  }
}

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

Future<_Host> _open(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final host = _Host();
  await tester.binding.setSurfaceSize(const Size(410, 2100));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [modelChannelActionsProvider.overrideWithValue(host)],
      child: MaterialApp(
        theme: buildLightTheme(),
        locale: AppLocale.zhCN,
        supportedLocales: AppLocale.supported,
        localizationsDelegates: L10n.localizationsDelegates,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const ModelChannelPage(
                    all: ModelChannels(channels: [_saved]),
                    existing: _saved,
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return host;
}

void main() {
  testWidgets('only the selected protocol is queried, saving keeps both addresses and the old default', (tester) async {
    final host = await _open(tester);
    expect(host.requests, isEmpty);
    await _tap(tester, 'channel-source-openai');
    expect(find.text('second.example'), findsOneWidget);
    await _tap(tester, 'channel-probe');
    expect(find.textContaining('42 ms'), findsOneWidget);
    await _tap(tester, 'channel-models-fetch');
    const expected = {
      'openai': 'https://second.example/v1',
      'id': 'saved',
      'typed': 'false',
      'auth': 'bearer',
      'X-Test': 'one',
    };
    expect(host.requests, [expected, expected]);
    await tester.tap(find.text('new-model'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(appL10n.modelChannelModelsUse(2)));
    await tester.pumpAndSettle();
    await _tap(tester, 'channel-save');
    expect(host.saved!.endpoints, _saved.endpoints);
    expect(host.saved!.models, ['kept', 'new-model']);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('edited address never inherits the saved key for tests or discovery', (tester) async {
    final host = await _open(tester);
    await tester.enterText(_key('channel-url-anthropic'), 'https://changed.example');
    await tester.pumpAndSettle();
    await _tap(tester, 'channel-probe');
    await _tap(tester, 'channel-models-fetch');
    expect(host.requests, isEmpty);
    expect(find.text(appL10n.engineProviderKeyFirst), findsOneWidget);
    final draft = tester.widget<ChannelModelsSection>(find.byType(ChannelModelsSection)).draft;
    await tester.enterText(_key('channel-key'), 'fixture');
    await tester.pumpAndSettle();
    await _tap(tester, 'channel-probe');
    expect(host.requests.single, {
      'anthropic': 'https://changed.example',
      'typed': 'true',
      'auth': 'bearer',
      'X-Test': 'one',
    });
    draft.endpoints.first.url.clear();
    await tester.pumpAndSettle();
    expect(find.textContaining('42 ms'), findsNothing);
    await _tap(tester, 'channel-probe');
    expect(host.requests, hasLength(1));
    expect(find.text(appL10n.channelNeedsAddressAndKey), findsOneWidget);
  });

  testWidgets('late lists and test results are ignored after switching away and back', (tester) async {
    final host = await _open(tester);
    final models = Completer<List<String>>();
    final probe = Completer<ModelChannelTestResult>();
    host.list = () => models.future;
    host.probe = () => probe.future;
    await tester.tap(_key('channel-models-fetch'));
    await tester.pump();
    await tester.tap(_key('channel-probe'));
    await tester.pump();
    expect(host.requests, hasLength(2));
    await _tap(tester, 'channel-source-openai');
    await _tap(tester, 'channel-source-anthropic');
    models.complete(['stale']);
    probe.complete(const ModelChannelTestResult(ok: true, latencyMs: 87));
    await tester.pumpAndSettle();
    expect(find.text('stale'), findsNothing);
    expect(find.textContaining('87 ms'), findsNothing);
    expect(find.text(appL10n.channelProbeIdle), findsOneWidget);
  });

  testWidgets('empty lists and failed requests leave manual entry available and omit raw responses', (tester) async {
    final host = await _open(tester);
    host.list = () async => [];
    await _tap(tester, 'channel-models-fetch');
    expect(find.textContaining(appL10n.engineProviderNoMatchingModels), findsOneWidget);
    host.probe = () async => const ModelChannelTestResult(ok: false, status: 403, error: 'private body');
    await _tap(tester, 'channel-probe');
    expect(find.textContaining('HTTP 403'), findsOneWidget);
    host.list = () async => throw const DshTransportException('private body');
    await _tap(tester, 'channel-models-fetch');
    expect(find.textContaining('private body'), findsNothing);
    await tester.enterText(_key('channel-model-typed'), 'manual');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(_key('channel-model-manual'), findsOneWidget);
  });
}
