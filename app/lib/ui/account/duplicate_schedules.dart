import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/connection_state.dart';
import '../../state/features_state.dart';
import '../../state/self_check.dart';
import '../common/app_dialog.dart';
import '../common/brief_notice.dart';
import '../features/feature_format.dart';

class DuplicateScheduleGroups extends ConsumerStatefulWidget {
  const DuplicateScheduleGroups({super.key, required this.onRefresh});
  final Future<void> Function() onRefresh;

  @override
  ConsumerState<DuplicateScheduleGroups> createState() => _DuplicateScheduleGroupsState();
}

class _DuplicateScheduleGroupsState extends ConsumerState<DuplicateScheduleGroups> {
  bool _busy = false;

  Future<void> _keep(List<ScheduleTask> group, ScheduleTask keep) async {
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null || _busy) return;
    setState(() => _busy = true);
    try {
      final confirmed = await showAppDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text('保留 1 个，删除 ${group.length - 1} 个任务？'),
          content: SingleChildScrollView(
            child: Text(
              [
                '保留「${keep.title}」 · ${keep.id}',
                scheduleSummary(keep),
                keep.prompt,
                '以下任务及其运行历史将永久删除，无法撤销。',
                for (final task in group)
                  if (task.id != keep.id) '「${task.title}」 · ${task.id}',
              ].join('\n\n'),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('确认删除')),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      void checkHost() {
        if (!mounted || !identical(ref.read(activeConnectionProvider).value?.client, client)) {
          throw StateError('连接已变化');
        }
      }

      try {
        final count = await keepSchedule(
          reviewed: group,
          keepId: keep.id,
          catalog: () {
            checkHost();
            return client.scheduleCatalog();
          },
          delete: (task) {
            checkHost();
            return client.deleteSchedule(task);
          },
        );
        if (mounted) showBriefNotice(context, '已保留选中任务，删除 $count 个重复任务');
      } catch (_) {
        if (mounted) showBriefNotice(context, '清理未全部完成，已停止删除。请核对最新列表。');
      }
      if (mounted) {
        ref.invalidate(schedulesProvider);
        await widget.onRefresh();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tasks = ref.watch(schedulesProvider).asData?.value;
    if (tasks == null) return const SizedBox.shrink();
    return Column(
      children: [
        for (final group in duplicateSchedules(tasks))
          Card(
            child: Column(
              children: [
                ListTile(
                  title: Text(scheduleSummary(group.first)),
                  subtitle: Text(
                    '${group.first.timeZone ?? ''} · ${group.first.sessionId ?? group.first.target?['kind']}\n${group.first.prompt}',
                  ),
                ),
                for (final task in group)
                  ListTile(
                    title: Text(task.title),
                    subtitle: Text(
                      '${task.id}\n${task.lastDeliveredAt == null ? '尚未送达' : '上次送达 ${formatWhen(task.lastDeliveredAt!)}'}',
                    ),
                    trailing: TextButton(onPressed: _busy ? null : () => _keep(group, task), child: const Text('保留这条')),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
