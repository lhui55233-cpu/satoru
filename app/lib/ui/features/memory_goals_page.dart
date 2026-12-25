// 长期记忆 and 目标 pages: plain lists over MemoryGoalsStore.
// Memory: add / delete; new conversations carry the entries (chat_state).
// Goals: add / progress slider / done / delete.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../state/memory_goals.dart';
import '../theme/app_icons.dart';

Future<String?> _promptText(BuildContext context, {required String title, String initial = ''}) async {
  final controller = TextEditingController(text: initial);
  final saved = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(title),
      content: TextField(controller: controller, autofocus: true, maxLines: 3),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(context.l10n.commonCancel)),
        FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(context.l10n.commonSave)),
      ],
    ),
  );
  final text = controller.text.trim();
  return saved == true && text.isNotEmpty ? text : null;
}

class MemoryPage extends StatefulWidget {
  const MemoryPage({super.key});

  @override
  State<MemoryPage> createState() => _MemoryPageState();
}

class _MemoryPageState extends State<MemoryPage> {
  final _store = MemoryGoalsStore();
  List<MemoryEntry>? _entries;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final entries = await _store.loadMemory();
    if (mounted) setState(() => _entries = entries);
  }

  Future<void> _add() async {
    final text = await _promptText(context, title: context.l10n.memoryAdd);
    if (text == null) return;
    final entries = [
      ..._entries!,
      MemoryEntry(id: MemoryGoalsStore.newId(), text: text, createdAt: DateTime.now().millisecondsSinceEpoch),
    ];
    setState(() => _entries = entries);
    await _store.saveMemory(entries);
  }

  Future<void> _delete(MemoryEntry entry) async {
    final entries = [
      for (final e in _entries!)
        if (e.id != entry.id) e,
    ];
    setState(() => _entries = entries);
    await _store.saveMemory(entries);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final entries = _entries;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(AppIcons.back),
          tooltip: l10n.commonBack,
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(l10n.memoryTitle),
        actions: [
          IconButton(
            key: const ValueKey('memory-add'),
            icon: const Icon(AppIcons.add),
            tooltip: l10n.memoryAdd,
            onPressed: entries == null ? null : () => unawaited(_add()),
          ),
        ],
      ),
      body: entries == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                Text(l10n.memoryHint, style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 12),
                for (final entry in entries)
                  Card(
                    child: ListTile(
                      title: Text(entry.text),
                      trailing: IconButton(
                        icon: const Icon(AppIcons.delete, size: 20),
                        tooltip: l10n.commonDelete,
                        onPressed: () => unawaited(_delete(entry)),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

class GoalsPage extends StatefulWidget {
  const GoalsPage({super.key});

  @override
  State<GoalsPage> createState() => _GoalsPageState();
}

class _GoalsPageState extends State<GoalsPage> {
  final _store = MemoryGoalsStore();
  List<GoalEntry>? _goals;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final goals = await _store.loadGoals();
    if (mounted) setState(() => _goals = goals);
  }

  Future<void> _save(List<GoalEntry> goals) async {
    setState(() => _goals = goals);
    await _store.saveGoals(goals);
  }

  Future<void> _add() async {
    final title = await _promptText(context, title: context.l10n.goalAdd);
    if (title == null) return;
    await _save([
      ..._goals!,
      GoalEntry(id: MemoryGoalsStore.newId(), title: title, createdAt: DateTime.now().millisecondsSinceEpoch),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final goals = _goals;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(AppIcons.back),
          tooltip: l10n.commonBack,
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(l10n.goalsTitle),
        actions: [
          IconButton(
            key: const ValueKey('goal-add'),
            icon: const Icon(AppIcons.add),
            tooltip: l10n.goalAdd,
            onPressed: goals == null ? null : () => unawaited(_add()),
          ),
        ],
      ),
      body: goals == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                for (final goal in goals)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  goal.title,
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(decoration: goal.done ? TextDecoration.lineThrough : null),
                                ),
                              ),
                              Text(goal.done ? l10n.goalDone : '${goal.progress}%'),
                              IconButton(
                                icon: const Icon(AppIcons.delete, size: 20),
                                tooltip: l10n.commonDelete,
                                onPressed: () => unawaited(
                                  _save([
                                    for (final g in goals)
                                      if (g.id != goal.id) g,
                                  ]),
                                ),
                              ),
                            ],
                          ),
                          Row(
                            children: [
                              Checkbox(
                                value: goal.done,
                                onChanged: (v) => unawaited(
                                  _save([
                                    for (final g in goals)
                                      g.id == goal.id
                                          ? g.copyWith(done: v ?? false, progress: (v ?? false) ? 100 : g.progress)
                                          : g,
                                  ]),
                                ),
                              ),
                              Expanded(
                                child: Slider(
                                  value: goal.progress.toDouble(),
                                  max: 100,
                                  divisions: 20,
                                  label: '${l10n.goalProgress} ${goal.progress}%',
                                  onChanged: goal.done
                                      ? null
                                      : (v) => setState(() {
                                          _goals = [
                                            for (final g in goals)
                                              g.id == goal.id ? g.copyWith(progress: v.round()) : g,
                                          ];
                                        }),
                                  onChangeEnd: (_) => unawaited(_store.saveGoals(_goals!)),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
