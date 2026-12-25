import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show MarketDeclaration;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/l10n.dart';
import '../../state/market_stats.dart';
import '../../state/plugins_state.dart';
import '../common/app_sheet.dart';
import '../common/capsule_chip.dart';
import '../common/list_page_row.dart';
import '../common/search_capsule.dart';
import '../features/feature_kit.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'builtin_section.dart';
import 'engagement_widgets.dart';
import 'market_widgets.dart';
import 'plugin_detail_sheet.dart';
import 'plugin_widgets.dart';
import 'plugins_screen.dart';

/// 「插件市场」: shared search with a compact dual-view switch beside it
/// (「Satoru 市场」 / 「社区目录」), wrapping category capsules, the rest of
/// the filters in a bottom sheet, independent filters per view, and 提交插件.
class MarketSliver extends ConsumerStatefulWidget {
  const MarketSliver({super.key});

  @override
  ConsumerState<MarketSliver> createState() => _MarketSliverState();
}

class _MarketSliverState extends ConsumerState<MarketSliver> {
  late final TextEditingController _search = TextEditingController(text: ref.read(marketBrowseProvider).query);
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onQuery(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) ref.read(marketBrowseProvider.notifier).setQuery(text);
    });
  }

  void _clear() {
    _debounce?.cancel();
    _search.clear();
    ref.read(marketBrowseProvider.notifier).setQuery('');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final browse = ref.watch(marketBrowseProvider);
    final controller = ref.read(marketBrowseProvider.notifier);

    final searchRow = Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Row(
        children: [
          Expanded(
            child: SearchCapsule(controller: _search, hint: l10n.pluginsSearch, onChanged: _onQuery, onClear: _clear),
          ),
          const SizedBox(width: 8),
          _ViewSwitch(view: browse.view, onChanged: controller.setView),
        ],
      ),
    );

    final body = browse.view == MarketView.official
        ? _officialSlivers(context, browse.filterFor(MarketView.official))
        : _communitySlivers(context, browse.filterFor(MarketView.community));

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(child: searchRow),
        BuiltinPluginsSliver(query: browse.active.query),
        ...body,
      ],
    );
  }

  List<Widget> _officialSlivers(BuildContext context, MarketFilter filter) {
    final l10n = context.l10n;
    final locale = Localizations.localeOf(context).languageCode;
    final official = ref.watch(officialMarketProvider);
    final stats = ref.watch(marketStatsProvider).value;
    final engagement = ref.watch(marketEngagementProvider);
    final controller = ref.read(marketBrowseProvider.notifier);

    return official.when<List<Widget>>(
      skipLoadingOnRefresh: false,
      loading: () => [
        SliverToBoxAdapter(child: PluginsLoading(l10n.pluginsMarketLoading)),
        const SliverToBoxAdapter(child: _SubmitPlugin()),
      ],
      error: (error, _) => [
        SliverToBoxAdapter(
          child: PluginsErrorCard(
            title: l10n.marketSectionFailed,
            message: error is MarketFetchException ? error.message : l10n.pluginsMarketInvalid,
            onRetry: () => ref.invalidate(officialMarketProvider),
          ),
        ),
        const SliverToBoxAdapter(child: _SubmitPlugin()),
      ],
      data: (catalog) {
        if (catalog.entries.isEmpty) {
          return [
            SliverToBoxAdapter(
              child: EmptyView(
                icon: AppIcons.plugin,
                title: l10n.marketOfficialEmpty,
                padding: const EdgeInsets.fromLTRB(32, 32, 32, 8),
              ),
            ),
            const SliverToBoxAdapter(child: _SubmitPlugin()),
          ];
        }

        final scopedEntries = filterOfficialMarket(catalog, MarketFilter(scope: filter.scope));
        final categories = marketCategoriesFor(catalog, scopedEntries, selected: filter.category);
        final results = filterOfficialMarket(catalog, filter, stats: stats, engagement: engagement);

        return [
          if (categories.isNotEmpty)
            SliverToBoxAdapter(
              child: _CategoryWrap(
                categories: categories,
                selected: filter.category,
                locale: locale,
                onSelected: controller.setCategory,
              ),
            ),
          SliverToBoxAdapter(
            child: _CountRow(
              countText: l10n.marketCombinedCount(results.length),
              activeCount: _activeFilterCount(filter, MarketView.official),
              onReset: () => _resetAll(controller, MarketView.official),
              onOpenFilters: () => _openFilters(context, MarketView.official),
            ),
          ),
          if (results.isEmpty)
            SliverToBoxAdapter(
              child: EmptyView(
                icon: AppIcons.noResults,
                title: filter.query.trim().isNotEmpty
                    ? l10n.pluginsNoSearchResults(filter.query.trim())
                    : l10n.marketNoFilteredPlugins,
                actionLabel: filter.hasActiveFilters ? l10n.marketResetFilters : null,
                onAction: filter.hasActiveFilters ? () => _resetAll(controller, MarketView.official) : null,
                padding: const EdgeInsets.fromLTRB(32, 32, 32, 24),
              ),
            )
          else
            _cards(results),
          const SliverToBoxAdapter(child: _SubmitPlugin()),
        ];
      },
    );
  }

  List<Widget> _communitySlivers(BuildContext context, MarketFilter filter) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    final source = ref.watch(communityMarketSourceProvider);
    final catalog = ref.watch(marketAllProvider);
    final stats = ref.watch(marketStatsProvider).value;
    final engagement = ref.watch(marketEngagementProvider);
    final controller = ref.read(marketBrowseProvider.notifier);

    String sourceLabel(CommunityMarketSource s) =>
        s.id == CommunityMarketSourceId.dshMarketPro ? l10n.marketSourcePro : l10n.marketSourceDshfind;

    final body = catalog.when<List<Widget>>(
      skipLoadingOnRefresh: false,
      loading: () => [SliverToBoxAdapter(child: PluginsLoading(l10n.pluginsMarketLoading))],
      error: (error, _) => [
        SliverToBoxAdapter(
          child: EmptyView(
            icon: AppIcons.error,
            title: l10n.pluginsMarketLoadFailed,
            message: error is MarketFetchException ? error.message : l10n.pluginsMarketInvalid,
            padding: const EdgeInsets.fromLTRB(32, 24, 32, 8),
            action: Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                  ),
                  onPressed: () => ref.invalidate(marketCatalogProvider),
                  child: Text(l10n.commonRetry),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                  ),
                  onPressed: () => unawaited(ref.read(communityMarketSourceProvider.notifier).select(source.alternate)),
                  child: Text(l10n.marketSwitchSource),
                ),
              ],
            ),
          ),
        ),
      ],
      data: (catalog) {
        final results = filterMarket(catalog, filter, stats: stats, engagement: engagement);
        final categories = marketCategoriesFor(
          catalog,
          catalog.entries,
          selected: filter.category,
          includeWebOnly: filter.showWebOnly,
        );
        return [
          if (categories.isNotEmpty)
            SliverToBoxAdapter(
              child: _CategoryWrap(
                categories: categories,
                selected: filter.category,
                locale: locale,
                onSelected: controller.setCategory,
              ),
            ),
          SliverToBoxAdapter(
            child: _CountRow(
              countText: l10n.pluginsMarketCount(results.length, sourceLabel(source)),
              activeCount: _activeFilterCount(filter, MarketView.community),
              onReset: () => _resetAll(controller, MarketView.community),
              onOpenFilters: () => _openFilters(context, MarketView.community),
            ),
          ),
          if (results.isEmpty)
            SliverToBoxAdapter(
              child: EmptyView(
                icon: AppIcons.noResults,
                title: filter.query.trim().isNotEmpty
                    ? l10n.pluginsNoSearchResults(filter.query.trim())
                    : (filter.tags.isNotEmpty ? l10n.marketNoFilteredPlugins : l10n.pluginsNoCategoryPlugins),
                actionLabel: filter.hasActiveFilters ? l10n.marketResetFilters : null,
                onAction: filter.hasActiveFilters ? () => _resetAll(controller, MarketView.community) : null,
                padding: const EdgeInsets.fromLTRB(32, 32, 32, 24),
              ),
            )
          else
            _cards(results),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 14, 24, 8),
              child: Text(
                source.id == CommunityMarketSourceId.dshMarketPro
                    ? l10n.marketSourceNotePro
                    : l10n.marketSourceNoteDshfind,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.55),
              ),
            ),
          ),
        ];
      },
    );

    return body;
  }

  /// One independent card per plugin, lazily built, with breathing room
  /// between cards instead of one segmented slab.
  static Widget _cards(List<MarketEntry> entries) => SliverList.builder(
    itemCount: entries.length,
    itemBuilder: (context, i) => FadeSlideIn(
      index: i,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        child: Material(
          color: DshSurfaces.of(context).card.fill,
          clipBehavior: Clip.antiAlias,
          shape: const RoundedSuperellipseBorder(borderRadius: AppShape.radiusLg),
          child: MarketCard(key: ValueKey(entries[i].name), entry: entries[i]),
        ),
      ),
    ),
  );
}

