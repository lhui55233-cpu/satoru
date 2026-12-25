import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../l10n/l10n.dart';
import '../../runtime/runtime_state.dart';
import '../../share_code/guest_fs.dart';
import '../../state/plugins/builtin_plugins.dart';
import '../../state/plugins/local_plugin_archive.dart';
import '../../state/plugins_state.dart';
import '../common/brief_notice.dart';
import '../features/feature_kit.dart';
import '../theme/theme.dart';
import 'backup_page.dart';
import 'plugin_actions.dart';
import 'plugin_widgets.dart';

/// 「内置」: Satoru's own plugins, packed into the app. They sit above both
/// market views; installing stages the bundled tarball through the local
/// archive pipeline, so it works offline and lands in the web profile
/// exactly like a market install.
class BuiltinPluginsSliver extends ConsumerWidget {
  const BuiltinPluginsSliver({super.key, required this.query});

  final String query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plugins = ref.watch(builtinPluginsProvider).value ?? const <BuiltinPlugin>[];
    final locale = Localizations.localeOf(context).languageCode;
    final needle = query.trim().toLowerCase();
    final visible = [
      for (final plugin in plugins)
        if (needle.isEmpty ||
            plugin.name.contains(needle) ||
            plugin.titleIn(locale).toLowerCase().contains(needle) ||
            plugin.descriptionIn(locale).toLowerCase().contains(needle))
          plugin,
    ];
    final l10n = context.l10n;
    // 一键备份 is a shell feature (app switches and file sharing are shell
    // work), but its card lives here with the built-in plugins.
    final showBackup =
        needle.isEmpty ||
        l10n.backupCardTitle.toLowerCase().contains(needle) ||
        l10n.backupCardHint.toLowerCase().contains(needle) ||
        'backup'.contains(needle);
    if (visible.isEmpty && !showBackup) return const SliverToBoxAdapter(child: SizedBox.shrink());
    final colors = DshColors.of(context);
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.marketBuiltinTitle, style: pluginRowTitle(context)),
                const SizedBox(height: 2),
                Text(
                  l10n.marketBuiltinHint,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.45),
                ),
              ],
            ),
          ),
        ),
        SliverList.builder(
          itemCount: visible.length,
          itemBuilder: (context, i) => FadeSlideIn(
            index: i,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Material(
                color: DshSurfaces.of(context).card.fill,
                clipBehavior: Clip.antiAlias,
                shape: const RoundedSuperellipseBorder(borderRadius: AppShape.radiusLg),
                child: _BuiltinCard(plugin: visible[i]),
              ),
            ),
          ),
        ),
        if (showBackup)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Material(
                color: DshSurfaces.of(context).card.fill,
                clipBehavior: Clip.antiAlias,
                shape: const RoundedSuperellipseBorder(borderRadius: AppShape.radiusLg),
                child: const _BackupCard(),
              ),
            ),
          ),
      ],
    );
  }
}

class _BackupCard extends StatelessWidget {
  const _BackupCard();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    return InkWell(
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const BackupPage())),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const PluginAvatar(name: 'satoru-backup', title: '备', icon: 'archive'),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.backupCardTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: pluginRowTitle(context),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    l10n.backupCardHint,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.45),
                  ),
                  const SizedBox(height: 8),
                  PluginBadge(l10n.marketBuiltinBadge, tone: PluginBadgeTone.official),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Icon(Icons.chevron_right, color: colors.textTertiary),
          ],
        ),
      ),
    );
  }
}

class _BuiltinCard extends ConsumerStatefulWidget {
  const _BuiltinCard({required this.plugin});

  final BuiltinPlugin plugin;

  @override
  ConsumerState<_BuiltinCard> createState() => _BuiltinCardState();
}

class _BuiltinCardState extends ConsumerState<_BuiltinCard> {
  var _staging = false;

  Future<void> _install(MarketInstallStatus status) async {
    if (_staging) return;
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final host = ref.read(pluginHostProvider);
    if (host == null || !host.isLocal || !host.canInstall) {
      messenger?.showBriefNotice(l10n.marketBuiltinLocalOnly);
      return;
    }
    final direct = ref.read(localRuntimeProvider).status.directEngineActive;
    setState(() => _staging = true);
    LocalPluginArchive? archive;
    var keep = false;
    try {
      final bytes = await rootBundle.load(widget.plugin.assetPath);
      final guest = await GuestFs.local();
      if (guest == null) throw const FileSystemException('Plugin archive unavailable');
      final temp = await getTemporaryDirectory();
      final file = File('${temp.path}/${widget.plugin.archive}');
      await file.writeAsBytes(bytes.buffer.asUint8List(), flush: true);
      final staged = await LocalPluginArchive.stage(file, guest);
      archive = staged;
      if (!mounted) return;
      final spec = staged.specFor(direct: direct);
      final job = await runPluginInstall(
        context,
        PluginInstallRequest(
          name: staged.name,
          spec: spec,
          title: widget.plugin.titleIn(Localizations.localeOf(context).languageCode),
          localArchive: true,
          replaceInstalled: status == MarketInstallStatus.updateAvailable,
        ),
      );
      keep =
          job.request.spec == spec &&
          (job.result?.succeeded == true ||
              job.result?.bundle != null ||
              job.failure?.canApproveBuilds == true ||
              job.failure?.kind == PluginFailureKind.resultUnknown);
    } on Object catch (error) {
      if (mounted) {
        messenger?.showBriefNotice(
          error is LocalPluginArchiveProblem ? l10n.pluginsImportLocalInvalid : l10n.pluginsImportLocalReadFailed,
        );
      }
    } finally {
      try {
        if (!keep) await archive?.discard();
      } on FileSystemException {
        messenger?.showBriefNotice(l10n.pluginsImportLocalReadFailed);
      } finally {
        if (mounted) setState(() => _staging = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    final plugin = widget.plugin;
    final bundles = ref.watch(installedPluginsProvider.select((s) => s.value));
    final job = ref.watch(pluginInstallsProvider.select((jobs) => jobs[plugin.name]));
    final status = builtinInstallStatus(plugin, bundles);
    final failed = job != null && job.phase == PluginInstallPhase.failed ? job.failure : null;
    final line = failed != null ? l10n.pluginsFailureDetails(failed.title) : plugin.descriptionIn(locale);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PluginAvatar(name: plugin.name, title: plugin.titleIn(locale), icon: plugin.icon),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  plugin.titleIn(locale),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: pluginRowTitle(context),
                ),
                const SizedBox(height: 3),
                Text(
                  line,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: failed != null ? colors.danger : colors.textTertiary, height: 1.45),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    PluginBadge(l10n.marketBuiltinBadge, tone: PluginBadgeTone.official),
                    PluginBadge('v${plugin.version}'),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          PluginInstallButton(
            status: status,
            job: job,
            onPressed: status == MarketInstallStatus.installed || _staging ? null : () => unawaited(_install(status)),
          ),
        ],
      ),
    );
  }
}
