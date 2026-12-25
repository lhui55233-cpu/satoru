// Every user-facing surface of the official DSH Web client and where it lives
// in the app: a native page, the official page inside the app (DSH Web with a
// deep link), or both.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show DshGoPanel, PluginBundle;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/dsh_presence.dart' show dshPresenceProvider;
import '../../l10n/l10n.dart';
import '../../plugins/native/native_icons.dart';
import '../../plugins/native/native_model.dart' show NativeCanvas;
import '../../plugins/native/native_state.dart';
import '../../plugins/seams/seams.dart';
import '../../state/agent_backend_state.dart' show activeAgentBackendProvider;
import '../../state/android_features.dart';
import '../../state/connection_state.dart' show activeConnectionProvider;
import '../../state/hosts_state.dart' show activeHostProvider;
import '../../state/plugins_state.dart';
import '../common/feature_tile.dart';
import '../agents/team_page.dart';
import '../cordis/cordis_page.dart';
import '../files/files_page.dart';
import '../phone/phone_control_screen.dart';
import '../pets/pet_settings_page.dart';
import '../phone/system_actions_page.dart';
import '../plugins/native/native_taps.dart' show openNativeCanvas;
import '../plugins/plugin_detail_sheet.dart';
import '../plugins/plugins_screen.dart';
import '../plugins/seats/plugin_seat_page.dart';
import '../plugins/seats/seat_links.dart';
import '../remote/agents_page.dart';
import '../remote/remote_screen.dart';
import '../session/session_artifacts.dart';
import '../session/session_detail_page.dart';
import '../settings/appearance/appearance_page.dart';
import '../settings/media_settings_page.dart';
import '../shell/session_search_page.dart';
import '../terminal/terminal_page.dart';
import '../theme/app_icons.dart';
import '../web/dsh_web_launcher.dart';
import '../web/web_target.dart';
import '../workspace/workspaces_page.dart';
import 'feature_widgets.dart' show openSessionInChat;
import 'jobs_page.dart';
import 'session_export_page.dart';
import 'skills_page.dart';

/// Builds a native page; [sessionId] is the conversation open in the chat.
typedef FeaturePageBuilder = Widget Function(String? sessionId);

/// Does something other than pushing a page (a sheet, back to the chat).
typedef FeatureAction = FutureOr<void> Function(BuildContext context, WidgetRef ref, String? sessionId);

/// Which profile-page tab an entry lives on (个人页五页签). Entries with no
/// tab live elsewhere on purpose: 文件 / 产出的文件 in the right files
/// drawer, 引用 in the chat composer, 终端 in the bottom bar.
enum FeatureTab { toolkit, permissions, cloud, automation, identity }

/// Opens DSH Web on a target; tests swap it for a recorder.
typedef DshWebOpener = void Function(BuildContext context, WidgetRef ref, DshWebTarget target);

final dshWebOpenerProvider = Provider<DshWebOpener>(
  (ref) =>
      (context, ref, target) => openDshWeb(context, ref, target: target),
);

/// Opens [item] the one way every surface does: its native page, its
/// action, or DSH Web. [sessionId] is the conversation open in the chat.
void openFeatureItem(BuildContext context, WidgetRef ref, FeatureItem item, String? sessionId) {
  if (item.native case final page?) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page(sessionId)));
  } else if (item.action case final action?) {
    unawaited(Future.sync(() => action(context, ref, sessionId)));
  } else {
    ref.read(dshWebOpenerProvider)(context, ref, item.webFor(sessionId)!);
  }
}

/// The entries of [sections] that live on [tab], in catalog order.
List<FeatureItem> featureItemsForTab(List<FeatureSection> sections, FeatureTab tab) => [
  for (final section in sections)
    for (final item in section.items)
      if (item.tab == tab) item,
];

/// One catalog entry.
class FeatureItem {
  const FeatureItem({
    required this.id,
    required this._title,
    required this._summary,
    required this.icon,
    this.tile,
    this.native,
    this.action,
    this.web,
    this.needsSession = false,
    this.webInSession = false,
    this.requiresDsh = false,
    this.tab,
  }) : _localizedTitle = null,
       _localizedSummary = null,
       assert(native != null || action != null || web != null);

