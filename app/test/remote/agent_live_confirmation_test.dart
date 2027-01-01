import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/agent_backends_scan_state.dart';
import 'package:dsh_app/ui/remote/agent_live_card.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (status, all) in [
    ('running', false),
    ('requires-action', false),
    ('idle', false),
    ('requires-action', true),
  ]) {
    testWidgets('confirm end when $status (all=$all)', (tester) async {
      final session = AgentLiveSession(
        key: 'acp:fake/one',
        backendId: 'acp:fake',
        sessionId: 'one',
        cwd: '/work',
        status: status,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [agentBackendsConnectionProvider.overrideWith((ref) => null)],
          child: MaterialApp(
            locale: AppLocale.zhCN,
            supportedLocales: AppLocale.supported,
            localizationsDelegates: L10n.localizationsDelegates,
            theme: buildLightTheme(),
            home: Scaffold(
              body: AgentLiveCard(
                live: [
                  if (all)
                    const AgentLiveSession(
                      key: 'acp:fake/two',
                      backendId: 'acp:fake',
                      sessionId: 'two',
                      cwd: '/work',
                      status: 'idle',
                    ),
                  session,
                ],
                labelOf: (_) => 'Fake',
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text(all ? '全部结束' : '结束'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(AlertDialog), status == 'idle' ? findsNothing : findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
