// 剪贴板助手悬浮提示:开关打开后,前台检测到新复制的链接/验证码/地址/
// 手机号时在底部浮一条,点动作才打开/填入,几秒后自己消失。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/l10n.dart';
import '../../state/automation_assist_state.dart';
import '../../state/compose_inbox.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

class ClipboardAssistHost extends ConsumerStatefulWidget {
  const ClipboardAssistHost({super.key});

  @override
  ConsumerState<ClipboardAssistHost> createState() => _ClipboardAssistHostState();
}

class _ClipboardAssistHostState extends ConsumerState<ClipboardAssistHost> {
  Timer? _poll;
  Timer? _hide;
  String? _lastSeen;
  ClipboardHit? _hit;

  @override
  void dispose() {
    _poll?.cancel();
    _hide?.cancel();
    super.dispose();
  }

  void _sync(bool on) {
    if (on && _poll == null) {
      unawaited(_check(first: true));
      _poll = Timer.periodic(const Duration(seconds: 3), (_) => unawaited(_check()));
    } else if (!on && _poll != null) {
      _poll?.cancel();
      _poll = null;
      _lastSeen = null;
      if (_hit != null) setState(() => _hit = null);
    }
  }

  Future<void> _check({bool first = false}) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (!mounted || text == null || text == _lastSeen) return;
    final isFirst = _lastSeen == null;
    _lastSeen = text;
    // 开开关那一刻剪贴板里已有的内容不弹,只认之后新复制的。
    if (first || isFirst) return;
    final hit = detectClipboard(text);
    if (hit == null) return;
    setState(() => _hit = hit);
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 8), () {
      if (mounted) setState(() => _hit = null);
    });
  }

  void _dismiss() {
    _hide?.cancel();
    setState(() => _hit = null);
  }

  Future<void> _act(ClipboardHit hit) async {
    _dismiss();
    switch (hit.kind) {
      case ClipboardKind.link:
        await launchUrl(Uri.parse(hit.value), mode: LaunchMode.externalApplication);
      case ClipboardKind.phone:
        await launchUrl(Uri.parse('tel:${hit.value}'));
      case ClipboardKind.address:
        await launchUrl(
          Uri.parse('geo:0,0?q=${Uri.encodeComponent(hit.value)}'),
          mode: LaunchMode.externalApplication,
        );
      case ClipboardKind.code:
        ref.read(composeInboxProvider.notifier).push(ComposeRequest(text: hit.value));
    }
  }

  void _fill(ClipboardHit hit) {
    _dismiss();
    ref.read(composeInboxProvider.notifier).push(ComposeRequest(text: hit.value));
  }

  @override
  Widget build(BuildContext context) {
    final on = ref.watch(assistPrefsProvider.select((s) => s.clipboardOn));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sync(on);
    });
    final hit = _hit;
    if (hit == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final (icon, label, action) = switch (hit.kind) {
      ClipboardKind.link => (AppIcons.link, l10n.featuresClipboardFoundLink, l10n.featuresClipboardOpen),
      ClipboardKind.code => (AppIcons.apiKey, l10n.featuresClipboardFoundCode, l10n.featuresClipboardFill),
      ClipboardKind.address => (AppIcons.pin, l10n.featuresClipboardFoundAddress, l10n.featuresClipboardMap),
      ClipboardKind.phone => (AppIcons.call, l10n.featuresClipboardFoundPhone, l10n.featuresClipboardCall),
    };
    return Positioned(
      left: 16,
      right: 16,
      bottom: 96,
      child: Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(20),
        color: scheme.surface,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
          child: Row(
            children: [
              Icon(icon, size: 20, color: scheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(label, style: Theme.of(context).textTheme.titleSmall),
                    Text(
                      hit.value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: DshColors.of(context).textTertiary),
                    ),
                  ],
                ),
              ),
              if (hit.kind != ClipboardKind.code)
                TextButton(onPressed: () => unawaited(_act(hit)), child: Text(action)),
              TextButton(onPressed: () => _fill(hit), child: Text(l10n.featuresClipboardFill)),
              IconButton(icon: const Icon(AppIcons.close, size: 18), onPressed: _dismiss),
            ],
          ),
        ),
      ),
    );
  }
}
