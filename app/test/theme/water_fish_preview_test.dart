// 水+鱼主题效果图预览:只出图给用户挑,不进正式代码。
// 纯白打底,小手机像素格子小鱼群克制点缀角落;A 淡、B 稍浓两版,
// 每版聊天页/抽屉/空状态三屏。动效设想:转场涟漪扩散、
// 空状态鱼缓游、发送时一圈水纹——静态图只示意落点。
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _water = Color(0xFF5B7A99);
const _waterLight = Color(0xFF9FC3D4);
const _petal = Color(0xFFE3A8BC);
const _ink = Color(0xFF1A1A1A);
const _muted = Color(0xFF767676);

class _PondPainter extends CustomPainter {
  const _PondPainter({required this.strength, this.hero = false});
  final double strength; // 0..1,A=0.45 B=0.85
  final bool hero; // 空状态:大鱼居中

  @override
  void paint(Canvas canvas, Size size) {
    final s = strength;
    // 底部一层极淡水色
    final wash = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.white, _waterLight.withValues(alpha: 0.10 + 0.10 * s)],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, wash);

    void ripples(Offset c, double maxR, int rings) {
      for (var i = 0; i < rings; i++) {
        final r = maxR * (i + 1) / rings;
        final p = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1
          ..color = _water.withValues(alpha: (0.20 - 0.035 * i) * s + 0.02);
        canvas.drawOval(
          Rect.fromCenter(center: c, width: r * 2, height: r * 0.62),
          p,
        );
      }
    }

    void petal(Offset c, double len, double angle, double alpha) {
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(angle);
      final path = Path()
        ..moveTo(0, -len / 2)
        ..quadraticBezierTo(len * 0.42, -len * 0.1, 0, len / 2)
        ..quadraticBezierTo(-len * 0.42, -len * 0.1, 0, -len / 2);
      canvas.drawPath(
        path,
        Paint()..color = _petal.withValues(alpha: alpha * s),
      );
      canvas.restore();
    }

    // 小手机游鱼壁纸形态:像素格子小方块拼的小鱼,灰蓝深浅不一。
    void fish(Offset c, double len, double angle, double alpha) {
      const rows = [
        'X.....XXXX.....',
        '.X..XXXXXXXX...',
        '..XXXXXXXXXXoX.',
        '.X..XXXXXXXX...',
        'X.....XXXX.....',
      ];
      const shades = [
        Color(0xFF2F4858), Color(0xFF5B7A99), Color(0xFF8AA5B8),
        Color(0xFFB9C8D2), Color(0xFF6E7F8D),
      ];
      final cell = len / 15;
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(angle);
      for (var r = 0; r < rows.length; r++) {
        for (var i = 0; i < rows[r].length; i++) {
          final ch = rows[r][i];
          if (ch == '.') continue;
          final col = ch == 'o'
              ? _ink
              : shades[(i * 7 + r * 13) % shades.length];
          canvas.drawRect(
            Rect.fromLTWH((i - 7.5) * cell, (r - 2.5) * cell, cell * 0.82, cell * 0.82),
            Paint()..color = col.withValues(alpha: (0.35 + 0.55 * s) * alpha),
          );
        }
      }
      canvas.restore();
    }

    // 远处小鱼群:一字小横线,同小手机壁纸的 dash 小鱼。
    void school(Offset base, int n, double alpha) {
      for (var i = 0; i < n; i++) {
        final c = base + Offset((i % 4) * 13.0 - (i ~/ 4) * 7, (i ~/ 4) * 11.0 + (i % 3) * 2.5);
        canvas.drawRect(
          Rect.fromCenter(center: c, width: 5.5, height: 1.8),
          Paint()..color = _water.withValues(alpha: 0.4 * s * alpha + 0.05),
        );
      }
    }

    void bubbles(Offset base, int n) {
      for (var i = 0; i < n; i++) {
        final c = base + Offset(math.sin(i * 2.1) * 9, -i * 17.0);
        canvas.drawCircle(
          c,
          2.2 + (i % 3),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.9
            ..color = _water.withValues(alpha: 0.30 * s),
        );
      }
    }

    if (hero) {
      ripples(Offset(size.width / 2, size.height * 0.40), 62, 3);
      fish(Offset(size.width / 2, size.height * 0.36), 58, -0.10, 1);
      fish(Offset(size.width * 0.36, size.height * 0.42), 38, 0.14, 0.75);
      fish(Offset(size.width * 0.64, size.height * 0.43), 30, -0.2, 0.6);
      school(Offset(size.width * 0.30, size.height * 0.27), 8, 0.8);
      petal(Offset(size.width * 0.24, size.height * 0.30), 20, 0.7, 0.55);
      petal(Offset(size.width * 0.78, size.height * 0.46), 15, -0.5, 0.45);
      petal(Offset(size.width * 0.66, size.height * 0.24), 12, 1.2, 0.4);
      bubbles(Offset(size.width * 0.72, size.height * 0.38), 4);
    } else {
      ripples(Offset(size.width * 0.92, size.height * 0.10), 48, 3);
      ripples(Offset(size.width * 0.06, size.height * 0.94), 42, 3);
      fish(Offset(size.width * 0.86, size.height * 0.135), 48, 0.16, 0.9);
      fish(Offset(size.width * 0.13, size.height * 0.90), 38, math.pi - 0.12, 0.7);
      school(Offset(size.width * 0.68, size.height * 0.07), 6, 0.7);
      petal(Offset(size.width * 0.88, size.height * 0.30), 15, 0.6, 0.5);
      petal(Offset(size.width * 0.10, size.height * 0.62), 12, -0.8, 0.4);
      bubbles(Offset(size.width * 0.90, size.height * 0.24), 3);
    }
  }

  @override
  bool shouldRepaint(_PondPainter old) =>
      old.strength != strength || old.hero != hero;
}

