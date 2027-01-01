import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/goal_dock_state.dart';
import 'package:dsh_app/state/session_detail_state.dart';
import 'package:dsh_app/state/slim_mode_state.dart';
import 'package:dsh_app/state/timeline_state.dart';
import 'package:dsh_app/ui/chat/dock/chat_dock.dart';
import 'package:dsh_app/ui/chat/dock/timeline_bar.dart';
import 'package:dsh_app/ui/onboarding/slim_step.dart';
import 'package:dsh_app/ui/session/session_detail_page.dart' show ProgressTab;
import 'package:dsh_app/ui/settings/slim_mode_section.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:dsh_app/ui_config/ui_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _Panels extends SessionPanelsController {
  _Panels() : super('s');

  @override
  SessionPanels build() => const SessionPanels(
    timeline: TimelineView(trees: [], reports: [], error: 'waiting'),
  );
}

class _Chat extends ChatController {
  _Chat() : super('s');

  @override
  ChatState build() => const ChatState();
}

class _Goal extends GoalDockController {
  _Goal() : super('s');

  @override
  DockGoal? build() => null;
}

class _FailedWrite extends InMemorySharedPreferencesStore {
  _FailedWrite() : super.empty();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async => false;
}

Widget _app(Widget body) => ProviderScope(
  overrides: [
    chatProvider('s').overrideWith(_Chat.new),
    sessionPanelsProvider('s').overrideWith(_Panels.new),
    goalDockProvider('s').overrideWith(_Goal.new),
    uiHiddenProvider.overrideWith((ref, item) => false),
  ],
  child: MaterialApp(
    theme: buildLightTheme(),
    locale: AppLocale.zhCN,
    supportedLocales: AppLocale.supported,
    localizationsDelegates: L10n.localizationsDelegates,
    home: Scaffold(body: body),
  ),
);

void main() {
  testWidgets('progress preference survives restart and leaves session details and other preferences alone', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      SlimModeController.key: <String>['pets'],
    });
    await tester.pumpWidget(
      _app(
        const Column(
          children: [
            SlimModeSection(),
            ChatDock(sessionId: 's'),
            Expanded(child: ProgressTab(sessionId: 's')),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(TimelineDockSlot), findsOneWidget);
    const key = ValueKey('slim-progressDock');
    await tester.tap(find.byKey(key));
    await tester.pumpAndSettle();
    expect(find.byType(TimelineDockSlot), findsNothing);
    expect(find.byType(TodoDockSlot), findsNothing);
    expect(find.byType(GoalDockSlot), findsNothing);
    expect(find.byType(SessionTimelineRow), findsOneWidget);
    final restarted = ProviderContainer();
    addTearDown(restarted.dispose);
    await restarted.read(slimModeProvider.notifier).ready;
    expect(restarted.read(slimModeProvider).hidden, {SlimFeature.pets, SlimFeature.progressDock});
    await tester.tap(find.byKey(key));
    await tester.pumpAndSettle();
    expect(find.byType(TimelineDockSlot), findsOneWidget);
    expect(find.byType(TodoDockSlot), findsOneWidget);
    expect(find.byType(GoalDockSlot), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getStringList(SlimModeController.key), ['pets']);
  });

  testWidgets('first run can hide progress without hiding pets', (tester) async {
    SharedPreferences.setMockInitialValues({});
    var finished = false;
    await tester.pumpWidget(_app(SlimStepPage(onDone: () => finished = true)));
    await tester.pumpAndSettle();
    for (final key in ['slim-option-slim', 'slim-continue', 'slim-feature-progressDock']) {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text(appL10n.slimPickConfirm));
    await tester.pumpAndSettle();
    expect(finished, isTrue);
    expect((await SharedPreferences.getInstance()).getStringList(SlimModeController.key), ['progressDock']);
  });

  testWidgets('unwritable storage reports failure and keeps the in-memory choice', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final original = SharedPreferencesStorePlatform.instance;
    addTearDown(() => SharedPreferencesStorePlatform.instance = original);
    SharedPreferencesStorePlatform.instance = _FailedWrite();
    await tester.pumpWidget(
      _app(
        const Column(
          children: [
            SlimModeSection(),
            ChatDock(sessionId: 's'),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('slim-progressDock')));
    await tester.pumpAndSettle();
    expect(find.text(appL10n.commonSaveFailed), findsOneWidget);
    expect(find.byType(TimelineDockSlot), findsNothing);
  });
}
