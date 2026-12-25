// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.
// Local changes: rewritten as floating chrome-glass pieces sharing one
// BackdropGroup, on a measuring row that decides which piece gives way.

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/platform.dart';
import '../../l10n/l10n.dart';
import '../../pets/pet_pack.dart' show PetPack;
import '../../pets/pet_signals.dart' show agentIdentityProvider, petStateProvider;
import '../../speech/read_aloud.dart' show ReadAloudPhase, readAloudProvider;
import '../../pets/pet_state.dart' show PetStateName;
import '../../state/agents_state.dart' show headerAgentsProvider;
import '../../state/header_schedule_state.dart';
import '../../state/sessions_state.dart' show currentSessionProvider;
import '../agents/header_agents.dart';
import '../common/fluid_bits.dart';
import '../common/progressive_blur.dart';
import '../common/smooth_size.dart';
import '../common/status_dot.dart';
import '../common/text_scramble.dart';
import '../pets/pet_sprite.dart' show PetSprite;
import '../shell/adaptive/adaptive_scaffold.dart' show AdaptiveChrome;
import '../shell/adaptive/detail_panel_keys.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../plugins/native/native_header_actions.dart';
import 'header_schedule.dart';
import 'model_sheet.dart' show ModelChip;

/// 顶栏状态行的内容:状态点 + 一句人话。颜色从不单独表达状态。
/// 计时只在活动条里,这一行不走秒。
class HeaderStatus {
  const HeaderStatus(this.tone, this.label, {this.spoken});
  final StatusTone tone;
  final String label;

  /// What a screen reader announces instead of [label] (the approval itself,
  /// how the turn ended).
  final String? spoken;
}

/// 聊天顶栏:**没有整条色带**,只有几枚浮动玻璃件;
/// 内容滚到下面时才浮现一层页面色渐隐,与二级页面同一套做法。
/// 打开着对话时最右是「新对话」圆键,与 ≡ 镜像。对话有进行中的自动化任务时,
/// 标题胶囊的尾端是一颗与它同心的时钟键([HeaderScheduleCap])。
///
/// 主页([title] 为 null)照 Muse:左抽屉圆钮、中间崽的头像居中、头像
/// 下方是正在用的模型名小胶囊(点开切模型,不压头像)、状态小字在模型下,右电话 +
/// 更多合并胶囊。头像取当前桌宠,取不到是身份短名首字。
///
/// ```
/// (≡)          ◯             (☎ …)
///           ( V4 Pro ⌄ )
///             ● 本机
///
/// (≡) ( 修复登录重复提交 )   ( ✦ V4 Pro · 高 ⌄ ) (+)
///     ( ● 生成中          )
/// ```
class ChatHeader extends ConsumerStatefulWidget {
  const ChatHeader({
    super.key,
    this.title,
    required this.status,
    this.sessionStatus,
    this.detail,
    this.trailing,
    this.onOpenDrawer,
    this.back,
    this.onTitleTap,
    this.onCall,
    this.onMore,
    this.onIdentityTap,
    this.identityModel,
    this.identity = false,
    this.clean = false,
    this.scrolledUnder,
    this.dshSession = true,
    this.sessionId,
    this.backend = 'dsh',
  });

  /// The conversation's title; null on the home page, where the pill shows
  /// the assistant's avatar and identity name instead.
  final String? title;
  final HeaderStatus status;

  /// Session activity or sync state, separate from the remote link status.
  final HeaderStatus? sessionStatus;

  /// What follows the status under the title when no session status is shown. Shortens first.
  final String? detail;

  /// 右侧件(模型胶囊 [ModelChip])。需要传 `grouped: true` 与顶栏共享一次
  /// 背景采样。顶栏按它的固有宽度(带不带「· 高」)和标题胶囊分地方。
  /// Null: the title has the room.
  final Widget? trailing;
  final VoidCallback? onOpenDrawer;

  /// Set when the chat was opened over another page: 「‹」 back to it.
  final HeaderBack? back;
  final VoidCallback? onTitleTap;

  /// 「语音通话」 with this conversation.
  final VoidCallback? onCall;

  /// 主页右胶囊的「更多」(全部功能);对话页不用,标题胶囊本身进详情。
  final VoidCallback? onMore;

  /// 主页点头像进个人页(轨迹/权限/电脑/自动化/身份)。头像本身只是
  /// 展示件,这个回调没接上就点不动——主页必须传。
  final VoidCallback? onIdentityTap;

  /// 主页头像下方的模型胶囊([ModelChip]):显示正在用的模型、随切换实时
  /// 更新,点开切模型。Null 时退回名字胶囊。
  final Widget? identityModel;

  /// 头像居中版式(头像 + 模型胶囊 + 状态小字)。主页靠 [title] 为 null
  /// 触发;对话页标题照传、显式打开,顶栏与主页一致,不退回标题胶囊。
  final bool identity;

  /// Chat 模式:头像、名字、模型小字,状态行不露。
  final bool clean;

  /// Whether content has scrolled under the bar, 0..1. Drives the top fade:
  /// at rest the page is one clean surface, the fade only appears once there is
  /// something to fade (same as every secondary page, see `AppPage`). Null
  /// when nothing scrolls (new chat): no fade.
  final ValueListenable<double>? scrolledUnder;

  /// Over a DSH conversation: its schedules and its parent agent show. An
  /// external agent's chat (Claude Code, Codex…) has neither.
  final bool dshSession;

