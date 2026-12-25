import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/sticky_todos.dart';
import '../common/list_page_row.dart';
import '../theme/app_icons.dart';
import 'sticky_todos_page.dart';

/// 个人页功能区「便利贴待办」入口:与清内存同卡,副标题报今日还剩几项。
class StickyTodosEntry extends ConsumerWidget {
  const StickyTodosEntry({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final todos = ref.watch(stickyTodosProvider).value;
    final remaining = todos == null ? 0 : stickyTodosRemainingToday(todos, stickyTodoToday());
    return ListPageRow(
      key: const ValueKey('account-sticky-todos-entry'),
      icon: AppIcons.todo,
      title: l10n.stickyTodoTitle,
      subtitle: remaining > 0 ? l10n.stickyTodoEntryRemaining(remaining) : l10n.stickyTodoEntrySubtitle,
      chevron: true,
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const StickyTodosPage())),
    );
  }
}
