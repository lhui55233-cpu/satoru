// 设置 › 权限 › AI 操作授权:dsh_control 的免问授权在这里看和撤销。
// 危险操作(删会话、关引擎)从来不进这张表,每次都要确认。

import 'package:dsh_client/dsh_client.dart' show AgentBackendsApi;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart' show agentBackendsConnectionProvider;
import '../../state/dsh_control_state.dart';
import '../shell/page_frame.dart';
import 'settings_widgets.dart';

final _activityProvider = FutureProvider.autoDispose((ref) async {
  final connection = ref.watch(agentBackendsConnectionProvider);
  if (connection == null) return null;
  final channel = connection.client.openAgentChannel();
  try {
    return await channel.activity();
  } finally {
    await channel.dispose();
  }
}, retry: (_, _) => null);

const _actions = {
  'delete_session': '删除对话',
  'stop_engine': '关闭引擎',
  'restart_engine': '重启引擎',
  'fill_api_key': '补填密钥',
  'credential': '凭据操作',
  'install_plugin': '安装插件',
  'create_session': '开旁聊',
  'browser_click': '浏览器点击',
  'browser_fill': '浏览器填写',
  'browser_read': '浏览器读取',
  'browser_open': '浏览器打开网页',
  'browser': '浏览器操作',
  'tool': '工具调用',
  'control': '应用操作',
};

const _states = {
  'received': '已收到',
  'queued': '排队中',
  'running': '执行中',
  'completed': '已完成',
  'failed': '失败',
  'cancelled': '已取消',
  'interrupted': '已中断',
  'refused': '未接收',
  'unknown': '交付情况未知',
  'pending': '待审批',
  'allow-once': '本次允许',
  'allow-always': '始终允许',
  'reject': '拒绝',
  'rejected': '拒绝',
};

class DshControlGrantsPage extends ConsumerWidget {
  const DshControlGrantsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final activity = ref.watch(_activityProvider);
    final grants = ref.watch(dshControlGrantsProvider).values.where((g) => g.active).toList()
      ..sort((a, b) => a.expiresAt.compareTo(b.expiresAt));
    String time(DateTime t) =>
        '${t.month}/${t.day} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    Widget receipt(Map<String, Object?> row) {
      final action = row['type'] == 'task' ? 'ACP 任务' : _actions[row['action']] ?? row['action'] ?? '操作';
      final state = _states[row['state']] ?? '未知';
      final timestamp = DateTime.fromMillisecondsSinceEpoch(row['updatedAt'] as int);
      final session = row['session'] as String;
      final source = (row['source'] as String).toUpperCase();
      return SettingsTile(
        title: '$action · $state',
        subtitle: "${time(timestamp)} · $source · ${session.substring(0, 8)}${row['automatic'] == true ? ' · 自动' : ''}",
      );
    }

    return AppPage.list(
      title: l10n.settingsDshControlGrants,
      children: [
        SettingsSection(
          children: grants.isEmpty
              ? [SettingsTile(title: l10n.settingsDshControlGrantsEmpty)]
              : [
                  for (final grant in grants)
                    SettingsTile(
                      title: grant.label,
                      subtitle: l10n.settingsDshControlExpires(time(grant.expiresAt)),
                      trailing: TextButton(
                        onPressed: () => ref.read(dshControlGrantsProvider.notifier).revoke(grant.action),
                        child: Text(l10n.settingsDshControlRevoke),
                      ),
                    ),
                  SettingsTile(
                    title: l10n.settingsDshControlRevokeAll,
                    danger: true,
                    onTap: () => ref.read(dshControlGrantsProvider.notifier).revokeAll(),
                  ),
                ],
        ),
        SettingsSection(
          title: '当前主机的任务与审批记录',
          children: [
            SettingsTile(
              title: activity.isLoading ? '正在读取记录…' : '刷新记录',
              subtitle: activity.hasError
                  ? '读取失败，请检查主机连接和版本'
                  : activity.isLoading
                  ? null
                  : activity.value == null
                  ? '未连接主机'
                  : '最近 ${activity.value!.length} 条记录',
              onTap: () => ref.invalidate(_activityProvider),
            ),
            for (final row in activity.value ?? const []) receipt(row),
          ],
        ),
      ],
    );
  }
}
