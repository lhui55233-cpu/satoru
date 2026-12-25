// 输入框底部上滑浮出的圆图标(魅族式):平时输入框上方什么都不露,
// 在输入框底部一小条区域往上滑,圆图标浮在内容上散开,带小字标签,
// 开着的带小点。点图标执行原动作并收回;点外面或往下滑收回。
// 长按底部条 / 语义动作也能打开,不只有手势一条路。

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;

import '../common/progressive_blur.dart';
import '../theme/theme.dart';

/// One floating round icon.
@immutable
class FloatActionItem {
  const FloatActionItem({
    required this.id,
    required this.label,
    required this.icon,
    required this.onTap,
    this.selected = false,
  });

  final String id;
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  /// On/active: a small dot under the icon.
  final bool selected;
}

/// Wraps the composer: [child] is the composer itself; the bottom strip
/// of this stack is the swipe-up zone, and the icons float above it.
class ComposerFloatActions extends StatefulWidget {
  const ComposerFloatActions({super.key, required this.items, required this.child, this.enabled = true});

  final List<FloatActionItem> items;
  final Widget child;
  final bool enabled;

  /// Height of the bottom swipe zone.
  static const stripHeight = 26.0;

  @override
  State<ComposerFloatActions> createState() => _ComposerFloatActionsState();
}

class _ComposerFloatActionsState extends State<ComposerFloatActions> {
  bool _open = false;
  double _drag = 0;
  final _portal = OverlayPortalController();
  final _link = LayerLink();

