import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/engine/engine_screen.dart';
import 'package:dsh_app/ui/remote/cloud_computer_page.dart';
import 'package:dsh_app/ui/remote/ssh_host_form.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeHosts extends HostsController {
  @override
  HostsState build() => const HostsState(loaded: true);

  @override
  Future<void> get ready async {}
}

class _FakeRuntime extends LocalRuntimeController {
  @override
  LocalRuntimeState build() =>
      const LocalRuntimeState(status: RuntimeStatus(phase: RuntimePhase.running), loaded: true);
}

void main() {
  Future<void> openComputer(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [hostsProvider.overrideWith(_FakeHosts.new), localRuntimeProvider.overrideWith(_FakeRuntime.new)],
        child: MaterialApp(
          theme: buildLightTheme(),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: const Scaffold(body: SingleChildScrollView(child: CloudComputerPage(embedded: true))),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('云电脑入口在未配置主机时能打开 SSH 主机表单', (tester) async {
    await openComputer(tester);
    for (final key in ['cloud-local-host', 'cloud-add-host', 'cloud-host-manage']) {
      expect(find.byKey(ValueKey(key)), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('computer-screen-card')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(find.byType(SshHostFormPage), findsOneWidget);
  });

  testWidgets('本机引擎行点进引擎子页面，重启按钮保留', (tester) async {
    await openComputer(tester);
    final row = find.byKey(const ValueKey('computer-local-engine'));
    await tester.scrollUntilVisible(row, 200);
    await tester.pump();
    expect(find.byKey(const ValueKey('computer-engine-restart')), findsOneWidget);

    // Tap the row body (not the restart button on its right).
    final topLeft = tester.getTopLeft(row);
    await tester.tapAt(topLeft + const Offset(60, 24));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(EngineScreen), findsOneWidget);
  });
}