// 壁纸水波纹四版:雨落涟漪/溪流等高/折纸水纹/潮汐水位。
// 纯白打底不吵,像素小鱼只在角落与水纹呼应,不压字。
enum _Ripple { rain, stream, origami, tide }

class _RipplePainter extends CustomPainter {
  const _RipplePainter(this.style);
  final _Ripple style;

  @override
  void paint(Canvas canvas, Size size) {
    final wash = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.white, _waterLight.withValues(alpha: 0.14)],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, wash);

    Paint line(double alpha, [double w = 1.1]) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..color = _water.withValues(alpha: alpha);

    void rings(Offset c, double maxR, int n, double a0) {
      for (var i = 0; i < n; i++) {
        final r = maxR * (i + 1) / n;
        canvas.drawOval(
          Rect.fromCenter(center: c, width: r * 2, height: r * 0.58),
          line(a0 * (1 - i / (n + 1))),
        );
      }
      canvas.drawCircle(c, 1.6, Paint()..color = _water.withValues(alpha: a0));
    }

    void fish(Offset c, double len, double angle, double alpha) {
      const rows = [
        'X.....XXXX.....',
        '.X..XXXXXXXX...',
        '..XXXXXXXXXXoX.',
        '.X..XXXXXXXX...',
        'X.....XXXX.....',
      ];
      const shades = [
        Color(0xFF2F4858), Color(0xFF5B7A99), Color(0xFF8AA5B8),
        Color(0xFFB9C8D2), Color(0xFF6E7F8D),
      ];
      final cell = len / 15;
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(angle);
      for (var r = 0; r < rows.length; r++) {
        for (var i = 0; i < rows[r].length; i++) {
          final ch = rows[r][i];
          if (ch == '.') continue;
          final col = ch == 'o' ? _ink : shades[(i * 7 + r * 13) % shades.length];
          canvas.drawRect(
            Rect.fromLTWH((i - 7.5) * cell, (r - 2.5) * cell, cell * 0.82, cell * 0.82),
            Paint()..color = col.withValues(alpha: 0.85 * alpha),
          );
        }
      }
      canvas.restore();
    }

    void school(Offset base, int n, double alpha) {
      for (var i = 0; i < n; i++) {
        final c = base + Offset((i % 4) * 13.0 - (i ~/ 4) * 7, (i ~/ 4) * 11.0 + (i % 3) * 2.5);
        canvas.drawRect(
          Rect.fromCenter(center: c, width: 5.5, height: 1.8),
          Paint()..color = _water.withValues(alpha: 0.35 * alpha),
        );
      }
    }

    void petal(Offset c, double len, double angle, double alpha) {
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(angle);
      final path = Path()
        ..moveTo(0, -len / 2)
        ..quadraticBezierTo(len * 0.42, -len * 0.1, 0, len / 2)
        ..quadraticBezierTo(-len * 0.42, -len * 0.1, 0, -len / 2);
      canvas.drawPath(path, Paint()..color = _petal.withValues(alpha: alpha));
      canvas.restore();
    }

    final w = size.width, h = size.height;
    switch (style) {
      case _Ripple.rain:
        // 雨点落水:大小涟漪错落,越靠边越淡,中部留白给字。
        rings(Offset(w * 0.86, h * 0.12), 54, 4, 0.34);
        rings(Offset(w * 0.14, h * 0.30), 34, 3, 0.22);
        rings(Offset(w * 0.78, h * 0.52), 26, 3, 0.18);
        rings(Offset(w * 0.10, h * 0.88), 62, 4, 0.30);
        rings(Offset(w * 0.58, h * 0.78), 30, 3, 0.16);
        fish(Offset(w * 0.82, h * 0.16), 44, 0.18, 0.95);
        fish(Offset(w * 0.16, h * 0.84), 36, math.pi - 0.1, 0.75);
        school(Offset(w * 0.62, h * 0.06), 6, 0.8);
        petal(Offset(w * 0.90, h * 0.34), 15, 0.6, 0.4);
        petal(Offset(w * 0.08, h * 0.58), 12, -0.8, 0.32);
      case _Ripple.stream:
        // 溪流等高:细波线斜贯全屏像水流地形,鱼顺流向。
        for (var k = 0; k < 11; k++) {
          final y0 = h * (0.04 + k * 0.095);
          final path = Path();
          for (var x = -20.0; x <= w + 20; x += 8) {
            final y = y0 + math.sin(x / 58 + k * 0.9) * 9 + x * 0.05;
            x == -20 ? path.moveTo(x, y) : path.lineTo(x, y);
          }
          canvas.drawPath(path, line(k % 3 == 0 ? 0.20 : 0.10, 1));
        }
        fish(Offset(w * 0.80, h * 0.18), 46, 0.22, 0.95);
        fish(Offset(w * 0.20, h * 0.66), 38, 0.1, 0.8);
        fish(Offset(w * 0.68, h * 0.90), 32, math.pi - 0.15, 0.65);
        school(Offset(w * 0.52, h * 0.40), 8, 0.7);
      case _Ripple.origami:
        // 折纸水纹:多边形同心波纹,与纸飞机同一套折线语言。
        void polyRings(Offset c, double maxR, int n, double a0) {
          for (var i = 0; i < n; i++) {
            final r = maxR * (i + 1) / n;
            final path = Path();
            for (var v = 0; v < 8; v++) {
              final ang = v * math.pi / 4 + 0.2;
              final p = c + Offset(math.cos(ang) * r, math.sin(ang) * r * 0.55);
              v == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
            }
            path.close();
            canvas.drawPath(path, line(a0 * (1 - i / (n + 1))));
          }
        }

        polyRings(Offset(w * 0.84, h * 0.14), 66, 4, 0.36);
        polyRings(Offset(w * 0.12, h * 0.90), 76, 4, 0.32);
        polyRings(Offset(w * 0.16, h * 0.44), 34, 3, 0.18);
        fish(Offset(w * 0.82, h * 0.17), 44, 0.15, 0.95);
        fish(Offset(w * 0.15, h * 0.87), 36, math.pi - 0.12, 0.75);
        school(Offset(w * 0.60, h * 0.06), 6, 0.8);
      case _Ripple.tide:
        // 潮汐水位:底部三层半透水面缓涨,鱼贴水位线游,上部全留白。
        for (var layer = 0; layer < 3; layer++) {
          final baseY = h * (0.80 + layer * 0.065);
          final path = Path()..moveTo(0, h);
          for (var x = 0.0; x <= w; x += 8) {
            final y = baseY + math.sin(x / 52 + layer * 1.7) * 7;
            path.lineTo(x, y);
          }
          path.lineTo(w, h);
          path.close();
          canvas.drawPath(
            path,
            Paint()..color = _waterLight.withValues(alpha: 0.13 + layer * 0.09),
          );
          final edge = Path();
          for (var x = 0.0; x <= w; x += 8) {
            final y = baseY + math.sin(x / 52 + layer * 1.7) * 7;
            x == 0 ? edge.moveTo(x, y) : edge.lineTo(x, y);
          }
          canvas.drawPath(edge, line(0.30 - layer * 0.06));
        }
        rings(Offset(w * 0.86, h * 0.12), 42, 3, 0.24);
        fish(Offset(w * 0.72, h * 0.76), 46, -0.08, 0.95);
        fish(Offset(w * 0.30, h * 0.83), 34, math.pi + 0.06, 0.7);
        school(Offset(w * 0.14, h * 0.70), 8, 0.75);
        petal(Offset(w * 0.88, h * 0.30), 14, 0.6, 0.36);
    }
  }

  @override
  bool shouldRepaint(_RipplePainter old) => old.style != style;
}