  /// Active conversation id for `chat.header.actions` and `ui.json` header buttons.
  final String? sessionId;

  /// Active chat backend (`'dsh'` or an external agent backend id).
  final String backend;

  /// 顶栏的高度(不含状态栏),与二级页面的返回键栏一致。列表顶部留白按它算。
  static const barHeight = 56.0;

  /// 雾面过渡:顶栏下沿往下这段里,消息渐隐化开而不是被硬切。
  /// 照 Muse 收窄:只淡一层,字滚上去若隐若现,不糊成团。
  static const fogFeather = 34.0;

  /// 雾面模糊在屏幕最顶端的 σ;往下按 [fogRampExponent] 缓入收至 0。
  /// σ 太大字形先糊成团再消失,是「冰」不是「雾」,压到 10 只柔边。
  static const fogBlurSigma = 10.0;

  /// 模糊缓入指数。比默认 2.2 小一点,过渡带里就开始化开不留硬边;
  /// 又比旧版 1.35 大,模糊集中在靠顶一截,下半截字还可辨。
  static const fogRampExponent = 1.8;

  /// 雾面底色的不透明度:底色盖实一点,淡靠底色而不是靠模糊,
  /// 底下字形淡淡透出但不抢顶栏;深色底上白字透得更明显,多盖一点。
  static double fogAlpha(Brightness brightness) => brightness == Brightness.dark ? 0.93 : 0.90;

  /// The title pill: 44 like the keys beside it, taller when large text
  /// needs it for the title and the status line.
  static double pillHeightOf(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return math.max(44.0, scaler.scale(15) * 1.3 + scaler.scale(11) * 1.25 + 8);
  }

  static double barHeightOf(BuildContext context) => math.max(barHeight, pillHeightOf(context) + 12);

  static double heightOf(BuildContext context) => MediaQuery.paddingOf(context).top + barHeightOf(context) + 8;

  /// 头像版式三层(头像 + 模型胶囊 + 状态)的高度,列表顶部留白按它算,
  /// 首条消息不被头像压住。
  static double identityHeightOf(BuildContext context) => math.max(112.0, pillHeightOf(context) + 68);

  @override
  ConsumerState<ChatHeader> createState() => _ChatHeaderState();
}

class _ChatHeaderState extends ConsumerState<ChatHeader> {
  // Keep TextPainter's paragraph/layout cache across unrelated header rebuilds.
  // Its setters invalidate layout when the label, metrics or direction change.
  final _statusPainter = TextPainter(maxLines: 1);

  @override
  void initState() {
    super.initState();
    ProgressiveBlur.warmUp();
    PaintingBinding.instance.systemFonts.addListener(_fontsChanged);
  }

