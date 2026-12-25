import 'package:flutter/material.dart';

import '../../feel/feel.dart';
import '../common/pressable.dart';
import '../theme/app_icons.dart';
import '../theme/motion.dart';

/// One destination in [MuseBottomBar].
@immutable
class MuseBottomBarItem {
  const MuseBottomBarItem({
    required this.icon,
    required this.label,
    this.selectedIcon,
    this.badgeCount = 0,
    this.enabled = true,
    this.busy = false,
  });

  final IconData icon;

  /// The filled form shown while selected, where the glyph set has one;
  /// null keeps [icon] and the selected pill carries the state.
  final IconData? selectedIcon;

  /// Read out by screen readers; the bar itself shows no words.
  final String label;

  /// Unread count pinned to the icon's top-right; 0 hides it.
  final int badgeCount;

  /// False greys the glyph and swallows taps （重启 on a remote host, while
  /// the engine is busy, …).
  final bool enabled;

  /// Shows a ring instead of the glyph （重启 while the engine transitions).
  final bool busy;
}

/// 底部导航栏（GPT 骨架、Satoru 暖色）:悬浮输入胶囊下方一排四个纯图标
/// (对话 / 浏览器 / 终端 / 重启),不带文字标签,无顶部分隔线。选中项带
/// 浅色胶囊底、图标转深色,未选中灰;高度 52 + 底部安全区。终端打开
/// 当前对话的终端;文件不在底栏,聊天页左滑拉出右边栏。重启是动作
/// 不是页面,永不选中,忙时转圈、不可用时置灰。标签文案由调用方给
/// (走现有 l10n),只进无障碍语义。
class MuseBottomBar extends StatelessWidget {
  const MuseBottomBar({super.key, required this.items, required this.selectedIndex, required this.onSelected});

  final List<MuseBottomBarItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  /// Bar height above the bottom safe area.
  static const height = 52.0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: scheme.surface,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: height,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final slot = constraints.maxWidth / items.length;
                return Stack(
                  children: [
                    // The selected pill glides to its slot instead of
                    // blinking from one icon to the next.
                    AnimatedPositioned(
                      duration: AppMotion.of(context, AppMotion.standard),
                      curve: AppMotion.glide,
                      left: slot * selectedIndex + (slot - 64) / 2,
                      top: (height - 38) / 2,
                      width: 64,
                      height: 38,
                      child: DecoratedBox(
                        key: const ValueKey('bottom-bar-selected-pill'),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        for (var i = 0; i < items.length; i++)
                          Expanded(
                            child: _Item(item: items[i], selected: i == selectedIndex, onTap: () => onSelected(i)),
                          ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item({required this.item, required this.selected, required this.onTap});

  final MuseBottomBarItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Selected reads warm brown (the accent), never plain black.
    final base = selected ? scheme.primary : scheme.onSurfaceVariant;
    final color = item.enabled ? base : base.withValues(alpha: 0.35);
    Widget icon = item.busy
        ? SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: color))
        : Icon(selected ? item.selectedIcon ?? item.icon : item.icon, size: AppIconSize.xl, color: color);
    if (item.badgeCount > 0) {
      icon = Badge(
        label: Text(item.badgeCount > 99 ? '99+' : '${item.badgeCount}'),
        backgroundColor: scheme.primary,
        textColor: scheme.onPrimary,
        child: icon,
      );
    }
    return Semantics(
      button: true,
      excludeSemantics: true,
      selected: selected,
      enabled: item.enabled,
      label: item.label,
      child: Pressable(
        enabled: item.enabled,
        scale: 0.92,
        behavior: HitTestBehavior.translucent,
        child: InkWell(
          onTap: item.enabled ? feelTap(onTap) : null,
          splashFactory: NoSplash.splashFactory,
          highlightColor: scheme.onSurface.withValues(alpha: 0.04),
          customBorder: const StadiumBorder(),
          child: Center(
            child: SizedBox(
              width: 64,
              height: 38,
              child: Center(
                child: AnimatedSwitcher(
                  duration: AppMotion.of(context, AppMotion.quick),
                  switchInCurve: AppMotion.enter,
                  switchOutCurve: AppMotion.exit,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: ScaleTransition(scale: animation, child: child),
                  ),
                  child: KeyedSubtree(key: ValueKey((selected, item.busy, item.badgeCount)), child: icon),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Satoru's shell bar, with caller-supplied labels (existing l10n at the
/// call site): 对话 / 浏览器 / 终端 / 重启. 终端 opens the current chat's
/// terminal; files live in the right drawer a left swipe pulls in, not
/// here. 重启 is the one-tap engine restart action, gated by the caller.
List<MuseBottomBarItem> museBottomBarItems({
  required String chat,
  required String browser,
  required String terminal,
  required String restart,
  int chatBadge = 0,
  bool restartEnabled = true,
  bool restartBusy = false,
}) => [
  MuseBottomBarItem(icon: AppIcons.chat, selectedIcon: AppIcons.chatFilled, label: chat, badgeCount: chatBadge),
  MuseBottomBarItem(icon: AppIcons.browser, label: browser),
  MuseBottomBarItem(icon: AppIcons.terminal, label: terminal),
  MuseBottomBarItem(icon: AppIcons.restart, label: restart, enabled: restartEnabled, busy: restartBusy),
];