  const FeatureItem.localized({
    required this.id,
    required String Function(L10n) title,
    required String Function(L10n) summary,
    required this.icon,
    this.tile,
    this.native,
    this.action,
    this.web,
    this.needsSession = false,
    this.webInSession = false,
    this.requiresDsh = false,
    this.tab,
  }) : _title = '',
       _summary = '',
       _localizedTitle = title,
       _localizedSummary = summary,
       assert(native != null || action != null || web != null);

  final String id;
  final String _title;
  final String _summary;
  final String Function(L10n)? _localizedTitle;
  final String Function(L10n)? _localizedSummary;

  // Resolve on read: the catalog and its provider keep the same objects
  // across language changes.
  String get title => _localizedTitle?.call(appL10n) ?? _title;
  String get summary => _localizedSummary?.call(appL10n) ?? _summary;

  /// [title] in [l10n]'s language (search matches both languages).
  String titleIn(L10n l10n) => _localizedTitle?.call(l10n) ?? _title;
  final IconData icon;

  /// The feature's own graphic ([FeatureTile]), for the nine headline features.
  final FeatureKind? tile;

  /// The app's own page, when there is one.
  final FeaturePageBuilder? native;

  /// The app's own way in when it isn't a page (a sheet, the composer).
  final FeatureAction? action;

  /// The official page inside the app.
  final DshWebTarget? web;

  /// Only makes sense for an open conversation (disabled without one).
  final bool needsSession;

  /// The web page belongs to the open conversation: open it there first.
  final bool webInSession;

  /// Needs a DSH host (hidden on pure-agents hosts or external agents without DSH).
  final bool requiresDsh;

  /// The profile tab this entry lives on; null when it lives elsewhere
  /// (the right files drawer, the chat composer).
  final FeatureTab? tab;

  /// The app has its own page or flow for it.
  bool get hasNative => native != null || action != null;

  bool get webOnly => !hasNative;

  /// [web] aimed at [sessionId] when it belongs to a conversation.
  DshWebTarget? webFor(String? sessionId) => webInSession && sessionId != null ? web?.inSession(sessionId) : web;
}

class FeatureSection {
  const FeatureSection(String title, this.items, {this.note, this.id}) : _title = title, _localizedTitle = null;

  const FeatureSection.localized(String Function(L10n) title, this.items, {this.note, this.id})
    : _title = '',
      _localizedTitle = title;

  /// Names a section the page draws something more for ([settingsFeatureSection]).
  final String? id;

  final String _title;
  final String Function(L10n)? _localizedTitle;
  String get title => _localizedTitle?.call(appL10n) ?? _title;

  /// [title] in [l10n]'s language.
  String titleIn(L10n l10n) => _localizedTitle?.call(l10n) ?? _title;
  final List<FeatureItem> items;
  final String? note;
}

String _session(String? id) => id ?? '';

/// Back to the chat, where the composer does the rest (`@`, the mic).
void _backToChat(BuildContext context, WidgetRef ref, String? _) =>
    Navigator.of(context).popUntil((route) => route.isFirst);

/// The settings sheet of an official optional bundle, when the host has it.
Future<void> _bundleSheet(BuildContext context, WidgetRef ref, String name) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  List<PluginBundle>? bundles;
  try {
    bundles = await ref.read(installedPluginsProvider.future).timeout(const Duration(seconds: 10));
  } catch (_) {
    bundles = null;
  }
  final bundle = bundles?.where((b) => b.name == name).firstOrNull;
  if (!context.mounted) return;
  if (bundle == null) {
    final l10n = context.l10n;
    messenger?.showSnackBar(
      SnackBar(content: Text(bundles == null ? l10n.commonEngineUnreachable : l10n.catalogHostPluginMissing)),
    );
    return;
  }
  await showBundleSheet(context, bundle);
}

/// Opens the 思考过程翻译 bundle settings (its home is now 设置 › 能力).
Future<void> openCotTranslationSettings(BuildContext context, WidgetRef ref) =>
    _bundleSheet(context, ref, cotTranslationBundle);

