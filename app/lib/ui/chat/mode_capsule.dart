// 左边栏顶部的双模式开关:一个胶囊显示当前模式(Chat / Work),
// 点一下翻到另一边,照桌面端 ChatGPT 的切换逻辑,不两段并排占一行。
// 切换只换到另一边的对话,不改老对话的预设。

import 'package:flutter/material.dart';

import '../../state/chat_mode.dart';
import '../theme/app_icons.dart';
import '../theme/motion.dart';

class ModeCapsule extends StatelessWidget {
  const ModeCapsule({super.key, required this.mode, required this.onSelect});

  final ChatMode mode;
  final ValueChanged<ChatMode> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final label = mode == ChatMode.chat ? 'Chat' : 'Work';
    final other = mode == ChatMode.chat ? ChatMode.work : ChatMode.chat;
    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: scheme.primary,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('chat-mode-toggle'),
          onTap: () => onSelect(other),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 36, minWidth: 76),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AnimatedSwitcher(
                    duration: AppMotion.of(context, AppMotion.standard),
                    child: Text(
                      label,
                      key: ValueKey(label),
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: scheme.onPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(AppIcons.swap, size: 15, color: scheme.onPrimary),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
