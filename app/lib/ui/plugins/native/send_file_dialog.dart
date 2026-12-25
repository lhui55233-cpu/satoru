import 'package:flutter/material.dart';

/// The host's own sendFile confirmation: cancel + send, always both.
/// A plugin must not build its own confirm step before returning the
/// effect — this dialog is the confirmation.
class SendFileConfirmDialog extends StatelessWidget {
  const SendFileConfirmDialog({
    super.key,
    required this.title,
    required this.body,
    required this.cancelLabel,
    required this.sendLabel,
  });

  final String title;
  final String body;
  final String cancelLabel;
  final String sendLabel;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(title),
    content: Text(body),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, false), child: Text(cancelLabel)),
      FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(sendLabel)),
    ],
  );
}

