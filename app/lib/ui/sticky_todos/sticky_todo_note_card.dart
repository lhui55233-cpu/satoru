import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../theme/theme.dart';

import '../../l10n/l10n.dart';
import '../../state/sticky_todos.dart';
import '../theme/app_icons.dart';
import 'sticky_todo_style.dart';

class StickyTodoNoteCard extends StatelessWidget {
  const StickyTodoNoteCard({
    super.key,
    required this.todo,
    required this.index,
    required this.total,
    required this.onToggleDone,
    this.onTap,
  });

  final StickyTodo todo;
  final int index;
  final int total;
  final VoidCallback onToggleDone;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final paper = StickyTodoPaperColors.paperFor(todo.category);
    final edge = StickyTodoPaperColors.edgeFor(todo.category);

    return Semantics(
      button: onTap != null,
      label: todo.title,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(4),
          child: Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: paper,
                    borderRadius: BorderRadius.circular(4),
                    boxShadow: const <BoxShadow>[
                      BoxShadow(color: Color(0x24000000), blurRadius: 18, offset: Offset(0, 10)),
                      BoxShadow(color: Color(0x14000000), blurRadius: 4, offset: Offset(0, 2)),
                    ],
                  ),
                ),
              ),
              Positioned.fill(
                child: CustomPaint(painter: _PaperFoldPainter(edgeColor: edge)),
              ),
              Positioned(
                top: -12,
                left: 0,
                right: 0,
                child: Center(
                  child: Transform.rotate(
                    angle: -0.045,
                    child: Container(
                      width: 118,
                      height: 28,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.46),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.38)),
                        boxShadow: const <BoxShadow>[
                          BoxShadow(color: Color(0x12000000), blurRadius: 4, offset: Offset(0, 2)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 30, 24, 22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            stickyTodoCategoryName(context.l10n, todo.category),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: StickyTodoPaperColors.mutedInk,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              height: 1.2,
                            ),
                          ),
                        ),
                        Text(
                          '${index + 1}/$total',
                          style: const TextStyle(
                            color: StickyTodoPaperColors.mutedInk,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            height: 1.2,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 28),
                    Expanded(
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: SingleChildScrollView(
                          physics: const NeverScrollableScrollPhysics(),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              AnimatedDefaultTextStyle(
                                duration: AppMotion.of(context, AppMotion.emphasized),
                                curve: Curves.easeOut,
                                style: TextStyle(
                                  color: StickyTodoPaperColors.ink,
                                  fontSize: 32,
                                  fontWeight: FontWeight.w700,
                                  height: 1.18,
                                  decoration: todo.done ? TextDecoration.lineThrough : TextDecoration.none,
                                  decorationColor: StickyTodoPaperColors.ink,
                                  decorationThickness: 2,
                                ),
                                child: Text(todo.title, maxLines: 4, overflow: TextOverflow.ellipsis),
                              ),
                              if (todo.description.trim().isNotEmpty) ...<Widget>[
                                const SizedBox(height: 14),
                                Text(
                                  todo.description,
                                  maxLines: 5,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: StickyTodoPaperColors.mutedInk,
                                    fontSize: 16,
                                    height: 1.45,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        Expanded(
                          child: Wrap(
                            spacing: 12,
                            runSpacing: 6,
                            children: <Widget>[
                              if (todo.timeMinutes != null) _MetaText(text: _formatTime(todo.timeMinutes!)),
                              if (todo.reservedMinutes != null)
                                _MetaText(text: context.l10n.stickyTodoReservedText(todo.reservedMinutes!)),
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        _DoneButton(
                          done: todo.done,
                          label: todo.done ? context.l10n.stickyTodoUndo : context.l10n.stickyTodoComplete,
                          onPressed: onToggleDone,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Positioned(
                top: 54,
                right: 22,
                child: IgnorePointer(
                  child: AnimatedScale(
                    scale: todo.done ? 1 : 1.45,
                    duration: AppMotion.of(context, AppMotion.collapse),
                    curve: Curves.easeOutBack,
                    child: AnimatedOpacity(
                      opacity: todo.done ? 1 : 0,
                      duration: AppMotion.of(context, AppMotion.standard),
                      curve: Curves.easeOut,
                      child: Transform.rotate(
                        angle: 0.16,
                        child: Container(
                          key: const ValueKey<String>('sticky_todo_done_stamp'),
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 9),
                          decoration: BoxDecoration(
                            border: Border.all(color: StickyTodoPaperColors.stampRed, width: 2),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            context.l10n.stickyTodoStamp,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: StickyTodoPaperColors.stampRed,
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              height: 1.08,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatTime(int minutes) {
    final hour = (minutes ~/ 60).clamp(0, 23);
    final minute = (minutes % 60).clamp(0, 59);
    return '${hour.toString().padLeft(2, '0')}:'
        '${minute.toString().padLeft(2, '0')}';
  }
}

class _MetaText extends StatelessWidget {
  const _MetaText({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        color: StickyTodoPaperColors.mutedInk,
        fontSize: 14,
        fontWeight: FontWeight.w600,
        height: 1.25,
      ),
    );
  }
}

class _DoneButton extends StatelessWidget {
  const _DoneButton({required this.done, required this.label, required this.onPressed});

  final bool done;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: done ? StickyTodoPaperColors.stampRed : Colors.white.withValues(alpha: 0.58),
        shape: CircleBorder(
          side: BorderSide(
            color: done ? StickyTodoPaperColors.stampRed : StickyTodoPaperColors.ink.withValues(alpha: 0.55),
            width: 1.6,
          ),
        ),
        child: InkWell(
          key: const ValueKey<String>('sticky_todo_done_button'),
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: 52,
            height: 52,
            child: Icon(
              done ? AppIcons.skipBack : AppIcons.done,
              color: done ? Colors.white : StickyTodoPaperColors.ink,
              size: 26,
            ),
          ),
        ),
      ),
    );
  }
}

class _PaperFoldPainter extends CustomPainter {
  const _PaperFoldPainter({required this.edgeColor});

  final Color edgeColor;

  @override
  void paint(Canvas canvas, Size size) {
    const fold = 42.0;
    final foldPath = Path()
      ..moveTo(size.width - fold, size.height)
      ..lineTo(size.width, size.height - fold)
      ..lineTo(size.width, size.height)
      ..close();

    final foldPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[Colors.white.withValues(alpha: 0.72), edgeColor.withValues(alpha: 0.92)],
      ).createShader(Rect.fromLTWH(size.width - fold, size.height - fold, fold, fold));

    canvas.drawPath(foldPath, foldPaint);

    final creasePaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.10)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(size.width - fold, size.height), Offset(size.width, size.height - fold), creasePaint);

    final shadowPath = Path()
      ..moveTo(size.width - fold, size.height)
      ..quadraticBezierTo(size.width - fold * 0.35, size.height - fold * 0.35, size.width, size.height - fold)
      ..lineTo(size.width, size.height)
      ..close();
    final shadowPaint = Paint()..color = Colors.black.withValues(alpha: 0.05);
    canvas.drawPath(shadowPath, shadowPaint);

    final highlightAngle = math.pi / 4;
    final highlightPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.28)
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(size.width - fold + math.cos(highlightAngle) * 4, size.height - math.sin(highlightAngle) * 4),
      Offset(size.width - 4, size.height - fold + 4),
      highlightPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _PaperFoldPainter oldDelegate) {
    return oldDelegate.edgeColor != edgeColor;
  }
}
