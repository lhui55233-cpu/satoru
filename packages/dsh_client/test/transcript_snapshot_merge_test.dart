// A snapshot is a tail window, not the whole log. These tests pin the
// history-loss fix: a fresh watch after an error (non-resync snapshot)
// merges into the loaded log instead of clearing it, drafts survive a
// snapshot that does not carry them, and only a demonstrably different
// conversation replaces what is loaded.
import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

SessionLogEvent user(int seq, String text) => SessionLogEvent.fromJson({
  'seq': seq,
  'time': 1000 + seq,
  'type': 'user/message',
  'data': {
    'id': 'u$seq',
    'role': 'user',
    'source': {'kind': 'user'},
    'content': [
      {'type': 'text', 'text': text},
    ],
  },
});

SessionLogEvent assistant(int seq, String text, {int turn = 1, int step = 1}) => SessionLogEvent.fromJson({
  'seq': seq,
  'time': 1000 + seq,
  'type': 'assistant/message',
  'data': {
    'turn': turn,
    'step': step,
    'message': {
      'id': 'a$seq',
      'role': 'assistant',
      'source': {'kind': 'model', 'model': 'm'},
      'content': [
        {'type': 'text', 'text': text},
      ],
    },
  },
});

SessionSnapshotEvent snapshot(
  List<SessionLogEvent> events, {
  String sessionId = 's',
  int? cursor,
  bool hasMore = false,
  bool isResync = false,
  DateTime? createdAt,
  ActiveAttempt? activeAttempt,
}) => SessionSnapshotEvent(
  sessionId: sessionId,
  header: SessionHeader(id: sessionId, version: 4, createdAt: createdAt ?? DateTime.utc(2026), isSeeded: false),
  cursor: cursor ?? (events.isEmpty ? -1 : events.last.seq),
  events: events,
  hasMore: hasMore,
  projections: SessionProjections.empty,
  assistantRevision: null,
  activeAttempt: activeAttempt,
  isResync: isResync,
);

List<String> texts(ChatTranscript t) => [
  for (final item in t.items)
    switch (item) {
      UserChatItem(:final text) => text,
      AssistantChatItem(:final text) => text,
      _ => '?',
    },
];

