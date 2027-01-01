import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/session_detail_state.dart';
import 'package:dsh_app/state/timeline_actions.dart';
import 'package:dsh_app/state/timeline_search.dart';
import 'package:dsh_app/state/timeline_state.dart';
import 'package:dsh_app/ui/chat/dock/timeline_bar.dart';
import 'package:dsh_app/ui/chat/dock/timeline_sheet.dart';
import 'package:dsh_app/ui/session/session_detail_page.dart' show ProgressTab;
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _report = TimelineReport(
  id: 'r',
  level: 0,
  start: 1000,
  end: 5000,
  progress: ['Release notes ready'],
  uncertainties: ['Migration'],
  userActions: ['Review APK'],
);

final _discussion = TimelineAnnotation(
  id: 'n',
  target: const TimelineTarget.report('r'),
  text: 'Which build?',
  createdAt: DateTime.fromMillisecondsSinceEpoch(2000),
  reply: TimelineReply(text: 'Release candidate', createdAt: DateTime.fromMillisecondsSinceEpoch(9000)),
);

class _Panels extends SessionPanelsController {
  _Panels(this.initial) : super('s');
  final TimelineView initial;

  @override
  SessionPanels build() => SessionPanels(timeline: initial);

  void publish(TimelineView? view) => state = SessionPanels(timeline: view);
}

class _Chat extends ChatController {
  _Chat() : super('s');

  @override
  ChatState build() => const ChatState();
}

Future<_Panels> _show(WidgetTester tester, TimelineView view, Widget child) async {
  SharedPreferences.setMockInitialValues({});
  final panels = _Panels(view);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionPanelsProvider('s').overrideWith(() => panels),
        chatProvider('s').overrideWith(_Chat.new),
        timelineEditableProvider.overrideWithValue(false),
      ],
      child: MaterialApp(
        theme: buildLightTheme(),
        locale: AppLocale.zhCN,
        supportedLocales: AppLocale.supported,
        localizationsDelegates: L10n.localizationsDelegates,
        home: Scaffold(body: child),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return panels;
}

void main() {
  test('search spans plans, revisions, nested reports and replies without quiet periods', () {
    final view = TimelineView.fromJson({
      'trees': [
        for (final id in ['one', 'two'])
          {
            'id': id,
            'title': id,
            'tasks': [
              {
                'id': 'same',
                'title': 'Renamed',
                'status': 'done',
                'done': [1, 1],
                'updatedAt': 6000,
                'history': [
                  {'at': 4000, 'title': 'Release process'},
                ],
              },
              {
                'id': 'old',
                'title': 'Release obsolete',
                'status': 'retired',
                'done': [0, 1],
              },
            ],
          },
      ],
    })!;
    final data = TimelineView(
      trees: view.trees,
      annotations: [_discussion],
      reports: [
        _report,
        const TimelineReport(id: 'parent', level: 1, start: 0, end: 8000, progress: ['Summary'], children: ['r']),
        const TimelineReport(id: 'silent', level: 1, start: 0, end: 8000, progress: ['Release'], quiet: true),
      ],
    );
    final hits = searchTimeline(data, ' ReLeAsE ');
    expect(hits.first, isA<DiscussionHit>());
    expect(hits.whereType<TaskHit>().map((e) => e.tree.id), unorderedEquals(['one', 'two']));
    expect(hits.last, isA<ReportHit>());
    expect(hits, hasLength(4));
    expect(searchTimeline(data, 'APK').single.match, 'Review APK');
    expect(searchTimeline(data, 'migration').single.match, 'Migration');
    expect(searchTimeline(data, '  '), isEmpty);
  });

  test('blank errors are ignored and a late literal match remains visible', () {
    expect(TimelineView.fromJson({'error': '  '})!.isEmpty, isTrue);
    final view = TimelineView(
      trees: const [],
      reports: [
        TimelineReport(id: 'r', level: 1, start: 0, end: 1, progress: ['${'🙂' * 20}[v2.3] done']),
      ],
    );
    expect(searchTimeline(view, '[V2.3]').single.match, '…[v2.3] done');
    expect(searchTimeline(view, 'v2x3'), isEmpty);
  });

  testWidgets('a search hit opens the right plan when task ids overlap', (tester) async {
    final view = TimelineView.fromJson({
      'trees': [
        for (final id in ['archive', 'current'])
          {
            'id': id,
            'title': id,
            'tasks': [
              {
                'id': '1',
                'title': 'Build',
                'description': 'details for $id',
                'status': 'pending',
                'done': [0, 1],
              },
            ],
          },
      ],
    })!;
    await _show(tester, view, const TimelineSheet(sessionId: 's'));
    await tester.tap(find.byIcon(AppIcons.search));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'archive');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Build · archive'));
    await tester.pumpAndSettle();
    expect(find.text('archive'), findsWidgets);
    expect(find.text('current'), findsNothing);
  });

  testWidgets('dock hides quiet projections, opens report errors and follows recovery without a tree', (tester) async {
    final panels = await _show(
      tester,
      const TimelineView(
        trees: [],
        reports: [TimelineReport(id: 'idle', level: 0, start: 1, end: 2, progress: [], quiet: true)],
      ),
      const TimelineDockSlot(sessionId: 's'),
    );
    expect(find.text(appL10n.chatTimelineChronicle), findsNothing);
    panels.publish(const TimelineView(trees: [], reports: [], error: 'report timeout'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(appL10n.chatTimelineChronicle));
    await tester.pumpAndSettle();
    expect(find.textContaining('report timeout'), findsOneWidget);
    expect(find.text(appL10n.chatTimelineChronicleEmpty), findsOneWidget);
    panels.publish(const TimelineView(trees: [], reports: [_report]));
    await tester.pumpAndSettle();
    expect(find.textContaining('report timeout'), findsNothing);
    expect(find.textContaining('Release notes ready'), findsWidgets);
  });

  testWidgets('progress opens a discussion-only session, searches a reply and follows removal', (tester) async {
    final panels = await _show(
      tester,
      TimelineView(trees: [], reports: [], annotations: [_discussion]),
      const ProgressTab(sessionId: 's'),
    );
    await tester.tap(find.byType(SessionTimelineRow));
    await tester.pumpAndSettle();
    expect(find.byType(TimelineSheet), findsOneWidget);
    await tester.tap(find.byIcon(AppIcons.search));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'absent');
    await tester.pumpAndSettle();
    expect(find.text(appL10n.workshopNoMatchTitle), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'candidate');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Release candidate'));
    await tester.pumpAndSettle();
    expect(find.text('Which build?'), findsOneWidget);
    panels.publish(null);
    await tester.pumpAndSettle();
    expect(find.text(appL10n.chatTimelineGone), findsOneWidget);
    await tester.tap(find.byIcon(AppIcons.back));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'candidate');
    expect(find.text('Release candidate'), findsNothing);
  });
}