  void _setOpen(bool open) {
    if (_open == open) return;
    setState(() => _open = open);
    if (open) {
      _portal.show();
    } else {
      _portal.hide();
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    final canOpen = widget.enabled && items.isNotEmpty;
    final open = _open && canOpen;
    if (!canOpen && _portal.isShowing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _portal.isShowing) _portal.hide();
      });
    }
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (context) => Stack(
        children: [
          // Tap outside the icons (or swipe down anywhere) closes.
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => _setOpen(false),
              onVerticalDragUpdate: (d) {
                if (d.delta.dy > 6) _setOpen(false);
              },
            ),
          ),
          CompositedTransformFollower(
            link: _link,
            targetAnchor: Alignment.bottomCenter,
            followerAnchor: Alignment.bottomCenter,
            offset: const Offset(0, -64),
            child: SizedBox(
              width: MediaQuery.sizeOf(context).width,
              child: _FloatIcons(
                items: items,
                onPick: (item) {
                  _setOpen(false);
                  item.onTap();
                },
              ),
            ),
          ),
        ],
      ),
      child: CompositedTransformTarget(
        link: _link,
        child: Stack(
          children: [
            widget.child,
            // The bottom swipe strip: only this small centre zone
            // recognizes the gesture, so message scrolling, text
            // selection and the attach/send keys never fight it.
            if (canOpen)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: ComposerFloatActions.stripHeight,
                child: Center(
                  child: FractionallySizedBox(
                    widthFactor: 0.44,
                    child: Semantics(
                      container: true,
                      label: open ? '收起快捷图标' : '展开快捷图标',
                      customSemanticsActions: {CustomSemanticsAction(label: open ? '收起' : '展开'): () => _setOpen(!open)},
                      child: GestureDetector(
                        key: const ValueKey('composer-float-strip'),
                        behavior: HitTestBehavior.translucent,
                        onLongPress: () => _setOpen(!open),
                        onVerticalDragStart: (_) => _drag = 0,
                        onVerticalDragUpdate: (d) {
                          _drag += d.delta.dy;
                          if (_drag < -24) _setOpen(true);
                          if (_drag > 24) _setOpen(false);
                        },
                        onVerticalDragEnd: (d) {
                          final v = d.primaryVelocity ?? 0;
                          if (v < -300) _setOpen(true);
                          if (v > 300) _setOpen(false);
                        },
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _FloatIcons extends StatelessWidget {
  const _FloatIcons({required this.items, required this.onPick});

  final List<FloatActionItem> items;
  final ValueChanged<FloatActionItem> onPick;

  /// 图标区上下沿的羽化带:与顶栏同款 18dp,实心盖满图标和标签,
  /// 消息文字只在这条短带里渐隐,不透上来和标签打架。
  static const _feather = 18.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: AppMotion.of(context, AppMotion.standard),
      curve: AppMotion.std,
      builder: (context, t, child) => Stack(
        clipBehavior: Clip.none,
        children: [
          // 遮罩只随浮出存在:不浮出时整层不在,消息一点不遮。
          // 渐变底色按浮出进度淡入;渐进模糊不包 Opacity(会切断
          // 背景采样),强度直接跟进度,和顶栏/底栏同一套。
          Positioned(
            left: 0,
            right: 0,
            top: -_feather,
            bottom: -_feather,
            child: IgnorePointer(
              child: _FloatVeil(feather: _feather, opacity: t),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: -_feather,
            height: _feather + 6,
            child: ProgressiveBlur(
              key: const ValueKey('composer-float-blur-top'),
              direction: AxisDirection.down,
              height: _feather + 6,
              maxSigma: 8,
              intensity: t,
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: -_feather,
            height: _feather + 6,
            child: ProgressiveBlur(
              key: const ValueKey('composer-float-blur-bottom'),
              direction: AxisDirection.up,
              height: _feather + 6,
              maxSigma: 8,
              intensity: t,
            ),
          ),
          Opacity(
            opacity: t,
            child: Transform.translate(offset: Offset(0, 14 * (1 - t)), child: child),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Wrap(
          alignment: WrapAlignment.center,
          spacing: 14,
          runSpacing: 12,
          children: [
            for (final item in items)
              Semantics(
                button: true,
                selected: item.selected,
                label: item.label,
                excludeSemantics: true,
                child: GestureDetector(
                  key: ValueKey('composer-float-${item.id}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onPick(item),
                  child: SizedBox(
                    width: 58,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: item.selected
                                ? colors.primaryContainer
                                : colors.surfaceContainerHighest.withValues(alpha: 0.92),
                            boxShadow: [
                              BoxShadow(
                                color: colors.shadow.withValues(alpha: 0.18),
                                blurRadius: 14,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Icon(
                            item.icon,
                            size: 23,
                            color: item.selected ? colors.onPrimaryContainer : colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          item.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.labelSmall?.copyWith(color: colors.onSurface),
                        ),
                        const SizedBox(height: 2),
                        Container(
                          width: 5,
                          height: 5,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: item.selected ? colors.primary : Colors.transparent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 浮出图标区背后的底色带:中间实心(页面底色,纯白主题即纯白,
/// 与背景无色差),上下各 [feather] 缓缓淡出,两端都走 ease-in-out
/// 不留折痕。图标行多高它多高,跟着 Wrap 一起长。
class _FloatVeil extends StatelessWidget {
  const _FloatVeil({required this.feather, required this.opacity});

  final double feather;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final color = DshSurfaces.of(context).backdropBottom;
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        final edge = height <= 0 ? 0.5 : (feather / height).clamp(0.0, 0.5);
        const samples = 8;
        final colors = <Color>[];
        final stops = <double>[];
        for (var i = 0; i <= samples; i++) {
          final t = i / samples;
          colors.add(color.withValues(alpha: color.a * opacity * Curves.easeInOutCubic.transform(t)));
          stops.add(edge * t);
        }
        for (var i = 1; i <= samples; i++) {
          final t = i / samples;
          colors.add(color.withValues(alpha: color.a * opacity * (1 - Curves.easeInOutCubic.transform(t))));
          stops.add(1 - edge + edge * t);
        }
        return DecoratedBox(
          key: const ValueKey('composer-float-veil'),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: colors,
              stops: stops,
            ),
          ),
          child: const SizedBox.expand(),
        );
      },
    );
  }
}
