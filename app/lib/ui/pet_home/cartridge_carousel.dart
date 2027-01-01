import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../feel/feel.dart';
import '../theme/motion.dart';
import 'pet_home_page.dart' show PetCartridge, PetCartridgeSprite;

/// 卡带壳色:低饱和粉彩随宠物走,深色模式下也保持浅色纸感.
const cartridgePalette = <String, Color>{
  'gojo': Color(0xFFF3DFAC), // 奶油黄
  'whale-girl': Color(0xFFBFD3E6), // 雾蓝
};

const _ink = Color(0xFF4A3F35);

/// 卡带轮播:横拖居中挑选,选中放大抬高,两侧缩小降低退后;
/// 点选上浮轻倾像插进机器再落回.滑动停稳后中心卡带即选中.
class CartridgeCarousel extends StatefulWidget {
  const CartridgeCarousel({super.key, required this.cartridges, required this.selectedId, required this.onSelect});

  final List<PetCartridge> cartridges;
  final String selectedId;
  final ValueChanged<String> onSelect;

  @override
  State<CartridgeCarousel> createState() => _CartridgeCarouselState();
}

class _CartridgeCarouselState extends State<CartridgeCarousel> with SingleTickerProviderStateMixin {
  late final PageController _controller;
  late final AnimationController _insert;
  double _page = 0;
  int _inserting = -1;

  int get _selectedIndex {
    final i = widget.cartridges.indexWhere((c) => c.id == widget.selectedId);
    return i < 0 ? 0 : i;
  }

  @override
  void initState() {
    super.initState();
    _page = _selectedIndex.toDouble();
    _controller = PageController(viewportFraction: 0.44, initialPage: _selectedIndex)
      ..addListener(() {
        final p = _controller.page;
        if (p != null && p != _page) setState(() => _page = p);
      });
    _insert = AnimationController(vsync: this, duration: const Duration(milliseconds: 950));
  }

