// 设置 › 界面 › 精简模式: one switch per part of the app it can put away
// (lib/state/slim_mode_state.dart). First run's step names them the same way
// (ui/onboarding/slim_step.dart).

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/slim_mode_state.dart';
import '../common/brief_notice.dart';
import '../theme/app_icons.dart';
import 'settings_widgets.dart';

extension SlimFeatureText on SlimFeature {
  IconData get icon => switch (this) {
    SlimFeature.pets => AppIcons.pet,
    SlimFeature.progressDock => AppIcons.timeline,
  };

  String title(L10n l10n) => switch (this) {
    SlimFeature.pets => l10n.slimPets,
    SlimFeature.progressDock => l10n.plugslotsSurfaceComposerDocks,
  };

  /// One line on what goes with it.
  String detail(L10n l10n) => switch (this) {
    SlimFeature.pets => l10n.slimPetsDetail,
    SlimFeature.progressDock => [l10n.chatTimeline, l10n.shellHideTodoPill, l10n.shellHideGoalBar].join(' · '),
  };
}

class SlimModeSection extends ConsumerWidget {
  const SlimModeSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final slim = ref.watch(slimModeProvider);
    return SettingsSection(
      title: l10n.slimTitle,
      spot: Spots.slimMode,
      children: [
        for (final feature in SlimFeature.values)
          SettingsSwitchTile(
            key: ValueKey('slim-${feature.name}'),
            icon: feature.icon,
            tinted: false,
            title: feature.title(l10n),
            subtitle: feature.detail(l10n),
            value: slim.shows(feature),
            onChanged: slim.loaded
                ? (shown) async {
                    final saved = await ref.read(slimModeProvider.notifier).show(feature, shown);
                    if (!saved && context.mounted) showBriefNotice(context, l10n.commonSaveFailed);
                  }
                : null,
          ),
      ],
    );
  }
}
