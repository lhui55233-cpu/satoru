// 素材箱: the locked drop box (`~/Satoru_Drop`, file_push/file_pull), entered
// from the right files drawer. The box lives outside any workspace, so the list and the
// bytes come from the bridge route (`/dsh-go/v1/file-drop`), which reuses
// the tools' own locked-directory checks.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart' show DshGoApi;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/artifacts.dart' show filesChannelProvider, mimeTypeOf;
import '../../state/connection_state.dart';
import '../common/brief_notice.dart';
import '../common/empty_view.dart';
import '../common/list_page_row.dart';
import '../features/feature_kit.dart' show QuietSpinner;
import '../session/workspace_files.dart' show formatBytes;
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'file_glyph.dart';
import 'files_page.dart' show TailPath, homePath;
import 'workspace_browser.dart' show fileTimeLabel;

const _route = '/dsh-go/v1/file-drop';

class _DropEntry {
  const _DropEntry({required this.name, required this.size, required this.modified});

  final String name;
  final int size;
  final DateTime modified;

  String get base => name.split('/').last;
  String get parent => name.contains('/') ? name.substring(0, name.lastIndexOf('/')) : '';
}

/// The 素材箱 entry at the top of the right files drawer: one card row.
class DropBoxEntryRow extends StatelessWidget {
  const DropBoxEntryRow({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: ListPageCard(
        children: [
          ListPageRow(
            icon: AppIcons.archive,
            title: l10n.fileDropBox,
            subtitle: l10n.fileDropBoxHint,
            chevron: true,
            onTap: () => Navigator.of(context).push(DropBoxPage.route()),
          ),
        ],
      ),
    );
  }
}

/// 素材箱: every file in the box (subfolders flattened, path shown), tap to
/// open. Pull to refresh.
class DropBoxPage extends ConsumerStatefulWidget {
  const DropBoxPage({super.key});

  static Route<void> route() => MaterialPageRoute<void>(builder: (_) => const DropBoxPage());

  @override
  ConsumerState<DropBoxPage> createState() => _DropBoxPageState();
}

class _DropBoxPageState extends ConsumerState<DropBoxPage> {
  Future<({String root, List<_DropEntry> entries})>? _loading;
  String? _opening;

  @override
  void initState() {
    super.initState();
    _loading = _load();
  }

  Future<({String root, List<_DropEntry> entries})> _load() async {
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null || !client.canReachDshGo) throw StateError('offline');
    final response = await client.connection.get(_route, timeout: const Duration(seconds: 15));
    if (response.statusCode != 200) throw StateError('http ${response.statusCode}');
    final json = jsonDecode(response.text) as Map<String, Object?>;
    return (
      root: json['root'] as String? ?? '',
      entries: [
        for (final e in (json['entries'] as List? ?? const []))
          if (e is Map && e['name'] is String)
            _DropEntry(
              name: e['name'] as String,
              size: (e['size'] as num?)?.toInt() ?? 0,
              modified: DateTime.fromMillisecondsSinceEpoch((e['modified'] as num?)?.toInt() ?? 0),
            ),
      ],
    );
  }

  Future<void> _refresh() async {
    final next = _load();
    setState(() => _loading = next);
    await next.catchError((Object _) => (root: '', entries: const <_DropEntry>[]));
  }

  Future<void> _open(_DropEntry entry) async {
    if (_opening != null) return;
    final l10n = context.l10n;
    setState(() => _opening = entry.name);
    try {
      final client = ref.read(activeConnectionProvider).value?.client;
      if (client == null || !client.canReachDshGo) throw StateError('offline');
      final response = await client.connection.postJson(_route, {
        'name': entry.name,
      }, timeout: const Duration(seconds: 30));
      if (response.statusCode != 200) throw StateError('http ${response.statusCode}');
      final json = jsonDecode(response.text) as Map<String, Object?>;
      if (!mounted) return;
      final text = json['text'] as String?;
      if (text != null) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => _DropTextPage(title: entry.base, text: text),
          ),
        );
        return;
      }
      final bytes = base64Decode(json['bodyBase64'] as String? ?? '');
      final mime = mimeTypeOf(entry.base);
      if (mime.startsWith('image/')) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => _DropImagePage(title: entry.base, bytes: bytes),
          ),
        );
        return;
      }
      // Anything else: hand the bytes to the app that handles the type.
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/satoru-drop/${entry.base}');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
      await ref.read(filesChannelProvider).open(file.path, name: entry.base, mime: mime, chooser: true);
    } catch (_) {
      if (mounted) showBriefNotice(context, l10n.fileDropBoxOpenFailed);
    } finally {
      if (mounted) setState(() => _opening = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final home = ref.watch(activeConnectionProvider.select((c) => c.value?.client.mux.generation?.home));
    final theme = Theme.of(context);
    return RefreshIndicator(
      onRefresh: feelRefresh(_refresh),
      edgeOffset: MediaQuery.paddingOf(context).top + 56,
      child: FutureBuilder<({String root, List<_DropEntry> entries})>(
        future: _loading,
        builder: (context, snapshot) {
          final data = snapshot.data;
          return AppPage(
            title: l10n.fileDropBox,
            subtitle: data == null || data.root.isEmpty
                ? null
                : TailPath(
                    homePath(data.root, home),
                    style: AppType.mono(size: 12.5, height: 1.4, color: theme.colorScheme.onSurfaceVariant),
                  ),
            slivers: [
              if (snapshot.connectionState != ConnectionState.done)
                const SliverToBoxAdapter(child: QuietSpinner())
              else if (snapshot.hasError)
                SliverToBoxAdapter(
                  child: EmptyView(
                    icon: AppIcons.disconnected,
                    title: l10n.fileDropBoxFailed,
                    actionLabel: l10n.commonRetry,
                    onAction: _refresh,
                    padding: const EdgeInsets.fromLTRB(32, 48, 32, 24),
                  ),
                )
              else if (data!.entries.isEmpty)
                SliverToBoxAdapter(
                  child: EmptyView(
                    icon: AppIcons.archive,
                    title: l10n.fileDropBoxEmpty,
                    message: l10n.fileDropBoxEmptyHint,
                    padding: const EdgeInsets.fromLTRB(32, 48, 32, 24),
                  ),
                )
              else
                SliverToBoxAdapter(
                  child: ListPageCard(
                    children: [
                      for (final entry in data.entries)
                        ListPageRow(
                          leading: FileGlyph(name: entry.base),
                          title: entry.base,
                          subtitle: [
                            if (entry.parent.isNotEmpty) entry.parent,
                            '${formatBytes(entry.size)} · ${fileTimeLabel(entry.modified, DateTime.now())}',
                          ].join(' · '),
                          trailing: _opening == entry.name
                              ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                              : null,
                          onTap: () => _open(entry),
                        ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _DropTextPage extends StatelessWidget {
  const _DropTextPage({required this.title, required this.text});

  final String title;
  final String text;

  @override
  Widget build(BuildContext context) => AppPage(
    title: title,
    slivers: [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: SelectableText(text, style: AppType.mono(size: 13, height: 1.5)),
        ),
      ),
    ],
  );
}

class _DropImagePage extends StatelessWidget {
  const _DropImagePage({required this.title, required this.bytes});

  final String title;
  final List<int> bytes;

  @override
  Widget build(BuildContext context) => AppPage(
    title: title,
    slivers: [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: InteractiveViewer(child: Image.memory(Uint8List.fromList(bytes))),
        ),
      ),
    ],
  );
}
