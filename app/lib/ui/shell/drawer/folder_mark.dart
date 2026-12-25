// The glyph that marks a drawer folder: the plain folder, or a folder in
// one of the identity hues. No emoji marks.

import 'package:flutter/material.dart';

import '../../../state/drawer_view_state.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';

/// A folder's mark in a [size] slot (20 in the drawer rows).
class FolderMarkGlyph extends StatelessWidget {
  const FolderMarkGlyph({super.key, this.tint, this.emoji, this.size = 20});

  FolderMarkGlyph.of(DrawerFolder folder, {super.key, this.size = 20}) : tint = folder.tint, emoji = folder.emoji;

  final int? tint;
  final String? emoji;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    // Legacy folders may still carry an emoji mark in storage; it is not
    // rendered — the plain/tinted folder glyph stands in.
    final Widget glyph;
    if (tint case final t?) {
      glyph = Icon(AppIcons.folderMark, size: size, color: colors.onIdentity[t % colors.onIdentity.length]);
    } else {
      glyph = Icon(AppIcons.folder, size: size, color: Theme.of(context).colorScheme.onSurfaceVariant);
    }
    return SizedBox.square(
      dimension: size,
      child: Center(child: glyph),
    );
  }
}
