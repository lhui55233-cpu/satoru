// One menu for every message, after DSH Web's `MessageIconActions` (copy,
// branch) with a long-press sheet. Long-press a bubble or a reply,
// or tap ⋯ at the end of a reply's action row: the same sheet. A preview, then
// what you do with this message, then what opens a new conversation (DSH
// forks; the source stays as it is). Pictures in messages get the same sheet
// with the picture as the preview.

import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../common/app_sheet.dart';
import '../../common/confirm_delete.dart';
import '../../settings/settings_widgets.dart' show SettingsTile;
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../render/markdown_body.dart';
import 'message_actions.dart' show copyMessage;
import 'message_translate.dart' show showTranslateSheet;

/// What the message menu offers, in its order. The ones that open a new conversation
/// ([forks]) sit in the second group.
enum MessageAction {
  copy(AppIcons.copy),
  selectText(AppIcons.selectText),
  translate(AppIcons.translate),
  quote(AppIcons.quote),
  forward(AppIcons.forward),
  share(AppIcons.share),
  readAloud(AppIcons.readAloud),
  secondLook(AppIcons.hive),
  turnDetail(AppIcons.trajectory),
  regenerate(AppIcons.regenerate),
  branch(AppIcons.fork),
  edit(AppIcons.edit),
  delete(AppIcons.delete);

  const MessageAction(this.icon);
  final IconData icon;

  String get label => switch (this) {
    MessageAction.copy => appL10n.commonCopy,
    MessageAction.selectText => appL10n.chatSelectText,
    // 中文硬编码(l10n 生成器不在快照里,同转发先例)。
    MessageAction.translate => '翻译',
    MessageAction.quote => appL10n.chatQuote,
    // 中文硬编码(l10n 生成器不在快照里,同删除提示先例)。
    MessageAction.forward => '转发',
    MessageAction.share => appL10n.commonShare,
    MessageAction.readAloud => appL10n.speechReadAloud,
    MessageAction.secondLook => appL10n.hiveLook,
    MessageAction.turnDetail => appL10n.activityTraceTitle,
    MessageAction.regenerate => appL10n.chatRegenerate,
    MessageAction.branch => appL10n.chatBranchFromHere,
    MessageAction.edit => appL10n.chatEditAndResend,
    MessageAction.delete => appL10n.commonDelete,
  };

  String? get hint => switch (this) {
    MessageAction.translate => '中英互译',
    MessageAction.forward => '发到其他对话',
    MessageAction.secondLook => appL10n.hiveLookHint,
    MessageAction.regenerate => appL10n.chatRegenerateHint,
    MessageAction.branch => appL10n.chatBranchHint,
    MessageAction.edit => appL10n.chatEditResendHint,
    MessageAction.delete => '只从这台设备移除',
    _ => null,
  };

  /// Opens a new conversation (a fork); the second group.
  bool get forks => switch (this) {
    MessageAction.regenerate || MessageAction.branch || MessageAction.edit => true,
    _ => false,
  };
}

/// What the menu of a picture in a message offers.
enum ImageAction {
  save(AppIcons.save),
  share(AppIcons.share);

  const ImageAction(this.icon);
  final IconData icon;

  String get label => switch (this) {
    ImageAction.save => appL10n.chatSaveToPhotos,
    ImageAction.share => appL10n.commonShare,
  };
}

/// The message menu: a short preview of [text], then [actions] in two
/// groups — this message, then the ones that open a new conversation.
/// [actions] keep their [MessageAction] order whatever order they come in.
/// [extra] groups follow under their titles (a plugin's items, under its
/// name); their taps run once the sheet has closed.
Future<MessageAction?> showMessageMenu(
  BuildContext context, {
  required String text,
  required List<MessageAction> actions,
  List<MenuGroup> extra = const [],
}) {
  Feel.press();
  final ordered = [
    for (final action in MessageAction.values)
      if (actions.contains(action)) action,
  ];
  return showAppSheet<MessageAction>(
    context,
    // As tall as the rows need (up to the screen), not the default 9/16:
    // a reply's full menu would otherwise hide its last rows below a scroll.
    isScrollControlled: true,
    builder: (sheet) => MenuSheet(
      preview: MenuTextPreview(text),
      groups: [
        for (final forks in [false, true])
          [
            for (final action in ordered)
              if (action.forks == forks)
                MenuItem(
                  icon: action.icon,
                  label: action.label,
                  hint: action.hint,
                  danger: action == MessageAction.delete,
                  onTap: () => Navigator.pop(sheet, action),
                ),
          ],
        for (final group in extra)
          [
            for (final item in group.items)
              MenuItem(
                icon: item.icon,
                label: item.label,
                hint: item.hint,
                onTap: () {
                  Navigator.pop(sheet);
                  item.onTap();
                },
              ),
          ],
      ],
      titles: [null, null, for (final group in extra) group.title],
    ),
  );
}

