// 自检中心纯逻辑:重复任务只提示、记忆包合并/覆盖、token 格式。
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

void main() {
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