void main() {
  test('error reconnect: non-resync tail window merges, loaded history stays', () {
    final t = ChatTranscript();
    t.apply(snapshot([user(1, '一'), assistant(2, '答一'), user(3, '二'), assistant(4, '答二')], hasMore: true));
    t.apply(user(5, '三'));
    // Error, fresh watch: snapshot is not a resync and only carries the tail.
    t.apply(snapshot([user(5, '三'), assistant(6, '答三')], hasMore: true));
    expect(texts(t), ['一', '答一', '二', '答二', '三', '答三']);
    expect(t.oldestSeq, 1);
    expect(t.cursor, 6);
    expect(t.hasMoreHistory, isTrue);
    expect(t.lastSnapshotReset, isNull);
    expect(t.historyGap, isNull);
  });

  test('snapshot merge is idempotent', () {
    final t = ChatTranscript();
    final first = snapshot([user(1, '一'), assistant(2, '答一')]);
    t.apply(first);
    t.apply(first);
    t.apply(snapshot([assistant(2, '答一')], cursor: 2));
    expect(texts(t), ['一', '答一']);
    expect(t.items, hasLength(2));
  });

  test('window jumping past loaded log leaves a fillable gap, not a loss', () {
    final t = ChatTranscript();
    t.apply(snapshot([user(1, '一'), assistant(2, '答一')]));
    // Away long enough that the tail window starts at 6.
    t.apply(snapshot([user(6, '四'), assistant(7, '答四')], hasMore: true));
    expect(texts(t), ['一', '答一', '四', '答四']);
    expect(t.historyGap, (fromSeq: 3, toSeq: 5));
    t.mergeHistoryPage(HistoryPage([user(3, '二'), assistant(4, '答二'), user(5, '三')], true));
    expect(t.historyGap, isNull);
    expect(texts(t), ['一', '答一', '二', '答二', '三', '四', '答四']);
    // The gap page's hasMore must not overwrite the log's own.
    expect(t.hasMoreHistory, isFalse);
  });

  test('draft survives a snapshot without an active attempt, marked interrupted', () {
    final t = ChatTranscript();
    t.apply(snapshot([user(1, '问')]));
    t.apply(const AssistantStreamStarted('att', 1, turn: 1, step: 1, startedAfterSeq: 1));
    t.apply(AssistantChunkEvent('att', 2, index: 0, time: DateTime.utc(2026), chunk: const TextDeltaChunk(0, '写到一半')));
    // Connection broke; the reconnect snapshot carries no active attempt.
    t.apply(snapshot([user(1, '问')]));
    final draft = t.items.whereType<AssistantChatItem>().single;
    expect(draft.text, '写到一半');
    expect(draft.streaming, isFalse);
    expect(draft.interrupted, isTrue);
    // The durable message, when it lands, replaces the kept draft.
    t.apply(assistant(2, '写完了'));
    expect(texts(t), ['问', '写完了']);
  });

  test('retained draft stays in place under later messages, not at the bottom', () {
    final t = ChatTranscript();
    t.apply(snapshot([user(1, '问一')]));
    t.apply(const AssistantStreamStarted('att', 1, turn: 1, step: 1, startedAfterSeq: 1));
    t.apply(AssistantChunkEvent('att', 2, index: 0, time: DateTime.utc(2026), chunk: const TextDeltaChunk(0, '一半')));
    t.apply(snapshot([user(1, '问一')]));
    t.apply(user(3, '问二'));
    t.apply(assistant(4, '答二', turn: 2));
    expect(texts(t), ['问一', '一半', '问二', '答二']);
  });

  test('draft whose step the snapshot committed is retired, not duplicated', () {
    final t = ChatTranscript();
    t.apply(snapshot([user(1, '问')]));
    t.apply(const AssistantStreamStarted('att', 1, turn: 1, step: 1, startedAfterSeq: 1));
    t.apply(AssistantChunkEvent('att', 2, index: 0, time: DateTime.utc(2026), chunk: const TextDeltaChunk(0, '一半')));
    t.apply(snapshot([user(1, '问'), assistant(2, '完整回答')]));
    expect(texts(t), ['问', '完整回答']);
  });

  test('switching session replaces the log', () {
    final t = ChatTranscript();
    t.apply(snapshot([user(1, '旧会话')]));
    t.apply(snapshot([user(1, '新会话')], sessionId: 'other'));
    expect(texts(t), ['新会话']);
    expect(t.lastSnapshotReset, 'session changed');
  });

  test('same session id recreated (new createdAt) replaces the log', () {
    final t = ChatTranscript();
    t.apply(snapshot([user(1, '旧的'), assistant(2, '答')]));
    t.apply(snapshot([user(1, '重建的')], createdAt: DateTime.utc(2027)));
    expect(texts(t), ['重建的']);
    expect(t.lastSnapshotReset, 'session changed');
  });

  test('host change flagged by the caller replaces the log', () {
    final t = ChatTranscript();
    t.apply(snapshot([user(1, '这台主机的'), assistant(2, '答')]));
    t.expectReplacement('host changed');
    expect(t.replacementPending, isTrue);
    t.apply(snapshot([user(1, '另一台主机的'), assistant(2, '答二')]));
    expect(texts(t), ['另一台主机的', '答二']);
    expect(t.lastSnapshotReset, 'host changed');
    expect(t.replacementPending, isFalse);
  });

  test('cursor regressed clear of the loaded log replaces it', () {
    final t = ChatTranscript();
    t.apply(snapshot([user(10, '十'), assistant(11, '答十')], hasMore: true));
    // Host data reset: the log now ends before everything loaded.
    t.apply(snapshot(const [], cursor: -1));
    expect(t.items, isEmpty);
    expect(t.cursor, -1);
    expect(t.lastSnapshotReset, 'cursor regressed');
  });

  test('stale snapshot overlapping the log merges and keeps newer rows', () {
    final t = ChatTranscript();
    t.apply(snapshot([user(1, '一'), assistant(2, '答一'), user(3, '二')]));
    t.apply(snapshot([user(1, '一'), assistant(2, '答一')], cursor: 2));
    expect(texts(t), ['一', '答一', '二']);
    expect(t.cursor, 3);
    expect(t.lastSnapshotReset, isNull);
  });
}
