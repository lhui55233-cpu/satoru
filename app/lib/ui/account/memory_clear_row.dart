import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/engine_control.dart';
import '../../state/memory_clear.dart';
import '../common/app_dialog.dart';
import '../common/brief_notice.dart';
import '../common/list_page_row.dart';
import '../theme/app_icons.dart';

/// 个人页「清内存」:清图片缓存 + 重启引擎释放插件常驻与引擎堆,一体。
/// 底栏重启保留(只重启不清缓存);聊天记录/记忆/密钥/设置不动。
class MemoryClearRow extends ConsumerStatefulWidget {
  const MemoryClearRow({super.key});

  @override
  ConsumerState<MemoryClearRow> createState() => _MemoryClearRowState();
}

class _MemoryClearRowState extends ConsumerState<MemoryClearRow> {
  bool _busy = false;

  Future<void> _clear() async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text(memoryClearConfirmTitle),
        content: const Text(memoryClearConfirmBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(context.l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('清内存')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final cache = PaintingBinding.instance.imageCache;
    final before = cache.currentSizeBytes;
    cache.clear();
    cache.clearLiveImages();
    final restarted = await EngineControl.restart(ref.container);
    if (!mounted) return;
    setState(() => _busy = false);
    showBriefNotice(
      context,
      memoryClearResult(freedImageCacheBytes: before, engineRestarted: restarted),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListPageRow(
      key: const ValueKey('profile-memory-clear'),
      icon: AppIcons.clearAll,
      title: '清内存',
      subtitle: _busy
          ? '正在清…'
          : memoryClearSubtitle(PaintingBinding.instance.imageCache.currentSizeBytes),
      chevron: true,
      onTap: _busy ? null : _clear,
    );
  }
}
