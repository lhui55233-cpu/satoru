import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../pets/pet_pack.dart' show PetPack;
import '../../pets/pet_prefs.dart' show petPrefsProvider;
import '../../pets/pet_signals.dart' show agentIdentityProvider;
import '../../pets/pet_state.dart' show PetStateName;
import '../../state/account_state.dart';
import '../../state/hosts_state.dart';
import '../../state/sessions_state.dart' show sessionsProvider;
import '../features/feature_catalog.dart' show FeatureTab;
import '../common/status_dot.dart';
import '../pets/pet_sprite.dart' show PetSprite;
import '../remote/host_status.dart';
import '../common/app_dialog.dart';
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'account_widgets.dart' show AccountAvatar;

/// 个人页头部（照 Muse）:头像、名字、在线状态居中，下面是五页签胶囊
/// （功能 / 权限 / 云电脑 / 自动化 / 身份，纯图标、选中浅色胶囊），
/// 点哪个下面内容原地换哪个，头部不动。重启不在这里，在底栏。
///
/// 头像与名字取当前桌宠/助手身份，没有桌宠时取账号资料，再取不到是
/// Satoru。在线状态是真实连接状态:本机看引擎连接，远程主机看它的链路。
class ProfileHeader extends ConsumerWidget {
  const ProfileHeader({super.key, required this.tab, required this.onTab});

  final FeatureTab tab;
  final ValueChanged<FeatureTab> onTab;

  static const _avatarSide = 88.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final account = ref.watch(accountProvider);
    final identity = ref.watch(agentIdentityProvider);
    final pack = identity.pack;
    final profile = account.profile;
    final name = identity.name;
    final host = ref.watch(activeHostProvider);
    final (tone, status) = host.isLocal
        ? account.connected
              ? (StatusTone.ok, l10n.remoteOnline)
              : (StatusTone.idle, l10n.commonNotConnected)
        : switch (watchHostStatus(ref, host)) {
            final view when view.tone == StatusTone.ok => (view.tone, l10n.remoteOnline),
            final view => (view.tone, view.label),
          };
    // 当前状态小字:有会话在跑就显示它在干什么(照 Muse),没有才显示在线状态。
    final running = ref
        .watch(sessionsProvider)
        .value
        ?.where((s) => s.running && (s.title?.trim().isNotEmpty ?? false))
        .firstOrNull;
    final contact = profile?.contact;
    final detail = account.signedIn && profile == null && account.profileFailed
        ? l10n.engineAccountProfileUnavailable
        : contact != null && contact != name
        ? contact
        : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Semantics(
                button: true,
                label: '更换头像',
                child: InkWell(
                  key: const ValueKey('profile-avatar'),
                  customBorder: const CircleBorder(),
                  onTap: feelTap(() => _editAvatar(context, ref, identity.avatarPath)),
                  child: _Avatar(pack: pack, profile: profile, name: name, side: _avatarSide, avatarPath: identity.avatarPath),
                ),
              ),
              Positioned(
                right: -2,
                bottom: -2,
                child: Semantics(
                  button: true,
                  label: '更换头像',
                  child: InkWell(
                    key: const ValueKey('profile-edit'),
                    customBorder: const CircleBorder(),
                    onTap: feelTap(() => _editAvatar(context, ref, identity.avatarPath)),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest,
                        shape: BoxShape.circle,
                        border: Border.all(color: theme.colorScheme.surface, width: 2),
                      ),
                      child: SizedBox.square(
                        dimension: 30,
                        child: Icon(AppIcons.edit, size: 15, color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Semantics(
            button: true,
            label: '改名字',
            child: InkWell(
              key: const ValueKey('profile-name'),
              borderRadius: BorderRadius.circular(12),
              onTap: feelTap(() => _editName(context, ref, name)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              StatusDot(tone: tone, size: 7),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  running?.title?.trim() ?? status,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(color: colors.textTertiary),
                ),
              ),
            ],
          ),
          if (detail != null) ...[
            const SizedBox(height: 2),
            Text(
              detail,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
            ),
          ],
          const SizedBox(height: 16),
          _TabRow(tab: tab, onTab: onTab),
        ],
      ),
    );
  }
}

/// 崽（当前桌宠）的 idle 第一帧裁成圆；没有桌宠时是账号头像。
class _Avatar extends StatelessWidget {
  const _Avatar({required this.pack, required this.profile, required this.name, required this.side, this.avatarPath});

  final PetPack? pack;
  final AccountProfile? profile;
  final String name;
  final double side;
  final String? avatarPath;

  @override
  Widget build(BuildContext context) {
    final avatarPath = this.avatarPath;
    if (avatarPath != null) {
      return ClipOval(
        child: Image.file(
          File(avatarPath),
          width: side,
          height: side,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _fallback(context),
        ),
      );
    }
    return _fallback(context);
  }