TextStyle _t(double size, {FontWeight w = FontWeight.w400, Color c = _ink}) =>
    TextStyle(fontSize: size, fontWeight: w, color: c, fontFamily: 'NotoSansCJK', height: 1.5);

Widget _phone(double strength, Widget child,
    {bool hero = false, CustomPainter? painter}) {
  return Container(
    width: 340,
    height: 700,
    margin: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(36),
      border: Border.all(color: const Color(0xFFE5E5E5)),
      boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 24, offset: Offset(0, 8))],
    ),
    clipBehavior: Clip.antiAlias,
    child: Stack(
      children: [
        Positioned.fill(
            child: CustomPaint(
                painter: painter ?? _PondPainter(strength: strength, hero: hero))),
        child,
      ],
    ),
  );
}

Widget _chat(double s, {CustomPainter? painter}) => _phone(
      s,
      Column(
        children: [
          const SizedBox(height: 26),
          Row(
            children: [
              const SizedBox(width: 18),
              const Icon(Icons.menu, size: 22, color: _ink),
              const Spacer(),
              Container(
                width: 54,
                height: 54,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0xFFEAF2F6),
                ),
                child: const Icon(Icons.waves, size: 26, color: _water),
              ),
              const Spacer(),
              const Icon(Icons.phone_outlined, size: 21, color: _ink),
              const SizedBox(width: 16),
              const Icon(Icons.more_horiz, size: 22, color: _ink),
              const SizedBox(width: 18),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: const Color(0xFFE5E5E5)),
            ),
            child: Text('V4.1 Flash', style: _t(13, w: FontWeight.w600)),
          ),
          const SizedBox(height: 34),
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              margin: const EdgeInsets.only(right: 18, left: 90),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              decoration: BoxDecoration(
                color: const Color(0xFFE7EFF4),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text('老公你看这个主题怎么样', style: _t(15.5)),
            ),
          ),
          const SizedBox(height: 26),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: Text(
              '像一汪清水，鱼在字底下游。\n不吵，留白还是你的。',
              style: _t(16),
            ),
          ),
          const Spacer(),
          Container(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.88),
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: const Color(0xFFE2E8EC)),
            ),
            child: Row(
              children: [
                const Icon(Icons.add, size: 21, color: _muted),
                const SizedBox(width: 12),
                Text('消息', style: _t(15, c: _muted)),
                const Spacer(),
                const Icon(Icons.mic_none, size: 21, color: _muted),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 22),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: const [
                Icon(Icons.chat_bubble, size: 24, color: _water),
                Icon(Icons.crop_square, size: 24, color: _muted),
                Icon(Icons.terminal, size: 24, color: _muted),
                Icon(Icons.refresh, size: 24, color: _muted),
              ],
            ),
          ),
        ],
      ),
      painter: painter,
    );