/// The market repository's submission guide (GitHub), at the bottom.
const marketSubmitUrl = 'https://github.com/ccch1mneyyy/dsh-go-market#提交插件';

class _SubmitPlugin extends StatelessWidget {
  const _SubmitPlugin();

  Future<void> _open(BuildContext context) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final uri = Uri.parse(marketSubmitUrl);
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      messenger?.showSnackBar(SnackBar(content: Text(l10n.hubPluginBrowserFailed(uri.host))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: ListPageCard(
        children: [
          ListPageRow(
            icon: AppIcons.add,
            title: l10n.marketSubmit,
            subtitle: l10n.marketSubmitHint,
            chevron: true,
            onTap: () => unawaited(_open(context)),
          ),
        ],
      ),
    );
  }
}

/// How many filter choices are narrowing [filter] beyond the defaults;
/// shown on the 筛选 button so a hidden filter is never a surprise.
int _activeFilterCount(MarketFilter filter, MarketView view) =>
    (filter.scope != OfficialMarketScope.all ? 1 : 0) +
    (filter.category != null ? 1 : 0) +
    filter.tags.length +
    (filter.sort != MarketSort.defaultOrder ? 1 : 0) +
    (view == MarketView.community && filter.showWebOnly ? 1 : 0);

/// Clear every filter the sheet can set, back to the defaults.
void _resetAll(MarketBrowseController controller, MarketView view) {
  controller.resetFilters();
  controller.setSort(MarketSort.defaultOrder);
  if (view == MarketView.community) controller.setShowWebOnly(false);
}

