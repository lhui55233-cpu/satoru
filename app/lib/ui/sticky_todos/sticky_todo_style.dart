import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../state/sticky_todos.dart';

String stickyTodoCategoryName(L10n l10n, StickyTodoCategory category) => switch (category) {
  StickyTodoCategory.personal => l10n.stickyTodoCategoryPersonal,
  StickyTodoCategory.life => l10n.stickyTodoCategoryLife,
  StickyTodoCategory.study => l10n.stickyTodoCategoryStudy,
  StickyTodoCategory.work => l10n.stickyTodoCategoryWork,
  StickyTodoCategory.reading => l10n.stickyTodoCategoryReading,
};

/// Paper stays light in both themes: a sticky note is paper, not a surface.
class StickyTodoPaperColors {
  const StickyTodoPaperColors._();

  static const Color ink = Color(0xFF2F2A24);
  static const Color mutedInk = Color(0xFF6B6257);
  static const Color stampRed = Color(0xFFC43B2E);

  static Color paperFor(StickyTodoCategory category) {
    switch (category) {
      case StickyTodoCategory.personal:
        return const Color(0xFFFFF0A8);
      case StickyTodoCategory.life:
        return const Color(0xFFDCE9E4);
      case StickyTodoCategory.study:
        return const Color(0xFFDCEBFF);
      case StickyTodoCategory.work:
        return const Color(0xFFFFDDE4);
      case StickyTodoCategory.reading:
        return const Color(0xFFE8DFFF);
    }
  }

  static Color edgeFor(StickyTodoCategory category) {
    switch (category) {
      case StickyTodoCategory.personal:
        return const Color(0xFFE8D67C);
      case StickyTodoCategory.life:
        return const Color(0xFFB9D2C7);
      case StickyTodoCategory.study:
        return const Color(0xFFB9D2F2);
      case StickyTodoCategory.work:
        return const Color(0xFFF2BCC8);
      case StickyTodoCategory.reading:
        return const Color(0xFFCDBCF2);
    }
  }
}
