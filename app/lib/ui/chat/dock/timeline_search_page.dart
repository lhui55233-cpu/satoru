part of 'timeline_sheet.dart';

class _TimelineSearch extends ConsumerStatefulWidget {
  const _TimelineSearch({required this.sessionId, required this.memory});

  final String sessionId;
  final _Memory memory;

  @override
  ConsumerState<_TimelineSearch> createState() => _TimelineSearchState();
}

class _TimelineSearchState extends ConsumerState<_TimelineSearch> {
  late final _input = TextEditingController(text: widget.memory.query);

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _change(String text) => setState(() => widget.memory.query = text);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final view = ref.watch(sessionPanelsProvider(widget.sessionId).select((p) => p.timeline));
    final query = widget.memory.query.trim();
    final hits = view == null ? const <TimelineHit>[] : searchTimeline(view, query);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) SheetNavigator.of(context).pop();
      },
      child: Column(
        children: [
          SheetTitleBar(l10n.chatTimeline),
          Padding(
            padding: const EdgeInsets.fromLTRB(_inset, 0, _inset, 12),
            child: SearchCapsule(
              controller: _input,
              autofocus: query.isEmpty,
              hint: [
                l10n.chatTimelineTasks,
                l10n.chatTimelineReports,
                l10n.chatTimelineChronicleDiscussions,
              ].join(' · '),
              onChanged: _change,
              onClear: () {
                _input.clear();
                _change('');
              },
            ),
          ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
              child: hits.isEmpty
                  ? Center(
                      child: Text(
                        view == null || view.isEmpty
                            ? l10n.chatTimelineGone
                            : query.isEmpty
                            ? l10n.catalogSearchSummary
                            : l10n.workshopNoMatchTitle,
                        style: TextStyle(color: DshColors.of(context).textTertiary),
                      ),
                    )
                  : ListView.builder(
                      key: ValueKey(query),
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(_inset, 0, _inset, 32),
                      itemCount: hits.length,
                      itemBuilder: (context, i) => _result(context, view!, hits[i]),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _result(BuildContext context, TimelineView view, TimelineHit hit) {
    final l10n = context.l10n;
    final id = widget.sessionId;
    final (icon, title, open) = switch (hit) {
      TaskHit(:final tree, :final task) => (
        AppIcons.todo,
        '${task.title} · ${tree.title}',
        () => _openTask(context, id, tree.id, task.id),
      ),
      ReportHit(:final report) => (
        AppIcons.timeline,
        _reportName(l10n, report),
        () => _openReport(context, id, report.id),
      ),
      DiscussionHit(:final note) => (
        AppIcons.chat,
        '${l10n.chatTimelineChronicleDiscussions} · ${_targetLabel(l10n, view, note)}',
        () => SheetNavigator.of(context).push((_) => _DiscussionDetail(sessionId: id, noteId: note.id)),
      ),
    };
    return ListPageRow(
      icon: icon,
      title: title,
      subtitle: hit.match,
      subtitleMaxLines: 2,
      meta: hit.at > 0 ? _stamp(l10n, hit.at) : null,
      onTap: () {
        FocusScope.of(context).unfocus();
        open();
      },
    );
  }
}

class _DiscussionDetail extends ConsumerWidget {
  const _DiscussionDetail({required this.sessionId, required this.noteId});

  final String sessionId;
  final String noteId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(sessionPanelsProvider(sessionId).select((p) => p.timeline));
    final note = view?.annotations.where((a) => a.id == noteId).firstOrNull;
    if (view == null || note == null) return const _Gone();
    return _DetailPage(
      page: 'note-$noteId',
      title: _targetLabel(context.l10n, view, note),
      sections: [_Thread(note: note)],
    );
  }
}
