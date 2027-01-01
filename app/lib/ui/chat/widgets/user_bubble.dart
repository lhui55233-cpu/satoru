// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../../state/chat_state.dart';
import '../../../state/companion_lane.dart' show isCompanionInternalText;
import '../../../state/composer_quote.dart' show splitQuote;
import '../../../state/proactive_greetings.dart' show isBuiltInSetupMessage;
import '../../common/expand_reveal.dart';
import '../../plugins/native/message_plugin_menu.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../media/generate_header.dart';
import '../media/media_format.dart' show mediaParamsLine;
import '../mention/mention_chip.dart';
import '../secret_mask.dart';
import 'long_text_envelope.dart';
import 'message_actions.dart';
import 'message_translate.dart' show showTranslateSheet;
import 'message_selection.dart';
import 'quote_chip.dart';
import 'theme_role_tag.dart';

/// 用户消息:**右对齐的软气泡**,比页面深一档,像"按进去"的。
///
/// 禁配:气泡底上只用主文字 / 次级文字;三级文字(4.32)与主色(4.22)
/// 不过 AA。
///
/// 长按气泡里的字就地选字([MessageSelection])，可直接「编辑后重发」([onEdit])；
/// 选区上的「更多」打开完整菜单。
///
/// 以引用块开头的消息(引用回复),引文嵌在同一个气泡顶部
/// ([BubbleQuote],Muse 式),回复正文在它下面;复制、选择文字、编辑
/// 拿到的仍是发出去的原文。
///
/// 可识别的凭据(API Key、令牌、私钥、地址里的密码)只在屏幕上遮挡
/// ([SecretText]);复制、选择文字、编辑拿到的都是原文。已发送的消息每段
/// 带眼睛可以显示,乐观气泡只遮挡。
///
/// 超过一屏的全文折成一封信([LongTextEnvelope],与 AI 长回复同一套),
/// 信封面标「我发的长文」;点开信纸里仍是原文渲染,长按信封或信纸
/// 照常出复制/编辑/转发菜单。信封面标题预览同样遮挡凭据。
class UserBubble extends StatelessWidget {
  const UserBubble({
    super.key,
    required this.text,
    this.item,
    this.attachments,
    this.pendingLabel,
    this.pendingIcon = AppIcons.queued,
    this.pendingActions = const [],
    this.statusLabel,
    this.statusIcon = AppIcons.steer,
    this.onEdit,
    this.onQuote,
    this.onForward,
    this.onTap,
    this.stamp,
    this.onDelete,
    this.onQuoteTap,
    this.quotedName = '阿悟',
    this.deleteRemovesContext = true,
  });

  final String text;

  /// Durable transcript item; null for optimistic pending bubbles or standalone previews.
  final UserChatItem? item;

  /// Images and file cards, shown right-aligned above the bubble (附件不塞进
  /// 气泡里)。
  final Widget? attachments;

  /// 非空 = 乐观气泡(还没被 DSH 回显),显示在气泡下方("发送中" / "排队中")。
  final String? pendingLabel;
  final IconData pendingIcon;

  /// Small text actions after the pending label ("改为步间带上", "撤回").
  final List<(String, VoidCallback)> pendingActions;

  /// 已回显消息的状态小字(如插话等 AI 下一步):和 pending 同一行式,
  /// 但气泡不压暗、长按照常。pending 在时以 pending 为准。
  final String? statusLabel;
  final IconData statusIcon;

  /// "编辑后重发" in the selection toolbar and the full menu. Optimistic
  /// bubbles leave it out; they have "撤回" instead.
  final VoidCallback? onEdit;

  /// "引用" in the long-press menu (and in 选择文字); null leaves it out.
  final ValueChanged<String>? onQuote;

  /// 「转发」:发到其他对话;null = 只读场合,不给转。
  final VoidCallback? onForward;

  /// A tap on the bubble (its text or its padding); the list opens [stamp].
  final VoidCallback? onTap;

  /// The line under the bubble that a tap opens (when it was sent).
  final Widget? stamp;

  /// 「删除」:本地隐藏这条消息;null = 乐观气泡或只读场合,不给删。
  final VoidCallback? onDelete;

  /// 点气泡上方引用小条定位原消息;null = 找不到原消息,只显示。
  final VoidCallback? onQuoteTap;
  final String quotedName;

  /// 删除确认里能不能说「AI 上下文也不再读它」;外部 Agent 对话为假。
  final bool deleteRemovesContext;

