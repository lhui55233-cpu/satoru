import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/features_state.dart';
import 'package:dsh_app/ui/account/duplicate_schedules.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Client extends Fake implements DshClient {
  @override
  final _ScheduleRpc rpc = _ScheduleRpc();
}

class _ScheduleRpc extends Fake implements DshRpc {
  final deletes = <Object?>[];
  final tasks = [
    for (final id in ['a', 'b'])
      {
        'id': id,
        'title': '任务$id',
        'target': {'kind': 'session', 'sessionId': 's'},
        'status': 'active',
        'kind': 'daily',
        'prompt': '提醒',
        'time': '09:00',
        'updatedAt': 'revision-$id',
      },
  ];

  @override
  Future<Object?> call(String endpoint, [Map<String, Object?> args = const {}, Duration? timeout]) async {
    if (endpoint == 'schedule/catalog') return tasks;
    if (endpoint != 'schedule/edit') throw StateError(endpoint);
    deletes.add(args['request']);
    tasks.removeWhere((task) => task['id'] == (args['request'] as Map)['id']);
    return {'deleted': true};
  }
}

void main() {
  testWidgets('取消不删，确认只删除未选的任务并携带版本，刷新后分组消失', (tester) async {
    final client = _Client();
    var refreshed = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeConnectionProvider.overrideWithValue(AsyncData(HostConnection(client: client, isLocal: true))),
          schedulesProvider.overrideWith((ref) => client.scheduleCatalog()),
        ],
        child: MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: DuplicateScheduleGroups(
              onRefresh: () async {
                refreshed++;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final action in ['取消', '确认删除']) {
      expect(find.text('保留这条'), findsNWidgets(2));
      await tester.tap(find.text('保留这条').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('保留「任务b」'), findsOneWidget);
      expect(find.textContaining('永久删除'), findsOneWidget);
      expect(client.rpc.deletes, isEmpty);
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }
    expect(client.rpc.deletes, [
      {'id': 'a', 'action': 'delete', 'expectedUpdatedAt': 'revision-a'},
    ]);
    expect(refreshed, 1);
    expect(find.text('保留这条'), findsNothing);
  });
}
