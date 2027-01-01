import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../theme/app_icons.dart';
import 'browser_accounts.dart';
import 'browser_landing.dart';

/// A draft only exists while editing. Redirects and cancelled edits must never
/// leave the previous address painted over the active page.
class BrowserAddress extends StatefulWidget {
  const BrowserAddress({super.key, required this.url, required this.onSubmit});
  final Uri url;
  final ValueChanged<String> onSubmit;

  @override
  State<BrowserAddress> createState() => _BrowserAddressState();
}

class _BrowserAddressState extends State<BrowserAddress> {
  final _controller = TextEditingController();
  bool _editing = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _edit() {
    final text = widget.url.toString();
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection(baseOffset: 0, extentOffset: text.length),
    );
    setState(() => _editing = true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hint = context.l10n.browserUrlHint;
    final origin = isBrowserUrl(widget.url) ? widget.url.origin : '';
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(26),
      side: BorderSide(color: _editing ? scheme.primary : Colors.transparent),
    );
    return Material(
      color: scheme.surfaceContainerLow,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: _editing
          ? Focus(
              onFocusChange: (focused) {
                if (mounted && !focused) setState(() => _editing = false);
              },
              child: TextField(
                controller: _controller,
                autofocus: true,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                autocorrect: false,
                enableSuggestions: false,
                textDirection: TextDirection.ltr,
                style: theme.textTheme.bodyMedium,
                onTapOutside: (_) => FocusScope.of(context).unfocus(),
                decoration: InputDecoration(
                  hintText: hint,
                  filled: false,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  suffixIcon: IconButton(
                    tooltip: context.l10n.commonClear,
                    icon: const Icon(AppIcons.clear, size: 18),
                    onPressed: _controller.clear,
                  ),
                ),
                onSubmitted: (value) {
                  setState(() => _editing = false);
                  widget.onSubmit(value);
                },
              ),
            )
          : InkWell(
              key: const ValueKey('browser-location'),
              onTap: _edit,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  child: Row(
                    children: [
                      if (origin.isNotEmpty) Icon(AppIcons.web, size: 19, color: scheme.primary),
                      const SizedBox(width: 9),
                      // Show the domain suffix on narrow screens, never a userinfo prefix or page title.
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            reverse: origin.isNotEmpty,
                            physics: const NeverScrollableScrollPhysics(),
                            child: Text(
                              origin.isEmpty ? hint : origin,
                              textDirection: TextDirection.ltr,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: origin.isEmpty ? scheme.onSurfaceVariant : scheme.onSurface,
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (origin.isEmpty) ...[
                        const SizedBox(width: 6),
                        CircleAvatar(
                          radius: 17,
                          backgroundColor: scheme.primary,
                          child: Icon(AppIcons.search, size: 18, color: scheme.onPrimary),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

class BrowserWindows extends StatelessWidget {
  const BrowserWindows({super.key, required this.accounts, required this.url, required this.label});
  final BrowserAccounts accounts;
  final Uri url;
  final String Function(BrowserAccount) label;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            BrowserSection(
              '${l10n.browserWindows} · ${accounts.accounts.length}',
              action: IconButton(
                tooltip: l10n.commonClose,
                icon: const Icon(AppIcons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: accounts.accounts.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, i) {
                  final account = accounts.accounts[i];
                  final selected = account.id == accounts.activeId;
                  final subtitle = [
                    if (account.encrypted) l10n.envEncrypted,
                    if (selected)
                      (isBrowserUrl(url) ? url.origin : l10n.browserStartPage)
                    else if (account.platform.isNotEmpty)
                      account.platform
                    else
                      l10n.webBrowserWebGroup,
                  ].join(' · ');
                  return Material(
                    color: selected ? colors.primaryContainer : colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(18),
                    clipBehavior: Clip.antiAlias,
                    child: Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            selected: selected,
                            child: InkWell(
                              key: ValueKey('browser-window-${account.id}'),
                              onTap: () => Navigator.pop(context, ('open', account.id)),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                                child: Row(
                                  children: [
                                    Icon(
                                      selected ? AppIcons.radioOn : AppIcons.browser,
                                      color: selected ? colors.onPrimaryContainer : colors.onSurfaceVariant,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            label(account),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.titleSmall?.copyWith(
                                              color: selected ? colors.onPrimaryContainer : colors.onSurface,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            subtitle,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.bodySmall?.copyWith(
                                              color: selected ? colors.onPrimaryContainer : colors.onSurfaceVariant,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          key: ValueKey('browser-window-close-${account.id}'),
                          icon: const Icon(AppIcons.delete, size: 18),
                          tooltip: l10n.webBrowserDeleteAccount,
                          onPressed: () => Navigator.pop(context, ('close', account.id)),
                        ),
                        const SizedBox(width: 4),
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const ValueKey('browser-new-window'),
              onPressed: () => Navigator.pop(context, ('new', null)),
              icon: const Icon(AppIcons.add),
              label: Text(l10n.browserNewWindow),
            ),
          ],
        ),
      ),
    );
  }
}
