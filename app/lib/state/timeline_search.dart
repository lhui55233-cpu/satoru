import 'package:dsh_client/dsh_client.dart' show TimelineAnnotation;

import 'timeline_state.dart';

sealed class TimelineHit {
  const TimelineHit(this.at, this.match);

  final int at;
  final String match;
}

final class TaskHit extends TimelineHit {
  TaskHit(this.tree, this.task, String match) : super(task.updatedAt, match);

  final TimelineTree tree;
  final TimelineTask task;
}

final class ReportHit extends TimelineHit {
  ReportHit(this.report, String match) : super(report.window.end, match);

  final TimelineReport report;
}

final class DiscussionHit extends TimelineHit {
  DiscussionHit(this.note, String match)
    : super((note.reply?.createdAt ?? note.createdAt).millisecondsSinceEpoch, match);

  final TimelineAnnotation note;
}

/// Search the projection itself so folded subreports and earlier task names stay findable.
/// Never group by task id alone: two plans in one session may reuse it.
List<TimelineHit> searchTimeline(TimelineView view, String query) {
  final term = query.trim();
  if (term.isEmpty) return const [];
  final needle = RegExp(RegExp.escape(term), caseSensitive: false, unicode: true);
  String? find(Iterable<String> fields) {
    for (final text in fields) {
      final start = text.indexOf(needle);
      if (start < 0) continue;
      // Keep a match deep in a long note visible in the two-line preview.
      final preview = start > 24 ? '…${text.substring(start)}' : text;
      return preview.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    }
    return null;
  }

  final hits = <TimelineHit>[];
  for (final tree in view.trees) {
    for (final task in tree.tasks) {
      if (task.status == 'retired') continue;
      final match = find([
        task.title,
        task.description,
        task.note,
        task.details,
        for (final edit in task.history.reversed) ...[edit.title, edit.note, edit.details],
      ]);
      if (match != null) hits.add(TaskHit(tree, task, match));
    }
  }
  for (final report in view.reports) {
    if (report.quiet) continue;
    final match = find([...report.progress, ...report.uncertainties, ...report.userActions]);
    if (match != null) hits.add(ReportHit(report, match));
  }
  for (final note in view.annotations) {
    final match = find([note.text, ?note.reply?.text]);
    if (match != null) hits.add(DiscussionHit(note, match));
  }
  return hits..sort((a, b) => b.at.compareTo(a.at));
}
