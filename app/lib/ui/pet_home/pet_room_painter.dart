import 'package:flutter/material.dart';

/// 屏内房间背景:照小手机 js/88-group-tamroom.js 的 drawBG(190×190 坐标)
/// 静态移植——墙/窗/窗帘/挂画/地板/沙发(夜里换床)/落地灯/绿植/地毯,
/// 时段配色照它的 PER 表.房间行为层(走动/追球/吃食动画/闲聊)未全量,
/// 这里只画背景,宠物本体由页面摆在房间里.
enum PetRoomPhase { day, golden, dim, night }

/// 照小手机 js/82 phaseFor:白天 6–17、黄昏金光 17–19、19–22 渐暗、
/// 夜里 22–6 睡觉.golden 为金光强度 0..1,night 为夜幕强度 0..1.
({PetRoomPhase phase, double golden, double night, bool sleeping}) petRoomPhaseFor(DateTime now) {
  final h = now.hour + now.minute / 60;
  if (h >= 22 || h < 6) return (phase: PetRoomPhase.night, golden: 0, night: 1, sleeping: true);
  if (h >= 17 && h < 19) {
    final g = h < 17.5 ? (h - 17) / 0.5 : (h <= 18.5 ? 1.0 : (19 - h) / 0.5);
    return (phase: PetRoomPhase.golden, golden: g, night: 0, sleeping: false);
  }
  if (h >= 19) return (phase: PetRoomPhase.dim, golden: 0, night: (h - 19) / 3, sleeping: false);
  return (phase: PetRoomPhase.day, golden: 0, night: 0, sleeping: false);
}

class _Per {
  const _Per(
    this.wall,
    this.wall2,
    this.rail,
    this.floor,
    this.floor2,
    this.sky1,
    this.sky2,
    this.curt,
    this.sofa,
    this.sofa2,
    this.sofa3,
    this.wallStripe,
    this.wall2Rect,
    this.sillLine,
    this.floorLine,
    this.curtLight,
    this.curtDark,
  );
  final Color wall, wall2, rail, floor, floor2, sky1, sky2, curt, sofa, sofa2, sofa3;
  final Color wallStripe, wall2Rect, sillLine, floorLine, curtLight, curtDark;
}

const _pers = <PetRoomPhase, _Per>{
  PetRoomPhase.day: _Per(
    Color(0xFFfbe9d6),
    Color(0xFFf3d2b4),
    Color(0xFFfff7ec),
    Color(0xFFe5b47c),
    Color(0xFFd4a068),
    Color(0xFF9fd8f6),
    Color(0xFFd4f0fd),
    Color(0xFFf5a9bb),
    Color(0xFF7fc8b2),
    Color(0xFF5ea792),
    Color(0xFFa6e0cd),
    Color(0xFFfcf1e4),
    Color(0xFFf5dac2),
    Color(0xFFd6b99e),
    Color(0xFFaa8053),
    Color(0xFFf9c7d3),
    Color(0xFFd391a1),
  ),
  PetRoomPhase.golden: _Per(
    Color(0xFFf6d5c6),
    Color(0xFFe8b8a6),
    Color(0xFFffe8da),
    Color(0xFFd9a070),
    Color(0xFFc38a5c),
    Color(0xFFf58f7a),
    Color(0xFFffc99c),
    Color(0xFFe98aa4),
    Color(0xFF76b8a6),
    Color(0xFF58977f),
    Color(0xFF98d2c0),
    Color(0xFFf9e4da),
    Color(0xFFecc5b6),
    Color(0xFFcca292),
    Color(0xFF9c6e4a),
    Color(0xFFf1b3c4),
    Color(0xFFc8778d),
  ),
  PetRoomPhase.dim: _Per(
    Color(0xFFf6d5c6),
    Color(0xFFe8b8a6),
    Color(0xFFffe8da),
    Color(0xFFd9a070),
    Color(0xFFc38a5c),
    Color(0xFFf58f7a),
    Color(0xFFffc99c),
    Color(0xFFe98aa4),
    Color(0xFF76b8a6),
    Color(0xFF58977f),
    Color(0xFF98d2c0),
    Color(0xFFf9e4da),
    Color(0xFFecc5b6),
    Color(0xFFcca292),
    Color(0xFF9c6e4a),
    Color(0xFFf1b3c4),
    Color(0xFFc8778d),
  ),
  PetRoomPhase.night: _Per(
    Color(0xFFaaa2c8),
    Color(0xFF9088b0),
    Color(0xFFc8c1dc),
    Color(0xFF92726a),
    Color(0xFF7f6159),
    Color(0xFF1b204e),
    Color(0xFF2d366e),
    Color(0xFFc47a9a),
    Color(0xFF62a695),
    Color(0xFF4a8574),
    Color(0xFF82c0ae),
    Color(0xFFc8c3db),
    Color(0xFFa49dbe),
    Color(0xFF7f789b),
    Color(0xFF664e47),
    Color(0xFFd9a9bd),
    Color(0xFFa96984),
  ),
};

