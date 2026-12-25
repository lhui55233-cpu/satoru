// 空间书架:每个空间一本书,书脊竖立一排(纸感家族:奶油纸色、低饱和
// 粉彩、粗描边、胶带贴片)。点一本抽出露封面,邻书挤窄让位;再点封面
// 打开空间,点空白或返回收回。排尾虚线新书是创建入口。抽屉只有 320 宽,
// 书脊尺寸按抽屉适配(高 96–122),不照搬大屏书架的 142–178。

import 'package:flutter/material.dart';

import '../../../feel/feel.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';

/// 书架上的一本书:一个空间。colorSeed 决定粉彩色与高宽,同空间恒定。
class SpaceBook {
  const SpaceBook({required this.id, required this.name, this.subtitle = '', required this.colorSeed});

  final String id;
  final String name;
  final String subtitle;
  final int colorSeed;
}

/// 低饱和粉彩 8 色,深色模式下书脊也保持浅色纸感。
const _pastels = <Color>[
  Color(0xFFF2D8A7), // 奶油黄
  Color(0xFFF4C6C6), // 浅粉
  Color(0xFFBFD9E8), // 雾蓝
  Color(0xFFC4E3C0), // 薄荷绿
  Color(0xFFE3D3F2), // 淡紫
  Color(0xFFF6E3C5), // 米杏
  Color(0xFFF2C4A0), // 浅杏橙
  Color(0xFFC9E4DE), // 青瓷
];

const _ink = Color(0xFF4A4038);

int _seedHash(int seed) {
  var h = seed & 0x7fffffff;
  h = (h ^ (h >> 13)) * 0x5bd1e995 & 0x7fffffff;
  return h ^ (h >> 15);
}

class SpaceShelf extends StatefulWidget {
  const SpaceShelf({
    super.key,
    required this.books,
    required this.createLabel,
    required this.onOpenSpace,
    required this.onCreateSpace,
    this.selectedId,
  });

  final List<SpaceBook> books;

  /// 虚线新书上的文案,调用方走 l10n 传入,不硬编码。
  final String createLabel;
  final ValueChanged<String> onOpenSpace;
  final VoidCallback onCreateSpace;

  /// 当前选中空间:书脊描边加粗、基座下加圆点。
  final String? selectedId;

  /// 书架总高(含基座线与选中圆点),抽屉顶部不挤对话列表。
  static const shelfHeight = 138.0;
  static const coverWidth = 122.0;

  @override
  State<SpaceShelf> createState() => _SpaceShelfState();
}

class _SpaceShelfState extends State<SpaceShelf> {
  String? _openId;