/// The menu of a picture in a message: the card lifts over a blurred,
/// darkened chat with its actions floating under it (Hark), named [name].
Future<ImageAction?> showImageMenu(
  BuildContext context, {
  required ImageProvider image,
  String? name,
  List<ImageAction> actions = ImageAction.values,
}) async {
  final picked = await showLiftedImageMenu(
    context,
    image: image,
    name: name,
    items: [for (final action in actions) (action.icon, action.label, action.name)],
  );
  return picked == null ? null : ImageAction.values.byName(picked);
}

/// A picture lifted out of the chat: the card shrinks into the upper left
/// over strong blur, [items] (icon, label, id) in a narrow card under its
/// left edge (Hark). Answers
/// with the picked id. Single, deck and full-screen pictures share it.
Future<String?> showLiftedImageMenu(
  BuildContext context, {
  required ImageProvider image,
  String? name,
  required List<(IconData, String, String)> items,
}) {
  Feel.press();
  return Navigator.of(context).push<String>(
    PageRouteBuilder<String>(
      opaque: false,
      barrierColor: Colors.transparent,
      transitionDuration: AppMotion.of(context, AppMotion.standard),
      reverseTransitionDuration: AppMotion.of(context, AppMotion.quick),
      pageBuilder: (routeContext, animation, _) =>
          _LiftedImageMenu(image: image, name: name, items: items, animation: animation),
    ),
  );
}

class _LiftedImageMenu extends StatelessWidget {
  const _LiftedImageMenu({required this.image, required this.name, required this.items, required this.animation});