/// 画 190×190 房间,等比缩放进 [size](方形).
class PetRoomPainter extends CustomPainter {
  const PetRoomPainter(this.phase);

  final PetRoomPhase phase;

  @override
  void paint(Canvas canvas, Size size) {
    final p = _pers[phase]!;
    final s = size.width / 190;
    canvas.scale(s);
    void r(double x, double y, double w, double h, Color c) =>
        canvas.drawRect(Rect.fromLTWH(x, y, w, h), Paint()..color = c);

    r(0, 0, 190, 104, p.wall);
    for (var x = 0.0; x < 190; x += 8) {
      r(x, 0, 2, 72, p.wallStripe);
    }
    r(0, 104, 190, 4, p.rail);
    r(0, 108, 190, 10, p.wall2);
    for (var x = 6.0; x < 190; x += 24) {
      r(x, 110, 14, 6, p.wall2Rect);
    }
    r(0, 114, 190, 4, p.rail);
    r(0, 118, 190, 1, p.floorLine);
    r(0, 119, 190, 71, p.floor);
    for (var y = 119.0; y < 190; y += 7) {
      r(0, y, 190, 1, p.floor2);
      for (var x = ((y / 7).floor() % 2) * 14 + 5.0; x < 190; x += 28) {
        r(x, y, 1, 7, p.floor2);
      }
    }
    // 窗
    r(66, 12, 58, 46, const Color(0xFFfffaf2));
    r(69, 15, 52, 20, p.sky1);
    r(69, 35, 52, 20, p.sky2);
    if (phase == PetRoomPhase.day) {
      r(75, 19, 6, 6, const Color(0xFFffe27a));
      r(74, 20, 8, 4, const Color(0xFFffe27a));
      r(76, 18, 4, 8, const Color(0xFFffe27a));
      r(89, 31, 10, 3, Colors.white);
      r(92, 29, 6, 3, Colors.white);
      r(73, 35, 8, 3, Colors.white);
    } else if (phase == PetRoomPhase.night) {
      r(93, 19, 7, 7, const Color(0xFFfff2b8));
      r(96, 18, 5, 8, p.sky1);
      r(95, 19, 4, 6, p.sky1);
      for (final star in const [(73.0, 21.0), (81.0, 29.0), (101.0, 33.0), (77.0, 37.0), (87.0, 19.0)]) {
        r(star.$1, star.$2, 1, 1, Colors.white);
      }
    } else {
      r(77, 35, 14, 8, const Color(0xFFffe0a0));
      r(80, 33, 8, 2, const Color(0xFFffe0a0));
      r(91, 25, 8, 3, const Color(0xFFffd9c9));
    }
    r(94, 15, 2, 40, const Color(0xFFfffaf2));
    r(69, 34, 52, 2, const Color(0xFFfffaf2));
    r(64, 58, 60, 4, Colors.white);
    r(64, 62, 60, 1, p.sillLine);
    r(57, 11, 9, 47, p.curt);
    r(124, 11, 9, 47, p.curt);
    for (var y = 11.0; y < 58; y++) {
      r(59 + (y % 3), y, 1, 1, p.curtLight);
      r(126 + (y % 3), y, 1, 1, p.curtDark);
    }
    r(57, 8, 76, 2, const Color(0xFFc58a5a));
    // 挂画
    r(138, 40, 34, 26, const Color(0xFFb07a52));
    r(140, 42, 30, 22, const Color(0xFFfdf2da));
    r(144, 54, 8, 8, const Color(0xFF8fc9a8));
    r(147, 50, 6, 4, const Color(0xFF8fc9a8));
    r(152, 56, 13, 7, const Color(0xFF6fb08e));
    r(157, 51, 6, 4, const Color(0xFF6fb08e));
    r(159, 46, 6, 6, const Color(0xFFffb36b));
    if (phase == PetRoomPhase.night) {
      // 夜里房间是卧室:床 + 枕头 + 被子 + 床头柜小夜灯.
      r(6, 96, 8, 62, const Color(0xFF8A6A4F));
      r(6, 96, 8, 3, const Color(0xFFA97E55));
      r(14, 130, 76, 20, const Color(0xFF8A6A4F));
      r(14, 130, 76, 10, const Color(0xFFF7EEDC));
      r(14, 140, 76, 2, const Color(0xFFE4D5BC));
      r(14, 150, 76, 4, const Color(0xFF6E5238));
      r(18, 116, 24, 16, const Color(0xFFfffaf2));
      r(18, 116, 24, 2, const Color(0xFFEFE6D2));
      r(18, 130, 24, 2, const Color(0xFFEFE6D2));
      r(62, 128, 26, 14, const Color(0xFF9B8494));
      r(62, 128, 26, 3, const Color(0xFFB3A0B0));
      r(98, 134, 20, 20, const Color(0xFF8A6A4F));
      r(98, 134, 20, 3, const Color(0xFFA97E55));
      r(98, 144, 20, 1, const Color(0xFF6E5238));
      r(106, 124, 2, 10, const Color(0xFF7a5a4a));
      r(102, 118, 10, 6, const Color(0xFFffe9b0));
      r(100, 116, 14, 2, const Color(0xFFfff3c8));
    } else {
      // 沙发
      r(11, 100, 52, 24, p.sofa);
      r(11, 100, 52, 3, p.sofa3);
      r(6, 108, 9, 36, p.sofa);
      r(6, 108, 9, 3, p.sofa3);
      r(61, 108, 9, 36, p.sofa);
      r(61, 108, 9, 3, p.sofa3);
      r(15, 124, 40, 14, p.sofa3);
      r(15, 138, 40, 8, p.sofa2);
      r(6, 140, 9, 4, p.sofa2);
      r(61, 140, 9, 4, p.sofa2);
      r(9, 146, 3, 4, const Color(0xFF7a5a4a));
      r(58, 146, 3, 4, const Color(0xFF7a5a4a));
      r(17, 110, 12, 14, const Color(0xFFf7a8b8));
      r(17, 110, 12, 2, const Color(0xFFffd0da));
      r(17, 122, 12, 2, const Color(0xFFd97f98));
    }
    // 落地灯
    r(176, 84, 2, 66, const Color(0xFFa8734a));
    r(168, 150, 16, 4, const Color(0xFF7a5a4a));
    r(170, 64, 14, 4, const Color(0xFFffe9b0));
    r(168, 68, 18, 6, const Color(0xFFffe9b0));
    r(167, 74, 20, 5, const Color(0xFFffd98a));
    // 绿植
    r(148, 158, 24, 4, const Color(0xFFe9a07c));
    r(150, 162, 20, 14, const Color(0xFFd98a66));
    r(154, 136, 8, 24, const Color(0xFF6dbb7a));
    r(148, 142, 9, 14, const Color(0xFF5aa869));
    r(161, 142, 9, 14, const Color(0xFF5aa869));
    r(157, 128, 4, 10, const Color(0xFF8dd496));
    r(157, 138, 1, 20, const Color(0xFF4a8f59));
    // 地毯
    void rug(double rx, double ry, Color c) => canvas.drawOval(
      Rect.fromCenter(center: const Offset(95, 168), width: rx * 2, height: ry * 2),
      Paint()..color = c,
    );
    rug(52, 12, const Color(0xFFf2b3b0));
    rug(43, 8, const Color(0xFFf9d4c8));
    rug(31, 5, const Color(0xFFf2b3b0));
    if (phase == PetRoomPhase.golden || phase == PetRoomPhase.dim) {
      r(0, 0, 190, 190, const Color(0x1FFF8250));
    }
    if (phase == PetRoomPhase.night) {
      r(0, 0, 190, 190, const Color(0x4D181646));
      // 落地灯与小夜灯的光晕
      for (var rad = 26.0; rad > 4; rad -= 3) {
        canvas.drawCircle(
          const Offset(176, 74),
          rad,
          Paint()..color = Color.fromRGBO(255, 226, 150, 0.05 + (26 - rad) * 0.004),
        );
      }
      r(170, 64, 14, 4, const Color(0xFFfff3c8));
      r(168, 68, 18, 6, const Color(0xFFfff3c8));
      r(167, 74, 20, 5, const Color(0xFFffe29a));
      for (var rad = 14.0; rad > 3; rad -= 3) {
        canvas.drawCircle(
          const Offset(107, 121),
          rad,
          Paint()..color = Color.fromRGBO(255, 226, 150, 0.05 + (14 - rad) * 0.006),
        );
      }
      r(102, 118, 10, 6, const Color(0xFFfff3c8));
      r(100, 116, 14, 2, const Color(0xFFfff3c8));
    }
  }

  @override
  bool shouldRepaint(PetRoomPainter old) => old.phase != phase;
}
