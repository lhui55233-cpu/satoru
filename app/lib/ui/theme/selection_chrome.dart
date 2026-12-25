// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.

import 'package:flutter/material.dart';

import '../common/expandable_toolbar.dart';
import '../common/smooth_size.dart';
import 'glass.dart';
import 'motion.dart';
import 'surfaces.dart';

/// 选择手柄的触控边长。画出来的水滴比这小得多,26 只是留给手指的热区,
/// 不然小手柄根本拖不住。
const glassSelectionHandleSize = 26.0;

/// 小巧水滴选择手柄:尖端指着选区端点,圆头垂在文字下方,照 Flyme/Muse
/// 的选区手柄。锚点语义与 Material 相同(右手柄尖在左上、左手柄尖在
/// 右上、折叠手柄尖在正上),框架的定位不用改。
final TextSelectionControls glassSelectionControls = _GlassSelectionControls();

class _GlassSelectionControls extends TextSelectionControls with TextSelectionHandleControls {
  @override
  Size getHandleSize(double textLineHeight) => const Size(glassSelectionHandleSize, glassSelectionHandleSize);

  @override
  Widget buildHandle(
    BuildContext context,
    TextSelectionHandleType type,
    double textLineHeight, [
    VoidCallback? onTap,
  ]) => _GlassHandle(type: type, onTap: onTap);

  @override
  Offset getHandleAnchor(TextSelectionHandleType type, double textLineHeight) => switch (type) {
    TextSelectionHandleType.collapsed => const Offset(glassSelectionHandleSize / 2, -4),
    TextSelectionHandleType.left => const Offset(glassSelectionHandleSize, 0),
    TextSelectionHandleType.right => Offset.zero,
  };
}

class _GlassHandle extends StatelessWidget {
  const _GlassHandle({required this.type, this.onTap});

  final TextSelectionHandleType type;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = TextSelectionTheme.of(context).selectionHandleColor ?? scheme.primary;
    return TweenAnimationBuilder<double>(
      // 和工具栏的淡入同一个节拍:先小一号,再弹到位。
      tween: Tween(begin: 0.7, end: 1),
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutBack,
      builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
      child: SizedBox.square(
        dimension: glassSelectionHandleSize,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: onTap,
          child: CustomPaint(painter: _GlassHandlePainter(type, color, dark: scheme.brightness == Brightness.dark)),
        ),
      ),
    );
  }
}

class _GlassHandlePainter extends CustomPainter {
  _GlassHandlePainter(this.type, this.color, {required this.dark});

  final TextSelectionHandleType type;
  final Color color;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    // 尖端落在锚点角上,圆头斜垂到对侧下方;折叠手柄尖朝上、圆头正下。
    final (tip, center) = switch (type) {
      TextSelectionHandleType.right => (const Offset(1.5, 1.5), const Offset(16, 16)),
      TextSelectionHandleType.left => (const Offset(24.5, 1.5), const Offset(10, 16)),
      TextSelectionHandleType.collapsed => (const Offset(13, 1), const Offset(13, 16)),
    };
    const radius = 8.0;
    final axis = center - tip;
    final dir = axis / axis.distance;
    final perp = Offset(-dir.dy, dir.dx);
    final a = center + perp * radius * 0.82;
    final b = center - perp * radius * 0.82;
    // 圆头加三角尖:同色同渐变叠画,读作一颗水滴,不靠弧线拼轮廓。
    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(a.dx, a.dy)
      ..lineTo(b.dx, b.dy)
      ..close()
      ..addOval(Rect.fromCircle(center: center, radius: radius));

    // 柔影:手柄浮在字上,影子只衬轮廓,不抢戏。
    canvas.drawPath(
      path.shift(const Offset(0, 1.2)),
      Paint()
        ..color = Colors.black.withValues(alpha: dark ? 0.36 : 0.20)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );

    // 主体:同色系斜向渐变。浅色不能往白里提,会洗掉轮廓;深色反过来提亮。
    final body = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        dark ? Color.lerp(color, Colors.white, 0.30)! : color,
        dark ? color : Color.lerp(color, Colors.black, 0.14)!,
      ],
    );
    canvas.drawPath(path, Paint()..shader = body.createShader(Offset.zero & size));

    // 白色发丝边:压在选区高亮和气泡上都分得开。
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..color = Colors.white.withValues(alpha: dark ? 0.55 : 0.85);
    canvas.drawCircle(center, radius, edge);

    // 圆头中心一颗小白点,手柄的“眼”,精致感主要靠它和细尖。
    canvas.drawCircle(center - dir * 0.6, 1.8, Paint()..color = Colors.white.withValues(alpha: 0.92));
  }

  @override
  bool shouldRepaint(_GlassHandlePainter oldDelegate) =>
      oldDelegate.type != type || oldDelegate.color != color || oldDelegate.dark != dark;
}

/// 选中文字后的操作条:胶囊玻璃浮条,按钮紧凑、细分隔线、字号克制;
/// 定位和溢出仍交给 [TextSelectionToolbar]。
Widget glassSelectionToolbar(
  BuildContext context,
  TextSelectionToolbarAnchors anchors,
  List<ContextMenuButtonItem> items,
) {
  if (items.isEmpty) return const SizedBox.shrink();
  final scheme = Theme.of(context).colorScheme;
  // 按钮字形跟正文走,不被 Material 默认字体带偏。
  final fontFamily =
      DefaultTextStyle.of(context).style.fontFamily ?? Theme.of(context).textTheme.bodyMedium?.fontFamily;
  return TextSelectionToolbar(
    anchorAbove: anchors.primaryAnchor,
    anchorBelow: anchors.secondaryAnchor ?? anchors.primaryAnchor,
    // 框架的按钮是 TextButton,必须有 Material 祖先;玻璃本身不是 Material。
    toolbarBuilder: (context, child) {
      final dynamicMotion = AppMotion.dynamicToolbar(context);
      final glass = GlassSurface(
        tier: GlassTier.chrome,
        stadium: true,
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
        child: Material(
          type: MaterialType.transparency,
          child: SmoothSize(
            duration: dynamicMotion ? AppMotion.standard : Duration.zero,
            curve: AppMotion.glide,
            alignment: Alignment.center,
            child: child,
          ),
        ),
      );
      if (!dynamicMotion) return glass;
      return DynamicToolbar(alignment: Alignment.bottomCenter, animateSize: false, child: glass);
    },
    // 系统给的 item 常常没有 label(由框架用 MaterialLocalizations 补),
    // 照它的映射来,不然按钮会是空白。
    children: [
      for (var i = 0; i < items.length; i++)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (i > 0)
              Container(
                width: 1,
                height: 16,
                margin: const EdgeInsets.symmetric(horizontal: 1),
                color: scheme.outlineVariant.withValues(alpha: 0.55),
              ),
            // 不用框架的 TextSelectionToolbarTextButton:它把样式写死,
            // 字号字形都改不动。
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: EdgeInsets.fromLTRB(i == 0 ? 13 : 11, 8, i == items.length - 1 ? 13 : 11, 8),
                shape: const StadiumBorder(),
                foregroundColor: scheme.onSurface,
                overlayColor: scheme.primary.withValues(alpha: 0.08),
                textStyle: TextStyle(fontSize: 13.5, height: 1, fontWeight: FontWeight.w500, fontFamily: fontFamily),
              ),
              onPressed: items[i].onPressed,
              child: Text(AdaptiveTextSelectionToolbar.getButtonLabel(context, items[i])),
            ),
          ],
        ),
    ],
  );
}
