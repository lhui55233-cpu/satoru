// The panel head's small controls, shared by the agent panel: a capsule
// to pick a pane, and a glyph key.

import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// One of several panes to pick between: a capsule with its glyph and name.
class PanelChip extends StatelessWidget {
  const PanelChip({super.key, required this.icon, required this.label, required this.selected, required this.onTap});

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final content = selected ? colors.onSurface : colors.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: InkResponse(
        onTap: onTap,
        highlightShape: BoxShape.rectangle,
        borderRadius: BorderRadius.circular(16),
        child: AnimatedContainer(
          duration: AppMotion.of(context, AppMotion.quick),
          curve: AppMotion.std,
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: ShapeDecoration(
            color: colors.onSurface.withValues(alpha: selected ? 0.1 : 0.04),
            shape: const StadiumBorder(),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: content),
              const SizedBox(width: 5),
              Text(label, maxLines: 1, style: theme.textTheme.labelMedium?.copyWith(color: content)),
            ],
          ),
        ),
      ),
    );
  }
}

/// A key in the panel's head or foot: a glyph, named by its tooltip.
class PanelKey extends StatelessWidget {
  const PanelKey({super.key, required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Tooltip(
        message: label,
        child: InkResponse(
          onTap: onTap,
          radius: 22,
          child: SizedBox.square(dimension: 40, child: Icon(icon, size: 20, color: colors.onSurfaceVariant)),
        ),
      ),
    );
  }
}
