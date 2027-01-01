// 长文折成一封信:跟长图纸飞机一套——折面蓝灰、透明底、字数胶囊。
// 信封面露标题与前两行,点开像拆信:封口翻起、信纸展开全文,收起折回。
// AI 长回复、工具输出、用户自己发的超长全文都折同一封,由调用方决定折不折。
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../common/pressable.dart';
import '../../theme/theme.dart';

/// 超过一屏才折:按手机阅读列估折行(约 24 字一行、30 行一屏),
/// 或非空白字数过 900。估算只决定折不折,不截断任何内容。
bool shouldFoldLongText(String text) {
  var chars = 0;
  var lines = 0;
  for (final line in text.split('\n')) {
    final trimmed = line.trim();
    chars += trimmed.replaceAll(RegExp(r'\s'), '').runes.length;
    lines += trimmed.isEmpty ? 1 : (trimmed.runes.length / 24).ceil();
  }
  return chars > 900 || lines > 30;
}

/// 信封面上的标题与预览:首个标题行(或首行)作标题,其后两行作预览。
({String title, String preview, int chars}) longTextEnvelopeFace(String text) {
  String clean(String line) => line
      .replaceAll(RegExp(r'^\s{0,3}#{1,6}\s+'), '')
      .replaceAll(RegExp(r'^\s*[-*+>]\s+'), '')
      .replaceAll(RegExp(r'[*_`~]'), '')
      .trim();
  final lines = [
    for (final line in text.split('\n'))
      if (clean(line).isNotEmpty) clean(line),
  ];
  final chars = text.replaceAll(RegExp(r'\s'), '').runes.length;
  if (lines.isEmpty) return (title: '长文', preview: '', chars: chars);
  return (title: lines.first, preview: lines.skip(1).take(2).join(' '), chars: chars);
}

String _count(int n) {
  final s = '$n';
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return buf.toString();
}

/// 一封折好的长文。点信封拆开看全文([child] 是全文渲染,缺省纯文本),
/// 点「收起」折回信封。展开状态只在本组件内,滚走重建回到折叠。
enum LongTextEnvelopeStyle { quiet, fold }

class LongTextEnvelope extends StatefulWidget {
  const LongTextEnvelope({
    super.key,
    required this.text,
    this.child,
    this.initiallyExpanded = false,
    this.style = LongTextEnvelopeStyle.quiet,
    this.label = '长文',
    this.onLongPress,
  });

  final LongTextEnvelopeStyle style;

  /// 信封页脚与读屏里的称呼,分清谁发的(如用户长文「我发的长文」)。
  final String label;

  /// 长按信封(用户消息的复制/编辑/转发菜单);null = 不接长按。
  final VoidCallback? onLongPress;

  /// 全文原文:算标题、预览与字数。
  final String text;

  /// 展开后的全文渲染(Markdown / 工具输出井);null 时按纯文本排。
  final Widget? child;

  final bool initiallyExpanded;

  @override
  State<LongTextEnvelope> createState() => _LongTextEnvelopeState();
}

class _LongTextEnvelopeState extends State<LongTextEnvelope> with SingleTickerProviderStateMixin {
  late bool _open = widget.initiallyExpanded;
  bool _opening = false;
  late final AnimationController _tear = AnimationController(vsync: this, duration: const Duration(milliseconds: 720));

  @override
  void dispose() {
    _tear.dispose();
    super.dispose();
  }

