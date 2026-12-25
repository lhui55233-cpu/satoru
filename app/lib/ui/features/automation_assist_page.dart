// 通知整理与剪贴板助手(个人页 › 自动化):权限首次说明后才打开。
// 通知内容只在本机分组展示;点 AI 摘要才把选中的通知填进新对话输入框。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/automation_assist_state.dart';
import '../../state/compose_inbox.dart';
import '../common/app_dialog.dart';
import '../common/list_page_row.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

class AutomationAssistPage extends ConsumerStatefulWidget {
  const AutomationAssistPage({super.key});

  @override
  ConsumerState<AutomationAssistPage> createState() => _AutomationAssistPageState();
}

class _AutomationAssistPageState extends ConsumerState<AutomationAssistPage> {
  Map<String, Object?> _status = const {};
  List<Map<String, Object?>> _apps = const [];
  List<NoticeItem> _items = const [];
  bool _loading = true;

  bool get _enabled => _status['enabled'] == true;
  bool get _granted => _status['granted'] == true;
  Map<String, Object?> get _levels =>
      (_status['levels'] as Map?)?.cast<String, Object?>() ?? const {};

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final bridge = ref.read(noticeBridgeProvider);
    try {
      final status = await bridge.status();
      final apps = status['enabled'] == true ? await bridge.recentApps() : const <Map<String, Object?>>[];
      final items = status['enabled'] == true ? await bridge.snapshot() : const <NoticeItem>[];
      if (!mounted) return;
      setState(() {
        _status = status;
        _apps = apps;
        _items = items;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<bool> _disclose(String body) async {
    final l10n = context.l10n;
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.featuresNoticeDisclosureTitle),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.commonConfirm)),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _toggleNotice(bool on) async {
    final prefs = ref.read(assistPrefsProvider);
    if (on && !prefs.noticeSeen) {
      if (!await _disclose(context.l10n.featuresNoticeDisclosureBody)) return;
      await ref.read(assistPrefsProvider.notifier).markNoticeSeen();
    }
    await ref.read(noticeBridgeProvider).setEnabled(on);
    await _refresh();
  }

  Future<void> _toggleClipboard(bool on) async {
    final prefs = ref.read(assistPrefsProvider);
    if (on && !prefs.clipboardSeen) {
      if (!await _disclose(context.l10n.featuresClipboardDisclosureBody)) return;
    }
    await ref.read(assistPrefsProvider.notifier).setClipboardOn(on);
  }

  void _aiSummary() {
    final buffer = StringBuffer(context.l10n.featuresNoticeSummaryPrompt);
    for (final item in _items.take(50)) {
      buffer.writeln('- [${item.appName}] ${item.text}');
    }
    ref.read(composeInboxProvider.notifier).push(ComposeRequest(text: buffer.toString()));
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final prefs = ref.watch(assistPrefsProvider);
    final groups = groupNotices(_items);
    String levelLabel(NoticeImportance level) => switch (level) {
      NoticeImportance.urgent => l10n.featuresNoticeUrgent,
      NoticeImportance.normal => l10n.featuresNoticeNormal,
      NoticeImportance.low => l10n.featuresNoticeLow,
    };
    return AppPage.list(
      title: l10n.featuresAssistTitle,
      children: [
        ListPageCard(
          title: l10n.featuresNoticeDigest,
          children: [
            ListPageRow(
              icon: AppIcons.notifications,
              title: l10n.featuresNoticeDigest,
              subtitle: l10n.featuresNoticeDigestHint,
              chevron: false,
              trailing: Switch(value: _enabled, onChanged: (v) => unawaited(_toggleNotice(v))),
            ),
            if (_enabled && !_granted)
              ListPageRow(
                icon: AppIcons.verified,
                title: l10n.featuresNoticeGrant,
                onTap: () => unawaited(_toggleNotice(true)),
              ),
            if (_enabled && _items.isNotEmpty)
              ListPageRow(
                icon: AppIcons.summary,
                title: l10n.featuresNoticeAiSummary,
                chevron: false,
                onTap: _aiSummary,
              ),
          ],
        ),
        if (_enabled && _apps.isNotEmpty) ...[
          const SizedBox(height: 24),
          ListPageCard(
            title: l10n.featuresNoticeApps,
            children: [
              for (final app in _apps)
                ListPageRow(
                  icon: AppIcons.notificationsOn,
                  title: '${app['name']}',
                  subtitle: '${app['count']}',
                  chevron: false,
                  trailing: Switch(
                    value: _levels['${app['pkg']}'] != null,
                    onChanged: (v) => unawaited(() async {
                      await ref
                          .read(noticeBridgeProvider)
                          .setLevel('${app['pkg']}', v ? 'glance' : 'off');
                      await _refresh();
                    }()),
                  ),
                ),
            ],
          ),
        ],
        if (_enabled) ...[
          const SizedBox(height: 24),
          if (_loading)
            const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
          else if (_items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(l10n.featuresNoticeEmpty, style: Theme.of(context).textTheme.bodyMedium),
            )
          else
            for (final level in NoticeImportance.values)
              if (groups[level]!.isNotEmpty) ...[
                ListPageCard(
                  title: levelLabel(level),
                  children: [
                    for (final item in groups[level]!)
                      ListPageRow(
                        icon: level == NoticeImportance.urgent
                            ? AppIcons.notificationsOn
                            : AppIcons.notifications,
                        iconColor: level == NoticeImportance.low
                            ? DshColors.of(context).textTertiary
                            : null,
                        title: item.appName,
                        subtitle: item.text,
                        subtitleMaxLines: 3,
                      ),
                  ],
                ),
                const SizedBox(height: 24),
              ],
        ],
        ListPageCard(
          title: l10n.featuresClipboardHelper,
          children: [
            ListPageRow(
              icon: AppIcons.paste,
              title: l10n.featuresClipboardHelper,
              subtitle: l10n.featuresClipboardHint,
              chevron: false,
              trailing: Switch(
                value: prefs.clipboardOn,
                onChanged: (v) => unawaited(_toggleClipboard(v)),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
