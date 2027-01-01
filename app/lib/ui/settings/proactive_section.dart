import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/hosts_state.dart';
import '../../state/main_session_state.dart';
import '../../state/notify_state.dart';
import '../../state/proactive_messages.dart';

class ProactiveSection extends ConsumerWidget {
  const ProactiveSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(proactiveProvider);
    final local = ref.watch(activeHostProvider).isLocal;
    final main = ref.watch(mainSessionProvider);
    final enabled = ref.watch(notifyPrefsProvider).enabled;
    final controller = ref.read(proactiveProvider.notifier);
    final bound = status.session != null;
    final matches = local && main != null && status.session == main;
    final canStart = local && enabled && main != null;
    Widget select(String label, int v, List<int> values, ValueChanged<int> change, {bool hour = false}) => Row(
      children: [
        Expanded(child: Text(label)),
        DropdownButton<int>(
          value: v,
          items: [
            for (final i in values)
              DropdownMenuItem(value: i, child: Text(hour ? '${i.toString().padLeft(2, '0')}:00' : '$i 组')),
          ],
          onChanged: (n) {
            if (n != null) change(n);
          },
        ),
      ],
    );
    final hours = List.generate(24, (i) => i);
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('主对话 · 主动消息'),
              subtitle: Text(
                bound && !matches
                    ? '主对话已切换，当前暂停。关闭后可重新绑定。'
                    : !canStart
                    ? '请开启通知，并长按本机对话设为主对话。'
                    : '生成后写入本机主对话，点通知可继续聊。',
              ),
              value: bound,
              onChanged: status.ready && (bound || canStart)
                  ? (v) => unawaited(controller.configure(enabled: v))
                  : null,
            ),
            const Text('开启后，主对话最近最多 12 条文字、昵称和偏好会交给所选模型，可能产生费用。跳过本机隐藏的消息。关闭会停止后续检查，保留历史消息。'),
            if (bound && matches) ...[
              const Divider(),
              select('每天最多', status.limit, [1, 2, 3, 4, 5, 6], (n) => unawaited(controller.configure(limit: n))),
              select('免打扰开始', status.from, hours, (n) => unawaited(controller.configure(from: n)), hour: true),
              select('免打扰结束', status.until, hours, (n) => unawaited(controller.configure(until: n)), hour: true),
              Text('间隔至少两小时，未读时暂停。每天最多检查 ${status.limit * 2} 次。开始与结束相同表示不设免打扰。'),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: status.style,
                maxLength: 150,
                maxLines: 2,
                decoration: const InputDecoration(labelText: '称呼、语气与话题偏好', hintText: '例如，随意聊聊，别催进度'),
                onChanged: (v) => unawaited(controller.configure(style: v)),
              ),
              OutlinedButton(
                onPressed: enabled ? () => unawaited(controller.check(test: true)) : null,
                child: const Text('试发到主对话'),
              ),
              const Text('试发会调用模型并保存消息，忽略免打扰和频率限制。若旧版早中晚问候仍在运行，请先在「全部功能 → 自动化任务」暂停。'),
            ],
            if (status.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(status.note)),
          ],
        ),
      ),
    );
  }
}
