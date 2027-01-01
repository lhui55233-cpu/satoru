import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../state/chat_state.dart';
import '../../../state/goal_dock_state.dart';
import '../../../state/slim_mode_state.dart';
import '../../../ui_config/ui_config.dart' show UiHideItem, uiHiddenProvider;
import 'dock_pill.dart';
import 'goal_bar.dart';
import 'goal_sheet.dart';
import 'timeline_bar.dart';
import 'todo_bar.dart';

/// Keep the progress bars separate so hiding them never removes plugin
/// controls, the activity strip or approval prompts from the chat.
List<Widget> progressDockSlots(WidgetRef ref, String sessionId) {
  if (!ref.watch(slimModeProvider.select((s) => s.shows(SlimFeature.progressDock)))) return const [];
  return [
    TimelineDockSlot(sessionId: sessionId),
    TodoDockSlot(sessionId: sessionId),
    GoalDockSlot(sessionId: sessionId),
  ];
}

/// The same slots as the chat's DockStack, laid out without folding.
class ChatDock extends ConsumerWidget {
  const ChatDock({super.key, required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The bars blur the same backdrop and never overlap.
    return BackdropGroup(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: progressDockSlots(ref, sessionId),
      ),
    );
  }
}

/// The todo bar's slot: 0 high without a list.
class TodoDockSlot extends ConsumerWidget {
  const TodoDockSlot({super.key, required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hidden = ref.watch(uiHiddenProvider(UiHideItem.todoPill));
    final (items, running) = ref.watch(chatProvider(sessionId).select((s) => (s.todos, s.running)));
    final todos = hidden ? null : TodoDockSummary.of(items, running: running);
    return DockSlot(
      key: const ValueKey('todo'),
      child: todos == null ? null : TodoBar(key: ValueKey(sessionId), summary: todos),
    );
  }
}

/// The goal bar's slot: 0 high without a goal.
class GoalDockSlot extends ConsumerWidget {
  const GoalDockSlot({super.key, required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hidden = ref.watch(uiHiddenProvider(UiHideItem.goalBar));
    final goal = ref.watch(goalDockProvider(sessionId));
    return DockSlot(
      key: const ValueKey('goal'),
      child: hidden || goal == null ? null : GoalBar(goal: goal, onTap: () => runGoalActions(context, ref, sessionId)),
    );
  }
}
