// 派活: hand a subtask to another agent from inside this conversation.
//
// The engine has no client RPC to spawn a subagent directly — spawning is
// the current agent's own tool. So dispatch sends the current agent an
// explicit instruction to delegate (with the model the user picked named
// in it), and the existing subagent lineage （子代理 tab) shows progress;
// the result comes back into this conversation when the agent reports it.
// Nothing here pretends to be a direct spawn.

import 'package:dsh_client/dsh_client.dart' show ModelInfo;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/chat_state.dart';
import '../../state/models_state.dart';
import '../common/app_sheet.dart';
import '../theme/app_icons.dart';

/// The instruction sent to the current agent. Kept pure for tests.
String dispatchPrompt(String task, ModelInfo? model) {
  final modelLine = model == null
      ? '模型由你选合适的。'
      : '子代理请使用模型：${model.name}（${model.provider}/${model.id}），若该模型不可用就用最接近的并说明。';
  return '请把下面这个子任务派给一个子代理去做，不要自己直接做：\n\n$task\n\n$modelLine\n不要拉群聊、不要开房间或群组，就在这一条对话里派。派完告诉我已派给谁、用什么模型；子代理完成后把结果汇总回这条主对话，不要只说完成，也不要让我去别处看结果。';
}

Future<void> showDispatchSheet(BuildContext context, String sessionId) =>
    showAppSheet<void>(context, builder: (_) => _DispatchSheet(sessionId: sessionId));

class _DispatchSheet extends ConsumerStatefulWidget {
  const _DispatchSheet({required this.sessionId});

  final String sessionId;

  @override
  ConsumerState<_DispatchSheet> createState() => _DispatchSheetState();
}

class _DispatchSheetState extends ConsumerState<_DispatchSheet> {
  final _task = TextEditingController();
  ModelInfo? _model;
  bool _sending = false;

  @override
  void dispose() {
    _task.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final task = _task.text.trim();
    if (task.isEmpty || _sending) return;
    setState(() => _sending = true);
    final ok = await ref.read(chatProvider(widget.sessionId).notifier).send(dispatchPrompt(task, _model));
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() => _sending = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('没发出去，检查连接后再试')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final catalog = ref.watch(modelCatalogProvider).value;
    final models = [for (final g in catalog?.groups ?? const []) ...g.models];
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 8, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('派活给别的 Agent', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            '当前 Agent 会把子任务派给子代理，不拉群聊，进度在「子代理」里看，结果汇总回这条主对话。',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('dispatch-task'),
            controller: _task,
            minLines: 3,
            maxLines: 6,
            autofocus: true,
            decoration: const InputDecoration(hintText: '子任务写清楚：要做什么、做到什么算完', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<ModelInfo?>(
            key: const ValueKey('dispatch-model'),
            initialValue: _model,
            decoration: const InputDecoration(labelText: '子代理模型', border: OutlineInputBorder()),
            items: [
              const DropdownMenuItem<ModelInfo?>(value: null, child: Text('由当前 Agent 选')),
              for (final m in models) DropdownMenuItem<ModelInfo?>(value: m, child: Text(m.name)),
            ],
            onChanged: (m) => setState(() => _model = m),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const ValueKey('dispatch-send'),
            onPressed: _sending ? null : _send,
            icon: const Icon(AppIcons.subagents, size: 18),
            label: Text(_sending ? '派活中…' : '派活'),
          ),
        ],
      ),
    );
  }
}
