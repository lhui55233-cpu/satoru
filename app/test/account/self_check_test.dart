// 自检中心纯逻辑:重复任务分组与删留、记忆包合并/覆盖、token 格式。
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart' show ScheduleTask;
import 'package:dsh_app/state/memory_goals.dart';
import 'package:dsh_app/state/self_check.dart';
import 'package:flutter_test/flutter_test.dart';

ScheduleTask task(String id, String time, String prompt, {bool active = true}) => ScheduleTask(
  id: id,
  sessionId: 's1',
  kind: 'daily',
  title: prompt,
  prompt: prompt,
  active: active,
  record: const {},
  time: time,
);

ScheduleTask weekly(String id, {String session = 's1', String zone = 'Asia/Shanghai', List<int> days = const [1]}) =>
    ScheduleTask(
      id: id,
      sessionId: session,
      kind: 'weekly',
      title: '提醒',
      prompt: '提醒',
      active: true,
      record: const {},
      time: '09:00',
      timeZone: zone,
      weekdays: days,
    );

void main() {
  test(
    'cross-session tasks are separate',
    () => expect(duplicateSchedules([weekly('a'), weekly('b', session: 's2')]), isEmpty),
  );
  test(
    'different weekdays are separate',
    () => expect(
      duplicateSchedules([
        weekly('a'),
        weekly('b', days: [2]),
      ]),
      isEmpty,
    ),
  );
  test(
    'different time zones are separate',
    () => expect(duplicateSchedules([weekly('a'), weekly('b', zone: 'UTC')]), isEmpty),
  );

  test('按选择保留，逐条重查，停用任务不参与', () async {
    final tasks = [weekly('a'), weekly('b'), weekly('c'), task('d', '09:00', '提醒', active: false)];
    final deleted = <String>[];
    var reads = 0;
    final count = await keepSchedule(
      reviewed: duplicateSchedules(tasks).single,
      keepId: 'b',
      catalog: () async {
        reads++;
        return tasks;
      },
      delete: (task) async {
        deleted.add(task.id);
        return tasks.remove(task);
      },
    );
    expect(count, 2);
    expect(reads, 2);
    expect(deleted, ['a', 'c']);
    expect(tasks.map((t) => t.id), ['b', 'd']);
  });

  test('保留项被修改后立即停止，不能删除最后一个原任务', () async {
    final tasks = [weekly('a'), weekly('b'), weekly('c')];
    final deleted = <String>[];
    await expectLater(
      keepSchedule(
        reviewed: tasks,
        keepId: 'a',
        catalog: () async => deleted.isEmpty
            ? tasks
            : [
                weekly('a', days: [3]),
                weekly('c'),
              ],
        delete: (task) async {
          deleted.add(task.id);
          return true;
        },
      ),
      throwsStateError,
    );
    expect(deleted, ['b']);
  });

  test('删除返回 false 时停止，未知规则和单一 ID 不提供清理', () async {
    final tasks = [weekly('a'), weekly('b'), weekly('c')];
    final deleted = <String>[];
    await expectLater(
      keepSchedule(
        reviewed: tasks,
        keepId: 'a',
        catalog: () async => tasks,
        delete: (task) async {
          deleted.add(task.id);
          return false;
        },
      ),
      throwsStateError,
    );
    expect(deleted, ['b']);
    expect(duplicateSchedules([weekly('a'), weekly('a')]), isEmpty);
    expect(duplicateSchedules([weekly('a', days: []), weekly('b', days: [])]), isEmpty);
  });

  test('同时间同内容算重复,不同时间不算,停用的不算', () {
    final duplicates = duplicateSchedules([
      task('1', '21:30', '晚安提醒'),
      task('2', '21:30', '晚安提醒'),
      task('3', '09:00', '晚安提醒'),
      task('4', '21:30', '晚安提醒', active: false),
    ]);
    expect(duplicates, hasLength(1));
    expect(duplicates.single.map((t) => t.id), ['1', '2']);
  });

  test('记忆包导出再导入,合并去重,覆盖替换', () {
    const current = [MemoryEntry(id: 'a', text: '喜欢草莓', createdAt: 1)];
    const imported = [MemoryEntry(id: 'b', text: '喜欢草莓', createdAt: 2), MemoryEntry(id: 'c', text: '怕冷', createdAt: 3)];
    final parsed = parseMemoryBackup(jsonEncode(memoryBackupJson(imported, const [])));
    expect(parsed.memory, hasLength(2));
    expect(mergeMemory(current, parsed.memory, overwrite: false).map((e) => e.id), ['a', 'c']);
    expect(mergeMemory(current, parsed.memory, overwrite: true).map((e) => e.id), ['b', 'c']);
    expect(() => parseMemoryBackup('{"format":1}'), throwsFormatException);
  });

  test('token 只显示量不算金额', () {
    expect(formatTokens(999), '999');
    expect(formatTokens(1500), '1.5k');
    expect(formatTokens(2500000), '2.50M');
  });
}