  final ImageProvider image;
  final String? name;
  final List<(IconData, String, String)> items;
  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = Color.lerp(scheme.primary, Colors.black, dark ? 0.2 : 0.55)!;
    final t = AppMotion.glide.transform(animation.value.clamp(0.0, 1.0));
    return Material(
      type: MaterialType.transparency,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => Navigator.pop(context),
        child: Stack(
          fit: StackFit.expand,
          children: [
            BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 22 * t, sigmaY: 22 * t),
              child: ColoredBox(color: Colors.black.withValues(alpha: 0.42 * t)),
            ),
            // Hark's lift: the card shrinks into the upper left, its menu
            // a narrow card tucked under the card's left edge.
            SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(28, 64, 28, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Transform.scale(
                      scale: 0.88 + 0.12 * t,
                      alignment: Alignment.topLeft,
                      child: Container(
                        decoration: ShapeDecoration(
                          color: scheme.surface,
                          shape: Squircle.border(AppShape.lg),
                          shadows: AppShadow.photo(ink, dark: dark),
                        ),
                        child: Squircle.clip(
                          radius: AppShape.lg,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: MediaQuery.sizeOf(context).width * 0.30,
                              maxHeight: 300,
                            ),
                            child: Image(
                              image: image,
                              width: MediaQuery.sizeOf(context).width * 0.30,
                              fit: BoxFit.contain,
                              gaplessPlayback: true,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Opacity(
                      opacity: t,
                      child: Container(
                        width: (MediaQuery.sizeOf(context).width * 0.34).clamp(168.0, 220.0),
                        decoration: ShapeDecoration(
                          color: scheme.surface,
                          shape: Squircle.border(AppShape.lg),
                          shadows: AppShadow.card(ink, dark: dark),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final (icon, label, id) in items)
                              SettingsTile(
                                icon: icon,
                                tinted: false,
                                title: label,
                                chevron: false,
                                onTap: () => Navigator.pop(context, id),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A titled group of rows after a menu's own.
class MenuGroup {
  const MenuGroup({required this.title, required this.items});

  final String title;
  final List<MenuItem> items;
}

/// One row of a [MenuSheet].
class MenuItem {
  const MenuItem({required this.icon, required this.label, required this.onTap, this.hint, this.danger = false});

  final IconData icon;
  final String label;
  final String? hint;
  final VoidCallback onTap;
  final bool danger;
}

/// The sheet every message and picture menu uses: [preview], then each of
/// [groups] as one card (empty groups are skipped). Taller than the screen,
/// it scrolls.
class MenuSheet extends StatelessWidget {
  const MenuSheet({super.key, required this.preview, required this.groups, this.titles = const []});

  final Widget preview;
  final List<List<MenuItem>> groups;

  /// Titles of [groups] by index (none past its end, or null).
  final List<String?> titles;

  /// Left and right of the preview: the card's edge plus 4, where the rows'
  /// own content starts to breathe.
  static const previewInset = kSheetGutter + 4;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(padding: const EdgeInsets.fromLTRB(previewInset, 0, previewInset, 10), child: preview),
            for (final (index, group) in groups.indexed)
              if (group.isNotEmpty)
                SheetGroup(
                  title: index < titles.length ? titles[index] : null,
                  children: [
                    for (final item in group)
                      SettingsTile(
                        icon: item.icon,
                        tinted: false,
                        danger: item.danger,
                        title: item.label,
                        subtitle: item.hint,
                        chevron: false,
                        onTap: item.onTap,
                      ),
                  ],
                ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}

/// A message's first lines, quiet, at the top of its menu.
class MenuTextPreview extends StatelessWidget {
  const MenuTextPreview(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      menuPreview(text),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
    );
  }
}

/// A picture's thumbnail and name at the top of its menu.
class MenuImagePreview extends StatelessWidget {
  const MenuImagePreview({super.key, required this.image, this.name});

  final ImageProvider image;
  final String? name;

  static const size = 56.0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final placeholder = theme.colorScheme.onSurface.withValues(alpha: 0.06);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Row(
      children: [
        Squircle.clip(
          radius: AppShape.sm,
          child: SizedBox.square(
            dimension: size,
            child: Image(
              image: ResizeImage(image, width: (size * dpr).round(), policy: ResizeImagePolicy.fit),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => ColoredBox(color: placeholder),
              frameBuilder: (context, child, frame, sync) =>
                  frame == null && !sync ? ColoredBox(color: placeholder) : child,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            (name?.trim().isNotEmpty ?? false) ? name!.trim() : l10n.chatImage,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

/// The menu's preview line: Markdown emphasis, code ticks and heading marks
/// dropped, blank lines folded.
String menuPreview(String text) => text
    .replaceAll(RegExp(r'\*\*|__|`+'), '')
    .replaceAll(RegExp(r'^\s{0,3}#{1,6}\s+', multiLine: true), '')
    .replaceAll(RegExp(r'\n\s*\n+'), '\n')
    .trim();

/// 「选择文字」: the whole message, freely selectable. Replies render as
/// Markdown ([markdown]), prompts as plain text. With [onQuote], the
/// selection toolbar also offers 「引用」: the sheet closes and the selected
/// passage goes to [onQuote].
Future<void> showSelectTextSheet(
  BuildContext context,
  String text, {
  bool markdown = false,
  ValueChanged<String>? onQuote,
}) {
  return showAppSheet<void>(
    context,
    heightFactor: 0.85,
    builder: (sheet) => _SelectTextSheet(
      text: text,
      markdown: markdown,
      onCopyAll: () {
        Navigator.pop(sheet);
        copyMessage(context, text);
      },
      onQuote: onQuote == null
          ? null
          : (selected) {
              Navigator.pop(sheet);
              onQuote(selected);
            },
    ),
  );
}

class _SelectTextSheet extends StatefulWidget {
  const _SelectTextSheet({required this.text, required this.markdown, required this.onCopyAll, this.onQuote});

  final String text;
  final bool markdown;
  final VoidCallback onCopyAll;
  final ValueChanged<String>? onQuote;

  @override
  State<_SelectTextSheet> createState() => _SelectTextSheetState();
}

class _SelectTextSheetState extends State<_SelectTextSheet> {
  /// What is selected right now (plain text).
  String _selected = '';

  Widget _toolbar(BuildContext context, SelectableRegionState region) {
    final items = [...region.contextMenuButtonItems];
    final onQuote = widget.onQuote;
    final selected = _selected;
    if (onQuote != null && selected.trim().isNotEmpty) {
      final copy = items.indexWhere((item) => item.type == ContextMenuButtonType.copy);
      items.insert(
        copy + 1,
        ContextMenuButtonItem(
          label: MessageAction.quote.label,
          onPressed: () {
            region.hideToolbar();
            onQuote(selected);
          },
        ),
      );
    }
    if (selected.trim().isNotEmpty) {
      items.add(
        ContextMenuButtonItem(
          label: MessageAction.translate.label,
          onPressed: () {
            region.hideToolbar();
            showTranslateSheet(context, selected);
          },
        ),
      );
    }
    return glassSelectionToolbar(context, region.contextMenuAnchors, items);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetHeader(
          l10n.chatSelectText,
          actions: [TextButton(onPressed: widget.onCopyAll, child: Text(l10n.chatCopyAll))],
        ),
        Expanded(
          // Scrollables inside the region participate in Flutter's edge auto-scroll.
          child: SelectionArea(
            selectionControls: glassSelectionControls,
            onSelectionChanged: (content) => _selected = content?.plainText ?? '',
            contextMenuBuilder: _toolbar,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 32),
              child: widget.markdown
                  ? MarkdownBody(text: widget.text, selectable: false)
                  : Text(widget.text, style: AppType.chatBody(context, color: theme.colorScheme.onSurface)),
            ),
          ),
        ),
      ],
    );
  }
}

/// 删除一条消息的确认:引擎历史删不掉单条,删除是本地隐藏,明说。
/// [removesContext] 为假(外部 Agent 对话,没有上下文过滤登记)时不谎称
/// AI 不再读它,只说界面消失。
/// 文案中文硬编码(l10n 生成器不在快照里,同新对话设置先例)。
Future<bool> confirmDeleteMessage(BuildContext context, {bool removesContext = true}) => confirmDelete(
  context,
  title: '删除这条消息？',
  body: removesContext ? '界面消失，重启也不会回来，AI 上下文也不再读它。删错可以撤回。' : '只从这台设备的界面移除，重启也不会回来；对方 Agent 那边仍记得。删错可以撤回。',
);