  /// What the bubble shows: a generation request without its header.
  String get _shown => GenerateHeader.parse(text)?.description ?? text;

  Future<void> _menu(BuildContext context) async {
    final onEdit = this.onEdit;
    final onQuote = this.onQuote;
    final action = await showMessageMenu(
      context,
      // 菜单顶部的预览也是显示,同样遮挡;预览会把 `**` 当粗体删掉,
      // 所以这里用 •。
      text: maskSecrets(_shown, mark: '•'),
      extra: item == null ? const [] : nativeUserMessageMenuGroups(context, item!, text: _shown),
      actions: [
        MessageAction.copy,
        MessageAction.selectText,
        MessageAction.translate,
        if (onQuote != null) MessageAction.quote,
        if (onForward != null) MessageAction.forward,
        if (onEdit != null) MessageAction.edit,
        if (onDelete != null) MessageAction.delete,
      ],
    );
    if (!context.mounted || action == null) return;
    switch (action) {
      case MessageAction.copy:
        await copyMessage(context, _shown);
      case MessageAction.selectText:
        await showSelectTextSheet(context, _shown, onQuote: onQuote);
      case MessageAction.translate:
        await showTranslateSheet(context, _shown);
      case MessageAction.edit:
        onEdit?.call();
      case MessageAction.quote:
        // The message's own words: an earlier quote it opened with stays out.
        onQuote?.call(splitQuote(_shown).body);
      case MessageAction.forward:
        onForward?.call();
      case MessageAction.delete:
        if (await confirmDeleteMessage(context, removesContext: deleteRemovesContext)) onDelete?.call();
      case MessageAction.share ||
          MessageAction.readAloud ||
          MessageAction.secondLook ||
          MessageAction.turnDetail ||
          MessageAction.regenerate ||
          MessageAction.branch:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final surfaces = DshSurfaces.of(context);
    final themeStyle = DshThemeStyle.of(context);
    final scheme = Theme.of(context).colorScheme;
    final bubbleVariant = themeStyle.components.userBubbleStyle;
    final textColor = switch (bubbleVariant) {
      ThemeUserBubbleStyle.accent => scheme.onPrimaryContainer,
      ThemeUserBubbleStyle.minimal => scheme.onSurface,
      ThemeUserBubbleStyle.gradient => scheme.onPrimary,
      _ => surfaces.onUserBubble,
    };
    final style = AppType.chatBody(context, color: textColor);
    // A generation request (generation mode's parameter header on the first
    // line): the description is the bubble, the parameters a small line under
    // the bubble; the header itself is for the host's plugin.
    final generate = GenerateHeader.parse(text);
    final shown = generate?.description ?? text;
    final (:quote, :body) = splitQuote(shown);
    final interactive = pendingLabel == null;
    // Long-press selects in place. `@` references draw as chips; text with a
    // credential stays a plain SecretText.
    final Widget content = ReferenceText(quote == null ? shown : body, style: style, interactive: interactive);
    // The quote embeds at the top of the reply bubble (Muse style);
    // display only, credentials in it stay masked.

    // Its own semantics node, carrying the text; a screen reader's long-press
    // opens the menu.
    final Decoration bubbleDecoration = themeStyle.pack == null
        ? ShapeDecoration(color: surfaces.userBubble, shape: AppShape.bubble)
        : switch (bubbleVariant) {
            ThemeUserBubbleStyle.soft => ShapeDecoration(color: surfaces.userBubble, shape: themeStyle.bubbleShape()),
            ThemeUserBubbleStyle.outlined => ShapeDecoration(
              color: surfaces.userBubble.withValues(alpha: 0.72),
              shape: themeStyle.bubbleShape(
                themeStyle.userBubbleBorder ?? scheme.outlineVariant,
                themeStyle.borderWidth.clamp(0.8, 2.0),
              ),
            ),
            ThemeUserBubbleStyle.accent => ShapeDecoration(
              color: scheme.primaryContainer,
              shape: themeStyle.bubbleShape(),
            ),
            ThemeUserBubbleStyle.minimal => BoxDecoration(
              border: Border(right: BorderSide(color: themeStyle.rule ?? scheme.primary, width: 2.5)),
            ),
            ThemeUserBubbleStyle.gradient => ShapeDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  scheme.primary,
                  Oklch.fromColor(scheme.primary).copyWith(h: (Oklch.fromColor(scheme.primary).h + 24) % 360).toColor(),
                ],
              ),
              shape: themeStyle.bubbleShape(),
            ),
          };
    // 选字层:气泡与拆开的信纸共用,菜单/编辑/引用拿到的都是原文。
    Widget selection(Widget child) => MessageSelection(
      text: _shown,
      onQuote: onQuote,
      onEdit: onEdit,
      onMore: () => _menu(context),
      onTap: onTap,
      extraActions: item == null
          ? null
          : (selected, clearSelection) => nativeSelectionToolbarItems(
              context,
              resolveMessageId: (ref, sessionId) => ref.read(chatProvider(sessionId).notifier).userMessageId(item!),
              selected: selected,
              clearSelection: clearSelection,
            ),
      child: child,
    );
    // 超一屏折信:信纸是浅色纸面,字色换回主文字,不用气泡底上的配色。
    // 只折她真发的长文:合成/系统来源与内部提示词(陪聊提示词、注记、
    // 内置设置)本就不该进消息流,万一漏到这里也不许冒充「我发的长文」。
    // 无 item 是乐观气泡/预览,按真发算;陪聊气泡与注记还原的是她原话。
    final sourceKind = item?.sourceKind;
    final humanSent =
        (sourceKind == null || sourceKind == 'user' || sourceKind == 'sdk-user' || sourceKind == 'companion-lane') &&
        !isCompanionInternalText(text) &&
        !isBuiltInSetupMessage(text);
    final fold = humanSent && body.trim().isNotEmpty && shouldFoldLongText(body);
    final letterStyle = AppType.chatBody(context, color: scheme.onSurface);
    final Widget bubble = fold
        ? Semantics(
            container: true,
            header: true,
            onLongPress: () => _menu(context),
            child: LongTextEnvelope(
              text: maskSecrets(body, mark: '•'),
              label: '我发的长文',
              onLongPress: () => _menu(context),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [selection(ReferenceText(body, style: letterStyle, interactive: interactive))],
              ),
            ),
          )
        : Semantics(
            container: true,
            header: true,
            onLongPress: () => _menu(context),
            // The padding's taps; the text's come through MessageSelection.
            child: GestureDetector(
              onTap: onTap,
              child: DecoratedBox(
                decoration: bubbleDecoration,
                child: Padding(
                  padding: themeStyle.pack == null
                      ? const EdgeInsets.symmetric(horizontal: 16, vertical: 8)
                      : EdgeInsets.symmetric(
                          horizontal: themeStyle.shapes.bubblePadH,
                          vertical: themeStyle.shapes.bubblePadV,
                        ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [if (body.trim().isNotEmpty || quote == null) selection(content)],
                  ),
                ),
              ),
            ),
          );

    final roleTag = themeStyle.pack == null ? null : themeRoleTag(context, themeStyle, user: true);

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth * (themeStyle.pack == null ? 0.82 : themeStyle.shapes.bubbleMaxWidth);
        // Explicit nodes: the bubble's long-press node must not pull the
        // attachments' labels into one merged node.
        return Semantics(
          explicitChildNodes: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              ?roleTag,
              if (attachments case final a?)
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth),
                  child: pendingLabel == null ? a : Opacity(opacity: 0.72, child: a),
                ),
              if (attachments != null && shown.trim().isNotEmpty) const SizedBox(height: 8),
              if (quote != null)
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth),
                  child: QuoteAbove(quote: quote, quotedName: quotedName, onTap: onQuoteTap),
                ),
              if (body.trim().isNotEmpty || quote != null || shown.trim().isNotEmpty)
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth),
                  child: Transform.translate(
                    offset: Offset(0, quote == null ? 0 : -QuoteAbove.overlap),
                    child: AnimatedOpacity(
                      opacity: pendingLabel == null ? 1 : 0.72,
                      duration: AppMotion.of(context, AppMotion.quick),
                      child: bubble,
                    ),
                  ),
                ),
              if (generate case (:final header, description: _))
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth),
                  child: Padding(
                    padding: EdgeInsets.only(
                      top: shown.trim().isEmpty && attachments == null ? 0 : GenerateParamsLine.gap,
                      right: GenerateParamsLine.inset,
                    ),
                    child: GenerateParamsLine(header: header),
                  ),
                ),
              // 气泡下方小三点:与长按同一套菜单,旧消息也进得去。
              // 只给已落盘、真有编辑/转发/删除可做的消息;乐观气泡与
              // 只读场合(回放/预览)不露。
              if (onEdit != null || onForward != null || onDelete != null)
                Transform.translate(
                  offset: Offset(0, quote == null ? 0 : -QuoteAbove.overlap),
                  child: MessageMoreButton(onTap: () => _menu(context)),
                ),
              if (stamp != null)
                Transform.translate(offset: Offset(0, quote == null ? 0 : -QuoteAbove.overlap), child: stamp),
              Transform.translate(
                offset: Offset(0, quote == null ? 0 : -QuoteAbove.overlap),
                child: _PendingSlot(
                  label: pendingLabel ?? statusLabel,
                  icon: pendingLabel != null ? pendingIcon : statusIcon,
                  actions: pendingActions,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// [_PendingMeta] 的位置:回显时(同一行,标签变成 null)这一行和输入条上
/// 的胶囊同一节奏收起,气泡平稳落位,不会"啪"地矮一截。收起途中还画着
/// 最后一次的状态。
class _PendingSlot extends StatefulWidget {
  const _PendingSlot({required this.label, required this.icon, required this.actions});

  final String? label;
  final IconData icon;
  final List<(String, VoidCallback)> actions;

  @override
  State<_PendingSlot> createState() => _PendingSlotState();
}

class _PendingSlotState extends State<_PendingSlot> {
  late _PendingMeta? _last = _meta();

  _PendingMeta? _meta() => switch ((widget.label, widget.actions.isEmpty)) {
    (final label?, _) => _PendingMeta(label: label, icon: widget.icon, actions: widget.actions),
    // No label but actions (Chat 排队气泡只留撤回): the line still shows.
    (null, false) => _PendingMeta(label: null, icon: widget.icon, actions: widget.actions),
    (null, true) => null,
  };

  @override
  void didUpdateWidget(_PendingSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Echoed: keep the last line (without its buttons) while it folds away.
    _last =
        _meta() ??
        switch (_last) {
          final last? => _PendingMeta(label: last.label, icon: last.icon, actions: const []),
          null => null,
        };
  }

  @override
  Widget build(BuildContext context) => ExpandReveal(
    open: widget.label != null || widget.actions.isNotEmpty,
    duration: AppMotion.standard,
    curve: AppMotion.std,
    child: Align(alignment: Alignment.centerRight, child: _last ?? const SizedBox.shrink()),
  );
}

/// 乐观气泡下方的状态与文字操作;放不下时按可用宽度换行。
///
/// 右端与气泡的直边对齐(缩进 8):只有状态时状态文字留 8;有操作时最后
/// 一个操作自带左右 8 的点按区,文字同样停在 8 处。
class _PendingMeta extends StatelessWidget {
  const _PendingMeta({required this.label, required this.icon, required this.actions});

  final String? label;
  final IconData icon;
  final List<(String, VoidCallback)> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = DshColors.of(context).textTertiary;
    final style = theme.textTheme.labelSmall?.copyWith(color: muted);
    return Padding(
      padding: EdgeInsets.only(top: actions.isEmpty ? 4 : 0, right: actions.isEmpty ? 8 : 0),
      child: Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        children: [
          if (label case final label?)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 12, color: muted),
                const SizedBox(width: 4),
                Flexible(child: Text(label, style: style)),
              ],
            ),
          for (final (text, onTap) in actions)
            TextButton(
              onPressed: onTap,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.padded,
                visualDensity: VisualDensity.compact,
                textStyle: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w600),
              ),
              child: Text(text),
            ),
        ],
      ),
    );
  }
}

/// 「图像 · 3:4 · 2 张」 under a generation request: the pending line's look
/// (12 icon, small tertiary text), its right end 8 in from the bubble's
/// straight edge.
class GenerateParamsLine extends StatelessWidget {
  const GenerateParamsLine({super.key, required this.header});

  final GenerateHeader header;

  /// Bubble → line.
  static const gap = 4.0;

  /// The bubble's right edge → the line's end.
  static const inset = 8.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = DshColors.of(context).textTertiary;
    final video = header.kind == GenerateKind.video;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(video ? AppIcons.generateVideo : AppIcons.generateImage, size: 12, color: muted),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            mediaParamsLine(
              video: video,
              aspect: header.aspect,
              count: header.count,
              seconds: header.seconds,
              resolution: header.resolution,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: muted)),
          ),
        ),
      ],
    );
  }
}