/// DSH's optional reasoning-translation bundle.
const cotTranslationBundle = '@deepseek-ai/dsh-experimental-cot-translation-bundle';

/// The last section: shortcuts to settings pages (the same pages, by the same
/// names), followed by 全部设置.
const settingsFeatureSection = 'settings';

/// The feature catalog: every entry, grouped for search and links, each
/// with the profile tab it lives on ([FeatureItem.tab]). Settings live in
/// 设置; the last group is a few shortcuts there, shown on their tabs.
final featureSections = <FeatureSection>[
  FeatureSection.localized((l10n) => l10n.catalogCurrentChat, [
    FeatureItem.localized(
      id: 'session-detail',
      title: (l10n) => l10n.catalogChatDetails,
      summary: (l10n) => l10n.catalogChatDetailsSummary,
      icon: AppIcons.sessionDetails,
      needsSession: true,
      requiresDsh: true,
      action: (context, ref, id) => SessionDetailPage.open(context, _session(id)),
    ),
    FeatureItem.localized(
      id: 'artifacts',
      title: (l10n) => l10n.catalogArtifacts,
      summary: (l10n) => l10n.catalogArtifactsSummary,
      icon: AppIcons.artifacts,
      needsSession: true,
      requiresDsh: true,
      native: (id) => SessionArtifactsPage(sessionId: _session(id)),
    ),
    FeatureItem.localized(
      id: 'files',
      title: (l10n) => l10n.catalogFiles,
      summary: (l10n) => l10n.catalogFilesSummary,
      icon: AppIcons.files,
      tile: FeatureKind.files,
      needsSession: true,
      requiresDsh: true,
      native: (id) => WorkspaceFilesPage(sessionId: _session(id)),
    ),
    FeatureItem.localized(
      id: 'terminal',
      title: (l10n) => l10n.catalogTerminal,
      summary: (l10n) => l10n.catalogTerminalSummary,
      icon: AppIcons.terminal,
      tile: FeatureKind.terminal,
      needsSession: true,
      requiresDsh: true,
      native: (id) => TerminalPage(sessionId: _session(id)),
    ),
    FeatureItem.localized(
      id: 'export',
      title: (l10n) => l10n.catalogExport,
      summary: (l10n) => l10n.catalogExportSummary,
      icon: AppIcons.exportLog,
      needsSession: true,
      requiresDsh: true,
      native: (id) => SessionExportPage(sessionId: _session(id)),
    ),
    FeatureItem.localized(
      id: 'jobs',
      tab: FeatureTab.automation,
      title: (l10n) => l10n.catalogJobs,
      summary: (l10n) => l10n.catalogJobsSummary,
      icon: AppIcons.jobs,
      needsSession: true,
      requiresDsh: true,
      native: (id) => JobsPage(sessionId: _session(id)),
    ),
    FeatureItem.localized(
      id: 'plan-goal',
      title: (l10n) => l10n.catalogPlanGoal,
      summary: (l10n) => l10n.catalogPlanGoalSummary,
      icon: AppIcons.goal,
      needsSession: true,
      requiresDsh: true,
      action: (context, ref, id) => SessionDetailPage.open(context, _session(id), tab: SessionTab.progress),
    ),
    FeatureItem.localized(
      id: 'skills',
      tab: FeatureTab.toolkit,
      title: (l10n) => l10n.catalogSkills,
      summary: (l10n) => l10n.catalogSkillsSummary,
      icon: AppIcons.skill,
      needsSession: true,
      requiresDsh: true,
      native: (id) => SkillsPage(sessionId: _session(id)),
    ),
    FeatureItem.localized(
      id: 'subagents',
      tab: FeatureTab.toolkit,
      title: (_) => AppLocale.isChinese ? '派活进度' : 'Dispatch progress',
      summary: (l10n) => l10n.catalogSubagentsSummary,
      icon: AppIcons.subagents,
      tile: FeatureKind.subagents,
      needsSession: true,
      requiresDsh: true,
      action: (context, ref, id) => SessionDetailPage.open(context, _session(id), tab: SessionTab.subagents),
    ),
    FeatureItem.localized(
      id: 'reference',
      title: (l10n) => l10n.catalogReference,
      summary: (l10n) => l10n.catalogReferenceSummary,
      icon: AppIcons.mention,
      action: _backToChat,
    ),
  ]),
  FeatureSection.localized((l10n) => l10n.catalogPlugins, [
    FeatureItem.localized(
      id: 'plugins',
      tab: FeatureTab.toolkit,
      title: (l10n) => l10n.catalogPlugins,
      summary: (l10n) => l10n.catalogPluginsSummary,
      icon: AppIcons.plugin,
      tile: FeatureKind.plugins,
      requiresDsh: true,
      native: (_) => const PluginsScreen(),
    ),
    FeatureItem.localized(
      id: 'cordis',
      title: (_) => 'Cordis',
      summary: (l10n) => l10n.catalogCordisSummary,
      icon: AppIcons.cordis,
      requiresDsh: true,
      native: (id) => CordisPage(sessionId: id),
    ),
    FeatureItem.localized(
      id: 'agent-team',
      title: (l10n) => l10n.catalogAgentTeam,
      summary: (l10n) => l10n.catalogAgentTeamSummary,
      icon: AppIcons.team,
      requiresDsh: true,
      native: (id) => TeamPage(sessionId: id),
    ),
    FeatureItem.localized(
      id: 'cot-translation',
      title: (l10n) => l10n.catalogCotTranslation,
      summary: (l10n) => l10n.catalogCotTranslationSummary,
      icon: AppIcons.translate,
      requiresDsh: true,
      action: (context, ref, _) => _bundleSheet(context, ref, cotTranslationBundle),
    ),
    FeatureItem.localized(
      id: 'voice-input',
      title: (l10n) => l10n.catalogVoiceInput,
      summary: (l10n) => l10n.catalogVoiceInputSummary,
      icon: AppIcons.voice,
      action: _backToChat,
      // l10n:keep DSH Web plugin title aliases used for deep-link matching
      web: const DshWebTarget(pluginItem: ['语音输入', 'Voice input']),
    ),
    FeatureItem.localized(
      id: 'agent',
      tab: FeatureTab.toolkit,
      title: (_) => 'Agent',
      summary: (_) => AppLocale.isChinese ? '选择当前 Agent' : 'Choose the current agent',
      icon: AppIcons.modes,
      native: (_) => const AgentsPage(),
    ),
    FeatureItem.localized(
      id: 'pet',
      tab: FeatureTab.toolkit,
      title: (_) => AppLocale.isChinese ? '桌宠' : 'Desk pet',
      summary: (_) => AppLocale.isChinese ? '换宠、大小与悬浮窗' : 'Pet, size and overlay',
      icon: AppIcons.pet,
      native: (_) => const PetSettingsPage(),
    ),
    FeatureItem.localized(
      id: 'appearance',
      tab: FeatureTab.toolkit,
      title: (_) => AppLocale.isChinese ? '外观主题' : 'Appearance',
      summary: (_) => AppLocale.isChinese ? '明暗、配色与壁纸' : 'Mode, palette and wallpaper',
      icon: AppIcons.theme,
      native: (_) => const AppearancePage(),
    ),
    FeatureItem.localized(
      id: 'media',
      tab: FeatureTab.toolkit,
      title: (l10n) => l10n.mediaSettingsTitle,
      summary: (_) => AppLocale.isChinese ? '生图与视频的模型和服务' : 'Image and video models and services',
      icon: AppIcons.generateMedia,
      native: (_) => const MediaSettingsPage(),
    ),
  ]),
  FeatureSection.localized((l10n) => l10n.catalogToolsSection, [
    FeatureItem.localized(
      id: 'search',
      title: (l10n) => l10n.catalogSearch,
      summary: (l10n) => l10n.catalogSearchSummary,
      icon: AppIcons.search,
      requiresDsh: true,
      action: (context, ref, _) async {
        final id = await showSessionSearch(context);
        if (id != null && context.mounted) {
          openSessionInChat(context, ref, id);
        }
      },
    ),
    FeatureItem.localized(
      id: 'workspaces',
      tab: FeatureTab.cloud,
      title: (l10n) => l10n.catalogWorkspaces,
      summary: (l10n) => l10n.catalogWorkspacesSummary,
      icon: AppIcons.workspace,
      tile: FeatureKind.workspace,
      requiresDsh: true,
      native: (_) => const WorkspacesPage(),
    ),
    FeatureItem.localized(
      id: 'web',
      tab: FeatureTab.cloud,
      title: (l10n) => l10n.commonWeb,
      summary: (l10n) => l10n.catalogWebSummary,
      icon: AppIcons.webApp,
      requiresDsh: true,
      web: const DshWebTarget(),
    ),
  ]),
  // The same pages as in 设置 (one home, one name), shown on their
  // profile tabs; 全部设置 itself stays in 设置.
  FeatureSection.localized((l10n) => l10n.commonSettings, [
    FeatureItem.localized(
      id: 'phone',
      tab: FeatureTab.permissions,
      title: (l10n) => l10n.catalogPhoneControl,
      summary: (l10n) => l10n.catalogPhoneControlSummary,
      icon: AppIcons.phoneControl,
      tile: FeatureKind.phone,
      native: (_) => const PhoneControlScreen(),
    ),
    FeatureItem.localized(
      id: 'remote',
      title: (_) => AppLocale.isChinese ? '主机' : 'Hosts',
      summary: (l10n) => l10n.catalogRemoteSummary,
      icon: AppIcons.remoteHosts,
      native: (_) => const RemoteScreen(),
    ),
  ], id: settingsFeatureSection),
];

