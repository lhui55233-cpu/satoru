import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../state/sticky_todos.dart';
import '../common/app_sheet.dart';
import '../theme/app_icons.dart';
import 'sticky_todo_style.dart';

Future<StickyTodoDraft?> showStickyTodoFormSheet(
  BuildContext context, {
  StickyTodo? initialTodo,
  required DateTime initialDate,
}) {
  return showAppSheet<StickyTodoDraft>(
    context,
    isScrollControlled: true,
    builder: (context) {
      return StickyTodoFormSheet(initialTodo: initialTodo, initialDate: initialDate);
    },
  );
}

class StickyTodoFormSheet extends StatefulWidget {
  const StickyTodoFormSheet({super.key, required this.initialDate, this.initialTodo});

  final DateTime initialDate;
  final StickyTodo? initialTodo;

  @override
  State<StickyTodoFormSheet> createState() => _StickyTodoFormSheetState();
}

class _StickyTodoFormSheetState extends State<StickyTodoFormSheet> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleController;
  late final TextEditingController _descriptionController;

  late StickyTodoCategory _category;
  late DateTime _date;
  int? _timeMinutes;
  int? _reservedMinutes;

  static const List<int> _reservedOptions = <int>[15, 30, 45, 60, 90, 120];

  @override
  void initState() {
    super.initState();
    final todo = widget.initialTodo;
    _titleController = TextEditingController(text: todo?.title ?? '');
    _descriptionController = TextEditingController(text: todo?.description ?? '');
    _category = todo?.category ?? StickyTodoCategory.personal;
    _date = todo?.dateOnly ?? stickyTodoToday(widget.initialDate);
    _timeMinutes = todo?.timeMinutes;
    _reservedMinutes = todo?.reservedMinutes;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final isEditing = widget.initialTodo != null;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 14, 20, 20 + bottomInset),
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              isEditing ? context.l10n.commonEdit : context.l10n.commonAdd,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurface,
                fontSize: 22,
                fontWeight: FontWeight.w700,
                height: 1.2,
              ),
            ),
            const SizedBox(height: 18),
            // Fields scroll; cancel/save stay pinned where the thumb is.
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    TextFormField(
                      key: const ValueKey<String>('sticky_todo_title_field'),
                      controller: _titleController,
                      autofocus: !isEditing,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        labelText: context.l10n.stickyTodoTitleLabel,
                        border: const OutlineInputBorder(),
                      ),
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return context.l10n.stickyTodoTitleRequired;
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _descriptionController,
                      minLines: 2,
                      maxLines: 4,
                      textInputAction: TextInputAction.newline,
                      decoration: InputDecoration(
                        labelText: context.l10n.stickyTodoDescriptionLabel,
                        alignLabelWithHint: true,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      context.l10n.stickyTodoCategoryLabel,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurface,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: StickyTodoCategory.values
                          .map((category) {
                            final selected = category == _category;
                            return ChoiceChip(
                              label: Text(stickyTodoCategoryName(context.l10n, category)),
                              selected: selected,
                              avatar: CircleAvatar(
                                radius: 7,
                                backgroundColor: StickyTodoPaperColors.paperFor(category),
                              ),
                              onSelected: (_) {
                                setState(() {
                                  _category = category;
                                });
                              },
                            );
                          })
                          .toList(growable: false),
                    ),
                    const SizedBox(height: 12),
                    _FormRowButton(
                      icon: AppIcons.calendar,
                      label: context.l10n.stickyTodoDateLabel,
                      value: _formatDate(context, _date),
                      onTap: _pickDate,
                    ),
                    _FormRowButton(
                      icon: AppIcons.time,
                      label: context.l10n.stickyTodoTimeLabel,
                      value: _timeMinutes == null ? context.l10n.stickyTodoNoTime : _formatTime(_timeMinutes!),
                      onTap: _pickTime,
                      trailing: _timeMinutes == null
                          ? null
                          : IconButton(
                              tooltip: context.l10n.stickyTodoNoTime,
                              icon: Icon(AppIcons.close),
                              onPressed: () {
                                setState(() {
                                  _timeMinutes = null;
                                });
                              },
                            ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      context.l10n.stickyTodoReservedLabel,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurface,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: <Widget>[
                        ChoiceChip(
                          label: Text(context.l10n.stickyTodoNoReserved),
                          selected: _reservedMinutes == null,
                          onSelected: (_) {
                            setState(() {
                              _reservedMinutes = null;
                            });
                          },
                        ),
                        ..._reservedOptions.map((minutes) {
                          return ChoiceChip(
                            label: Text(context.l10n.stickyTodoMinutes(minutes)),
                            selected: _reservedMinutes == minutes,
                            onSelected: (_) {
                              setState(() {
                                _reservedMinutes = minutes;
                              });
                            },
                          );
                        }),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(context.l10n.commonCancel),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    key: const ValueKey<String>('sticky_todo_save_button'),
                    onPressed: _submit,
                    child: Text(context.l10n.commonSave),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) {
      return;
    }
    setState(() {
      _date = DateTime(picked.year, picked.month, picked.day);
    });
  }

  Future<void> _pickTime() async {
    final initial = _timeMinutes == null
        ? TimeOfDay.now()
        : TimeOfDay(hour: (_timeMinutes! ~/ 60).clamp(0, 23), minute: (_timeMinutes! % 60).clamp(0, 59));
    final picked = await showTimePicker(context: context, initialTime: initial);
    if (picked == null || !mounted) {
      return;
    }
    setState(() {
      _timeMinutes = picked.hour * 60 + picked.minute;
    });
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) {
      return;
    }
    Navigator.of(context).pop(
      StickyTodoDraft(
        title: _titleController.text.trim(),
        description: _descriptionController.text.trim(),
        category: _category,
        date: _date,
        timeMinutes: _timeMinutes,
        reservedMinutes: _reservedMinutes,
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

class _FormRowButton extends StatelessWidget {
  const _FormRowButton({
    required this.icon,
    required this.label,
    required this.value,
    required this.onTap,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final String value;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: Theme.of(context).colorScheme.onSurfaceVariant),
      title: Text(label, style: TextStyle(color: Theme.of(context).colorScheme.onSurface)),
      subtitle: Text(value, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      trailing: trailing ?? Icon(AppIcons.disclosure, color: Theme.of(context).colorScheme.onSurfaceVariant),
      onTap: onTap,
    );
  }
}
