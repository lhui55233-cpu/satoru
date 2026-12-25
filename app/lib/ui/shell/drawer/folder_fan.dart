// 文件夹打开的扇形预览:成员卡从夹口向上扇开,随后落成列表。
// 只作过渡,不可点选,免得遮挡误触。

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// 扇形最多露几张,多出的折成一张 +N。
const folderFanMaxCards = 5;

/// 第 [index] 张(共 [count] 张)在扇面上的倾角(弧度):中间正立,
/// 左右依次外倾。纯函数,好测。
double folderFanAngle(int index, int count) {
  if (count <= 1) return 0;
  final mid = (count - 1) / 2;
  return (index - mid) * 0.26;
}

/// 扇形预览条:[titles] 是成员标题(已按列表顺序),[progress] 0 收拢
/// 在夹口里、1 完全扇开。超过 [folderFanMaxCards] 的折成 +N 卡。
class FolderFanStrip extends StatelessWidget {
  const FolderFanStrip({super.key, required this.titles, required this.progress});

  final List<String> titles;
  final Animation<double> progress;

  static const height = 96.0;
  static const _cardW = 56.0;
  static const _cardH = 74.0;

  @override
  Widget build(BuildContext context) {
    final shown = titles.take(folderFanMaxCards).toList();
    final overflow = titles.length - shown.length;
    final labels = [...shown, if (overflow > 0) '+$overflow'];
    if (labels.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return IgnorePointer(
      child: SizedBox(
        height: height,
        child: AnimatedBuilder(
          animation: progress,
          builder: (context, _) {
            final t = progress.value;
            return Stack(
              alignment: Alignment.bottomCenter,
              clipBehavior: Clip.none,
              children: [
                for (var i = 0; i < labels.length; i++) _card(context, labels[i], i, labels.length, t, scheme),
                // 磨砂前盖:卡从它后面探出来,收拢时透过它隐约可见。
                Positioned(
                  left: 24,
                  right: 24,
                  bottom: 0,
                  height: 26,
                  child: ClipRRect(
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
                    child: BackdropFilter(
                      filter: ui.ImageFilter.blur(sigmaX: 6, sigmaY: 6),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: scheme.surface.withValues(alpha: 0.55),
                          border: Border(top: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6))),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _card(BuildContext context, String label, int index, int count, double t, ColorScheme scheme) {
    // stagger:每张晚 30ms 起步(总时长约 360ms)。
    final start = (index * 30 / 360).clamp(0.0, 0.6);
    final local = Curves.easeOutBack.transform(((t - start) / (1 - start)).clamp(0.0, 1.0));
    final angle = folderFanAngle(index, count) * local;
    final lift = (1 - (index - (count - 1) / 2).abs() / math.max(1, count - 1)) * 10;
    return Positioned(
      bottom: 4,
      child: Transform.translate(
        offset: Offset(math.sin(angle) * 64 * local, (1 - local) * 46 - lift * local),
        child: Transform.rotate(
          angle: angle,
          alignment: Alignment.bottomCenter,
          child: Opacity(
            opacity: (0.25 + 0.75 * local).clamp(0.0, 1.0),
            child: Container(
              width: _cardW,
              height: _cardH,
              padding: const EdgeInsets.fromLTRB(7, 8, 7, 6),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: scheme.outlineVariant),
                boxShadow: [
                  BoxShadow(color: Colors.black.withValues(alpha: 0.10), blurRadius: 10, offset: const Offset(0, 4)),
                ],
              ),
              child: Text(
                label,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 10.5, height: 1.3),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