void _openFilters(BuildContext context, MarketView view) {
  unawaited(showAppSheet<void>(context, isScrollControlled: true, builder: (_) => _MarketFilterSheet(view: view)));
}

/// The compact 「Satoru 市场 / 社区目录」 switch beside the search capsule:
/// both names stay visible and tappable, in the search capsule's height.
class _ViewSwitch extends StatelessWidget {
  const _ViewSwitch({required this.view, required this.onChanged});

  final MarketView view;
  final ValueChanged<MarketView> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget segment(MarketView value, String label) {
      final selected = view == value;
      return Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          label: label,
          child: Pressable(
            behavior: HitTestBehavior.opaque,
            onTap: () => onChanged(value),
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: selected ? scheme.primary : Colors.transparent,
                shape: const StadiumBorder(),
              ),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontSize: 11.5,
                      height: 1.1,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? scheme.onPrimary : DshColors.of(context).textTertiary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: SearchCapsule.heightOf(context),
      child: DecoratedBox(
        decoration: ShapeDecoration(color: SearchCapsule.fillOf(context), shape: const StadiumBorder()),
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              segment(MarketView.official, l10n.marketViewOfficial),
              segment(MarketView.community, l10n.marketViewCommunity),
            ],
          ),
        ),
      ),
    );
  }
}

/// The common categories, wrapping onto as many rows as they need instead
/// of sliding sideways off the edge.
class _CategoryWrap extends StatelessWidget {
  const _CategoryWrap({
    required this.categories,
    required this.selected,
    required this.locale,
    required this.onSelected,
  });

  final List<MarketDeclaration> categories;
  final String? selected;
  final String locale;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
    child: Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _FilterChip(
          label: context.l10n.marketAllCategories,
          selected: selected == null,
          onSelected: () => onSelected(null),
        ),
        for (final c in categories)
          _FilterChip(
            label: c.title.resolve(locale),
            selected: selected == c.id,
            onSelected: () => onSelected(selected == c.id ? null : c.id),
          ),
      ],
    ),
  );
}

/// 「254 个插件」 on the left; reset (when filters bite) and the 筛选
/// button with its active count on the right.
class _CountRow extends StatelessWidget {
  const _CountRow({
    required this.countText,
    required this.activeCount,
    required this.onReset,
    required this.onOpenFilters,
  });