  @override
  void didUpdateWidget(SpaceShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_openId != null && !widget.books.any((b) => b.id == _openId)) _openId = null;
  }

  double _spineWidth(SpaceBook book) => 34 + _seedHash(book.colorSeed) % 11; // 34–44
  double _spineHeight(SpaceBook book) => 96 + (_seedHash(book.colorSeed) >> 4) % 27; // 96–122

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final duration = AppMotion.of(context, const Duration(milliseconds: 340));
    final openIndex = widget.books.indexWhere((b) => b.id == _openId);
    return PopScope(
      canPop: _openId == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _openId != null) setState(() => _openId = null);
      },
      child: GestureDetector(
        // 点书架空白收回抽出的书;书本身的点按在内层先赢。
        behavior: HitTestBehavior.translucent,
        onTap: _openId == null ? null : () => setState(() => _openId = null),
        child: SizedBox(
          height: SpaceShelf.shelfHeight,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(6, 4, 6, 0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (var i = 0; i < widget.books.length; i++)
                        _book(
                          context,
                          widget.books[i],
                          index: i,
                          open: i == openIndex,
                          // 邻书挤窄让位给封面。
                          squeezed: openIndex >= 0 && (i - openIndex).abs() == 1,
                          duration: duration,
                        ),
                      _newBook(context, duration),
                    ],
                  ),
                ),
              ),
              // 细线基座。
              Container(height: 1.6, margin: const EdgeInsets.symmetric(horizontal: 6), color: colors.textTertiary),
              const SizedBox(height: 3),
            ],
          ),
        ),
      ),
    );
  }

  Widget _book(
    BuildContext context,
    SpaceBook book, {
    required int index,
    required bool open,
    required bool squeezed,
    required Duration duration,
  }) {
    final color = _pastels[_seedHash(book.colorSeed) % _pastels.length];
    final selected = book.id == widget.selectedId;
    final width = open ? SpaceShelf.coverWidth : _spineWidth(book) * (squeezed ? 0.78 : 1);
    final number = (index + 1).toString().padLeft(2, '0');
    return Padding(
      padding: const EdgeInsets.only(right: 5),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Semantics(
            button: true,
            selected: selected,
            label: book.name,
            child: GestureDetector(
              key: ValueKey('drawer-space-${book.id}'),
              behavior: HitTestBehavior.opaque,
              onTap: feelTap(() {
                if (open) {
                  widget.onOpenSpace(book.id);
                } else {
                  setState(() => _openId = book.id);
                }
              }),
              child: AnimatedContainer(
                duration: duration,
                curve: Curves.easeOutBack,
                width: width,
                height: _spineHeight(book) + (open ? 6 : 0),
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                  border: Border.all(color: _ink, width: selected || open ? 2.2 : 1.6),
                ),
                child: open ? _cover(book, number) : _spine(book, number),
              ),
            ),
          ),
          SizedBox(
            height: 7,
            child: selected
                ? const Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: _ink, shape: BoxShape.circle),
                      child: SizedBox.square(dimension: 5),
                    ),
                  )
                : null,
          ),
        ],
      ),
    );
  }

  Widget _spine(SpaceBook book, String number) {
    return Stack(
      children: [
        // 胶带贴片。
        Positioned(
          top: 7,
          left: 4,
          right: 4,
          child: Transform.rotate(
            angle: -0.06,
            child: Container(height: 9, color: Colors.white.withValues(alpha: 0.55)),
          ),
        ),
        Positioned.fill(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(2, 20, 2, 18),
            child: Center(
              child: RotatedBox(
                quarterTurns: 1,
                child: Text(
                  book.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: _ink, height: 1.1),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 4,
          child: Text(
            number,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 9.5, color: _ink.withValues(alpha: 0.65), height: 1),
          ),
        ),
      ],
    );
  }

  Widget _cover(SpaceBook book, String number) {
    return Stack(
      key: ValueKey('drawer-space-cover-${book.id}'),
      children: [
        // 装订线。
        Positioned(left: 9, top: 0, bottom: 0, child: Container(width: 1.4, color: _ink.withValues(alpha: 0.35))),
        // 胶带贴片。
        Positioned(
          top: 8,
          right: 12,
          child: Transform.rotate(
            angle: 0.08,
            child: Container(width: 34, height: 11, color: Colors.white.withValues(alpha: 0.55)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 22, 10, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                book.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: _ink, height: 1.25),
              ),
              if (book.subtitle.isNotEmpty) ...[
                const SizedBox(height: 5),
                Flexible(
                  child: Text(
                    book.subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: _ink.withValues(alpha: 0.7), height: 1.3),
                  ),
                ),
              ],
              const Spacer(),
              Text(number, style: TextStyle(fontSize: 10.5, color: _ink.withValues(alpha: 0.65))),
            ],
          ),
        ),
      ],
    );
  }

  Widget _newBook(BuildContext context, Duration duration) {
    final colors = DshColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(right: 2),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Semantics(
            button: true,
            label: widget.createLabel,
            child: GestureDetector(
              key: const ValueKey('drawer-space-new-book'),
              behavior: HitTestBehavior.opaque,
              onTap: feelTap(widget.onCreateSpace),
              child: CustomPaint(
                painter: _DashedBorderPainter(color: colors.textTertiary),
                child: SizedBox(
                  width: 38,
                  height: 104,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(AppIcons.add, size: 17, color: colors.textTertiary),
                      const SizedBox(height: 6),
                      RotatedBox(
                        quarterTurns: 1,
                        child: Text(
                          widget.createLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: colors.textTertiary),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 7),
        ],
      ),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final rect = RRect.fromRectAndCorners(
      Offset.zero & size,
      topLeft: const Radius.circular(4),
      topRight: const Radius.circular(4),
    );
    final path = Path()..addRRect(rect);
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final end = (distance + 5).clamp(0, metric.length).toDouble();
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += 9;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter oldDelegate) => oldDelegate.color != color;
}