  Future<void> _tearOpen() async {
    if (_opening) return;
    if (AppMotion.reduced(context)) { setState(() => _open = true); return; }
    setState(() => _opening = true);
    await _tear.forward(from: 0);
    if (!mounted) return;
    setState(() {
      _open = true;
      _opening = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final face = longTextEnvelopeFace(widget.text);
    final duration = AppMotion.of(context, AppMotion.collapse);
    if (_opening) return _tearing(context, face);
    return AnimatedSize(
      duration: duration,
      curve: AppMotion.collapseCurve,
      alignment: Alignment.topLeft,
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: AppMotion.enter,
        switchOutCurve: AppMotion.exit,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween(begin: const Offset(0, 0.04), end: Offset.zero).animate(animation),
            child: child,
          ),
        ),
        child: _open ? _letter(context, face) : _envelope(context, face),
      ),
    );
  }

  // 撕信三段:封口翻起(0-.45)→信纸弹簧升起(.3-.85)→信封淡出(.7-1)。
  Widget _tearing(BuildContext context, ({String title, String preview, int chars}) face) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AnimatedBuilder(
      animation: _tear,
      builder: (context, _) {
        final t = _tear.value;
        final flap = Curves.easeInOut.transform((t / 0.45).clamp(0.0, 1.0));
        final rise = Curves.elasticOut.transform(((t - 0.3) / 0.55).clamp(0.0, 1.0));
        final fade = 1 - ((t - 0.7) / 0.3).clamp(0.0, 1.0);
        return SizedBox(
          height: 164 + 70 * rise,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: 14,
                right: 14,
                top: 54 - 62 * rise,
                height: 150,
                child: Opacity(
                  opacity: (0.25 + 0.75 * rise).clamp(0.0, 1.0),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
                    decoration: ShapeDecoration(
                      color: dark ? const Color(0xFF2E2A22) : Colors.white,
                      shape: Squircle.border(AppShape.md),
                      shadows: AppShadow.card(scheme.primary, dark: dark),
                    ),
                    child: Text(
                      face.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: scheme.onSurface, fontSize: 14, fontWeight: FontWeight.w600, height: 1.5),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Opacity(opacity: fade, child: _envelopeBody(context, face)),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 120,
                height: 44,
                child: Opacity(
                  opacity: fade,
                  child: Transform(
                    alignment: Alignment.topCenter,
                    transform: Matrix4.identity()
                      ..setEntry(3, 2, 0.0016)
                      ..rotateX(-math.pi * 0.92 * flap),
                    child: CustomPaint(
                      painter: _EnvelopeFolds(scheme.primary, dark: dark, style: widget.style),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _envelope(BuildContext context, ({String title, String preview, int chars}) face) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = Color.lerp(scheme.primary, Colors.black, dark ? 0.2 : 0.55)!;
    return Pressable(
      key: const ValueKey('long-text-envelope'),
      onTap: _tearOpen,
      onLongPress: widget.onLongPress,
      semanticLabel: '${widget.label}一封，${face.title}，共 ${_count(face.chars)} 字，点开拆信',
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Container(
          height: 164,
          decoration: ShapeDecoration(
            color: dark ? const Color(0xFF26221B) : const Color(0xFFFFFDF6),
            shape: Squircle.border(AppShape.lg),
            shadows: AppShadow.card(ink, dark: dark),
          ),
          child: Squircle.clip(
            radius: AppShape.lg,
            child: Stack(
              fit: StackFit.expand,
              children: [
                CustomPaint(
                  painter: _EnvelopeFolds(scheme.primary, dark: dark, style: widget.style),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 56, 24, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 字层级克制:标题只比正文重一档,预览退后,页脚统一小字。
                      Text(
                        face.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: scheme.onSurface.withValues(alpha: 0.9),
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          height: 1.35,
                          letterSpacing: 0.3,
                        ),
                      ),
                      if (face.preview.isNotEmpty) ...[
                        const SizedBox(height: 7),
                        Text(
                          face.preview,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: scheme.onSurfaceVariant.withValues(alpha: 0.78),
                            fontSize: 12.5,
                            height: 1.6,
                            letterSpacing: 0.2,
                          ),
                        ),
                      ],
                      const Spacer(),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Text(
                            '${widget.label} · ${_count(face.chars)} 字',
                            style: AppType.tabular(
                              TextStyle(
                                color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
                                fontSize: 11.5,
                                height: 1,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ),
                          const Spacer(),
                          Text(
                            '拆开',
                            style: TextStyle(
                              color: scheme.primary.withValues(alpha: 0.75),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              height: 1,
                              letterSpacing: 0.4,
                            ),
                          ),
                          Text(
                            ' ›',
                            style: TextStyle(
                              color: scheme.primary.withValues(alpha: 0.75),
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              height: 1,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _envelopeBody(BuildContext context, ({String title, String preview, int chars}) face) =>
      IgnorePointer(child: _envelope(context, face));

  Widget _letter(BuildContext context, ({String title, String preview, int chars}) face) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = Color.lerp(scheme.primary, Colors.black, dark ? 0.2 : 0.55)!;
    return Container(
      key: const ValueKey('long-text-letter'),
      width: double.infinity,
      decoration: ShapeDecoration(
        color: dark ? const Color(0xFF26221B) : const Color(0xFFFFFDF6),
        shape: Squircle.border(AppShape.lg),
        shadows: AppShadow.card(ink, dark: dark),
      ),
      child: Squircle.clip(
        radius: AppShape.lg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 翻起的封口:一条蓝灰折面压在信纸顶上,和纸飞机同色。
            SizedBox(
              height: 26,
              child: CustomPaint(painter: _OpenFlap(scheme.primary, dark: dark)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 8),
              child:
                  widget.child ??
                  SelectableText(
                    widget.text.trim(),
                    style: TextStyle(color: scheme.onSurface, fontSize: 15, height: 1.65),
                  ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
                child: Pressable(
                  onTap: () => setState(() => _open = false),
                  semanticLabel: '收起，折回信封',
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: ShapeDecoration(color: scheme.surface.withValues(alpha: 0.88), shape: AppShape.pill),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '收起 · ${_count(face.chars)} 字',
                          style: AppType.tabular(
                            TextStyle(
                              color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              height: 1,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                        Text(
                          ' ⌃',
                          style: TextStyle(
                            color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            height: 1,
                          ),
                        ),
                      ],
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

/// 信封折面,做减法:quiet 只一条浅蓝灰封口折面;fold 只左上一道斜折。
/// 不画火漆、邮票、侧折线——跟纸飞机一样只留折痕本身。
class _EnvelopeFolds extends CustomPainter {
  const _EnvelopeFolds(this.accent, {required this.dark, required this.style});

  final Color accent;
  final bool dark;
  final LongTextEnvelopeStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    final shadow = Color.lerp(const Color(0xFF5B7A99), accent, 0.06)!;
    if (style == LongTextEnvelopeStyle.fold) {
      // 左上斜折:一道蓝灰折面切过左上角,余下全是留白。
      final fold = Path()
        ..moveTo(0, 0)
        ..lineTo(86, 0)
        ..lineTo(0, 64)
        ..close();
      canvas.drawPath(fold, Paint()..color = shadow.withValues(alpha: dark ? 0.42 : 0.30));
      canvas.drawLine(
        const Offset(86, 0),
        const Offset(0, 64),
        Paint()
          ..color = shadow.withValues(alpha: dark ? 0.55 : 0.45)
          ..strokeWidth = 1.1,
      );
      return;
    }
    // quiet:浅封口,尖只到 44,不压标题。
    final tip = Offset(size.width / 2, 44);
    final flap = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(tip.dx, tip.dy)
      ..close();
    canvas.drawPath(
      flap,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            shadow.withValues(alpha: dark ? 0.30 : 0.18),
            shadow.withValues(alpha: dark ? 0.44 : 0.32),
          ],
        ).createShader(flap.getBounds()),
    );
    final crease = Paint()
      ..color = shadow.withValues(alpha: dark ? 0.5 : 0.4)
      ..strokeWidth = 1.1
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset.zero, tip, crease);
    canvas.drawLine(Offset(size.width, 0), tip, crease);
  }

  @override
  bool shouldRepaint(_EnvelopeFolds old) => old.accent != accent || old.dark != dark || old.style != style;
}

/// 展开后翻起的封口:顶上一条蓝灰折面,尖朝下收进信纸。
class _OpenFlap extends CustomPainter {
  const _OpenFlap(this.accent, {required this.dark});

  final Color accent;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final shadow = Color.lerp(const Color(0xFF5B7A99), accent, 0.06)!;
    final flap = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width / 2, size.height)
      ..close();
    canvas.drawPath(
      flap,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            shadow.withValues(alpha: dark ? 0.30 : 0.16),
            shadow.withValues(alpha: dark ? 0.44 : 0.30),
          ],
        ).createShader(flap.getBounds()),
    );
    final crease = Paint()
      ..color = shadow.withValues(alpha: dark ? 0.5 : 0.4)
      ..strokeWidth = 1.1;
    canvas.drawLine(Offset.zero, Offset(size.width / 2, size.height), crease);
    canvas.drawLine(Offset(size.width, 0), Offset(size.width / 2, size.height), crease);
  }

  @override
  bool shouldRepaint(_OpenFlap old) => old.accent != accent || old.dark != dark;
}