/// [featureSections] with HarmonyOS's own page where 手机操控 isn't there
/// (androidSystemFeaturesProvider).
final _sectionsWithoutAndroid = <FeatureSection>[
  for (final section in featureSections)
    section.items.any((item) => item.id == 'phone')
        ? FeatureSection.localized(
            section.titleIn,
            [
              for (final item in section.items)
                if (item.id != 'phone')
                  item
                else
                  FeatureItem.localized(
                    id: 'system-actions',
                    tab: FeatureTab.permissions,
                    title: (l10n) => l10n.catalogSystemActions,
                    summary: (l10n) => l10n.catalogSystemActionsSummary,
                    icon: AppIcons.phoneControl,
                    tile: FeatureKind.phone,
                    native: (_) => const SystemActionsPage(),
                  ),
            ],
            note: section.note,
            id: section.id,
          )
        : section,
];

/// The section the host's plugin panels join (toolkit tab).
String get pluginFeatureSection => appL10n.catalogPlugins;

/// Whether DSH-only catalog entries should be shown and probed.
///
/// False on hosts without DSH (`hasDsh == false`) or while an external agent is
/// active without a live DSH connection (`hasDsh != true`). Offline DSH mode
/// (`hasDsh == null && externalAgent == false`) stays true.
final dshFeaturesAvailableProvider = Provider.autoDispose<bool>((ref) {
  final externalAgent = ref.watch(activeAgentBackendProvider) != null;
  final host = ref.watch(activeHostProvider);
  if (host.isThisComputer && externalAgent && !ref.exists(activeConnectionProvider)) {
    return ref.watch(dshPresenceProvider).value?.running == true;
  }
  final hasDsh = ref.watch(activeConnectionProvider.select((c) => c.value?.hasDsh));
  return !(hasDsh == false || (externalAgent && hasDsh != true));
});

