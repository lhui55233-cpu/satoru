// 引用回复 in the composer and inside the bubble it becomes, Muse style:
// a full-width quote bar waits above the input, and once sent the passage
// sits at the top of the reply bubble itself, small and muted behind a
// left rule, with the reply text under it. The passage itself travels
// as a Markdown blockquote (`state/composer_quote.dart`).

import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../state/composer_quote.dart';
import '../../common/expand_reveal.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../secret_mask.dart';

/// 引用条:输入框上方整行,回复箭头 + 引文(最多两行)+ ✕。
class QuoteChip extends StatelessWidget {
  const QuoteChip({super.key, required this.quote, required this.onRemove});

  /// The passage (as quoted; shown folded to at most two lines).
  final String quote;
  final VoidCallback onRemove;

  /// Height at the default text size, one line of quote.
  static const minHeight = 40.0;

  /// The reply mark and the ✕.
  static const glyph = 16.0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = DshColors.of(context).textTertiary;
    // Display only, like the bubbles: the message sent keeps the original.
    final line = quoteLine(maskSecrets(quote, mark: '•'));
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: l10n.chatQuoteSemantics(line),
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: colors.onSurface.withValues(alpha: 0.05),
          shape: const SquircleBorder(borderRadius: AppShape.radiusMd),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: minHeight),
          child: Row(
            children: [
              const SizedBox(width: 12),
              ExcludeSemantics(
                child: Icon(AppIcons.reply, size: glyph, color: muted),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ExcludeSemantics(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    child: Text(
                      line,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant, height: 1.3),
                    ),
                  ),
                ),
              ),
              Semantics(
                container: true,
                button: true,
                label: l10n.chatRemoveQuote,
                child: GestureDetector(
                  onTap: onRemove,
                  behavior: HitTestBehavior.opaque,
                  child: const SizedBox.square(
                    dimension: minHeight,
                    child: Center(child: Icon(AppIcons.close, size: glyph)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What waits above the composer's text, for [Composer.tray]: the quote
/// bar, then the picked attachments. Both stretch the tray's width.
class ComposerTrayStack extends StatelessWidget {
  const ComposerTrayStack({super.key, this.quote, this.attachments});

  final Widget? quote;
  final Widget? attachments;

  /// Extra room above the quote bar, so it sits 12 from the glass's top.
  static const quoteTop = 4.0;

  /// Between the quote bar and the attachment row.
  static const quoteGap = 4.0;

  /// The stack, or null when there is nothing to show (no tray).
  static Widget? maybe({Widget? quote, Widget? attachments}) =>
      quote == null && attachments == null ? null : ComposerTrayStack(quote: quote, attachments: attachments);

  @override
  Widget build(BuildContext context) {
    final both = quote != null && attachments != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExpandReveal(
          open: quote != null,
          child: Padding(
            padding: const EdgeInsets.only(top: ComposerTrayStack.quoteTop),
            child: ClosingTrayChild(quote),
          ),
        ),
        AnimatedPadding(
          duration: AppMotion.of(context, AppMotion.collapse),
          curve: AppMotion.collapseCurve,
          padding: EdgeInsets.only(top: both ? ComposerTrayStack.quoteGap : 0),
          child: ExpandReveal(open: attachments != null, child: ClosingTrayChild(attachments)),
        ),
      ],
    );
  }
}

/// Keeps the outgoing tray inside [ExpandReveal] until it unmounts the child.
class ClosingTrayChild extends StatefulWidget {
  const ClosingTrayChild(this.child, {super.key});

  final Widget? child;

  @override
  State<ClosingTrayChild> createState() => _ClosingTrayChildState();
}

class _ClosingTrayChildState extends State<ClosingTrayChild> {
  Widget _last = const SizedBox.shrink();

  @override
  Widget build(BuildContext context) => _last = widget.child ?? _last;
}

/// 引用回复:上方小字「你回复了阿悟」加回复箭头,
/// 被引用的原消息是灰底小气泡,回复的蓝气泡叠在它下面、压住下沿。
/// 气泡上方的小条:「你回复了X」+ 灰底原消息(最多两行),点按定位原消息。
class QuoteAbove extends StatelessWidget {
  const QuoteAbove({super.key, required this.quote, this.quotedName = '阿悟', this.onTap});

  final String quote;
  final String quotedName;
  final VoidCallback? onTap;

  static const overlap = 12.0;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final muted = DshColors.of(context).textTertiary;
    final quoteStyle = AppType.chatBody(context, scale: 14 / 16, color: colors.onSurfaceVariant);
    final grey = DecoratedBox(
      decoration: ShapeDecoration(color: colors.onSurface.withValues(alpha: 0.06), shape: AppShape.bubble),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 9, 14, 9 + overlap),
        child: Text(
          quoteLine(maskSecrets(quote, mark: '•')),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: quoteStyle,
        ),
      ),
    );
    return Semantics(
      container: true,
      button: onTap != null,
      label: '你回复了$quotedName:${quoteLine(quote)}',
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppIcons.reply, size: 12, color: muted),
              const SizedBox(width: 4),
              Text(
                '你回复了$quotedName',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(color: muted, fontSize: 12),
              ),
              const SizedBox(width: 4),
            ],
          ),
          const SizedBox(height: 6),
          onTap == null ? grey : GestureDetector(onTap: onTap, behavior: HitTestBehavior.opaque, child: grey),
        ],
      ),
    );
  }
}

class QuotedReplyPreview extends StatelessWidget {
  const QuotedReplyPreview({
    super.key,
    required this.quote,
    required this.reply,
    this.quotedName = '阿悟',
    this.onQuoteTap,
  });

  final String quote;
  final String reply;
  final String quotedName;
  final VoidCallback? onQuoteTap;

  /// 蓝气泡上叠压住灰气泡下沿的高度。
  static const overlap = 12.0;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final surfaces = DshSurfaces.of(context);
    final replyStyle = AppType.chatBody(context, color: surfaces.onUserBubble);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        QuoteAbove(quote: quote, quotedName: quotedName, onTap: onQuoteTap),
        Transform.translate(
          offset: const Offset(0, -overlap),
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: surfaces.userBubble,
              shape: SquircleBorder(
                borderRadius: AppShape.radiusLg,
                side: BorderSide(color: colors.surface, width: 2),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(reply, style: replyStyle),
            ),
          ),
        ),
      ],
    );
  }
}

/// The quote a sent message opens with, Muse style: embedded at the top
/// of the reply bubble — small muted text behind a left rule, no label,
/// no bubble of its own. [color] is the bubble's text color; the passage
/// and rule are muted derivatives of it so accent/gradient bubbles stay
/// readable.
class BubbleQuote extends StatelessWidget {
  const BubbleQuote(this.quote, {super.key, this.color});

  final String quote;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final base = color ?? colors.onSurfaceVariant;
    final style = AppType.chatBody(context, scale: 14 / 16, color: base.withValues(alpha: 0.72));
    return Semantics(
      label: l10n.chatQuoteSemantics(quoteLine(quote)),
      excludeSemantics: true,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 3,
              decoration: BoxDecoration(color: base.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(2)),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(quoteLine(quote), maxLines: 3, overflow: TextOverflow.ellipsis, style: style),
            ),
          ],
        ),
      ),
    );
  }
}