  final String countText;
  final int activeCount;
  final VoidCallback onReset;
  final VoidCallback onOpenFilters;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final active = activeCount > 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 2, 16, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              countText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.tabular(theme.textTheme.bodySmall!.copyWith(color: colors.textTertiary)),
            ),
          ),
          if (active)
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                textStyle: theme.textTheme.labelMedium,
              ),
              onPressed: onReset,
              child: Text(l10n.marketResetFilters),
            ),
          Pressable(
            behavior: HitTestBehavior.opaque,
            onTap: onOpenFilters,
            child: Semantics(
              button: true,
              label: active ? '${l10n.marketFilters} $activeCount' : l10n.marketFilters,
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: active
                      ? scheme.primaryContainer.withValues(alpha: dark ? 0.65 : 0.85)
                      : (dark ? Colors.white.withValues(alpha: 0.05) : scheme.onSurface.withValues(alpha: 0.04)),
                  shape: const StadiumBorder(),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        AppIcons.configure,
                        size: 14,
                        color: active ? scheme.onPrimaryContainer : colors.textTertiary,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        l10n.marketFilters,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: active ? scheme.onPrimaryContainer : colors.textTertiary,
                          height: 1.2,
                        ),
                      ),
                      if (active) ...[
                        const SizedBox(width: 6),
                        DecoratedBox(
                          decoration: ShapeDecoration(color: scheme.primary, shape: const CircleBorder()),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                            child: Text(
                              '$activeCount',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.onPrimary,
                                fontSize: 10.5,
                                height: 1.2,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The filter bottom sheet: scope/source, categories, tags and sort, all
/// writing to the one [marketBrowseProvider] the page reads.
class _MarketFilterSheet extends ConsumerWidget {
  const _MarketFilterSheet({required this.view});

  final MarketView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    final browse = ref.watch(marketBrowseProvider);
    final filter = browse.filterFor(view);
    final controller = ref.read(marketBrowseProvider.notifier);

    final sections = <Widget>[];
    void section(String title, List<Widget> chips) {
      if (chips.isEmpty) return;
      sections.addAll([
        const SizedBox(height: 20),
        Text(title, style: theme.textTheme.labelMedium?.copyWith(color: colors.textTertiary)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: chips),
      ]);
    }

    List<Widget> categoryChips(List<MarketDeclaration> categories) => [
      _FilterChip(
        label: l10n.marketAllCategories,
        selected: filter.category == null,
        onSelected: () => controller.setCategory(null),
      ),
      for (final c in categories)
        _FilterChip(
          label: c.title.resolve(locale),
          selected: filter.category == c.id,
          onSelected: () => controller.setCategory(filter.category == c.id ? null : c.id),
        ),
    ];

    List<Widget> tagChips(List<MarketDeclaration> tags) => [
      for (final tag in tags)
        _TagChip(
          label: tag.title.resolve(locale),
          selected: filter.tags.contains(tag.id),
          onSelected: () => controller.toggleTag(tag.id),
        ),
    ];

    if (view == MarketView.official) {
      section(l10n.marketFilterScope, [
        for (final (scope, label) in [
          (OfficialMarketScope.all, l10n.marketSectionAll),
          (OfficialMarketScope.official, l10n.marketSectionOfficial),
          (OfficialMarketScope.adapted, l10n.marketSectionAdapted),
        ])
          _FilterChip(label: label, selected: filter.scope == scope, onSelected: () => controller.setScope(scope)),
      ]);
      final catalog = ref.watch(officialMarketProvider).value;
      if (catalog != null) {
        final scoped = filterOfficialMarket(catalog, MarketFilter(scope: filter.scope));
        section(
          l10n.marketFilterCategories,
          categoryChips(marketCategoriesFor(catalog, scoped, selected: filter.category)),
        );
        final inCategory = filter.category == null ? scoped : scoped.where((e) => e.plugin.category == filter.category);
        section(l10n.marketTagsTitle, tagChips(marketTagsFor(catalog, inCategory, selected: filter.tags)));
      }
    } else {
      final source = ref.watch(communityMarketSourceProvider);
      section(l10n.marketViewCommunity, [
        for (final preset in CommunityMarketSource.presets)
          _FilterChip(
            label: preset.id == CommunityMarketSourceId.dshMarketPro ? l10n.marketSourcePro : l10n.marketSourceDshfind,
            selected: source.id == preset.id,
            onSelected: () => unawaited(ref.read(communityMarketSourceProvider.notifier).select(preset)),
          ),
      ]);
      final catalog = ref.watch(marketAllProvider).value;
      if (catalog != null) {
        section(
          l10n.marketFilterCategories,
          categoryChips(
            marketCategoriesFor(
              catalog,
              catalog.entries,
              selected: filter.category,
              includeWebOnly: filter.showWebOnly,
            ),
          ),
        );
        final candidates = [
          for (final e in catalog.entries)
            if ((filter.showWebOnly || !e.webOnly || filter.category != null && e.plugin.category == filter.category) &&
                (filter.category == null || e.plugin.category == filter.category))
              e,
        ];
        section(
          l10n.marketTagsTitle,
          tagChips(
            marketTagsFor(
              catalog,
              candidates,
              selected: filter.tags,
              filterNoise: true,
              sortByFrequency: true,
              limit: 16,
            ),
          ),
        );
        final hidden = hiddenWebOnlyCount(catalog, filter);
        if (hidden > 0 || filter.showWebOnly) {
          sections.addAll([
            const SizedBox(height: 20),
            Pressable(
              behavior: HitTestBehavior.opaque,
              onTap: () => controller.setShowWebOnly(!filter.showWebOnly),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      filter.showWebOnly ? l10n.pluginsHideWeb : l10n.pluginsShowWebCount(hidden),
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  Switch.adaptive(value: filter.showWebOnly, onChanged: controller.setShowWebOnly),
                ],
              ),
            ),
          ]);
        }
      }
    }

    section(l10n.marketSortLabel, [
      for (final sort in MarketSort.values)
        _FilterChip(
          label: marketSortLabel(l10n, sort),
          selected: filter.sort == sort,
          onSelected: () => controller.setSort(sort),
        ),
    ]);

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.82),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(child: Text(l10n.marketFilters, style: theme.textTheme.titleMedium)),
                  TextButton(onPressed: () => _resetAll(controller, view), child: Text(l10n.marketResetFilters)),
                ],
              ),
              ...sections,
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.commonDone)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({required this.label, required this.selected, required this.onSelected});

  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Selected is the warm accent, never pure black (the drawer rule).
    return CapsuleChoiceChip(
      label: label,
      selected: selected,
      onSelected: onSelected,
      selectedColor: scheme.primary,
      onSelectedColor: scheme.onPrimary,
    );
  }
}