  Widget _fallback(BuildContext context) {
    final pack = this.pack;
    if (pack == null) {
      if (profile != null) return AccountAvatar(profile: profile, size: side);
      return DecoratedBox(
        decoration: BoxDecoration(color: Theme.of(context).colorScheme.primaryContainer, shape: BoxShape.circle),
        child: SizedBox.square(
          dimension: side,
          child: Center(
            child: Text(
              name.isEmpty ? 'S' : name.characters.first,
              style: TextStyle(
                fontSize: side * 0.42,
                fontWeight: FontWeight.w600,
                color: Theme.of(context).colorScheme.onPrimaryContainer,
                height: 1,
              ),
            ),
          ),
        ),
      );
    }
    final box = pack.contentBox;
    final scale = side * 1.1 / math.max(box.width, box.height);
    return DecoratedBox(
      decoration: BoxDecoration(color: Theme.of(context).colorScheme.primaryContainer, shape: BoxShape.circle),
      child: ClipOval(
        child: SizedBox.square(
          dimension: side,
          child: Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              Positioned(
                left: side / 2 - box.center.dx * scale,
                top: side / 2 - box.center.dy * scale,
                child: PetSprite(pack: pack, anim: pack.animFor(PetStateName.idle), scale: scale, still: true),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


/// 头像:选图换(拷进 App 私有目录),或恢复形象包头像。只换 Agent 头像,不动桌宠。
Future<void> _editAvatar(BuildContext context, WidgetRef ref, String? current) async {
  final choice = await showAppSheet<String>(
    context,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('更换头像图片'),
            onTap: () => Navigator.pop(sheet, 'pick'),
          ),
          if (current != null)
            ListTile(
              leading: const Icon(Icons.restart_alt),
              title: const Text('恢复默认头像'),
              onTap: () => Navigator.pop(sheet, 'clear'),
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
  if (!context.mounted || choice == null) return;
  final prefs = ref.read(petPrefsProvider.notifier);
  if (choice == 'clear') {
    await prefs.setCustomAvatar(null);
    return;
  }
  final picked = await ImagePicker().pickImage(
    source: ImageSource.gallery,
    maxWidth: 1024,
    maxHeight: 1024,
    imageQuality: 90,
    requestFullMetadata: false,
  );
  if (picked == null || !context.mounted) return;
  try {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/agent_avatar');
    await dir.create(recursive: true);
    final ext = picked.name.contains('.') ? picked.name.split('.').last.toLowerCase() : 'jpg';
    final file = File('${dir.path}/avatar_${DateTime.now().millisecondsSinceEpoch}.$ext');
    await file.writeAsBytes(await picked.readAsBytes(), flush: true);
    await prefs.setCustomAvatar(file.path);
    if (current != null && current != file.path) {
      unawaited(File(current).delete().catchError((_) => File(current)));
    }
  } catch (_) {
    if (context.mounted) showBriefNotice(context, '头像没换成,再试一次');
  }
}

/// 名字:点开改,保存即时生效;清空恢复形象包名字。
Future<void> _editName(BuildContext context, WidgetRef ref, String current) async {
  final controller = TextEditingController(text: current);
  final saved = await showAppDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('改名字'),
      content: TextField(
        key: const ValueKey('profile-name-field'),
        controller: controller,
        autofocus: true,
        maxLength: 24,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => Navigator.pop(dialog, true),
        decoration: const InputDecoration(hintText: '名字', counterText: ''),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(context.l10n.commonCancel)),
        FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('保存')),
      ],
    ),
  );
  if (saved == true) {
    await ref.read(petPrefsProvider.notifier).setCustomName(controller.text);
  }
  controller.dispose();
}

/// 五页签胶囊:整排一个胶囊（照 Muse 个人页），纯图标不带字，选中格
/// 浅色胶囊底、图标转深色；名字只进无障碍语义和长按提示。
class _TabRow extends StatelessWidget {
  const _TabRow({required this.tab, required this.onTab});

  final FeatureTab tab;
  final ValueChanged<FeatureTab> onTab;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final tabs = <(FeatureTab, IconData, String, String)>[
      (FeatureTab.toolkit, AppIcons.panel, AppLocale.isChinese ? '功能' : 'Features', 'profile-tab-toolkit'),
      (FeatureTab.permissions, AppIcons.permissions, l10n.featuresPermissions, 'profile-tab-permissions'),
      (FeatureTab.cloud, AppIcons.computer, l10n.remoteCloudComputer, 'profile-tab-cloud'),
      (FeatureTab.automation, AppIcons.automation, l10n.featuresSchedules, 'profile-tab-automation'),
      (FeatureTab.identity, AppIcons.profile, l10n.hubIdentity, 'profile-tab-identity'),
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: scheme.outlineVariant, width: 0.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Row(
          children: [
            for (final (value, icon, label, key) in tabs)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: value == tab,
                  label: label,
                  child: Tooltip(
                    message: label,
                    child: InkWell(
                      key: ValueKey(key),
                      customBorder: const StadiumBorder(),
                      onTap: feelTap(() => onTab(value)),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: value == tab ? scheme.surfaceContainerHighest : Colors.transparent,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: SizedBox(
                          height: 48,
                          child: Icon(icon, size: 23, color: value == tab ? scheme.onSurface : scheme.onSurfaceVariant),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