Widget _drawer(double s) => _phone(
      s,
      Padding(
        padding: const EdgeInsets.fromLTRB(22, 34, 22, 22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('Satoru', style: _t(26, w: FontWeight.w700)),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                  decoration: BoxDecoration(color: _water, borderRadius: BorderRadius.circular(99)),
                  child: Text('Work', style: _t(14, w: FontWeight.w600, c: Colors.white)),
                ),
              ],
            ),
            const SizedBox(height: 26),
            Row(
              children: [
                const Icon(Icons.chat_bubble_outline, size: 21, color: _ink),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('主对话', style: _t(17, w: FontWeight.w600)),
                    Text('ds破甲助手', style: _t(12.5, c: _muted)),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 22),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.82),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFFE5E5E5)),
              ),
              child: Row(
                children: [
                  Text('空间', style: _t(15, w: FontWeight.w600)),
                  const Spacer(),
                  const Icon(Icons.add_circle, size: 22, color: _water),
                ],
              ),
            ),
            const SizedBox(height: 26),
            Text('文件夹', style: _t(13, c: _muted)),
            const SizedBox(height: 14),
            for (final name in ['破甲助手', '破甲测试'])
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Row(
                  children: [
                    const Icon(Icons.folder_outlined, size: 21, color: _ink),
                    const SizedBox(width: 12),
                    Text(name, style: _t(16)),
                  ],
                ),
              ),
            const SizedBox(height: 6),
            Text('今天', style: _t(13, c: _muted)),
            const SizedBox(height: 14),
            for (final name in ['free', '逆向助手', '机器码许可串生成脚本'])
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Text(name, style: _t(16)),
              ),
            const Spacer(),
            Row(
              children: [
                const Icon(Icons.settings_outlined, size: 23, color: _ink),
                const SizedBox(width: 14),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF2F5F7),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text('搜索对话', style: _t(14.5, c: _muted)),
                  ),
                ),
                const SizedBox(width: 14),
                const Icon(Icons.edit_outlined, size: 22, color: _ink),
              ],
            ),
          ],
        ),
      ),
    );

