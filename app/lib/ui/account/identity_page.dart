// 身份页签 (profile identity tab), Muse-shaped: the name, 人设 / 记忆
// big cards. 个人偏好 / 可视化回复 live in 设置 › 个性化 (no repeat here).
// The memory card is the long-term memory manager.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../pets/pet_signals.dart' show agentIdentityProvider;
import '../../plugins/native/native_state.dart' show nativeSettingsItemsInGroupProvider;
import '../../state/memory_goals.dart';
import '../features/memory_goals_page.dart';
import '../plugins/native/native_settings_items.dart' show NativeSettingsItemTile;
import '../plugins/plugins_screen.dart';
import '../settings/settings_widgets.dart' show SettingsSection;
import '../settings/personalization_page.dart' show canEditReplyPrefs, replyPrefsSummary;
import '../settings/reply_prefs_page.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';

class IdentityPage extends ConsumerStatefulWidget {
  const IdentityPage({super.key, this.embedded = false});

  /// Inside the profile page's 身份 tab: the same content, no page frame
  /// and no repeated name (the profile header already shows it).
  final bool embedded;

  @override
  ConsumerState<IdentityPage> createState() => _IdentityPageState();
}

class _IdentityPageState extends ConsumerState<IdentityPage> {
  int? _memoryCount;

  @override
  void initState() {
    super.initState();
    unawaited(_loadCount());
  }

  Future<void> _loadCount() async {
    final entries = await MemoryGoalsStore().loadMemory();
    if (mounted) setState(() => _memoryCount = entries.length);
  }

  void _push(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  Future<void> _openMemory() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MemoryPage()));
    await _loadCount();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final name = ref.watch(agentIdentityProvider).name;
    final persona = canEditReplyPrefs(ref) ? replyPrefsSummary(ref) : null;
    final children = <Widget>[
      if (!widget.embedded)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
          child: Text(name, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
        ),
      // IntrinsicHeight: inside the profile tab's scroll list the height is
      // unbounded, and a stretched Row would demand infinite height.
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _BigCard(
                cardKey: const ValueKey('identity-persona-card'),
                title: l10n.personaCard,
                subtitle: persona ?? l10n.commonNotSet,
                colors: const [Color(0xFF8A6A5F), Color(0xFF6E4A52)],
                icon: AppIcons.profile,
                onTap: () => _push(const ReplyPrefsPage()),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _BigCard(
                cardKey: const ValueKey('identity-memory-card'),
                title: l10n.memoryCard,
                subtitle: _memoryCount == null ? '' : '$_memoryCount ${l10n.memoryCountSuffix}',
                colors: const [Color(0xFF1E7A3C), Color(0xFF0B4D24)],
                icon: AppIcons.history,
                onTap: () => unawaited(_openMemory()),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 8),
      const CrossWindowMemorySwitch(),
    ];
    if (widget.embedded) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );
    }
    return AppPage.list(title: l10n.hubIdentity, children: children);
  }
}

/// 跨窗口记忆开关（主入口在对话详情页，身份页签同源次级）：渲染记忆插件声明的 `memory-switch`
/// settings 项，与设置页 AI 区、插件面板按钮共用插件 `state.enabled`
/// 同一状态源，值流同步显示。插件没装/没启用时整行不出现，
/// 不留假开关。上面的记忆大卡是手动长期记忆，与此无关。
class CrossWindowMemorySwitch extends ConsumerWidget {
  const CrossWindowMemorySwitch({super.key, this.showMissing = false});

  /// 对话详情页主入口:插件未装也明说并引导去插件页,不做假开关。
  /// 身份页签等次级位置保持未装不出现。
  final bool showMissing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = ref
        .watch(nativeSettingsItemsInGroupProvider('ai'))
        .where((i) => i.package == 'satoru-memory' && i.id == 'memory-switch')
        .firstOrNull;
    if (item == null) {
      if (!showMissing) return const SizedBox.shrink();
      return SettingsSection(
        margin: const EdgeInsets.fromLTRB(0, 8, 0, 8),
        children: [
          ListTile(
            key: const ValueKey('detail-memory-switch-missing'),
            leading: const Icon(AppIcons.history),
            title: Text(AppLocale.isChinese ? '跨窗口记忆' : 'Cross-window memory'),
            subtitle: Text(AppLocale.isChinese ? '插件未安装，点这里去装' : 'Plugin not installed — tap to install'),
            trailing: const Icon(AppIcons.disclosure),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PluginsScreen())),
          ),
        ],
      );
    }
    return SettingsSection(
      margin: const EdgeInsets.fromLTRB(0, 8, 0, 8),
      children: [
        NativeSettingsItemTile(
          key: const ValueKey('identity-memory-switch'),
          item: item,
          tint: 0, // SettingsHues.ai，避开 settings_screen 循环导入
        ),
      ],
    );
  }
}

class _BigCard extends StatelessWidget {
  const _BigCard({
    required this.cardKey,
    required this.title,
    required this.subtitle,
    required this.colors,
    required this.icon,
    required this.onTap,
  });

  final Key cardKey;
  final String title;
  final String subtitle;
  final List<Color> colors;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      key: cardKey,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: colors, begin: Alignment.topLeft, end: Alignment.bottomRight),
        ),
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 148,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                  const Spacer(),
                  Align(
                    alignment: Alignment.bottomRight,
                    child: Icon(icon, color: Colors.white70, size: 22),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
