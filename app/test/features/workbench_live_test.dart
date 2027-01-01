import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/agent_live_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/notify_state.dart' show appForegroundProvider;
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:dsh_app/ui/workbench/workbench_page.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('workbench follows remote sessions and stops polling after disposal', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final client = DshClient(DshConnection(Uri.parse('http://127.0.0.1')));
    addTearDown(client.close);
    var reads = 0;
    final container = ProviderContainer(
      overrides: [
        agentBackendsConnectionProvider.overrideWith((ref) => HostConnection(client: client, isLocal: true)),
        agentLiveProvider.overrideWith((ref) async {
          reads++;
          return reads == 1
              ? [
                  const AgentLiveSession(
                    key: 'a/one',
                    backendId: 'a',
                    sessionId: 'one',
                    title: 'remote activity',
                    cwd: '/work',
                    status: 'requires-action',
                  ),
                ]
              : [];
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
          home: const WorkbenchPage(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('remote activity'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    await tester.pump();
    expect(reads, 2);
    expect(find.text('remote activity'), findsNothing);
    final foreground = container.read(appForegroundProvider.notifier);
    foreground.set(false);
    await tester.pump();
    await tester.pump(const Duration(seconds: 10));
    expect(reads, 2);
    foreground.set(true);
    await tester.pump();
    await tester.pump();
    expect(reads, 3);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pump(const Duration(seconds: 10));
    expect(reads, 3);
  });
}