/// [sections] without DSH-only items (dropping any section left empty).
List<FeatureSection> _withoutDsh(List<FeatureSection> sections) => [
  for (final section in sections)
    if (section.items.any((item) => !item.requiresDsh))
      FeatureSection.localized(
        section.titleIn,
        [
          for (final item in section.items)
            if (!item.requiresDsh) item,
        ],
        note: section.note,
        id: section.id,
      ),
];

/// The catalog sections, with an entry per plugin panel the host has
/// (`main`) at the end of 插件. Exactly [featureSections] without either
/// (on Android).
final featureSectionsProvider = Provider.autoDispose<List<FeatureSection>>((ref) {
  final sections = ref.watch(androidSystemFeaturesProvider) ? featureSections : _sectionsWithoutAndroid;
  if (!ref.watch(dshFeaturesAvailableProvider)) return _withoutDsh(sections);
  final plan = ref.watch(seatPlanProvider(const SeatRequest(slot: Slots.main, placement: SeatPlacement.page)));
  final items = plan.visible;
  final canvases = [
    for (final c in ref.watch(nativeCanvasesProvider('dsh')))
      if (c.placement.contains(DshGoPanel.features)) c,
  ];
  if (items.isEmpty && canvases.isEmpty) return sections;
  final bundles = ref.watch(installedPluginsProvider.select((s) => s.value));
  final inventory = ref.watch(seatInventoryProvider);
  final panels = [
    for (final item in items)
      pluginPanelFeature(
        item,
        bundles: bundles,
        inventory: inventory,
        // A native panel's plugin may have declared a title of its own.
        owner: item.mode == SeatMode.native ? ref.watch(nativePluginTitleProvider(item.occupant.package)) : null,
      ),
    for (final canvas in canvases)
      pluginCanvasFeature(canvas, owner: ref.watch(nativePluginTitleProvider(canvas.package))),
  ];
  return [
    for (final section in sections)
      section.items.any((item) => item.id == 'plugins')
          ? FeatureSection.localized(
              (l10n) => l10n.catalogPlugins,
              [...section.items, ...panels],
              note: section.note,
              id: section.id,
            )
          : section,
  ];
});

