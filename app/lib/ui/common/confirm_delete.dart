// 「删除…？」 confirmation shared by pages that delete something.

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import 'app_dialog.dart';
import '../theme/theme.dart';

/// 「删除…？」 with a red confirm; true when confirmed.
Future<bool> confirmDelete(BuildContext context, {required String title, required String body}) async {
  final ok = await showAppDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(context.l10n.commonCancel)),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: DshColors.of(dialog).danger,
            foregroundColor: DshColors.of(dialog).onDanger,
          ),
          onPressed: () => Navigator.pop(dialog, true),
          child: Text(context.l10n.commonDelete),
        ),
      ],
    ),
  );
  return ok ?? false;
}