  void _fontsChanged() => setState(_statusPainter.markNeedsLayout);

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_fontsChanged);
    _statusPainter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final themeStyle = DshThemeStyle.of(context);
    final headerButtonStyle = themeStyle.headerGlass(colors);
    final top = MediaQuery.paddingOf(context).top;
    final barHeight = ChatHeader.barHeightOf(context);
    final pillHeight = ChatHeader.pillHeightOf(context);
    final baseTitleStyle = theme.textTheme.titleSmall?.copyWith(fontSize: 15, height: 1.3);
    final titleStyle = baseTitleStyle == null ? null : themeStyle.headerTitleTextStyle(baseTitleStyle);
    final statusStyle = theme.textTheme.labelSmall?.copyWith(fontSize: 11, height: 1.25);
    final titleFloor = _titleFloor(context, statusStyle);
    // 头像版式:崽的头像 + 身份名(当前桌宠包名),取不到就 Satoru。
    // 对话页也走这一版,标题不进顶栏(详情从右上角「更多」进)。
    final identity = widget.identity || widget.title == null;
    final agent = identity ? ref.watch(agentIdentityProvider) : null;
    final pack = agent?.pack;
    final shownTitle = identity ? agent!.name : widget.title!;
    // 中间是头像 + 模型胶囊 + 状态三层,比一行的标题胶囊高;左右件
    // 顶对齐头像那一行。列表留白按 identityHeightOf 算,不遮消息。
    final identityHeight = ChatHeader.identityHeightOf(context);
    final rowHeight = identity ? identityHeight : barHeight;
    // The schedule clock widens the pill by this much over its plain right
    // padding, while the bar can afford it (see [_HeaderRow]).
    final scheduled = widget.dshSession && ref.watch(headerSchedulesProvider.select((s) => s.shown));
    final clockExtra = scheduled ? HeaderScheduleCap.extraFor(pillHeight) : 0.0;
    // Wide windows: next to the rail (it has its own ≡) the key goes, and ≡
    // says what it does there (fold or unfold the list).
    final chrome = AdaptiveChrome.maybeOf(context);
    // The stack is only as tall as the bar; the fade runs 14dp past it, so it
    // must not clip (a clipped fade is a hard line right under the pills).
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: widget.scrolledUnder == null
              ? const SizedBox.shrink()
              : ValueListenableBuilder<double>(
                  valueListenable: widget.scrolledUnder!,
                  builder: (context, t, child) {
                    if (t <= 0) return const SizedBox.shrink();
                    // Fog, not ice: the veil over the header is translucent
                    // and the blur runs the whole fade height, so a message
                    // scrolling up dissolves gradually — first softening in
                    // the long feather below the bar, then ghosting faintly
                    // behind the avatar block — instead of being hard-cut
                    // at the bar's lower edge (the old opaque slab + 18dp
                    // feather read as a missing slice). The avatar, name
                    // and model chip paint above the fog and stay crisp.
                    final fadeHeight = top + rowHeight + ChatHeader.fogFeather;
                    return SizedBox(
                      height: fadeHeight,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          // Keep ProgressiveBlur outside Opacity so the
                          // BackdropFilter samples the chat pass directly;
                          // intensity carries the scroll fade instead.
                          Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            height: fadeHeight,
                            child: ProgressiveBlur(
                              key: const ValueKey('chat-top-progressive-blur'),
                              direction: AxisDirection.up,
                              height: fadeHeight,
                              maxSigma: ChatHeader.fogBlurSigma,
                              rampExponent: ChatHeader.fogRampExponent,
                              intensity: t,
                            ),
                          ),
                          Opacity(opacity: t, child: child),
                        ],
                      ),
                    );
                  },
                  child: TopFade(
                    height: top + rowHeight + ChatHeader.fogFeather,
                    feather: ChatHeader.fogFeather,
                    solidAlpha: ChatHeader.fogAlpha(theme.brightness),
                  ),
                ),
        ),
        // A computer's wide window: keep the keys near the reading column purely in layout
        // so sidebar folding and window resizing never rebuild the header glass pills.
        _DesktopHeaderPadding(
          desktop: isDesktop,
          top: top,
          child: BackdropGroup(
            child: SizedBox(
              key: const ValueKey('chat-header-bar'),
              height: rowHeight,
              child: _HeaderRow(
                titleFloor: titleFloor,
                clockExtra: clockExtra,
                identity: identity,
                // Muse 式:主页的头像 + 名字居中;没有右侧件时标题也居中。
                centerTitle: identity || widget.trailing == null,
                children: [
                  // A subagent conversation shows 「‹ 上级对话」 here.
                  _topAligned(
                    identity ? rowHeight : null,
                    HeaderLeadSlot(
                      back: widget.back,
                      menu: !(chrome?.showsMenuKey ?? true)
                          ? const SizedBox.shrink()
                          : SizedBox.square(
                              key: const ValueKey('chat-menu'),
                              dimension: 44,
                              child: GlassSurface(
                                tier: GlassTier.chrome,
                                style: headerButtonStyle,
                                circle: true,
                                grouped: true,
                                onTap: widget.onOpenDrawer,
                                child: Tooltip(
                                  message: chrome?.menuTooltip ?? l10n.chatChats,
                                  child: Center(child: Icon(AppIcons.menu, size: 22, color: colors.onSurface)),
                                ),
                              ),
                            ),
                    ),
                  ),
                  if (identity)
                    Semantics(
                      container: true,
                      child: SizedBox(
                        height: rowHeight,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Semantics(
                              button: widget.onIdentityTap != null,
                              label: shownTitle,
                              child: InkWell(
                                key: const ValueKey('chat-identity-avatar'),
                                customBorder: const CircleBorder(),
                                onTap: widget.onIdentityTap,
                                child: _IdentityAvatar(
                                  pack: pack,
                                  name: shownTitle,
                                  side: 56,
                                  avatarPath: agent?.avatarPath,
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            if (widget.clean) ...[
                              Text(shownTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: titleStyle),
                              ?widget.identityModel,
                            ] else
                              widget.identityModel ??
                                  GlassSurface(
                                    tier: GlassTier.chrome,
                                    style: headerButtonStyle,
                                    stadium: true,
                                    grouped: true,
                                    child: ConstrainedBox(
                                      key: const ValueKey('chat-title-pill'),
                                      constraints: const BoxConstraints(minHeight: 30, maxWidth: 160),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                                        child: Text(
                                          shownTitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.center,
                                          style: titleStyle,
                                        ),
                                      ),
                                    ),
                                  ),
                            if (!widget.clean) ...[
                              const SizedBox(height: 2),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  StatusDot(tone: widget.status.tone, size: _dot),
                                  const SizedBox(width: _dotGap),
                                  Flexible(
                                    child: _StatusLine(
                                      status: _StatusLabel(
                                        status: widget.status,
                                        style: statusStyle?.copyWith(
                                          color: widget.status.tone == StatusTone.warn ? dsh.warning : dsh.textTertiary,
                                        ),
                                      ),
                                      detail: switch ((widget.sessionStatus, widget.detail)) {
                                        (final session?, _) => _StatusLabel(
                                          status: session,
                                          prefix: ' · ',
                                          style: statusStyle?.copyWith(
                                            color: session.tone == StatusTone.warn ? dsh.warning : dsh.textTertiary,
                                          ),
                                        ),
                                        (_, final detail?) => FluidTextSwap(
                                          value: detail,
                                          child: Text(
                                            ' · $detail',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: statusStyle?.copyWith(color: dsh.textTertiary),
                                          ),
                                        ),
                                        _ => const SizedBox.shrink(),
                                      },
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    )
                  else
                    Semantics(
                      button: widget.onTitleTap != null,
                      hint: widget.onTitleTap == null ? null : l10n.chatViewChatDetails,
                      child: GlassSurface(
                        tier: GlassTier.chrome,
                        style: headerButtonStyle,
                        stadium: true,
                        grouped: true,
                        onTap: widget.onTitleTap,
                        // At least the 44 of the round key and the model
                        // chip beside it; 16 on the left, and on the right 16
                        // or the schedule clock, concentric with the end.
                        child: ConstrainedBox(
                          key: const ValueKey('chat-title-pill'),
                          constraints: BoxConstraints(minHeight: pillHeight),
                          child: Padding(
                            padding: const EdgeInsets.only(left: _pillPadding),
                            // A new title or status, or the clock coming and
                            // going, glides the pill to its new width instead
                            // of snapping.
                            child: SmoothSize(
                              duration: AppMotion.of(context, AppMotion.standard),
                              curve: AppMotion.std,
                              alignment: Alignment.centerLeft,
                              child: _PillContent(
                                textFloor: titleFloor - _pillPadding * 2,
                                text: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(vertical: 4),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            _ChatHeaderTitle(shownTitle, style: titleStyle, parent: widget.dshSession),
                                            _StatusLine(
                                              status: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  StatusDot(tone: widget.status.tone, size: _dot),
                                                  const SizedBox(width: _dotGap),
                                                  Flexible(
                                                    child: _StatusLabel(
                                                      status: widget.status,
                                                      style: statusStyle?.copyWith(
                                                        color: widget.status.tone == StatusTone.warn
                                                            ? dsh.warning
                                                            : dsh.textTertiary,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              detail: switch ((widget.sessionStatus, widget.detail)) {
                                                (final session?, _) => _StatusLabel(
                                                  status: session,
                                                  prefix: ' · ',
                                                  style: statusStyle?.copyWith(
                                                    color: session.tone == StatusTone.warn
                                                        ? dsh.warning
                                                        : dsh.textTertiary,
                                                  ),
                                                ),
                                                (_, final detail?) => FluidTextSwap(
                                                  value: detail,
                                                  child: Text(
                                                    ' · $detail',
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: statusStyle?.copyWith(color: dsh.textTertiary),
                                                  ),
                                                ),
                                                _ => const SizedBox.shrink(),
                                              },
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                // Not a DSH session: no clock, only the pill's
                                // own right padding, as the cap draws with none.
                                end: widget.dshSession
                                    ? HeaderScheduleCap(pillHeight: pillHeight)
                                    : const SizedBox(width: HeaderScheduleCap.padding),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  // The agents capsule, then the model chip (a subagent
                  // conversation has no model chip). Flexible: the chip
                  // takes the width this row gives it.
                  _topAligned(
                    identity ? rowHeight : null,
                    HeaderTrailingSlot(
                      trailing: switch (widget.trailing) {
                        final trailing? => Flexible(child: _ChipSlot(child: trailing)),
                        null => null,
                      },
                    ),
                  ),
                  // 语音通话; on a wide window the key that unfolds 对话详情
                  // follows it. 新对话 lives in the drawer only (folder
                  // auto-filing there), not duplicated here.
                  _topAligned(
                    identity ? rowHeight : null,
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        NativeHeaderActions(
                          sessionId: widget.sessionId ?? (widget.dshSession ? ref.watch(currentSessionProvider) : null),
                          backend: widget.backend,
                          style: headerButtonStyle,
                          gap: HeaderTrailingSlot.gap,
                        ),
                        if (identity)
                          Padding(
                            padding: const EdgeInsets.only(left: HeaderTrailingSlot.gap),
                            child: GlassSurface(
                              tier: GlassTier.chrome,
                              style: headerButtonStyle,
                              stadium: true,
                              grouped: true,
                              child: SizedBox(
                                height: 44,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (widget.onCall != null)
                                      Tooltip(
                                        message: l10n.speechCallTile,
                                        child: InkWell(
                                          key: const ValueKey('chat-call'),
                                          customBorder: const CircleBorder(),
                                          onTap: widget.onCall,
                                          child: SizedBox.square(
                                            dimension: 44,
                                            child: Icon(AppIcons.call, size: 21, color: colors.onSurface),
                                          ),
                                        ),
                                      ),
                                    Tooltip(
                                      message: l10n.commonMore,
                                      child: InkWell(
                                        key: const ValueKey('chat-more'),
                                        customBorder: const CircleBorder(),
                                        onTap: widget.onMore ?? widget.onTitleTap,
                                        child: SizedBox.square(
                                          dimension: 44,
                                          child: Icon(AppIcons.more, size: 22, color: colors.onSurface),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          )
                        else
                          SmoothSize(
                            duration: AppMotion.of(context, AppMotion.quick),
                            child: widget.onCall == null
                                ? const SizedBox.shrink()
                                : Padding(
                                    padding: const EdgeInsets.only(left: HeaderTrailingSlot.gap),
                                    child: SizedBox.square(
                                      key: const ValueKey('chat-call'),
                                      dimension: 44,
                                      child: GlassSurface(
                                        tier: GlassTier.chrome,
                                        style: headerButtonStyle,
                                        circle: true,
                                        grouped: true,
                                        onTap: widget.onCall,
                                        child: Tooltip(
                                          message: l10n.speechCallTile,
                                          child: Center(child: Icon(AppIcons.call, size: 21, color: colors.onSurface)),
                                        ),
                                      ),
                                    ),
                                  ),
                          ),
                        const DetailPanelKey(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// The pill's text inset, both sides ([HeaderScheduleCap.padding] on the
  /// right, where the clock goes).
  static const _pillPadding = HeaderScheduleCap.padding;
  static const _dot = 6.0;
  static const _dotGap = 5.0;

  /// The least the title pill keeps against the model chip: the title's first
  /// four characters (or all of a shorter one) and the whole status line, the
  /// host's name included, up to eight characters' width.
  double _titleFloor(BuildContext context, TextStyle? statusStyle) {
    final scaler = MediaQuery.textScalerOf(context);
    _statusPainter
      ..text = TextSpan(text: widget.status.label, style: DefaultTextStyle.of(context).style.merge(statusStyle))
      ..textDirection = Directionality.of(context)
      ..textScaler = scaler
      ..layout();
    final statusLine = _dot + _dotGap + _statusPainter.width;
    final title = scaler.scale(15);
    return _pillPadding * 2 + math.max(title * 5, math.min(statusLine, title * 8));
  }
}

/// 主页顶栏比一行高:左右件顶对齐头像那一行,不跟着中间三层居中。
Widget _topAligned(double? height, Widget child) => height == null
    ? child
    : SizedBox(
        height: height,
        child: Align(alignment: Alignment.topCenter, widthFactor: 1, child: child),
      );

/// 桌宠包名是货架名(「鲷鱼烧·五条悟 活泼加大修正版」),顶栏只要人名:
/// 取最后一个「·」之后、第一个空格之前的那段。
@visibleForTesting
String? shortIdentityName(String? name) {
  final trimmed = name?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  final afterDot = trimmed.split('·').last.trim();
  final short = afterDot.split(RegExp(r'\s+')).first.trim();
  return short.isEmpty ? trimmed : short;
}

/// Marks the model chip inside the trailing pieces, so the bar can weigh its
/// widths apart from the agents capsule beside it.
class _ChipSlot extends SingleChildRenderObjectWidget {
  const _ChipSlot({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderChipSlot();
}

class _RenderChipSlot extends RenderProxyBox {}

/// Computes the desktop header's horizontal inset in [performLayout] from the bar's
/// live width constraints rather than subscribing [ChatHeader] to [MediaQuery.sizeOf].
class _DesktopHeaderPadding extends SingleChildRenderObjectWidget {
  const _DesktopHeaderPadding({required this.desktop, required this.top, super.child});

  final bool desktop;
  final double top;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderDesktopHeaderPadding(desktop, top);

  @override
  void updateRenderObject(BuildContext context, _RenderDesktopHeaderPadding renderObject) {
    renderObject
      ..desktop = desktop
      ..top = top;
  }
}

class _RenderDesktopHeaderPadding extends RenderShiftedBox {
  _RenderDesktopHeaderPadding(this._desktop, this._top) : super(null);

  bool _desktop;
  set desktop(bool value) {
    if (_desktop == value) return;
    _desktop = value;
    markNeedsLayout();
  }

  double _top;
  set top(double value) {
    if (_top == value) return;
    _top = value;
    markNeedsLayout();
  }

  double _sideFor(BoxConstraints constraints) => _desktop && constraints.hasBoundedWidth
      ? math.max(12.0, (constraints.maxWidth - AppSpace.readingWidth - 240) / 2).floorToDouble()
      : 12.0;

  @override
  double computeMinIntrinsicWidth(double height) =>
      (child?.getMinIntrinsicWidth(math.max(0.0, height - _top)) ?? 0) + 24.0;

  @override
  double computeMaxIntrinsicWidth(double height) =>
      (child?.getMaxIntrinsicWidth(math.max(0.0, height - _top)) ?? 0) + 24.0;

  @override
  double computeMinIntrinsicHeight(double width) =>
      (child?.getMinIntrinsicHeight(math.max(0.0, width - 24.0)) ?? 0) + _top;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      (child?.getMaxIntrinsicHeight(math.max(0.0, width - 24.0)) ?? 0) + _top;

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final child = this.child;
    final side = _sideFor(constraints);
    if (child == null) return constraints.constrain(Size(side * 2, _top));
    final inner = constraints.deflate(EdgeInsets.fromLTRB(side, _top, side, 0));
    final childSize = child.getDryLayout(inner);
    return constraints.constrain(Size(childSize.width + side * 2, childSize.height + _top));
  }

  @override
  void performLayout() {
    final child = this.child;
    final side = _sideFor(constraints);
    if (child == null) {
      size = constraints.constrain(Size(side * 2, _top));
      return;
    }
    final inner = constraints.deflate(EdgeInsets.fromLTRB(side, _top, side, 0));
    child.layout(inner, parentUsesSize: true);
    (child.parentData! as BoxParentData).offset = Offset(side, _top);
    size = constraints.constrain(Size(child.size.width + side * 2, child.size.height + _top));
  }
}

/// The bar's pieces on one line: the left key (≡ or the breadcrumb), the
/// title pill, the trailing pieces (agents capsule, model chip) and the
/// 新对话 key. The title pill and the model chip share what the keys leave:
///
/// 1. both whole when they fit;
/// 2. else the chip drops its depth (「· 高」) first;
/// 3. then the title shortens, down to [titleFloor] (with the schedule clock
///    beside it, when the conversation has one);
/// 4. then the chip shortens the model's name, down to ✦ ⌄;
/// 5. then the schedule clock goes, [clockExtra] back to the title;
/// 6. only then does the title go under its floor.
///
/// The pill's content ([_PillContent]) reads step 5 off the width it gets.
///
/// The title pill sits 8 after the left key — or centred in the bar
/// ([centerTitle]: the home page's avatar and name), clamped so it never
/// reaches the pieces either side; the trailing pieces end at the 新对话
/// key (they carry their own 8s); everything centred on one line.
class _HeaderRow extends MultiChildRenderObjectWidget {
  const _HeaderRow({
    required this.titleFloor,
    required this.clockExtra,
    required this.centerTitle,
    this.identity = false,
    required super.children,
  }) : assert(children.length == 4);

  final double titleFloor;

  /// Avatar identity column: only its top row shares a band with the side
  /// pieces; the model chip and status below them must not be squeezed
  /// when the subagents capsule appears beside the call key.
  final bool identity;

  /// How much the schedule clock widens the title pill; 0 without one.
  final double clockExtra;

  /// Centre the title pill in the whole bar instead of after the left key.
  final bool centerTitle;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderHeaderRow(titleFloor, clockExtra, centerTitle, identity);

  @override
  void updateRenderObject(BuildContext context, _RenderHeaderRow renderObject) {
    renderObject
      ..titleFloor = titleFloor
      ..clockExtra = clockExtra
      ..centerTitle = centerTitle
      ..identity = identity;
  }
}

class _HeaderRowParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderHeaderRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _HeaderRowParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _HeaderRowParentData> {
  _RenderHeaderRow(this._titleFloor, this._clockExtra, this._centerTitle, this._identity);

  static const _gap = HeaderTrailingSlot.gap;

  double _titleFloor;
  set titleFloor(double value) {
    if (value == _titleFloor) return;
    _titleFloor = value;
    markNeedsLayout();
  }

  double _clockExtra;
  set clockExtra(double value) {
    if (value == _clockExtra) return;
    _clockExtra = value;
    markNeedsLayout();
  }

  bool _centerTitle;
  set centerTitle(bool value) {
    if (value == _centerTitle) return;
    _centerTitle = value;
    markNeedsLayout();
  }

  bool _identity;
  set identity(bool value) {
    if (value == _identity) return;
    _identity = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _HeaderRowParentData) {
      child.parentData = _HeaderRowParentData();
    }
  }

  /// The model chip among the trailing pieces; null when there is none (a
  /// subagent conversation).
  static RenderBox? _chipIn(RenderObject trailing) {
    RenderBox? found;
    void visit(RenderObject node) {
      if (found != null) return;
      if (node is _RenderChipSlot) {
        found = node;
      } else {
        node.visitChildren(visit);
      }
    }

    trailing.visitChildren(visit);
    return found;
  }

  List<RenderBox> get _pieces => getChildrenAsList();

  @override
  double computeMinIntrinsicWidth(double height) =>
      _pieces.fold(_gap, (sum, child) => sum + child.getMinIntrinsicWidth(height));

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _pieces.fold(_gap, (sum, child) => sum + child.getMaxIntrinsicWidth(height));

  @override
  double computeMinIntrinsicHeight(double width) =>
      _pieces.fold(0, (top, child) => math.max(top, child.getMinIntrinsicHeight(width)));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _pieces.fold(0, (top, child) => math.max(top, child.getMaxIntrinsicHeight(width)));

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() {
    assert(constraints.hasBoundedWidth && constraints.hasBoundedHeight);
    final [lead, title, trailing, fresh] = _pieces;
    final width = constraints.maxWidth;
    final height = constraints.maxHeight;
    final loose = BoxConstraints(maxWidth: width, maxHeight: height);
    lead.layout(loose, parentUsesSize: true);
    fresh.layout(loose, parentUsesSize: true);
    // What the title pill and the trailing pieces share.
    // No gap after an empty left piece (≡ handed to the rail).
    final leadEnd = lead.size.width == 0 ? 0.0 : lead.size.width + _gap;
    final room = math.max(0.0, width - leadEnd - fresh.size.width);
    final titleWhole = title.getMaxIntrinsicWidth(height);
    var trailingMax = room;
    if (_chipIn(trailing) case final chip?) {
      final chipWhole = chip.getMaxIntrinsicWidth(height);
      final others = trailing.getMaxIntrinsicWidth(height) - chipWhole;
      final named = others + chip.getMinIntrinsicWidth(height);
      final compact = others + ModelChip.compactWidth;
      // The pill's intrinsic width counts the clock; its floor doesn't.
      final plainWhole = titleWhole - _clockExtra;
      final plainFloor = math.min(_titleFloor, plainWhole);
      // Step 5: the clock stays while the title keeps its floor beside it
      // with the chip down to ✦ ⌄.
      final clock = _clockExtra > 0 && plainFloor + _clockExtra <= room - compact;
      final whole = clock ? titleWhole : plainWhole;
      final floor = clock ? plainFloor + _clockExtra : plainFloor;
      final share = math.min(math.max(floor, math.min(whole, room - named)), math.max(0.0, room - compact));
      trailingMax = room - share;
    }
    trailing.layout(BoxConstraints(maxWidth: math.max(0.0, trailingMax), maxHeight: height), parentUsesSize: true);
    // Identity: the column keeps its intrinsic width and stays centred;
    // the subagents capsule appearing on the right must not squeeze the
    // model chip under the avatar into an ellipsis or shove the column
    // left. Only the avatar row shares the side pieces' band, and the
    // avatar itself is narrower than the centred column.
    title.layout(
      BoxConstraints(maxWidth: _identity ? width : math.max(0.0, room - trailing.size.width), maxHeight: height),
      parentUsesSize: true,
    );
    void place(RenderBox child, double x) =>
        (child.parentData! as _HeaderRowParentData).offset = Offset(x, (height - child.size.height) / 2);
    place(lead, 0);
    // Centred in the bar, but never over the left key or the pieces on the
    // right (their own leading gaps keep the 8 beside the pill).
    final titleX = _identity
        ? math.min(math.max((width - title.size.width) / 2, 0.0), math.max(0.0, width - title.size.width))
        : _centerTitle
        ? math.min(
            math.max((width - title.size.width) / 2, leadEnd),
            math.max(leadEnd, width - fresh.size.width - trailing.size.width - title.size.width),
          )
        : leadEnd;
    place(title, titleX);
    place(fresh, width - fresh.size.width);
    place(trailing, width - fresh.size.width - trailing.size.width);
    size = constraints.constrain(Size(width, height));
  }

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

/// The title pill's content: the title and status lines, then the pill's
/// right end ([end]: its plain padding, or the schedule clock).
///
/// The clock shows while the lines keep their floor ([textFloor], or all of
/// a shorter title) beside it in the width the bar gives; otherwise the end
/// is the plain padding and the clock is neither painted, hit nor read out.
/// The bar ([_HeaderRow]) allocates by the same rule, so the clock goes
/// before the title would shorten under its floor.
class _PillContent extends MultiChildRenderObjectWidget {
  _PillContent({required this.textFloor, required Widget text, required Widget end}) : super(children: [text, end]);

  /// The least width the title and status lines keep beside the clock.
  final double textFloor;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderPillContent(textFloor);

  @override
  void updateRenderObject(BuildContext context, _RenderPillContent renderObject) {
    renderObject.textFloor = textFloor;
  }
}

class _PillContentParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderPillContent extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _PillContentParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _PillContentParentData> {
  _RenderPillContent(this._textFloor);

  /// Rounding between the bar's arithmetic and the measured widths.
  static const _slack = 0.5;

  double _textFloor;
  set textFloor(double value) {
    if (value == _textFloor) return;
    _textFloor = value;
    markNeedsLayout();
  }

  /// Whether the end is the clock and on screen.
  bool _showsEnd = true;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _PillContentParentData) {
      child.parentData = _PillContentParentData();
    }
  }

  RenderBox get _text => firstChild!;
  RenderBox get _end => lastChild!;

  @override
  double computeMinIntrinsicWidth(double height) => _text.getMinIntrinsicWidth(height) + _ChatHeaderState._pillPadding;

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _text.getMaxIntrinsicWidth(height) + _end.getMaxIntrinsicWidth(height);

  @override
  double computeMinIntrinsicHeight(double width) =>
      math.max(_text.getMinIntrinsicHeight(width), _end.getMinIntrinsicHeight(width));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      math.max(_text.getMaxIntrinsicHeight(width), _end.getMaxIntrinsicHeight(width));

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) => constraints.constrain(
    Size(computeMaxIntrinsicWidth(constraints.maxHeight), computeMaxIntrinsicHeight(double.infinity)),
  );

  @override
  void performLayout() {
    final text = _text;
    final end = _end;
    final height = constraints.maxHeight;
    final endWhole = end.getMaxIntrinsicWidth(height);
    final clock = endWhole > _ChatHeaderState._pillPadding + _slack;
    final textFloor = math.min(_textFloor, text.getMaxIntrinsicWidth(height));
    _showsEnd = !clock || textFloor + endWhole <= constraints.maxWidth + _slack;
    end.layout(BoxConstraints(maxHeight: height), parentUsesSize: true);
    final endWidth = _showsEnd ? end.size.width : _ChatHeaderState._pillPadding;
    text.layout(
      BoxConstraints(maxWidth: math.max(0.0, constraints.maxWidth - endWidth), maxHeight: height),
      parentUsesSize: true,
    );
    size = constraints.constrain(
      Size(text.size.width + endWidth, math.max(text.size.height, _showsEnd ? end.size.height : 0)),
    );
    (text.parentData! as _PillContentParentData).offset = Offset(0, (size.height - text.size.height) / 2);
    (end.parentData! as _PillContentParentData).offset = Offset(text.size.width, (size.height - end.size.height) / 2);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    context.paintChild(_text, (_text.parentData! as _PillContentParentData).offset + offset);
    if (_showsEnd) {
      context.paintChild(_end, (_end.parentData! as _PillContentParentData).offset + offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in [if (_showsEnd) _end, _text]) {
      final offset = (child.parentData! as _PillContentParentData).offset;
      final hit = result.addWithPaintOffset(
        offset: offset,
        position: position,
        hitTest: (result, transformed) => child.hitTest(result, position: transformed),
      );
      if (hit) return true;
    }
    return false;
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    visitor(_text);
    if (_showsEnd) visitor(_end);
  }
}

/// 状态文字;读屏的实时区域,变了就播报 [HeaderStatus.spoken] 或文字本身。
/// The line under the title: the status first, whatever it needs, and the detail in what
/// is left. A flex would hold back a share for each, cutting one with room beside it.
class _StatusLine extends MultiChildRenderObjectWidget {
  _StatusLine({required Widget status, required Widget detail}) : super(children: [status, detail]);

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderStatusLine();
}

class _StatusLineParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderStatusLine extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _StatusLineParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _StatusLineParentData> {
  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _StatusLineParentData) child.parentData = _StatusLineParentData();
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      getChildrenAsList().fold(0.0, (sum, child) => sum + child.getMinIntrinsicWidth(height));

  @override
  double computeMaxIntrinsicWidth(double height) =>
      getChildrenAsList().fold(0.0, (sum, child) => sum + child.getMaxIntrinsicWidth(height));

  @override
  double computeMinIntrinsicHeight(double width) =>
      getChildrenAsList().fold(0.0, (most, child) => math.max(most, child.getMinIntrinsicHeight(width)));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      getChildrenAsList().fold(0.0, (most, child) => math.max(most, child.getMaxIntrinsicHeight(width)));

  (Size, Size) _measure(BoxConstraints constraints, ChildLayouter layoutChild) {
    final width = constraints.maxWidth;
    final status = layoutChild(firstChild!, BoxConstraints(maxWidth: width));
    final detail = layoutChild(lastChild!, BoxConstraints(maxWidth: math.max(0.0, width - status.width)));
    return (status, detail);
  }

  Size _sizeOf(BoxConstraints constraints, Size status, Size detail) =>
      constraints.constrain(Size(status.width + detail.width, math.max(status.height, detail.height)));

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final (status, detail) = _measure(constraints, ChildLayoutHelper.dryLayoutChild);
    return _sizeOf(constraints, status, detail);
  }

  @override
  void performLayout() {
    final (status, detail) = _measure(constraints, ChildLayoutHelper.layoutChild);
    size = _sizeOf(constraints, status, detail);
    (firstChild!.parentData! as _StatusLineParentData).offset = Offset(0, (size.height - status.height) / 2);
    (lastChild!.parentData! as _StatusLineParentData).offset = Offset(status.width, (size.height - detail.height) / 2);
  }

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

/// 顶栏标题文字：开启 `AppMotion.textScramble` 时零抖动解码过渡，关闭时保持原 [HeaderTitleText]。
class _ChatHeaderTitle extends ConsumerWidget {
  const _ChatHeaderTitle(this.title, {this.style, this.parent = true});

  final String title;
  final TextStyle? style;

  /// A subagent's chat shows its parent's name ([ChatHeader.dshSession]).
  final bool parent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!AppMotion.textScramble(context)) {
      return HeaderTitleText(title, style: style);
    }
    final sessionId = this.parent ? ref.watch(currentSessionProvider) : null;
    final parent = sessionId == null ? null : ref.watch(headerAgentsProvider(sessionId)).parent;
    final shown = parent?.label ?? title;
    return TextScramble(shown, style: style, maxLines: 1, overflow: TextOverflow.ellipsis);
  }
}

class _StatusLabel extends StatelessWidget {
  const _StatusLabel({required this.status, required this.style, this.prefix = ''});

  final HeaderStatus status;
  final TextStyle? style;
  final String prefix;

  @override
  Widget build(BuildContext context) {
    final full = '$prefix${status.label}';
    final child = AppMotion.textScramble(context)
        ? TextScramble(full, style: style, maxLines: 1, overflow: TextOverflow.ellipsis)
        : FluidTextSwap(
            value: status.label,
            child: Text(full, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
          );
    return Semantics(
      container: true,
      liveRegion: true,
      label: status.spoken ?? status.label,
      excludeSemantics: true,
      child: child,
    );
  }
}

/// 主页标题胶囊里的头像:崽(当前桌宠)会动,裁成圆;没有桌宠时是名字首字的圆。
/// 空闲播 idle(呼吸/眨眼),生成中跟桌宠状态走 thinking/working,朗读时播
/// 说话帧。帧间隔压到 120–160ms 以上,克制不耗电;系统关动画时 PetSprite
/// 自己停在首帧。
class _IdentityAvatar extends ConsumerWidget {
  const _IdentityAvatar({required this.pack, required this.name, this.side = 28, this.avatarPath});

  final PetPack? pack;
  final String name;
  final String? avatarPath;
  final double side;

  double get _side => side;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final pack = this.pack;
    final Widget face;
    if (avatarPath != null) {
      // 用户换的头像盖过形象包(与桌宠解耦)。
      face = Image.file(
        File(avatarPath!),
        width: _side,
        height: _side,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => Center(
          child: Text(
            name.isEmpty ? 'S' : name.characters.first,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(color: scheme.onPrimaryContainer),
          ),
        ),
      );
    } else if (pack == null) {
      face = Center(
        child: Text(
          name.isEmpty ? 'S' : name.characters.first,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(color: scheme.onPrimaryContainer),
        ),
      );
    } else {
      // The pet's body centred in the circle, a touch cropped.
      final box = pack.contentBox;
      final scale = _side * 1.1 / math.max(box.width, box.height);
      final pet = ref.watch(petStateProvider.select((s) => (s.state, s.tier)));
      final speaking = ref.watch(readAloudProvider.select((s) => s.phase == ReadAloudPhase.playing));
      final anim = speaking
          ? pack.animations['cheeks'] ?? pack.animFor(PetStateName.attention)
          : pack.animFor(pet.$1, tier: pet.$2);
      final calm = !speaking && (pet.$1 == PetStateName.idle || pet.$1 == PetStateName.sleeping);
      face = Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          Positioned(
            left: _side / 2 - box.center.dx * scale,
            top: _side / 2 - box.center.dy * scale,
            child: RepaintBoundary(
              // 换桌宠就换一整只:按包 id 重挂精灵,旧宠的帧不许在新包
              // 图集解码期间赖在头像里(旧帧配新包几何还会裁错)。
              child: PetSprite(
                key: ValueKey('chat-identity-pet-${pack.id}'),
                pack: pack,
                anim: anim,
                scale: scale,
                minFrameMs: calm ? 160 : 120,
              ),
            ),
          ),
        ],
      );
    }
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(color: scheme.primaryContainer, shape: BoxShape.circle),
        child: ClipOval(
          child: SizedBox.square(dimension: _side, child: face),
        ),
      ),
    );
  }
}