  @override
  void didUpdateWidget(CartridgeCarousel old) {
    super.didUpdateWidget(old);
    // 外部选中变化(如恢复存档)时把中心对齐过去,不触发回选.
    if (old.selectedId != widget.selectedId && _controller.hasClients) {
      final target = _selectedIndex;
      if ((_controller.page ?? 0).round() != target) {
        if (AppMotion.of(context, AppMotion.standard) == Duration.zero) {
          _controller.jumpToPage(target);
        } else {
          _controller.animateToPage(target, duration: const Duration(milliseconds: 360), curve: Curves.easeOutBack);
        }
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _insert.dispose();
    super.dispose();
  }

  void _tap(int i) {
    Feel.thud();
    final reduced = AppMotion.of(context, AppMotion.standard) == Duration.zero;
    if (reduced) {
      _controller.jumpToPage(i);
    } else {
      _controller.animateToPage(i, duration: const Duration(milliseconds: 360), curve: Curves.easeOutBack);
      setState(() => _inserting = i);
      _insert.forward(from: 0).whenComplete(() {
        if (mounted) setState(() => _inserting = -1);
      });
    }
    if (widget.cartridges[i].id != widget.selectedId) widget.onSelect(widget.cartridges[i].id);
  }

  void _onScrollEnd() {
    final center = (_controller.page ?? _page).round().clamp(0, widget.cartridges.length - 1);
    if (widget.cartridges[center].id != widget.selectedId) {
      if (!AppMotion.reduced(context)) setState(() => _inserting = center);
      if (!AppMotion.reduced(context)) _insert.forward(from: 0).whenComplete(() { if (mounted) setState(() => _inserting = -1); });
      widget.onSelect(widget.cartridges[center].id);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 196,
      child: NotificationListener<ScrollEndNotification>(
        onNotification: (_) {
          _onScrollEnd();
          return false;
        },
        child: PageView.builder(
          clipBehavior: Clip.none,
          key: const ValueKey('pet_home_cartridges'),
          controller: _controller,
          itemCount: widget.cartridges.length,
          itemBuilder: (context, i) {
            final cart = widget.cartridges[i];
            final dist = (_page - i).abs().clamp(0.0, 1.0);
            final scale = 1 - 0.16 * dist;
            final drop = 14 * dist;
            return Center(
              child: AnimatedBuilder(
                animation: _insert,
                builder: (context, child) {
                  // 插卡仪式:飞起朝机器去、轻倾对准卡槽、再落回原位.
                  final raw = _inserting == i ? _insert.value : 0.0;
                  final t = math.sin(raw * math.pi);
                  return Transform.translate(
                    offset: Offset(0, drop - 88 * t),
                    child: Transform.rotate(
                      angle: -0.1 * t + 0.04 * math.sin(raw * math.pi * 2),
                      child: Transform.scale(
                        key: ValueKey('pet_home_cartridge_scale_${cart.id}'),
                        scale: scale * (1 + 0.07 * t),
                        child: child,
                      ),
                    ),
                  );
                },
                child: GestureDetector(
                  key: ValueKey('pet_home_cartridge_${cart.id}'),
                  onTap: () => _tap(i),
                  child: _CartridgeShell(cart: cart, selected: cart.id == widget.selectedId, depth: 1 - dist),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 厚壳卡带:矢量绘壳(厚度侧边/指握凹槽/防滑纹/底部缺口),
/// 标签区内凹贴纸放宠物图与名字.
class _CartridgeShell extends StatelessWidget {
  const _CartridgeShell({required this.cart, required this.selected, required this.depth});

  final PetCartridge cart;
  final bool selected;
  final double depth; // 1=居中选中,阴影最深

  @override
  Widget build(BuildContext context) {
    final shell = cartridgePalette[cart.id] ?? cart.color;
    return SizedBox(
      width: 148,
      height: 168,
      child: CustomPaint(
        painter: _CartridgeShellPainter(shell: shell, selected: selected, depth: depth),
        child: Padding(
          // 标签区:正面中下内凹矩形,宠物图做大、名字在下.
          padding: const EdgeInsets.fromLTRB(22, 52, 26, 22),
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFFFFFBF2),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: _ink.withValues(alpha: 0.55), width: 1.2),
            ),
            padding: const EdgeInsets.fromLTRB(6, 6, 6, 4),
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                  decoration: BoxDecoration(
                    color: shell,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: _ink.withValues(alpha: 0.5)),
                  ),
                  child: Text(
                    cart.id.toUpperCase(),
                    style: const TextStyle(fontSize: 8, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: _ink),
                  ),
                ),
                Expanded(
                  child: PetCartridgeSprite(cart: cart, anim: cart.anims[0], size: 84, still: true),
                ),
                const SizedBox(height: 2),
                Text(
                  cart.name,
                  style: TextStyle(fontSize: selected ? 15 : 14, fontWeight: FontWeight.w700, color: _ink),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CartridgeShellPainter extends CustomPainter {
  const _CartridgeShellPainter({required this.shell, required this.selected, required this.depth});

  final Color shell;
  final bool selected;
  final double depth;

  @override
  void paint(Canvas canvas, Size size) {
    // 厚度:壳体向右下错出侧边,先画侧面再画正面.
    const thick = 7.0;
    final front = Rect.fromLTWH(2, 2, size.width - thick - 4, size.height - thick - 4);
    final side = front.translate(thick, thick);
    final rrect = RRect.fromRectAndRadius(front, const Radius.circular(12));

    // 柔和阴影,居中时更深.
    canvas.drawRRect(
      RRect.fromRectAndRadius(side.translate(0, 6), const Radius.circular(12)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.10 + 0.14 * depth)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
    );
    // 侧面(深一档壳色)与正面.
    final sidePaint = Paint()..color = Color.lerp(shell, _ink, 0.22)!;
    canvas.drawRRect(RRect.fromRectAndRadius(side, const Radius.circular(12)), sidePaint);
    canvas.drawRRect(rrect, Paint()..color = shell);
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = selected ? 3 : 2
        ..color = _ink,
    );

    final groove = Paint()..color = Color.lerp(shell, _ink, 0.16)!;
    // 顶部横向椭圆指握凹槽.
    canvas.drawOval(
      Rect.fromCenter(center: Offset(front.center.dx, front.top + 17), width: front.width * 0.52, height: 13),
      groove,
    );
    // 凹槽下方横贯细分隔线.
    canvas.drawLine(
      Offset(front.left + 10, front.top + 32),
      Offset(front.right - 10, front.top + 32),
      Paint()
        ..color = _ink.withValues(alpha: 0.35)
        ..strokeWidth = 1.4,
    );
    // 两侧竖向防滑凸纹.
    final rib = Paint()
      ..color = _ink.withValues(alpha: 0.28)
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    for (var k = 0; k < 4; k++) {
      final y = front.top + 44 + k * 11.0;
      canvas.drawLine(Offset(front.left + 8, y), Offset(front.left + 8, y + 6), rib);
      canvas.drawLine(Offset(front.right - 8, y), Offset(front.right - 8, y + 6), rib);
    }
    // 底部小缺口台阶 + 金手指触点:插进机器的那一排.
    canvas.drawRect(
      Rect.fromLTWH(front.left + 14, front.bottom - 7, 26, 7),
      Paint()..color = Color.lerp(shell, _ink, 0.30)!,
    );
    final pin = Paint()..color = const Color(0xFFF7C948);
    final pinEdge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = _ink.withValues(alpha: 0.55);
    for (var k = 0; k < 8; k++) {
      final x = front.center.dx - 34 + k * 9.0;
      final rect = Rect.fromLTWH(x, front.bottom - 11, 6, 9);
      canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(1.5)), pin);
      canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(1.5)), pinEdge);
    }
    // 四角螺丝.
    for (final c in [
      Offset(front.left + 10, front.top + 10),
      Offset(front.right - 10, front.top + 10),
      Offset(front.left + 10, front.bottom - 18),
      Offset(front.right - 10, front.bottom - 18),
    ]) {
      canvas.drawCircle(c, 3.2, Paint()..color = Color.lerp(shell, _ink, 0.35)!);
      canvas.drawLine(
        c + const Offset(-2, 0),
        c + const Offset(2, 0),
        Paint()
          ..color = _ink.withValues(alpha: 0.6)
          ..strokeWidth = 1,
      );
    }
    if (selected) {
      canvas.drawRRect(
        rrect.inflate(3),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = const Color(0xFFF7C948).withValues(alpha: 0.75),
      );
    }
  }

  @override
  bool shouldRepaint(_CartridgeShellPainter old) =>
      old.shell != shell || old.selected != selected || old.depth != depth;
}
