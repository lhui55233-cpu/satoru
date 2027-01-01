import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/agents_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/exec_host_bridge_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/remote/cloud_computer_page.dart';
import 'package:dsh_app/ui/remote/host_key_dialog.dart';
import 'package:dsh_app/ui/remote/ssh_host_form.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _host = SshHostConfig(
  id: 'ssh-pc',
  name: 'PC',
  host: 'example.invalid',
  port: 22178,
  user: 'pc',
  hostKeyType: 'ssh-ed25519',
  hostKeyFingerprint: 'fixture',
);

class _Hosts extends HostsController {
  _Hosts(this.config);
  final SshHostConfig config;

  @override
  HostsState build() => HostsState(loaded: true, ssh: [config]);

  @override
  Future<void> get ready async {}
}

class _Chat extends CurrentSessionController {
  @override
  String? build() => 'chat';
}

class _Bridge extends ExecHostBridgeController {
  @override
  Map<String, ExecHostBridgeStatus> build() => const {};
}

class _Runtime extends LocalRuntimeController {
  @override
  LocalRuntimeState build() =>
      const LocalRuntimeState(status: RuntimeStatus(phase: RuntimePhase.running), loaded: true);
}

class _Phone extends DshCarrier {
  Map<String, Object?>? selection;
  bool refuseClear = false;
  final operations = <String>[];

  @override
  String get kind => 'fake';

  @override
  DshTracer? get tracer => null;

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async {
    if (endpoint != 'execHostOption/state') operations.add(endpoint);
    switch (endpoint) {
      case 'execHostOption/state':
        expect(args, {'sessionId': 'chat'});
        return RpcOk({
          'hosts': [
            {'handle': 'app-ssh-ssh-other', 'displayName': 'PC'},
            {'handle': 'app-ssh-ssh-pc', 'displayName': 'PC'},
          ],
          'selection': selection,
        });
      case 'execHostOption/listDirectories':
        expect(args, {'handle': 'app-ssh-ssh-pc'});
        return const RpcOk({
          'home': '/home/pc',
          'path': '/home/pc',
          'root': '/',
          'directories': [],
          'crumbs': [],
          'truncated': false,
        });
      case 'execHostOption/setSelection':
        expect(args, {'sessionId': 'chat', 'handle': 'app-ssh-ssh-pc', 'cwd': '/home/pc'});
        selection = {'host': args['handle'], 'cwd': args['cwd']};
        return RpcOk(selection);
      case 'execHostOption/clearSelection':
        expect(args, {'sessionId': 'chat'});
        if (refuseClear) return const RpcError(DshRemoteException('execHostOption/refused', 'locked'));
        selection = null;
        return const RpcOk(null);
      default:
        throw StateError(endpoint);
    }
  }

  @override
  Future<DshMuxLink> openLink(MuxOptions options) => throw StateError('unexpected mux');

  @override
  Future<void> close() async {}
}

void main() {
  const hostKey = ValueKey('cloud-ssh-ssh-pc');
  late _Phone phone;
  late ProviderContainer container;
  Future<void> open(WidgetTester tester, {bool pinned = true, String? backend}) async {
    SharedPreferences.setMockInitialValues({});
    final host = pinned ? _host : _host.copyWith(hostKeyFingerprint: () => null, hostKeyType: () => null);
    phone = _Phone();
    final client = DshClient.withCarrier(phone);
    addTearDown(client.close);
    container = ProviderContainer(
      overrides: [
        hostsProvider.overrideWith(() => _Hosts(host)),
        localRuntimeProvider.overrideWith(_Runtime.new),
        currentSessionProvider.overrideWith(_Chat.new),
        activeAgentBackendProvider.overrideWithValue(backend),
        subagentParentProvider('chat').overrideWithValue(null),
        activeConnectionProvider.overrideWithValue(AsyncData(HostConnection(client: client, isLocal: true))),
        execHostBridgeStatusProvider.overrideWith(_Bridge.new),
        sshTransportFactoryProvider.overrideWithValue((params, verify) async {
          expect(pinned, isFalse);
          expect(params.port, 22178);
          expect(await verify(const PresentedHostKey('ssh-ed25519', 'fixture')), isFalse);
          throw StateError('probe stops before login');
        }),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildLightTheme(),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: const Scaffold(body: SingleChildScrollView(child: CloudComputerPage(embedded: true))),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    // The sheet may keep its background animation ticking while open.
    // Pump through the route transition and directory/approval callbacks.
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('只按保存 ID 选同名主机，浏览不授权，确认和撤销只修改当前会话', (tester) async {
    await open(tester);
    await tap(tester, find.byKey(hostKey));
    expect(phone.operations, ['execHostOption/listDirectories']);
    await tap(tester, find.byKey(const ValueKey('exec-host-allow')));
    expect(phone.selection, {'host': _host.execHostHandle, 'cwd': '/home/pc'});
    expect(find.textContaining('/home/pc'), findsOneWidget);
    await tap(tester, find.byKey(const ValueKey('cloud-local-host')));
    expect(phone.selection, isNull);
    expect(phone.operations, [
      'execHostOption/listDirectories',
      'execHostOption/setSelection',
      'execHostOption/clearSelection',
    ]);
    expect(container.read(activeHostProvider), HostRef.local);
    expect(container.read(currentSessionProvider), 'chat');
  });

  testWidgets('引擎拒绝撤销时仍展示实际授权目录，不重试写操作', (tester) async {
    await open(tester);
    await tap(tester, find.byKey(hostKey));
    await tap(tester, find.byKey(const ValueKey('exec-host-allow')));
    phone.refuseClear = true;
    await tap(tester, find.byKey(const ValueKey('cloud-local-host')));
    expect(find.textContaining('/home/pc'), findsOneWidget);
    expect(phone.operations.where((name) => name.endsWith('/clearSelection')), hasLength(1));
  });

  testWidgets('选目录期间离开会话，旧授权按钮失效', (tester) async {
    await open(tester);
    await tap(tester, find.byKey(hostKey));
    container.read(currentSessionProvider.notifier).select(null);
    await tester.pump();
    expect(find.byKey(const ValueKey('exec-host-allow')), findsNothing);
    expect(phone.operations, ['execHostOption/listDirectories']);
  });

  testWidgets('拒绝首次指纹后不读目录、不授权、不切换远端', (tester) async {
    await open(tester, pinned: false);
    await tap(tester, find.byKey(hostKey));
    expect(find.byType(HostKeyDialog), findsOneWidget);
    await tap(tester, find.descendant(of: find.byType(HostKeyDialog), matching: find.byType(TextButton)));
    expect(phone.operations, isEmpty);
    expect(container.read(activeHostProvider), HostRef.local);
  });

  testWidgets('外部 Agent 不沿用手机会话，添加表单不提供启动 DSH 的连接测试', (tester) async {
    await open(tester, backend: 'external');
    await tap(tester, find.byKey(hostKey));
    expect(phone.operations, isEmpty);
    await tap(tester, find.byKey(const ValueKey('cloud-add-host')));
    expect(tester.widget<SshHostFormPage>(find.byType(SshHostFormPage)).forExecution, isTrue);
    expect(find.text(appL10n.remoteTestConnection), findsNothing);
    expect(find.text(appL10n.remoteDshMode), findsNothing);
  });
}