/// Multi-select tag capsule with a quiet `#` marker that keeps [label] exact.
class _TagChip extends StatelessWidget {
  const _TagChip({required this.label, required this.selected, required this.onSelected});

  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final fg = selected ? scheme.onPrimary : scheme.onSurfaceVariant;
    return Pressable(
      behavior: HitTestBehavior.translucent,
      child: Theme(
        data: dark ? theme.copyWith(canvasColor: Colors.transparent) : theme,
        child: ChoiceChip(
          label: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '#',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontSize: 12,
                  color: fg.withValues(alpha: selected ? 0.72 : 0.55),
                ),
              ),
              const SizedBox(width: 2),
              Text(label),
            ],
          ),
          selected: selected,
          showCheckmark: false,
          onSelected: (_) => onSelected(),
          shape: const StadiumBorder(),
          side: BorderSide.none,
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          backgroundColor: dark ? Colors.white.withValues(alpha: 0.05) : scheme.onSurface.withValues(alpha: 0.04),
          selectedColor: scheme.primary,
          labelStyle: theme.textTheme.labelLarge?.copyWith(fontSize: 12.5, color: fg),
        ),
      ),
    );
  }
}

/// One market entry, app-store style: icon · name · two-line summary ·
/// badges/counts · the 获取 capsule, on its own card.
class MarketCard extends ConsumerWidget {
  const MarketCard({super.key, required this.entry});

  final MarketEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    final plugin = entry.plugin;
    final bundles = ref.watch(installedPluginsProvider.select((s) => s.value));
    final job = ref.watch(pluginInstallsProvider.select((jobs) => jobs[plugin.name]));
    final target = pluginStatsTarget(plugin.name);
    final itemStats = ref.watch(marketItemStatsProvider(target));
    final liked = ref.watch(marketEngagementProvider.select((e) => e.isLiked(target)));
    final status = marketInstallStatus(plugin, bundles);
    final title = entry.title(locale);
    final description = entry.summary(locale);
    final categoryTitle = entry.categoryTitleIn(locale);
    final failed = job != null && job.phase == PluginInstallPhase.failed ? job.failure : null;
    final line = failed != null
        ? l10n.pluginsFailureDetails(failed.title)
        : [?plugin.author, ?categoryTitle, ?description].join(' · ');
    final badges = [...marketEntryBadges(context, entry), if (entry.isGitSource) PluginBadge(l10n.marketGitBadge)];
    void open() => unawaited(showMarketPluginSheet(context, entry));

    // One card shape for every entry: icon, name, a two-line summary, then
    // badges and counts on their own line so they never squeeze the name.
    return InkWell(
      onTap: open,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PluginAvatar(name: plugin.name, title: title, icon: plugin.icon),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: pluginRowTitle(context)),
                  if (line.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      line,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: failed != null ? colors.danger : colors.textTertiary, height: 1.45),
                    ),
                  ],
                  if (badges.isNotEmpty || itemStats.hasCounts) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (badges.isNotEmpty) Wrap(spacing: 4, runSpacing: 4, children: badges),
                        if (itemStats.hasCounts)
                          EngagementInlineRow(downloads: itemStats.downloads, likes: itemStats.likes, liked: liked),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            PluginInstallButton(status: status, job: job, onPressed: open),
          ],
        ),
      ),
    );
  }
}