/// One plugin panel as an entry: its native or island page, or DSH Web (the
/// card then says 「网页版」) when neither can come up. [owner] is the
/// plugin's name for people (its declared title); a package name is never
/// shown: then the card just says 「插件面板」.
FeatureItem pluginPanelFeature(SeatItem item, {List<PluginBundle>? bundles, SeatInventory? inventory, String? owner}) {
  final o = item.occupant;
  final bundle = seatBundleOf(bundles, o.package);
  // The panel's name is on its sidebar entry; `main` itself has none.
  final title = seatEntryTitle(o, inventory: inventory, bundle: bundle);
  final by = owner ?? bundle?.title() ?? o.package;
  final named = by.trim().isNotEmpty && by != o.package && by != title;
  final native = inventory?.nativePanel(o.package, o.cell);
  final page = SeatRequest(slot: Slots.main, placement: SeatPlacement.page, package: o.package, cell: o.cell);
  return FeatureItem.localized(
    id: 'plugin-panel:${o.package}#${o.cell}',
    tab: FeatureTab.toolkit,
    title: (_) => title,
    summary: (l10n) => named ? by : l10n.catalogPluginPanel,
    icon: nativeIcon(native?.icon) ?? AppIcons.plugin,
    requiresDsh: true,
    native: item.mode == SeatMode.webLink ? null : (_) => PluginSeatPage(title: title, request: page),
    web: item.mode == SeatMode.webLink ? seatWebTarget(o, bundle: bundle) : null,
  );
}

/// One offline plugin canvas as a catalog entry (`placement: "features"`).
FeatureItem pluginCanvasFeature(NativeCanvas canvas, {String? owner}) {
  final by = owner ?? canvas.package;
  final named = by.trim().isNotEmpty && by != canvas.package && by != canvas.title;
  return FeatureItem.localized(
    id: 'plugin-canvas:${canvas.package}#${canvas.id}',
    tab: FeatureTab.toolkit,
    title: (_) => canvas.title,
    summary: (l10n) => named ? by : l10n.plugslotsSurfaceCanvases,
    icon: nativeIcon(canvas.icon) ?? AppIcons.browser,
    requiresDsh: true,
    action: (context, ref, sessionId) {
      final plugin = ref.read(nativeContributionsProvider).plugin(canvas.package);
      if (plugin == null) return null;
      return openNativeCanvas(context, ref, plugin, canvas, sessionId: sessionId);
    },
  );
}
