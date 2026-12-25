import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../common/fade_in.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'empty_actions.dart';

/// 新对话的空状态(Muse 式):整屏留白,不放问候、建议卡或提示行。
/// 只剩功能件,收在输入框上方一小排:
///
/// - 连不上引擎时:一句状态 + 主操作胶囊(「重新连接」/「安装运行环境」/
///   「启动引擎」),同一规格、原地互换;
/// - 连上时:工作区胶囊,以及这次对话的选项行(引擎、预设、权限、
///   文件夹、模型),都是安静的小胶囊 / 小字入口。
///
/// 左右与顶栏、输入条一样离屏幕 12,宽屏时与输入条同宽居中。
class ChatEmptyState extends StatelessWidget {
  const ChatEmptyState({
    super.key,
    required this.connected,
    this.connecting = false,
    this.starting = false,
    this.tidying = false,
    this.onReconnect,
    this.idle,
    this.workspace,
    this.onWorkspace,
    this.options,
  });

  final bool connected;
  final bool connecting;

  /// The on-device engine is booting.
  final bool starting;

  /// Booting includes the one-time tidy of plugin files (RuntimeStatus.tidyingFiles).
  final bool tidying;

  /// The engine could not be reached: the one primary pill, 「重新连接」,
  /// where the workspace chip goes.
  final VoidCallback? onReconnect;

  /// 本机 is down and won't come up by itself (not installed, or stopped
  /// with 打开 App 时自动启动 off): the status line says so and the one
  /// primary pill fixes it (「安装运行环境」 / 「启动引擎」).
  final ChatIdleAction? idle;

  /// The workspace the new conversation starts in (null: the default).
  final String? workspace;

  /// Switches [workspace].
  final VoidCallback? onWorkspace;

  /// The new conversation's options (engine, preset, permissions, folder,
  /// model), one row of quiet items under the workspace chip. Shown only
  /// while connected.
  final Widget? options;

  /// Same side margin and width cap as the header pills and the composer.
  static const sideMargin = AppSpace.floatInset;
  static const maxWidth = AppSpace.floatingWidth;

  /// The status line → the pill under it.
  static const slotGap = 16.0;

  /// The workspace chip → the options row.
  static const optionsGap = 12.0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final retry = connected ? null : onReconnect;
    final idle = connected || retry != null ? null : this.idle;
    // Connected, the page says nothing: the status line is only for the
    // states where the chat cannot start yet.
    final status = connected
        ? null
        : retry != null
        ? l10n.commonEngineUnreachable
        : idle != null
        ? idle.message
        : starting
        ? (tidying ? l10n.phoneEngineTidyingFilesEllipsis : l10n.viewEmptyStarting)
        : connecting
        ? l10n.viewEmptyConnecting
        : l10n.viewEmptyDisconnected;

    // One slot: the primary pill or the workspace chip, the same height,
    // swapped in place.
    final Widget? slot = retry != null
        ? EmptyPrimaryPill(key: const ValueKey('reconnect'), label: l10n.viewEmptyReconnect, onTap: retry)
        : idle != null
        ? EmptyPrimaryPill(key: ValueKey(idle.label), label: idle.label, onTap: idle.onTap)
        : workspace != null && connected
        ? ConstrainedBox(
            key: const ValueKey('workspace'),
            constraints: const BoxConstraints(maxWidth: 280),
            child: QuietChip(
              icon: AppIcons.workspace,
              label: l10n.viewEmptyWorkspace(workspace!),
              trailing: onWorkspace == null ? null : AppIcons.expand,
              onTap: onWorkspace,
              onTapHint: l10n.viewEmptySwitchWorkspace,
            ),
          )
        : null;

    var order = 0;
    Widget enter(Widget child) => FadeSlideIn(index: order++, child: child);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: sideMargin),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: maxWidth),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (status != null)
                enter(
                  AnimatedSwitcher(
                    duration: AppMotion.of(context, AppMotion.quick),
                    child: Text(
                      status,
                      key: ValueKey(status),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyLarge?.copyWith(color: dsh.textTertiary),
                    ),
                  ),
                ),
              if (slot != null) ...[
                if (status != null) const SizedBox(height: slotGap),
                enter(
                  Align(
                    alignment: Alignment.center,
                    child: AnimatedSwitcher(duration: AppMotion.of(context, AppMotion.quick), child: slot),
                  ),
                ),
              ],
              if (connected && options != null) ...[
                if (slot != null) const SizedBox(height: optionsGap),
                enter(Align(alignment: Alignment.center, child: options!)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// [ChatEmptyState.idle]: what the status line says and the pill under it.
class ChatIdleAction {
  const ChatIdleAction({required this.message, required this.label, required this.onTap});

  final String message;
  final String label;
  final VoidCallback onTap;
}
