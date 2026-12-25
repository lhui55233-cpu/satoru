// 工作区弹层里的 Git 状态块:分支、领先/落后、分类计数与文件列表,
// 只读;不是仓库明说,读不到给原因和重试。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/git_status.dart';
import '../common/app_sheet.dart' show SheetGroup;
import '../theme/app_icons.dart';
import '../theme/theme.dart';

class GitStatusBlock extends ConsumerWidget {
  const GitStatusBlock({super.key, required this.path, required this.margin});

  final String path;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final status = ref.watch(gitStatusProvider(path));
    final body = status.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(children: [SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))]),
      ),
      error: (error, _) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Expanded(child: Text('$error', style: theme.textTheme.bodyMedium)),
            TextButton(onPressed: () => ref.invalidate(gitStatusProvider(path)), child: const Text('重试')),
          ],
        ),
      ),
      data: (git) {
        if (!git.isRepo) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Text('不是 Git 仓库', style: theme.textTheme.bodyMedium),
          );
        }
        final branchLine = [
          if (git.branch != null && git.branch!.isNotEmpty) git.branch!,
          if (git.ahead > 0) '领先 ${git.ahead}',
          if (git.behind > 0) '落后 ${git.behind}',
        ].join(' · ');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 4),
              child: Row(
                children: [
                  Icon(AppIcons.fork, size: 18, color: colors.textTertiary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      branchLine.isEmpty ? 'Git' : branchLine,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(AppIcons.refresh, size: 18),
                    tooltip: '刷新 Git 状态',
                    onPressed: () => ref.invalidate(gitStatusProvider(path)),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Text(git.summary, style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary)),
            ),
            for (final file in git.files.take(30))
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 3, 16, 3),
                child: Row(
                  children: [
                    SizedBox(
                      width: 44,
                      child: Text(
                        file.label,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: file.category == 'conflicted' ? theme.colorScheme.error : colors.textTertiary,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        file.origPath == null ? file.path : '${file.origPath} → ${file.path}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.monoLabel(color: theme.colorScheme.onSurface),
                      ),
                    ),
                  ],
                ),
              ),
            if (git.total > 30 || git.truncated)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                child: Text(
                  '共 ${git.total} 处,这里只列前 30',
                  style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                ),
              )
            else
              const SizedBox(height: 8),
          ],
        );
      },
    );
    return SheetGroup(margin: margin, title: 'Git 状态', children: [body]);
  }
}
