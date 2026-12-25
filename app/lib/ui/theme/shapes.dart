// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.

import 'package:flutter/material.dart';

import 'squircle.dart';

/// 圆角词汇:**五档 + 胶囊**,全部连续曲率。
///
/// 相邻两档之间约 1.4 倍,肉眼分得开,且每档用途固定:
///
/// | 档 | 半径 | 用途 |
/// |---|---|---|
/// | xs | 6 | 行内代码、角标、进度条端头 |
/// | sm | 12 | Chip、工具图标块、小按钮、菜单项高亮 |
/// | md | 16 | 卡片、代码井、输入框、菜单 |
/// | lg | 20 | 用户气泡、审批卡、设置分组卡、展开的输入条 |
/// | xl | 28 | 输入条(composer)、底部弹层、对话框 |
/// | pill | — | 按钮、顶栏胶囊、模型胶囊、发送键、思考胶囊(StadiumBorder) |
///
/// 阶梯对齐 Muse App:卡片 16–20、输入条 28 胶囊感、按钮全圆。
abstract final class AppShape {
  static const xs = 6.0;
  static const sm = 12.0;
  static const md = 16.0;
  static const lg = 20.0;
  static const xl = 28.0;

  static const radiusXs = BorderRadius.all(Radius.circular(xs));
  static const radiusSm = BorderRadius.all(Radius.circular(sm));
  static const radiusMd = BorderRadius.all(Radius.circular(md));
  static const radiusLg = BorderRadius.all(Radius.circular(lg));
  static const radiusXl = BorderRadius.all(Radius.circular(xl));

  /// 卡片 / 代码井 / 菜单。
  static const card = SquircleBorder(borderRadius: radiusMd);

  /// 用户气泡 / 审批卡。
  static const bubble = SquircleBorder(borderRadius: radiusLg);

  /// 对话框 / 输入条。
  static const dialog = SquircleBorder(borderRadius: radiusXl);

  /// 底部弹层:只有顶部两个角。
  static const sheet = SquircleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(xl)));

  /// 胶囊(半径随高度,永远是半圆端头)。
  static const pill = StadiumBorder();

  /// 带细线的连续圆角。
  static SquircleBorder outlined(Color color, {double radius = md, double width = 1}) => SquircleBorder(
    borderRadius: BorderRadius.all(Radius.circular(radius)),
    side: BorderSide(color: color, width: width),
  );
}

/// 间距阶梯(4 的倍数为主,2/6 用于紧凑行内)。
///
/// 页面左右留白 20(手机,对齐 Muse),消息之间同一轮 8、换轮 28;
/// 卡片内边距 16。
abstract final class AppSpace {
  static const xxs = 2.0;
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 20.0;
  static const xxl = 24.0;
  static const xxxl = 32.0;

  /// 页面水平留白。
  static const gutter = 20.0;

  /// 同一轮内部(工具行 ↔ 正文)的竖向间距。
  static const inTurn = 8.0;

  /// 换轮(上一轮回答 → 下一条用户消息)的竖向间距。
  static const betweenTurns = 28.0;

  /// 正文最大阅读宽度(平板 / 横屏 / 折叠屏展开时居中)。与 DSH 官方
  /// `--dsh-chat-content-width: 748px` 同档。
  static const readingWidth = 720.0;

  /// 浮在阅读列上的控件(输入条、待办 / 目标条、斜杠面板、空状态的建议)
  /// 离阅读列两边的距离:和手机上离屏幕两边一样 12,所以比正文两边各宽 4。
  static const floatInset = 12.0;

  /// 那些控件的最大宽度:阅读列减两边 [floatInset]。
  static const floatingWidth = readingWidth - 2 * floatInset;
}

/// 阴影词汇:**三档**,颜色由调用方给墨色(暖棕墨 / 深色黑),透明度在这里统一,
/// 业务代码不再散写 alpha/blur/offset。纯白底上靠第二档接触影分层,不糊。
abstract final class AppShadow {
  /// 静置卡片:一层环境影 + 一层接触影。
  static List<BoxShadow> card(Color ink, {bool dark = false}) => [
    BoxShadow(
      color: ink.withValues(alpha: dark ? 0.34 : 0.08),
      blurRadius: 16,
      offset: const Offset(0, 4),
    ),
    BoxShadow(
      color: ink.withValues(alpha: dark ? 0.22 : 0.04),
      blurRadius: 3,
      offset: const Offset(0, 1),
    ),
  ];

  /// 浮起件(弹层、菜单、悬浮胶囊):影子更深更远。
  static List<BoxShadow> raised(Color ink, {bool dark = false}) => [
    BoxShadow(
      color: ink.withValues(alpha: dark ? 0.46 : 0.14),
      blurRadius: 32,
      offset: const Offset(0, 12),
    ),
    BoxShadow(
      color: ink.withValues(alpha: dark ? 0.28 : 0.06),
      blurRadius: 6,
      offset: const Offset(0, 2),
    ),
  ];

  /// 照片卡:实体卡片的深投影(Hark),摞叠时分得开层,卡像浮在聊天上。
  static List<BoxShadow> photo(Color ink, {bool dark = false}) => [
    BoxShadow(
      color: ink.withValues(alpha: dark ? 0.58 : 0.24),
      blurRadius: 26,
      offset: const Offset(0, 9),
    ),
    BoxShadow(
      color: ink.withValues(alpha: dark ? 0.40 : 0.14),
      blurRadius: 6,
      offset: const Offset(0, 2),
    ),
  ];
}
