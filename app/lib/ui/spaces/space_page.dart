// One space: its mini apps and documents, newest first. Apps open in the
// same sandboxed WebView card the chat uses; documents open as plain text.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../state/spaces_state.dart';
import '../chat/dsh_ui/dsh_ui_app_block.dart';
import '../theme/app_icons.dart';

/// Name + description form; returns the created space, or null.
Future<SpaceEntry?> showCreateSpaceDialog(BuildContext context) async {
  final l10n = context.l10n;
  final name = TextEditingController();
  final description = TextEditingController();
  final saved = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(l10n.spaceCreate),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const ValueKey('space-create-name'),
            controller: name,
            autofocus: true,
            decoration: InputDecoration(labelText: l10n.spaceName),
          ),
          TextField(
            key: const ValueKey('space-create-description'),
            controller: description,
            decoration: InputDecoration(labelText: l10n.spaceDescription),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
        FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.commonSave)),
      ],
    ),
  );
  if (saved != true || name.text.trim().isEmpty) return null;
  return SpacesStore().createSpace(name.text, description: description.text);
}

/// Pick a space (creating one inline when there are none) and save an item
/// into it. Returns true when saved.
Future<bool> saveToSpace(
  BuildContext context, {
  required String title,
  required SpaceItemKind kind,
  required String source,
}) async {
  final store = SpacesStore();
  var (spaces, _) = await store.load();
  if (!context.mounted) return false;
  SpaceEntry? target;
  if (spaces.isEmpty) {
    target = await showCreateSpaceDialog(context);
  } else {
    target = await showModalBottomSheet<SpaceEntry>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(context.l10n.spaceSaveTo, style: Theme.of(context).textTheme.titleMedium),
              ),
            ),
            for (final space in spaces)
              ListTile(
                key: ValueKey('space-save-${space.id}'),
                leading: const Icon(AppIcons.folder),
                title: Text(space.name),
                subtitle: space.description.isEmpty ? null : Text(space.description),
                onTap: () => Navigator.pop(sheet, space),
              ),
            ListTile(
              key: const ValueKey('space-save-create'),
              leading: const Icon(AppIcons.add),
              title: Text(context.l10n.spaceCreate),
              onTap: () async {
                final created = await showCreateSpaceDialog(sheet);
                if (sheet.mounted && created != null) Navigator.pop(sheet, created);
              },
            ),
          ],
        ),
      ),
    );
  }
  if (target == null) return false;
  await store.addItem(spaceId: target.id, title: title, kind: kind, source: source);
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.spaceSaved)));
  }
  return true;
}

class SpacePage extends StatefulWidget {
  const SpacePage({super.key, required this.space});

  final SpaceEntry space;

  @override
  State<SpacePage> createState() => _SpacePageState();
}

class _SpacePageState extends State<SpacePage> {
  final _store = SpacesStore();
  List<SpaceItem>? _items;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final items = await _store.loadItems(widget.space.id);
    if (mounted) setState(() => _items = items);
  }

  Future<void> _addDoc() async {
    final l10n = context.l10n;
    final title = TextEditingController();
    final body = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.spaceAddDoc),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: title,
              autofocus: true,
              decoration: InputDecoration(labelText: l10n.spaceDocTitle),
            ),
            TextField(
              controller: body,
              maxLines: 5,
              decoration: InputDecoration(labelText: l10n.spaceDocBody),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.commonSave)),
        ],
      ),
    );
    if (saved != true || title.text.trim().isEmpty) return;
    await _store.addItem(spaceId: widget.space.id, title: title.text, kind: SpaceItemKind.doc, source: body.text);
    await _reload();
  }

  Future<void> _deleteSpace() async {
    await _store.deleteSpace(widget.space.id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final items = _items;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(AppIcons.back),
          tooltip: l10n.commonBack,
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(widget.space.name),
        actions: [
          IconButton(
            key: const ValueKey('space-add-doc'),
            icon: const Icon(AppIcons.add),
            tooltip: l10n.spaceAddDoc,
            onPressed: items == null ? null : () => unawaited(_addDoc()),
          ),
          IconButton(
            key: const ValueKey('space-delete'),
            icon: const Icon(AppIcons.delete),
            tooltip: l10n.spaceDelete,
            onPressed: () => unawaited(_deleteSpace()),
          ),
        ],
      ),
      body: items == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                if (widget.space.description.isNotEmpty) ...[
                  Text(widget.space.description, style: Theme.of(context).textTheme.bodyMedium),
                  const SizedBox(height: 12),
                ],
                if (items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 48),
                    child: Center(child: Text(l10n.spaceEmpty)),
                  ),
                for (final item in items)
                  Card(
                    child: ListTile(
                      key: ValueKey('space-item-${item.id}'),
                      leading: Icon(item.kind == SpaceItemKind.app ? AppIcons.browser : AppIcons.files),
                      title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(item.kind == SpaceItemKind.app ? l10n.spaceItemApp : l10n.spaceItemDoc),
                      trailing: IconButton(
                        icon: const Icon(AppIcons.delete, size: 20),
                        tooltip: l10n.commonDelete,
                        onPressed: () async {
                          await _store.deleteItem(item.id);
                          await _reload();
                        },
                      ),
                      onTap: () =>
                          Navigator.of(context)
                              .push(MaterialPageRoute<void>(builder: (_) => SpaceItemPage(item: item))),
                    ),
                  ),
              ],
            ),
    );
  }
}

class SpaceItemPage extends StatelessWidget {
  const SpaceItemPage({super.key, required this.item});

  final SpaceItem item;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(AppIcons.back),
          tooltip: l10n.commonBack,
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          if (item.kind == SpaceItemKind.app)
            // She opened it herself: run straight away, no tap-to-run gate.
            DshUiAppBlock(source: item.source, autoRun: true)
          else
            SelectableText(item.source),
        ],
      ),
    );
  }
}
