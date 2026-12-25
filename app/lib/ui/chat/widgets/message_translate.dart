// 「翻译」弹层:原文判向后中英互译,译文可选中可复制。走翻译服务还是
// 当前模型(走额度)在标题下明说;失败给原因和重试,不编造译文。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../diagnostics/secret_mask.dart';
import '../../../state/connection_state.dart';
import '../../../state/message_translation.dart';
import '../../common/app_sheet.dart';
import '../../theme/theme.dart';
import 'message_actions.dart' show copyMessage;

/// 翻译 [text] 并在弹层里展示。
Future<void> showTranslateSheet(BuildContext context, String text) {
  return showAppSheet<void>(context, isScrollControlled: true, builder: (_) => _TranslateSheet(text: text));
}

class _TranslateSheet extends ConsumerStatefulWidget {
  const _TranslateSheet({required this.text});

  final String text;

  @override
  ConsumerState<_TranslateSheet> createState() => _TranslateSheetState();
}

class _TranslateSheetState extends ConsumerState<_TranslateSheet> {
  Future<MessageTranslation>? _future;

  @override
  void initState() {
    super.initState();
    _future = _run();
  }

  Future<MessageTranslation> _run() async {
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) throw StateError('还没连上引擎,翻译不了');
    return translateMessage(client, widget.text);
  }

  void _retry() => setState(() => _future = _run());

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final target = translationTargetFor(widget.text);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(target == 'en' ? '翻译成英文' : '翻译成中文'),
            Text(
              maskSecrets(widget.text.trim()),
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            FutureBuilder<MessageTranslation>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                if (snapshot.hasError) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('翻译失败:${snapshot.error}', style: theme.textTheme.bodyMedium),
                      const SizedBox(height: 12),
                      FilledButton.tonal(onPressed: _retry, child: const Text('重试')),
                    ],
                  );
                }
                final result = snapshot.data!;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SelectableText(result.text, style: AppType.chatBody(context, color: theme.colorScheme.onSurface)),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            result.source == TranslationSource.service ? '翻译服务' : '当前模型翻译 · 走模型额度',
                            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                        ),
                        FilledButton.tonal(
                          onPressed: () => copyMessage(context, result.text),
                          child: const Text('复制译文'),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
