// One space: its mini apps and documents, newest first. Apps open in the
// same sandboxed WebView card the chat uses; documents open as plain text.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../state/spaces_state.dart';
import '../chat/dsh_ui/dsh_ui_app_block.dart';
import '../theme/app_icons.dart';

Future<SpaceEntry?> showCreateSpaceDialog(BuildContext context) =>
    showDialog<SpaceEntry>(context: context, builder: (_) => const _SpaceForm<SpaceEntry>());

class _SpaceForm<T> extends StatefulWidget {
  const _SpaceForm({this.spaceId});

  final String? spaceId;

  @override
  State<_SpaceForm<T>> createState() => _SpaceFormState<T>();
}

class _SpaceFormState<T> extends State<_SpaceForm<T>> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _content = TextEditingController();
  bool _saving = false;
  bool _failed = false;

  @override
  void dispose() {
    _title.dispose();
    _content.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final id = widget.spaceId;
      final store = SpacesStore();
      final result = id == null
          ? await store.createSpace(_title.text, description: _content.text)
          : await store.addItem(spaceId: id, title: _title.text, kind: SpaceItemKind.doc, source: _content.text);
      if (mounted) Navigator.pop(context, result as T);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final space = widget.spaceId == null;
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: Text(space ? l10n.spaceCreate : l10n.spaceAddDoc),
        scrollable: true,
        content: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                validator: (v) => (v ?? '').trim().isEmpty ? l10n.engineFieldRequired : null,
                key: space ? const ValueKey('space-create-name') : null,
                controller: _title,
                autofocus: true,
                enabled: !_saving,
                decoration: InputDecoration(labelText: space ? l10n.spaceName : l10n.spaceDocTitle),
              ),
              TextField(
                key: space ? const ValueKey('space-create-description') : null,
                controller: _content,
                enabled: !_saving,
                maxLines: space ? 1 : 5,
                decoration: InputDecoration(labelText: space ? l10n.spaceDescription : l10n.spaceDocBody),
              ),
              if (_failed) Text(l10n.commonSaveFailedRetry),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: _saving ? null : _save, child: Text(l10n.commonSave)),
        ],
      ),
    );
  }
}

void _writeError(BuildContext context) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.commonSaveFailedRetry)));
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
  final List<SpaceEntry> spaces;
  try {
    spaces = (await store.load()).$1;
  } catch (_) {
    if (context.mounted) _writeError(context);
    return false;
  }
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
  try {
    await store.addItem(spaceId: target.id, title: title, kind: kind, source: source);
  } catch (_) {
    if (context.mounted) _writeError(context);
    return false;
  }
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
  int _loadId = 0;
  bool _readFailed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final id = ++_loadId;
    if (_readFailed) setState(() => _readFailed = false);
    try {
      final items = await _store.loadItems(widget.space.id);
      if (mounted && id == _loadId) setState(() => _items = items);
    } catch (_) {
      if (!mounted || id != _loadId) return;
      setState(() {
        _items = null;
        _readFailed = true;
      });
    }
  }

  Future<void> _addDoc() async {
    final item = await showDialog<SpaceItem>(
      context: context,
      builder: (_) => _SpaceForm<SpaceItem>(spaceId: widget.space.id),
    );
    if (item != null && mounted) await _reload();
  }

  bool _deleting = false;

  Future<void> _delete([SpaceItem? item]) async {
    if (_deleting || _items == null) return;
    setState(() => _deleting = true);
    final l10n = context.l10n;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(item == null ? l10n.spaceDelete : l10n.commonDelete),
          content: Text(item?.title ?? '${widget.space.name} · ${l10n.commonItemCount(_items!.length)}'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.commonDelete)),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      if (item == null) {
        await _store.deleteSpace(widget.space.id);
        if (mounted && ModalRoute.of(context)?.isCurrent == true) Navigator.of(context).pop();
      } else {
        await _store.deleteItem(item.id);
        if (mounted) await _reload();
      }
    } catch (_) {
      if (mounted) _writeError(context);
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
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
            onPressed: items == null || _deleting ? null : () => unawaited(_addDoc()),
          ),
          IconButton(
            key: const ValueKey('space-delete'),
            icon: const Icon(AppIcons.delete),
            tooltip: l10n.spaceDelete,
            onPressed: items == null || _deleting ? null : () => unawaited(_delete()),
          ),
        ],
      ),
      body: _readFailed
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(l10n.featuresLoadFailed),
                  TextButton(onPressed: _reload, child: Text(l10n.commonRetry)),
                ],
              ),
            )
          : items == null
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
                        onPressed: _deleting ? null : () => unawaited(_delete(item)),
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
