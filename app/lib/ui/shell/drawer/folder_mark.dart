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
    // 文件夹脸:奶油文件夹长耳朵带表情,跟悟咪一个家族,自己画的。
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: Size.square(size),
            painter: _FolderEars(tint: tint, colors: colors),
          ),
          glyph,
          CustomPaint(size: Size.square(size), painter: const _FolderFace()),
        ],
      ),
    );
  }
}

/// 两只垂耳探在文件夹上沿后面。
class _FolderEars extends CustomPainter {
  const _FolderEars({required this.tint, required this.colors});
  final int? tint;
  final DshColors colors;
  @override
  void paint(Canvas canvas, Size size) {
    final ear = Paint()
      ..color = tint == null
          ? const Color(0xFFD8C3A5)
          : colors.onIdentity[tint! % colors.onIdentity.length].withValues(alpha: 0.55);
    final w = size.width, h = size.height;
    canvas.drawOval(Rect.fromLTWH(w * 0.04, h * 0.02, w * 0.30, h * 0.42), ear);
    canvas.drawOval(Rect.fromLTWH(w * 0.66, h * 0.02, w * 0.30, h * 0.42), ear);
  }

  @override
  bool shouldRepaint(_FolderEars old) => old.tint != tint;
}

/// 脸:两只圆眼加小嘴,粗描边低饱和。
class _FolderFace extends CustomPainter {
  const _FolderFace();
  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()..color = const Color(0xFF5B4632);
    final w = size.width, h = size.height;
    canvas.drawCircle(Offset(w * 0.38, h * 0.58), w * 0.045, ink);
    canvas.drawCircle(Offset(w * 0.62, h * 0.58), w * 0.045, ink);
    final mouth = Paint()
      ..color = const Color(0xFF5B4632)
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.045
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCenter(center: Offset(w * 0.5, h * 0.66), width: w * 0.18, height: h * 0.14),
      0.3,
      2.5,
      false,
      mouth,
    );
  }

  @override
  bool shouldRepaint(_FolderFace old) => false;
}
