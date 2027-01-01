// 角色房归档消失回归:绑定的房间被归档后 ensure 必须解归档找回;
// 换房必须等新房绑定落盘后才归档旧房,建房失败旧房不能先消失。
import 'dart:convert';

import 'package:dsh_app/state/character_session_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeCarrier extends DshCarrier {
  _FakeCarrier({Set<String>? archived}) : archived = {...?archived};

  final Set<String> archived;
  final List<String> calls = [];
  bool failCreate = false;

  @override
  String get kind => 'fake';

  @override
  DshTracer? get tracer => null;

  String _sessionId(Map<String, Object?> args) =>
      ((args['request'] as Map?)?['sessionId'] as String?) ?? (args['agentId'] as String?) ?? '';

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async {
    calls.add('$endpoint:${_sessionId(args)}');
    switch (endpoint) {
      case 'session/projections':
        return RpcOk({
          'asOfSeq': 1,
          'values': {'agentPreset': characterPresetId},
        });
      case 'session/create':
        if (failCreate) {
          return const RpcError(DshRemoteException('gateway/internal', 'create failed'));
        }
        return RpcOk({'sessionId': 'room-new', 'agentPreset': characterPresetId});
      case 'agentPresets/list':
        return RpcOk({
          'presets': [
            {'id': characterPresetId},
          ],
        });
      case 'agentPresets/select':
        return RpcOk(characterPresetId);
      case 'workspace/archiveSession':
        archived.add(_sessionId(args));
        return RpcOk({'archivedSessionIds': archived.toList()});
      case 'workspace/unarchiveSession':
        archived.remove(_sessionId(args));
        return RpcOk({'archivedSessionIds': archived.toList()});
      default:
        return RpcError(DshRemoteException('gateway/method-not-found', endpoint));
    }
  }

  @override
  Future<DshMuxLink> openLink(MuxOptions options) => throw const DshTransportException('no mux in fake');

  @override
  Future<void> close() async {}
}

class _FakeWorkspaces extends WorkspacesController {
  _FakeWorkspaces(this.archived);
  final Set<String> archived;

  @override
  WorkspacesState build() => WorkspacesState(status: WorkspacesStatus.ready, archivedSessionIds: archived.toList());
}

class _FakeSessions extends SessionsController {
  _FakeSessions(this.carrier);
  final _FakeCarrier carrier;

  @override
  Future<List<SessionSummary>> build() async => const [];

  @override
  Future<String> createForConnection(
    HostConnection conn, {
    required bool Function() isCurrent,
    bool autoApprove = true,
    String? agentPreset,
    PresetFallback? onPresetFallback,
  }) async => (await conn.client.createSession()).sessionId;
}

ProviderContainer _container(_FakeCarrier carrier, Map<String, Object?> binding) {
  SharedPreferences.setMockInitialValues({
    'companion_sessions': jsonEncode({'local:local': binding}),
  });
  final client = DshClient.withCarrier(carrier);
  final container = ProviderContainer(
    overrides: [
      activeConnectionProvider.overrideWithValue(AsyncData(HostConnection(client: client, isLocal: true))),
      workspacesProvider.overrideWith(() => _FakeWorkspaces(carrier.archived)),
      sessionsProvider.overrideWith(() => _FakeSessions(carrier)),
    ],
  );
  addTearDown(container.dispose);
  addTearDown(client.close);
  return container;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ensure unarchives the bound room instead of returning it hidden', () async {
    final carrier = _FakeCarrier(archived: {'room-old'});
    final container = _container(carrier, {'id': 'room-old', 'full': true});

    final binding = await container.read(characterSessionsProvider.notifier).ensure();

    expect(binding.sessionId, 'room-old');
    expect(carrier.calls, contains('workspace/unarchiveSession:room-old'));
    expect(carrier.archived, isNot(contains('room-old')));
  });

  test('ensure leaves an unarchived bound room alone', () async {
    final carrier = _FakeCarrier();
    final container = _container(carrier, {'id': 'room-old', 'full': true});

    final binding = await container.read(characterSessionsProvider.notifier).ensure();

    expect(binding.sessionId, 'room-old');
    expect(carrier.calls.where((c) => c.startsWith('workspace/')), isEmpty);
  });

  test('a failed room switch does not archive the still-bound room', () async {
    final carrier = _FakeCarrier()..failCreate = true;
    final container = _container(carrier, {
      'id': 'room-old',
      'full': true,
      'memoryArchiveId': 'archive-1',
      'memoryControlRevision': 1,
      'memoryHistoryAfterSeq': 0,
    });

    await expectLater(
      container
          .read(characterSessionsProvider.notifier)
          .ensure(memoryArchiveId: 'archive-2', memoryControlRevision: 2, memoryHistoryAfterSeq: 5),
      throwsA(isA<DshRemoteException>()),
    );

    expect(carrier.calls, isNot(contains('workspace/archiveSession:room-old')));
    expect(carrier.archived, isEmpty);
    expect(container.read(characterSessionsProvider).values.single.sessionId, 'room-old');
  });

  test('a room switch archives the old room only after the new one is bound', () async {
    final carrier = _FakeCarrier();
    final container = _container(carrier, {
      'id': 'room-old',
      'full': true,
      'memoryArchiveId': 'archive-1',
      'memoryControlRevision': 1,
      'memoryHistoryAfterSeq': 0,
    });

    final binding = await container
        .read(characterSessionsProvider.notifier)
        .ensure(memoryArchiveId: 'archive-2', memoryControlRevision: 2, memoryHistoryAfterSeq: 5);

    expect(binding.sessionId, 'room-new');
    expect(container.read(characterSessionsProvider).values.single.sessionId, 'room-new');
    expect(carrier.archived, {'room-old'});
    final createAt = carrier.calls.indexWhere((c) => c.startsWith('session/create'));
    final archiveAt = carrier.calls.indexOf('workspace/archiveSession:room-old');
    expect(createAt, isNonNegative);
    expect(archiveAt, greaterThan(createAt));
  });
}
