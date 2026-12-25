// 默认启动画面：信封开屏（复刻小手机 js/48-group-intro.js + css/02-group-intro.css，
// 原版 PACE=0.5，真实时长为时间线一半，总长 9350ms）。Flutter 原生绘制，无 WebView。
//
// 舞台 320 × 640 居中缩放适配屏幕，背景径向渐变铺满全屏。progress 驱动一切，
// 粒子由固定种子伪随机预生成、按各自时间窗算位置，不用 Timer 堆状态。
//
//   0–2800     底部水面淡入，l/o/v/e 字母雨三串依次落水，涟漪 + 小字母水花
//   2800–3350  水面淡出
//   2900–3550  信封浮现（上移、旋转 8°→14°、缩放 .97→1）
//   3500–4100  封口绕顶边 rotateX 0→180 打开
//   3950–4950  信纸升起并展开，信封各片下沉淡出，字屑飘向纸面
//   4650–6500  「因为爱，所以相遇」逐字浮出，轻微摇摆
//   6500–7450  信纸上抬淡出，中文逐字被风吹散（右上约 -28°）
//   6650–7950  FUTURE 六字母先外飘后汇聚成词，笔画碎屑随风汇入
//   8800–9350  FUTURE 上移淡出，整层淡出，结束
//
// 与原版的差异：细噪点用确定性随机小点近似；英文衬线用系统 serif（Georgia 类回退），
// 中文用宋体类回退链；信封保持 14° 倾斜、信纸升起时回正（文字水平可读）。

import 'dart:math' as math;

import 'package:flutter/material.dart';

abstract final class EnvelopeIntro {
  /// 整段时长（原版 18700 × PACE 0.5）。
  static const total = Duration(milliseconds: 9350);

  /// 减少动画时停住的静态帧：信纸展开、文字齐了、信封还剩一点影子。
  static const stillMs = 4900.0;

  static const stageW = 320.0;
  static const stageH = 640.0;
}

/// 确定性伪随机（LCG），保证每帧粒子位置一致、每次启动一致。
class _Rng {
  _Rng(this._s);
  int _s;
  double next() {
    _s = (_s * 1103515245 + 12345) & 0x7fffffff;
    return _s / 0x7fffffff;
  }

  double range(double a, double b) => a + next() * (b - a);
}

double _seg(double t, double a, double b) => ((t - a) / (b - a)).clamp(0.0, 1.0);
double _lerp(double a, double b, double p) => a + (b - a) * p;
const _envCurve = Cubic(0.2, 0.7, 0.2, 1);
const _flapCurve = Cubic(0.5, 0.05, 0.3, 1);

const _serif = 'serif';
const _serifFallback = ['Georgia', 'Playfair Display', 'Times New Roman', 'serif'];
const _song = 'Songti SC';
const _songFallback = ['Noto Serif CJK SC', 'STSong', 'SimSun', 'serif'];

// ---- 预生成粒子（固定种子） ----

class _Drop {
  const _Drop(this.ch, this.x, this.landY, this.start, this.splash);
  final String ch;
  final double x, landY, start;
  final List<({String ch, double vx, double vy, double size, double spin})> splash;
  static const fall = 560.0;
  double get land => start + fall;
}

final _drops = () {
  final rng = _Rng(20261221);
  final drops = <_Drop>[];
  const letters = ['l', 'o', 'v', 'e'];
  const centers = [102.0, 160.0, 218.0];
  const starts = [150.0, 800.0, 1450.0];
  for (var s = 0; s < 3; s++) {
    for (var i = 0; i < 4; i++) {
      final splash = [
        for (var k = 0; k < 4; k++)
          (
            ch: letters[(rng.next() * 4).floor()],
            vx: rng.range(-48, 48),
            vy: rng.range(-78, -40),
            size: rng.range(7, 10),
            spin: rng.range(-2.4, 2.4),
          ),
      ];
      drops.add(
        _Drop(
          letters[i],
          centers[s] + (i - 1.5) * 13 + rng.range(-5, 5),
          467 + rng.range(-6, 6),
          starts[s] + i * 125,
          splash,
        ),
      );
    }
  }
  return drops;
}();

