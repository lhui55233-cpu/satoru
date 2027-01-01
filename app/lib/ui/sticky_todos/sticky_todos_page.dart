import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/sticky_todos.dart';
import '../common/app_dialog.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'sticky_todo_form_sheet.dart';
import 'sticky_todo_note_card.dart';
import 'sticky_todo_style.dart';

enum _StickyTodoTab { today, completed, organize }

class StickyTodosPage extends ConsumerStatefulWidget {
  const StickyTodosPage({super.key});

  @override
  ConsumerState<StickyTodosPage> createState() => _StickyTodosPageState();
}

class _StickyTodosPageState extends ConsumerState<StickyTodosPage> {
  final PageController _pageController = PageController();
  _StickyTodoTab _tab = _StickyTodoTab.today;
  int _pageIndex = 0;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final todosAsync = ref.watch(stickyTodosProvider);
    final today = stickyTodoToday();

    return AppPage(
      title: context.l10n.stickyTodoTitle,
      showLargeTitle: false,
      padBottom: false,
      actions: <Widget>[
        if (_tab != _StickyTodoTab.completed)
          GlassIconButton(
            key: const ValueKey<String>('sticky_todo_add_button'),
            icon: AppIcons.add,
            tooltip: context.l10n.commonAdd,
            onPressed: () => _addTodo(today),
          ),
      ],
      slivers: <Widget>[
        // hasScrollBody: the column sizes itself to the viewport; asking it
        // for intrinsic height would hit the note's LayoutBuilder.
        SliverFillRemaining(
          hasScrollBody: true,
          child: todosAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, stackTrace) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      context.l10n.stickyTodoLoadFailed,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: () => ref.invalidate(stickyTodosProvider),
                      child: Text(context.l10n.commonRetry),
                    ),
                  ],
                ),
              ),
            ),
            data: (allTodos) {
              final todayTodos = stickyTodosForDay(allTodos, today);
              final completedTodos = sortStickyTodos(allTodos.where((todo) => todo.done));
              final doneTodayCount = todayTodos.where((todo) => todo.done).length;

              final pageIndex = todayTodos.isEmpty ? 0 : _pageIndex.clamp(0, todayTodos.length - 1);
              if (pageIndex != _pageIndex) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  setState(() => _pageIndex = pageIndex);
                  if (_pageController.hasClients) {
                    _pageController.jumpToPage(pageIndex);
                  }
                });
              }

              return Column(
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                _formatHeaderDate(context, today),
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                context.l10n.stickyTodoTodayPlan,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.onSurface,
                                  fontSize: 28,
                                  fontWeight: FontWeight.w800,
                                  height: 1.15,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          context.l10n.stickyTodoTotalItems(todayTodos.length),
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: switch (_tab) {
                      _StickyTodoTab.today => _buildToday(
                        context,
                        todayTodos: todayTodos,
                        doneTodayCount: doneTodayCount,
                        today: today,
                        pageIndex: pageIndex,
                      ),
                      _StickyTodoTab.completed => _buildCompleted(context, completedTodos),
                      _StickyTodoTab.organize => _buildOrganize(context, allTodos: allTodos, today: today),
                    },
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                    child: SegmentedButton<_StickyTodoTab>(
                      segments: <ButtonSegment<_StickyTodoTab>>[
                        ButtonSegment<_StickyTodoTab>(
                          value: _StickyTodoTab.today,
                          icon: Icon(AppIcons.today),
                          label: Text(context.l10n.stickyTodoToday),
                        ),
                        ButtonSegment<_StickyTodoTab>(
                          value: _StickyTodoTab.completed,
                          icon: Icon(AppIcons.done),
                          label: Text(context.l10n.stickyTodoCompletedWithCount(completedTodos.length)),
                        ),
                        ButtonSegment<_StickyTodoTab>(
                          value: _StickyTodoTab.organize,
                          icon: Icon(AppIcons.todo),
                          label: Text(context.l10n.stickyTodoOrganize),
                        ),
                      ],
                      selected: <_StickyTodoTab>{_tab},
                      onSelectionChanged: (selection) {
                        setState(() {
                          _tab = selection.first;
                        });
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildToday(
    BuildContext context, {
    required List<StickyTodo> todayTodos,
    required int doneTodayCount,
    required DateTime today,
    required int pageIndex,
  }) {
    if (todayTodos.isEmpty) {
      return Column(
        children: <Widget>[
          Expanded(
            child: _EmptyState(
              icon: AppIcons.todo,
              text: context.l10n.stickyTodoEmptyToday,
              actionLabel: context.l10n.commonAdd,
              onAction: () => _addTodo(today),
            ),
          ),
          _ProgressSummary(done: 0, total: 0),
          const SizedBox(height: 8),
        ],
      );
    }

    final canGoPrevious = pageIndex > 0;
    final canGoNext = pageIndex < todayTodos.length - 1;

    return Column(
      children: <Widget>[
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final noteSize = (width * 0.78).clamp(260.0, 380.0);
              final availableHeight = constraints.maxHeight;
              final fittedSize = noteSize > availableHeight - 24
                  ? (availableHeight - 24).clamp(220.0, noteSize)
                  : noteSize;

              return PageView.builder(
                key: const ValueKey<String>('sticky_todo_page_view'),
                controller: _pageController,
                itemCount: todayTodos.length,
                onPageChanged: (index) {
                  setState(() {
                    _pageIndex = index;
                  });
                },
                itemBuilder: (context, index) {
                  final todo = todayTodos[index];
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: SizedBox(
                        width: fittedSize,
                        height: fittedSize,
                        child: StickyTodoNoteCard(
                          todo: todo,
                          index: index,
                          total: todayTodos.length,
                          onToggleDone: () {
                            ref.read(stickyTodosProvider.notifier).toggleDone(todo.id);
                          },
                          onTap: () => _editTodo(todo),
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              IconButton.filledTonal(
                key: const ValueKey<String>('sticky_todo_previous_button'),
                tooltip: MaterialLocalizations.of(context).previousPageTooltip,
                onPressed: canGoPrevious
                    ? () {
                        _pageController.previousPage(
                          duration: AppMotion.of(context, AppMotion.collapse),
                          curve: Curves.easeOut,
                        );
                      }
                    : null,
                icon: Icon(AppIcons.pagePrevious),
              ),
              const SizedBox(width: 18),
              Text(
                '${pageIndex + 1}/${todayTodos.length}',
                key: const ValueKey<String>('sticky_todo_page_indicator'),
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurface,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 18),
              IconButton.filledTonal(
                key: const ValueKey<String>('sticky_todo_next_button'),
                tooltip: MaterialLocalizations.of(context).nextPageTooltip,
                onPressed: canGoNext
                    ? () {
                        _pageController.nextPage(duration: AppMotion.of(context, AppMotion.collapse), curve: Curves.easeOut);
                      }
                    : null,
                icon: Icon(AppIcons.pageNext),
              ),
            ],
          ),
        ),
        _ProgressSummary(done: doneTodayCount, total: todayTodos.length),
      ],
    );
  }

  Widget _buildCompleted(BuildContext context, List<StickyTodo> completedTodos) {
    if (completedTodos.isEmpty) {
      return _EmptyState(icon: AppIcons.done, text: context.l10n.stickyTodoEmptyCompleted);
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      itemCount: completedTodos.length,
      separatorBuilder: (context, index) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final todo = completedTodos[index];
        return _TodoListTile(
          todo: todo,
          trailing: TextButton.icon(
            onPressed: () {
              ref.read(stickyTodosProvider.notifier).setDone(todo.id, false);
            },
            icon: Icon(AppIcons.skipBack, size: 18),
            label: Text(context.l10n.stickyTodoUndo),
          ),
          onTap: () => _editTodo(todo),
        );
      },
    );
  }

  Widget _buildOrganize(BuildContext context, {required List<StickyTodo> allTodos, required DateTime today}) {
    final sorted = sortStickyTodos(allTodos);

    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const ValueKey<String>('sticky_todo_organize_add_button'),
              onPressed: () => _addTodo(today),
              icon: Icon(AppIcons.add),
              label: Text(context.l10n.commonAdd),
            ),
          ),
        ),
        Expanded(
          child: sorted.isEmpty
              ? _EmptyState(icon: AppIcons.todo, text: context.l10n.stickyTodoEmptyAll)
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  itemCount: sorted.length,
                  separatorBuilder: (context, index) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final todo = sorted[index];
                    final isToday = isSameStickyTodoDay(todo.date, today);

                    return _TodoListTile(
                      todo: todo,
                      showDate: true,
                      trailing: PopupMenuButton<_OrganizeAction>(
                        icon: Icon(AppIcons.more),
                        onSelected: (action) async {
                          switch (action) {
                            case _OrganizeAction.edit:
                              await _editTodo(todo);
                            case _OrganizeAction.moveToToday:
                              await ref.read(stickyTodosProvider.notifier).moveToToday(todo.id);
                            case _OrganizeAction.toggleDone:
                              await ref.read(stickyTodosProvider.notifier).toggleDone(todo.id);
                            case _OrganizeAction.delete:
                              await _deleteTodo(todo);
                          }
                        },
                        itemBuilder: (context) {
                          return <PopupMenuEntry<_OrganizeAction>>[
                            PopupMenuItem<_OrganizeAction>(
                              value: _OrganizeAction.edit,
                              child: Text(context.l10n.commonEdit),
                            ),
                            if (!isToday)
                              PopupMenuItem<_OrganizeAction>(
                                value: _OrganizeAction.moveToToday,
                                child: Text(context.l10n.stickyTodoMoveToToday),
                              ),
                            PopupMenuItem<_OrganizeAction>(
                              value: _OrganizeAction.toggleDone,
                              child: Text(todo.done ? context.l10n.stickyTodoUndo : context.l10n.stickyTodoComplete),
                            ),
                            PopupMenuItem<_OrganizeAction>(
                              value: _OrganizeAction.delete,
                              child: Text(context.l10n.commonDelete),
                            ),
                          ];
                        },
                      ),
                      onTap: () => _editTodo(todo),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Future<void> _addTodo(DateTime today) async {
    final draft = await showStickyTodoFormSheet(context, initialDate: today);
    if (draft == null || !mounted) {
      return;
    }
    await ref.read(stickyTodosProvider.notifier).add(draft);
  }

  Future<void> _editTodo(StickyTodo todo) async {
    final draft = await showStickyTodoFormSheet(context, initialTodo: todo, initialDate: todo.date);
    if (draft == null || !mounted) {
      return;
    }
    await ref.read(stickyTodosProvider.notifier).updateTodo(todo.id, draft);
  }

  Future<void> _deleteTodo(StickyTodo todo) async {
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(context.l10n.stickyTodoDeleteTitle),
          content: Text(context.l10n.stickyTodoDeleteMessage(todo.title)),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(context.l10n.commonCancel)),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: DshColors.of(context).danger,
                foregroundColor: DshColors.of(context).onDanger,
              ),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(context.l10n.commonDelete),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) {
      return;
    }
    await ref.read(stickyTodosProvider.notifier).delete(todo.id);
  }

  String _formatHeaderDate(BuildContext context, DateTime date) =>
      MaterialLocalizations.of(context).formatFullDate(date);
}

