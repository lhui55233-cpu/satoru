// A folder in the drawer list: its header row and the
// members it reveals.

import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../state/drawer_view_state.dart';
import '../../common/expand_reveal.dart';
import '../../common/pressable.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../sessions_drawer.dart' show sessionSelectionColor;
import 'folder_fan.dart';
import 'folder_mark.dart';
import 'session_tile.dart';

/// A folder's row: the mark on the 20 line, the name, the member count and a
/// chevron that turns as the folder opens. Same 44 height and 10 edges as a
/// conversation row. The folder a new chat would be filed in ([selected])
/// carries the conversation rows' selection fill, so the pick is visible.
/// Long press: the folder's actions.
class DrawerFolderHeader extends StatelessWidget {
  const DrawerFolderHeader({
    super.key,
    required this.folder,
    required this.count,
    required this.onTap,
    required this.onLongPress,
    this.selected = false,
    this.previewTitle,
  });

  final DrawerFolder folder;
  final int count;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  /// A new chat started now would be filed in this folder.
  final bool selected;

  /// Most recent member's title; while collapsed a corner of it peeks out.
  final String? previewTitle;

  /// Mark slot (members' titles start [SessionTile.folderIndent] in).
  static const mark = 20.0;

  /// Optical shift of the chevron (its glyph carries its own air).
  static const chevronNudge = 4.0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final open = !folder.collapsed;
    return Semantics(
      button: true,
      selected: selected,
      expanded: open,
      label: count == 0 ? l10n.shellFolderLabel(folder.name) : l10n.shellFolderChatCount(folder.name, count),
      onTap: onTap,
      onLongPress: onLongPress,
      excludeSemantics: true,
      child: Pressable(
        scale: 0.985,
        behavior: HitTestBehavior.translucent,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            // The long press feels its own way; InkWell's would buzz a second time.
            enableFeedback: false,
            splashFactory: rowSplash(context),
            customBorder: Squircle.border(AppShape.md),
            // Ink (not a container's decoration), so the splash draws over
            // the selection fill; the fill fades in and out, as on a
            // conversation row.
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: selected ? 1 : 0),
              duration: AppMotion.of(context, AppMotion.quick),
              curve: AppMotion.std,
              builder: (context, t, child) {
                final fill = sessionSelectionColor(context);
                return Ink(
                  decoration: ShapeDecoration(
                    color: fill.withValues(alpha: fill.a * t),
                    shape: Squircle.border(AppShape.md),
                  ),
                  height: SessionTile.height,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: child,
                );
              },
              child: Row(
                children: [
                  FolderMarkGlyph.of(folder, size: mark),
                  const SizedBox(width: SessionTile.folderIndent - mark),
                  Expanded(
                    child: Text(
                      folder.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontSize: 15,
                        height: 1.4,
                        color: theme.colorScheme.onSurface,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      ),
                    ),
                  ),
                  if (!open && previewTitle != null && previewTitle!.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Transform.rotate(
                      angle: -0.06,
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 76),
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.surfaceContainerLowest,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
                        ),
                        child: Text(
                          previewTitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(fontSize: 11, color: colors.textTertiary),
                        ),
                      ),
                    ),
                  ],
                  if (count > 0) ...[
                    const SizedBox(width: 8),
                    Text(
                      '$count',
                      style: AppType.tabular(theme.textTheme.bodySmall!.copyWith(color: colors.textTertiary)),
                    ),
                  ],
                  const SizedBox(width: 4),
                  // The chevron's glyph sits ~5 inside its box; 4 out puts its
                  // ink on the line where the rows' markers end.
                  Transform.translate(
                    offset: const Offset(chevronNudge, 0),
                    child: AnimatedRotation(
                      turns: open ? 0 : -0.25,
                      duration: AppMotion.of(context, AppMotion.collapse),
                      curve: AppMotion.collapseCurve,
                      child: Icon(AppIcons.expand, size: 18, color: colors.textTertiary),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A folder's members under its header. Opening fans the member cards
/// out of the folder mouth first ([FolderFanStrip]), then they land as
/// the list; closing runs it backwards. Empty folder says so.
class DrawerFolderBody extends StatefulWidget {
  const DrawerFolderBody({super.key, required this.open, required this.childrenBuilder, this.previewTitles = const []});

  final bool open;
  final List<Widget> Function() childrenBuilder;

  /// Member titles for the fan preview, in list order.
  final List<String> previewTitles;

  @override
  State<DrawerFolderBody> createState() => _DrawerFolderBodyState();
}

class _DrawerFolderBodyState extends State<DrawerFolderBody> with SingleTickerProviderStateMixin {
  static const _fanDuration = Duration(milliseconds: 360);
  late final AnimationController _fan = AnimationController(vsync: this, duration: _fanDuration);
  late bool _listOpen = widget.open;
  bool _fanVisible = false;
  int _generation = 0;

  @override
  void didUpdateWidget(DrawerFolderBody old) {
    super.didUpdateWidget(old);
    if (widget.open == old.open) return;
    final gen = ++_generation;
    if (AppMotion.of(context, _fanDuration) == Duration.zero || widget.previewTitles.isEmpty) {
      setState(() {
        _listOpen = widget.open;
        _fanVisible = false;
      });
      return;
    }
    if (widget.open) {
      setState(() => _fanVisible = true);
      _fan.forward(from: 0).whenComplete(() {
        if (!mounted || gen != _generation) return;
        setState(() {
          _listOpen = true;
          _fanVisible = false;
        });
      });
    } else {
      setState(() {
        _listOpen = false;
        _fanVisible = true;
      });
      _fan.reverse(from: 1).whenComplete(() {
        if (!mounted || gen != _generation) return;
        setState(() => _fanVisible = false);
      });
    }
  }

  @override
  void dispose() {
    _fan.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedSize(
          duration: AppMotion.of(context, AppMotion.standard),
          curve: AppMotion.collapseCurve,
          alignment: Alignment.topCenter,
          child: _fanVisible
              ? FolderFanStrip(titles: widget.previewTitles, progress: _fan)
              : const SizedBox(width: double.infinity),
        ),
        ExpandReveal(
          open: _listOpen,
          child: Builder(
            builder: (_) {
              final children = widget.childrenBuilder();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: children.isEmpty ? const [_EmptyFolderLine()] : children,
              );
            },
          ),
        ),
      ],
    );
  }
}

class _EmptyFolderLine extends StatelessWidget {
  const _EmptyFolderLine();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return SizedBox(
      height: 36,
      child: Padding(
        // The list sits on the 10 line; rows add 10 more, members the indent.
        padding: const EdgeInsets.only(left: 10 + SessionTile.folderIndent),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            l10n.shellNoChatsYet,
            style: theme.textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary),
          ),
        ),
      ),
    );
  }
}