/// 背景细噪点（近似原版 CSS 噪点）。
final _noise = () {
  final rng = _Rng(1127);
  return [
    for (var i = 0; i < 260; i++)
      (
        x: rng.next() * EnvelopeIntro.stageW,
        y: rng.next() * EnvelopeIntro.stageH,
        a: rng.range(0.02, 0.055),
        dark: rng.next() < 0.6,
      ),
  ];
}();

/// 信封口飘向纸面的字屑。
final _dust = () {
  final rng = _Rng(5531);
  const chars = '因为爱所以相遇';
  return [
    for (var i = 0; i < 26; i++)
      (
        ch: chars[(rng.next() * chars.length).floor()],
        start: 4350 + rng.next() * 900,
        dur: rng.range(900, 1400),
        from: Offset(160 + rng.range(-55, 55), 302 + rng.range(-6, 6)),
        to: Offset(160 + rng.range(-52, 52), 222 + rng.range(-42, 42)),
        size: rng.range(6, 8.5),
        sway: rng.range(4, 12),
      ),
  ];
}();

/// 第三幕随风汇入 FUTURE 的笔画碎屑。
final _debris = () {
  final rng = _Rng(90210);
  return [
    for (var i = 0; i < 34; i++)
      (
        start: 6600 + rng.next() * 300,
        dur: rng.range(900, 1150),
        from: Offset(rng.range(10, 230), rng.range(180, 400)),
        to: Offset(160 + rng.range(-88, 88), 322 + rng.range(-16, 16)),
        len: rng.range(3, 8),
        ang: rng.range(-0.9, 0.9),
      ),
  ];
}();

/// 中文逐字散开的参数（方向右上约 -28°，飞 120–200px）。
final _scatter = () {
  final rng = _Rng(31415);
  return [
    for (var i = 0; i < 8; i++)
      (dist: rng.range(120, 200), ang: -28 * math.pi / 180 + rng.range(-0.16, 0.16), spin: rng.range(-1.3, 1.3)),
  ];
}();

/// FUTURE 每字母汇聚前的外飘偏移。
final _futureFrom = () {
  final rng = _Rng(27182);
  return [for (var i = 0; i < 6; i++) (off: Offset(rng.range(-95, 95), rng.range(-70, 60)), rot: rng.range(-0.7, 0.7))];
}();

const _lines = ['因为爱，', '所以相遇'];
const _future = 'FUTURE';

class EnvelopeIntroPainter extends CustomPainter {
  EnvelopeIntroPainter({required this.progress}) : super(repaint: progress);

  /// 减少动画的静态帧。
  EnvelopeIntroPainter.still() : progress = const AlwaysStoppedAnimation(EnvelopeIntro.stillMs / 9350);

  final Animation<double> progress;

  // TextPainter 缓存：按字/字号/颜色/量化 alpha，避免每帧重排版。
  static final _textCache = <String, TextPainter>{};