enum _OrganizeAction { edit, moveToToday, toggleDone, delete }

class _ProgressSummary extends StatelessWidget {
  const _ProgressSummary({required this.done, required this.total});

  final int done;
  final int total;

  @override
  Widget build(BuildContext context) {
    final progress = total == 0 ? 0.0 : done / total;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          SizedBox(
            width: 54,
            height: 54,
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                CircularProgressIndicator(
                  key: const ValueKey<String>('sticky_todo_progress_ring'),
                  value: progress,
                  strokeWidth: 6,
                  backgroundColor: Theme.of(context).colorScheme.outlineVariant,
                  valueColor: AlwaysStoppedAnimation<Color>(Theme.of(context).colorScheme.primary),
                ),
                Text(
                  total == 0 ? '0%' : '${(progress * 100).round()}%',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurface,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Text(
            context.l10n.stickyTodoProgress(done, total),
            key: const ValueKey<String>('sticky_todo_progress_text'),
            style: TextStyle(color: Theme.of(context).colorScheme.onSurface, fontSize: 16, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _TodoListTile extends StatelessWidget {
  const _TodoListTile({required this.todo, required this.trailing, required this.onTap, this.showDate = false});

  final StickyTodo todo;
  final Widget trailing;
  final VoidCallback onTap;
  final bool showDate;

  @override
  Widget build(BuildContext context) {
    final subtitleParts = <String>[
      stickyTodoCategoryName(context.l10n, todo.category),
      if (showDate) _formatDate(context, todo.date),
      if (todo.timeMinutes != null) _formatTime(todo.timeMinutes!),
      if (todo.reservedMinutes != null) context.l10n.stickyTodoReservedText(todo.reservedMinutes!),
      if (todo.description.trim().isNotEmpty) todo.description.trim(),
    ];

    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          child: Row(
            children: <Widget>[
              Container(
                width: 14,
                height: 44,
                decoration: BoxDecoration(
                  color: StickyTodoPaperColors.paperFor(todo.category),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: StickyTodoPaperColors.edgeFor(todo.category)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      todo.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurface,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        decoration: todo.done ? TextDecoration.lineThrough : TextDecoration.none,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitleParts.join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontSize: 13,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              trailing,
            ],
          ),
        ),
      ),
    );
  }

  String _formatDate(BuildContext context, DateTime date) => MaterialLocalizations.of(context).formatMediumDate(date);

  String _formatTime(int minutes) {
    final hour = (minutes ~/ 60).clamp(0, 23);
    final minute = (minutes % 60).clamp(0, 59);
    return '${hour.toString().padLeft(2, '0')}:'
        '${minute.toString().padLeft(2, '0')}';
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.icon, required this.text, this.actionLabel, this.onAction});

  final IconData icon;
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 44, color: Theme.of(context).colorScheme.onSurfaceVariant),
            const SizedBox(height: 14),
            Text(
              text,
              key: const ValueKey<String>('sticky_todo_empty_state'),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (actionLabel != null && onAction != null) ...<Widget>[
              const SizedBox(height: 16),
              FilledButton.icon(onPressed: onAction, icon: Icon(AppIcons.add), label: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}