Widget _empty(double s) => _phone(
      s,
      Column(
        children: [
          const SizedBox(height: 300),
          Text('今天聊点什么', style: _t(23, w: FontWeight.w600)),
          const SizedBox(height: 10),
          Text('鱼已经游过来了', style: _t(14, c: _muted)),
          const SizedBox(height: 34),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            children: [
              for (final label in ['写论文', '改 Satoru', '找羊毛', '陪我聊聊'])
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: const Color(0xFFE2E8EC)),
                  ),
                  child: Text(label, style: _t(14)),
                ),
            ],
          ),
          const Spacer(),
          Container(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 34),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.88),
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: const Color(0xFFE2E8EC)),
            ),
            child: Row(
              children: [
                const Icon(Icons.add, size: 21, color: _muted),
                const SizedBox(width: 12),
                Text('消息', style: _t(15, c: _muted)),
                const Spacer(),
                const Icon(Icons.mic_none, size: 21, color: _muted),
              ],
            ),
          ),
        ],
      ),
      hero: true,
    );

Widget _sheet(String label, double s) => ColoredBox(
      color: const Color(0xFFF4F6F7),
      child: Column(
        children: [
          const SizedBox(height: 18),
          Text(label, style: _t(19, w: FontWeight.w700)),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [_chat(s), _drawer(s), _empty(s)],
          ),
          const SizedBox(height: 14),
        ],
      ),
    );

Widget _rippleSheet() => ColoredBox(
      color: const Color(0xFFF4F6F7),
      child: Column(
        children: [
          const SizedBox(height: 18),
          Text('壁纸水波纹四版（像素小鱼保留，纯白不吵）',
              style: _t(19, w: FontWeight.w700)),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final (label, style) in [
                ('1 · 雨落涟漪', _Ripple.rain),
                ('2 · 溪流等高', _Ripple.stream),
                ('3 · 折纸水纹', _Ripple.origami),
                ('4 · 潮汐水位', _Ripple.tide),
              ])
                Column(
                  children: [
                    Text(label, style: _t(16, w: FontWeight.w600)),
                    _chat(0.6, painter: _RipplePainter(style)),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 14),
        ],
      ),
    );

void main() {
  setUpAll(() async {
    final dir = Platform.environment['DSH_TEST_FONT_DIR'] ?? '';
    final loader = FontLoader('NotoSansCJK');
    for (final name in ['NotoSansCJK-Regular.ttc', 'NotoSansCJK-Bold.ttc']) {
      final file = File('$dir/$name');
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        loader.addFont(Future.value(ByteData.view(bytes.buffer)));
      }
    }
    await loader.load();
    final icons = File(
      '${Platform.environment['HOME']}/workspace/flutter-sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
    if (await icons.exists()) {
      final bytes = await icons.readAsBytes();
      final iconLoader = FontLoader('MaterialIcons')
        ..addFont(Future.value(ByteData.view(bytes.buffer)));
      await iconLoader.load();
    }
  });

  for (final (label, strength, file) in [
    ('A · 淡水（小手机像素小鱼，角落轻点）', 0.45, 'water_fish_preview_a.png'),
    ('B · 浅塘（小鱼稍实，水色稍浓）', 0.85, 'water_fish_preview_b.png'),
  ]) {
    testWidgets('water fish preview $file', (tester) async {
      tester.view.physicalSize = const Size(2240, 1600);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(body: _sheet(label, strength)),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await expectLater(find.byType(Scaffold), matchesGoldenFile(file));
    });
  }

  testWidgets('water ripple wallpaper preview', (tester) async {
    tester.view.physicalSize = const Size(2960, 1700);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(body: _rippleSheet()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await expectLater(
        find.byType(Scaffold), matchesGoldenFile('water_ripple_preview.png'));
  });
}