  static TextPainter _glyph(String ch, double size, Color color, {bool song = false, double spacing = 0}) {
    final key = '$ch|$size|${color.toARGB32()}|$song|$spacing';
    return _textCache.putIfAbsent(key, () {
      final tp = TextPainter(
        text: TextSpan(
          text: ch,
          style: TextStyle(
            fontFamily: song ? _song : _serif,
            fontFamilyFallback: song ? _songFallback : _serifFallback,
            fontSize: size,
            letterSpacing: spacing,
            color: color,
            height: 1,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      return tp;
    });
  }

  void _drawGlyph(
    Canvas canvas,
    String ch,
    Offset center,
    double size,
    Color color, {
    bool song = false,
    double rot = 0,
    double scale = 1,
  }) {
    if (color.a <= 0.003) return;
    final tp = _glyph(ch, size, color, song: song);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    if (rot != 0) canvas.rotate(rot);
    if (scale != 1) canvas.scale(scale);
    tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.value.clamp(0.0, 1.0) * EnvelopeIntro.total.inMilliseconds;
    final global = 1 - _seg(t, 8800, 9350);
    if (global <= 0) return;
    if (global < 1) {
      canvas.saveLayer(Offset.zero & size, Paint()..color = Colors.black.withValues(alpha: global));
    }
    _paintScene(canvas, size, t);
    if (global < 1) canvas.restore();
  }

  void _paintScene(Canvas canvas, Size size, double t) {
    // 背景：径向渐变中心偏上，铺满全屏。
    final bgRect = Offset.zero & size;
    canvas.drawRect(
      bgRect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, -0.35),
          radius: 1.15,
          colors: const [Color(0xFFFAFAF6), Color(0xFFF3F3EE), Color(0xFFE5E9E9)],
          stops: const [0, 0.58, 1],
        ).createShader(bgRect),
    );

    // 舞台 320×640 居中缩放。
    final scale = math.min(size.width / EnvelopeIntro.stageW, size.height / EnvelopeIntro.stageH);
    canvas.save();
    canvas.translate((size.width - EnvelopeIntro.stageW * scale) / 2, (size.height - EnvelopeIntro.stageH * scale) / 2);
    canvas.scale(scale);

    // 噪点。
    final noisePaint = Paint();
    for (final n in _noise) {
      noisePaint.color = (n.dark ? const Color(0xFF445463) : Colors.white).withValues(alpha: n.a);
      canvas.drawCircle(Offset(n.x, n.y), 0.7, noisePaint);
    }

    _paintWaterAndRain(canvas, t);
    _paintEnvelopeAndLetter(canvas, t);
    _paintFuture(canvas, t);

    canvas.restore();
  }

  // ---- 第一幕：水面 + 字母雨 ----

  void _paintWaterAndRain(Canvas canvas, double t) {
    final waterIn = Curves.easeOut.transform(_seg(t, 0, 700));
    final waterOut = 1 - _seg(t, 2800, 3350);
    final waterA = waterIn * waterOut;
    if (waterA > 0.003) {
      final rect = Rect.fromCenter(center: const Offset(160, 467), width: 262, height: 54);
      canvas.drawOval(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: [
              const Color(0xFFC2D3E0).withValues(alpha: 0.85 * waterA),
              const Color(0xFFC2D3E0).withValues(alpha: 0.45 * waterA),
              const Color(0xFFC2D3E0).withValues(alpha: 0),
            ],
            stops: const [0, 0.55, 1],
          ).createShader(rect),
      );
    }
    if (t > 3600) return;

    for (final d in _drops) {
      // 下落。
      final p = _seg(t, d.start, d.land);
      if (p > 0 && p < 1) {
        final y = _lerp(-24, d.landY, math.pow(p, 1.55).toDouble());
        final a = math.min(1.0, p / 0.15) * 0.92;
        // 细尾线。
        canvas.drawLine(
          Offset(d.x, y - 34),
          Offset(d.x, y - 11),
          Paint()
            ..strokeWidth = 0.8
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                const Color(0xFF566B7E).withValues(alpha: 0),
                const Color(0xFF566B7E).withValues(alpha: 0.45 * a),
              ],
            ).createShader(Rect.fromLTWH(d.x - 1, y - 34, 2, 23)),
        );
        _drawGlyph(canvas, d.ch, Offset(d.x, y), 13, const Color(0xFF566B7E).withValues(alpha: a));
      }
      // 落水涟漪 + 水花。
      final rp = _seg(t, d.land, d.land + 780);
      if (rp > 0 && rp < 1) {
        final e = Curves.easeOut.transform(rp);
        final rx = _lerp(6, 36, e);
        final ry = rx * _lerp(0.34, 0.17, e);
        canvas.drawOval(
          Rect.fromCenter(center: Offset(d.x, d.landY), width: rx * 2, height: ry * 2),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = const Color(0xFF6888A4).withValues(alpha: 0.55 * (1 - rp) * waterOut),
        );
      }
      final sp = _seg(t, d.land, d.land + 540);
      if (sp > 0 && sp < 1) {
        for (final s in d.splash) {
          final pos = Offset(d.x + s.vx * sp, d.landY + s.vy * sp + 105 * sp * sp);
          _drawGlyph(
            canvas,
            s.ch,
            pos,
            s.size,
            const Color(0xFF566B7E).withValues(alpha: 0.8 * (1 - sp) * waterOut),
            rot: s.spin * sp,
          );
        }
      }
    }
  }

  // ---- 第二幕：信封 + 信纸 + 中文 ----

  void _paintEnvelopeAndLetter(Canvas canvas, double t) {
    if (t < 2850 || t > 7600) return;
    const center = Offset(160, 330);

    // 信封浮现。
    final enter = _envCurve.transform(_seg(t, 2900, 3550));
    final envAlphaIn = _seg(t, 2900, 3300);
    // 信封下沉淡出（信纸展开时）。
    final sink = Curves.easeInOut.transform(_seg(t, 4300, 4950));
    final envAlpha = envAlphaIn * (1 - sink);
    final envDy = _lerp(22, 0, enter) + 28 * sink;
    final envRot = _lerp(8, 14, enter) * math.pi / 180;
    final envScale = _lerp(0.97, 1, enter);

    // 信纸：升起 + 展开。
    final rise = Curves.easeOut.transform(_seg(t, 3950, 4500));
    final unfold = Curves.easeInOut.transform(_seg(t, 4300, 4950));
    final letterDy = t < 4300 ? _lerp(10, -59, rise) : _lerp(-59, -67, unfold);
    final letterSy = _lerp(0.42, 1, unfold);
    // 信纸回正：随升起从信封倾角转到水平。
    final letterRot = envRot * (1 - Curves.easeOut.transform(_seg(t, 3950, 4700)));
    // 第三幕信纸上抬淡出。
    final paperOut = _seg(t, 6500, 7200);
    final paperAlpha = 1 - paperOut;
    final paperLift = -20 * Curves.easeOut.transform(paperOut);

    // 封口打开角。
    final flapP = _flapCurve.transform(_seg(t, 3500, 4100));
    final flapAngle = flapP * math.pi; // 0 → 180°

    canvas.save();
    canvas.translate(center.dx, center.dy);

    // 柔影。
    if (envAlpha > 0.003) {
      final shadowRect = Rect.fromCenter(center: Offset(0, 60 + envDy), width: 150, height: 22);
      canvas.drawOval(
        shadowRect,
        Paint()
          ..shader = RadialGradient(
            colors: [
              const Color(0xFF8C7C60).withValues(alpha: 0.20 * envAlpha),
              const Color(0xFF8C7C60).withValues(alpha: 0),
            ],
          ).createShader(shadowRect),
      );
    }

    // 打开后的封口在信封背面（先画）。
    if (envAlpha > 0.003 && flapAngle > math.pi / 2) {
      _paintFlap(canvas, flapAngle, envDy, envRot, envScale, envAlpha, inner: true);
    }

    // 信封背面。
    if (envAlpha > 0.003) {
      canvas.save();
      canvas.translate(0, envDy);
      canvas.rotate(envRot);
      canvas.scale(envScale);
      final rect = RRect.fromRectAndRadius(const Rect.fromLTWH(-75, -50, 150, 100), const Radius.circular(6));
      canvas.drawRRect(
        rect,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFE2D9C5), Color(0xFFEBE4D3)],
          ).createShader(const Rect.fromLTWH(-75, -50, 150, 100)),
      );
      canvas.restore();
    }

    // 信纸（背面与口袋之间）。
    if (t >= 3500 && paperAlpha > 0.003) {
      canvas.save();
      canvas.translate(0, letterDy + paperLift);
      canvas.rotate(letterRot);
      canvas.scale(1, letterSy);
      final rect = RRect.fromRectAndRadius(const Rect.fromLTWH(-67, -84, 134, 168), const Radius.circular(4));
      if (rise > 0) {
        canvas.drawRRect(
          rect.shift(const Offset(0, 3)),
          Paint()
            ..color = const Color(0xFF8C7C60).withValues(alpha: 0.16 * paperAlpha * rise)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
        );
      }
      canvas.drawRRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              const Color(0xFFFEFCF7).withValues(alpha: paperAlpha),
              const Color(0xFFFAF7EF).withValues(alpha: paperAlpha),
            ],
          ).createShader(const Rect.fromLTWH(-67, -84, 134, 168)),
      );
      // 两条折痕。
      final crease = Paint()
        ..strokeWidth = 0.8
        ..color = const Color(0xFFD8CFBA).withValues(alpha: 0.55 * paperAlpha);
      canvas.drawLine(const Offset(-60, -28), const Offset(60, -28), crease);
      canvas.drawLine(const Offset(-60, 28), const Offset(60, 28), crease);
      canvas.restore();
    }

    // 口袋三片（盖住信纸下部）。
    if (envAlpha > 0.003) {
      canvas.save();
      canvas.translate(0, envDy);
      canvas.rotate(envRot);
      canvas.scale(envScale);
      canvas.clipRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-75, -50, 150, 100), const Radius.circular(6)));
      final stroke = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = const Color(0xFF8C7C60).withValues(alpha: 0.28 * envAlpha);
      void piece(List<Offset> pts, Color color) {
        final path = Path()..moveTo(pts.first.dx, pts.first.dy);
        for (final p in pts.skip(1)) {
          path.lineTo(p.dx, p.dy);
        }
        path.close();
        canvas.drawPath(path, Paint()..color = color.withValues(alpha: envAlpha));
        canvas.drawPath(path, stroke);
      }

      piece([const Offset(-75, -50), const Offset(-75, 50), const Offset(0, 4)], const Color(0xFFF1EBDC));
      piece([const Offset(75, -50), const Offset(75, 50), const Offset(0, 4)], const Color(0xFFEEE7D8));
      piece([const Offset(-75, 50), const Offset(75, 50), const Offset(0, -4)], const Color(0xFFF8F4EA));
      canvas.restore();
    }

    // 未打开的封口在最前面。
    if (envAlpha > 0.003 && flapAngle <= math.pi / 2) {
      _paintFlap(canvas, flapAngle, envDy, envRot, envScale, envAlpha, inner: false);
    }

    canvas.restore();

    // 字屑：从信封口飘向纸面。
    for (final d in _dust) {
      final p = _seg(t, d.start, d.start + d.dur);
      if (p <= 0 || p >= 1) continue;
      final e = Curves.easeInOut.transform(p);
      final pos =
          Offset.lerp(d.from, d.to, e)! +
          Offset(math.sin(p * math.pi * 2) * d.sway * (1 - p), -math.sin(p * math.pi) * 14);
      _drawGlyph(
        canvas,
        d.ch,
        pos,
        d.size,
        const Color(0xFF8C7C60).withValues(alpha: 0.38 * math.sin(p * math.pi)),
        song: true,
        rot: (p - 0.5) * 0.8,
      );
    }

    _paintChinese(canvas, t, center, letterDy + paperLift);
  }

  void _paintFlap(
    Canvas canvas,
    double angle,
    double envDy,
    double envRot,
    double envScale,
    double alpha, {
    required bool inner,
  }) {
    canvas.save();
    canvas.translate(0, envDy);
    canvas.rotate(envRot);
    canvas.scale(envScale);
    // 绕顶边（y=-50）rotateX 的投影：尖端 y = -50 + 64·cos(angle)，带一点透视横向扩张。
    final tipY = -50 + 64 * math.cos(angle);
    final widen = 1 + 0.045 * math.sin(angle);
    final path = Path()
      ..moveTo(-75 * widen, -50)
      ..lineTo(75 * widen, -50)
      ..lineTo(0, tipY)
      ..close();
    final colors = inner
        ? [const Color(0xFFDDD3BD), const Color(0xFFE8E0CD)]
        : [const Color(0xFFFAF7EE), const Color(0xFFF3EEDF)];
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            colors[0].withValues(alpha: alpha),
            colors[1].withValues(alpha: alpha),
          ],
        ).createShader(Rect.fromLTRB(-75, math.min(-50, tipY), 75, math.max(-50, tipY))),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = const Color(0xFF8C7C60).withValues(alpha: 0.30 * alpha),
    );
    canvas.restore();
  }

  void _paintChinese(Canvas canvas, double t, Offset center, double letterDy) {
    if (t < 4600 || t > 7600) return;
    const size = 17.0;
    const spacing = size * 0.16;
    final letterCenterY = center.dy + letterDy;
    var idx = 0;
    for (var line = 0; line < 2; line++) {
      final chars = _lines[line].split('');
      final widths = [for (final c in chars) _glyph(c, size, Colors.black, song: true).width];
      final totalW = widths.fold(0.0, (a, b) => a + b) + spacing * (chars.length - 1);
      var x = center.dx - totalW / 2;
      final y = letterCenterY + (line == 0 ? -40 : -13);
      for (var i = 0; i < chars.length; i++, idx++) {
        final charCenter = Offset(x + widths[i] / 2, y);
        x += widths[i] + spacing;
        // 逐字浮出。
        final appear = Curves.easeOut.transform(_seg(t, 4650 + idx * 45, 4650 + idx * 45 + 460));
        if (appear <= 0) continue;
        var pos = charCenter + Offset(0, 8 * (1 - appear));
        var rot = (idx.isEven ? 1 : -1) * 0.10 * (1 - appear);
        var scale = _lerp(0.8, 1, appear);
        var alpha = appear;
        // 轻微摇摆（1.7s 往返，逐字相位差）。
        if (t > 5150 && t < 6500) {
          final phase = (t - 5150) / 1700 * 2 * math.pi + idx * 0.7;
          pos += Offset(math.sin(phase) * 1.5, math.cos(phase * 0.9) * 1.1);
          rot += math.sin(phase) * 0.6 * math.pi / 180;
        }
        // 被风吹散：右上约 -28°，950ms，逐字错开。
        final blow = _seg(t, 6500 + idx * 35, 6500 + idx * 35 + 950);
        if (blow > 0) {
          final e = Curves.easeOut.transform(blow);
          final s = _scatter[idx];
          pos += Offset(math.cos(s.ang), math.sin(s.ang)) * (s.dist * e);
          rot += s.spin * e;
          scale *= _lerp(1, 0.9, e);
          alpha *= 1 - blow;
        }
        _drawGlyph(
          canvas,
          chars[i],
          pos,
          size,
          const Color(0xFF445463).withValues(alpha: alpha.clamp(0.0, 1.0)),
          song: true,
          rot: rot,
          scale: scale,
        );
      }
    }
  }

  // ---- 第三幕：FUTURE 汇聚 ----

  void _paintFuture(Canvas canvas, double t) {
    if (t < 6600) return;
    const size = 38.0;
    const spacing = size * 0.24;
    final chars = _future.split('');
    final widths = [for (final c in chars) _glyph(c, size, Colors.black).width];
    final totalW = widths.fold(0.0, (a, b) => a + b) + spacing * (chars.length - 1);
    var x = 160 - totalW / 2;
    final leave = Curves.easeInOut.transform(_seg(t, 8800, 9350));
    for (var i = 0; i < chars.length; i++) {
      final target = Offset(x + widths[i] / 2, 322 - 8 * leave);
      x += widths[i] + spacing;
      final p = _seg(t, 6650 + i * 60, 6650 + i * 60 + 1150);
      if (p <= 0) continue;
      final from = _futureFrom[i];
      // 先外飘（前 30%）后汇入。
      final Offset pos;
      if (p < 0.3) {
        final e = Curves.easeOut.transform(p / 0.3);
        pos = target + from.off * _lerp(0.82, 1.18, e);
      } else {
        final e = Curves.easeInOut.transform((p - 0.3) / 0.7);
        pos = target + from.off * 1.18 * (1 - e);
      }
      final alpha = math.min(1.0, p / 0.25) * (1 - leave);
      _drawGlyph(
        canvas,
        chars[i],
        pos,
        size,
        const Color(0xFF44566A).withValues(alpha: alpha.clamp(0.0, 1.0)),
        rot: from.rot * (1 - Curves.easeInOut.transform(p)),
        scale: _lerp(0.32, 1, Curves.easeOut.transform(p)),
      );
    }

    // 笔画碎屑随风汇入。
    final stroke = Paint()
      ..strokeWidth = 1.1
      ..strokeCap = StrokeCap.round;
    for (final d in _debris) {
      final p = _seg(t, d.start, d.start + d.dur);
      if (p <= 0 || p >= 1) continue;
      final e = Curves.easeInOut.transform(p);
      final pos = Offset.lerp(d.from, d.to, e)! + Offset(0, -math.sin(p * math.pi) * 18);
      stroke.color = const Color(0xFF44566A).withValues(alpha: 0.5 * math.sin(p * math.pi) * (1 - leave));
      final dir = Offset(math.cos(d.ang), math.sin(d.ang)) * (d.len / 2);
      canvas.drawLine(pos - dir, pos + dir, stroke);
    }
  }

  @override
  bool shouldRepaint(EnvelopeIntroPainter old) => old.progress != progress;
}
