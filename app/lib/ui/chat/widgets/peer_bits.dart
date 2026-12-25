// The small pieces peer-agent chat and the second-look sheet are drawn with:
// an agent's mark, the honey tint, a pane and a pick key.

import 'package:flutter/material.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/hive_state.dart' show HiveCell;
import '../../common/pressable.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../agent/agent_mark.dart';
import '../empty_actions.dart' show quietCardRim;

/// How long ago [time] was at [now], both in milliseconds.
String hiveAgo(L10n l10n, int time, int now) {
  final seconds = (now - time) ~/ 1000;
  return switch (seconds) {
    < 8 => l10n.hiveJustNow,
    < 60 => l10n.hiveSecondsAgo(seconds),
    < 3600 => l10n.hiveMinutesAgo(seconds ~/ 60),
    < 86400 => l10n.hiveHoursAgo(seconds ~/ 3600),
    _ => l10n.hiveDaysAgo(seconds ~/ 86400),
  };
}

/// The few colours of the hive. Honey is its only one of its own: work and words.
class HiveTint {
  HiveTint._(this.dark, ThemeData theme)
    : honey = dark ? const Color(0xFFF0B548) : const Color(0xFFD9931A),
      accent = theme.colorScheme.primary,
      ink = theme.colorScheme.onSurfaceVariant,
      ghost = dark ? const Color(0xFFBECDFF) : const Color(0xFF425AA0),
      cell = dark ? const Color(0xF53E465E) : const Color(0xF7FFFFFF),
      plate = Colors.white.withValues(alpha: dark ? 0.055 : 0.5),
      rim = dark ? const Color(0x1FFFFFFF) : const Color(0x295064A0),
      shadow = dark ? const Color(0x59000000) : const Color(0x29324690),
      solid = dark ? const Color(0xFF262A36) : const Color(0xFFFBFCFF);

  factory HiveTint.of(BuildContext context) {
    final theme = Theme.of(context);
    return HiveTint._(theme.brightness == Brightness.dark, theme);
  }

  final bool dark;
  final Color honey;

  /// The person's: what is picked, what waits for them.
  final Color accent;
  final Color ink;
  final Color ghost;
  final Color cell;
  final Color plate;
  final Color rim;
  final Color shadow;

  /// Under words that float over the map.
  final Color solid;

  @override
  bool operator ==(Object other) =>
      other is HiveTint && other.dark == dark && other.accent == accent && other.ink == ink;

  @override
  int get hashCode => Object.hash(dark, accent, ink);
}

class HiveMark extends StatelessWidget {
  const HiveMark(this.agent, {super.key, required this.name, this.size = 22});

  HiveMark.of(HiveCell? cell, {super.key, this.size = 22}) : agent = cell?.agent ?? '', name = cell?.name ?? '';

  final String agent;
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) => agent == HiveCell.you
      ? AgentMark.icon(AppIcons.account, size: size, quiet: true)
      : AgentMark(id: agent, label: name, size: size, quiet: true);
}

class HivePane extends StatelessWidget {
  const HivePane({
    super.key,
    required this.child,
    this.onTap,
    this.label,
    this.radius = AppShape.lg,
    this.solid = false,
  });

  final Widget child;
  final VoidCallback? onTap;
  final String? label;
  final double radius;

  /// Over other content, not over the page.
  final bool solid;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), tint = HiveTint.of(context), tap = onTap == null ? null : feelTap(onTap!);
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.all(Radius.circular(radius)),
      side: BorderSide(color: quietCardRim(theme), width: 0.5),
    );
    final pane = Material(
      color: solid ? tint.solid : Colors.white.withValues(alpha: tint.dark ? 0.07 : 0.62),
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: tap == null ? child : InkWell(onTap: tap, customBorder: shape, child: child),
    );
    if (tap == null) return pane;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: label != null,
      onTap: tap,
      child: Pressable(child: pane),
    );
  }
}

class HiveKey extends StatelessWidget {
  const HiveKey({super.key, required this.label, required this.onTap, this.leading, this.on = false, this.height = 32});

  final String label;
  final VoidCallback onTap;
  final Widget? leading;
  final bool on;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme, tint = HiveTint.of(context);
    final shape = StadiumBorder(side: on ? BorderSide.none : BorderSide(color: quietCardRim(theme), width: 0.5));
    return Semantics(
      selected: on,
      button: true,
      child: Pressable(
        child: Material(
          color: on ? scheme.primary.withValues(alpha: 0.14) : Colors.white.withValues(alpha: tint.dark ? 0.07 : 0.62),
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: feelTap(onTap),
            child: SizedBox(
              height: height,
              child: Padding(
                padding: EdgeInsetsDirectional.only(start: leading == null ? 13 : 7, end: 13),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: 6,
                  children: [
                    ?leading,
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: on ? scheme.primary : scheme.onSurface,
                          fontWeight: on ? FontWeight.w600 : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
