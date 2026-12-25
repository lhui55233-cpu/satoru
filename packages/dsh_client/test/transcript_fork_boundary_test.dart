import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

SessionLogEvent _event(int seq, String type) =>
    SessionLogEvent.fromJson({'seq': seq, 'time': 0, 'type': type, 'data': <String, Object?>{}});

void main() {
  test('fork boundary is the latest end-seed in the loaded log', () {
    final transcript = ChatTranscript();
    expect(transcript.forkBoundarySeq, isNull);

    // A branch of a branch copies the older boundary too; the latest wins.
    transcript.apply(_event(3, 'session/end-seed'));
    transcript.apply(_event(9, 'session/end-seed'));
    expect(transcript.forkBoundarySeq, 9);

    // Paging older history that reaches an earlier boundary must not move it.
    transcript.prependHistory(HistoryPage([_event(1, 'session/end-seed')], false));
    expect(transcript.forkBoundarySeq, 9);
    // The copied prefix stays in the log: it is still model context.
    expect(transcript.events.map((e) => e.seq), containsAll([1, 3, 9]));
  });

  test('a fresh snapshot without a boundary clears the old one', () {
    final transcript = ChatTranscript();
    transcript.apply(_event(3, 'session/end-seed'));
    expect(transcript.forkBoundarySeq, 3);

    transcript.apply(
      SessionSnapshotEvent(
        sessionId: 's',
        header: SessionHeader(id: 's', version: 4, createdAt: DateTime.utc(2026), isSeeded: false),
        cursor: 0,
        events: const [],
        hasMore: false,
        projections: SessionProjections.empty,
        assistantRevision: null,
      ),
    );
    expect(transcript.forkBoundarySeq, isNull);
  });
}
