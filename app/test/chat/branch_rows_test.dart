import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_app/state/artifacts.dart';
import 'package:dsh_app/state/chat_state.dart' show CommandNotice;
import 'package:dsh_app/ui/chat/chat_rows.dart';
import 'package:flutter_test/flutter_test.dart';

UserChatItem _user(int seq, String text) =>
    UserChatItem(seq: seq, time: DateTime.utc(2026), text: text, images: const [], files: const []);

AssistantChatItem _assistant(int seq, String text) =>
    AssistantChatItem(id: 'a$seq', seq: seq, text: text, reasoning: '');

TurnTrace _turn(int turn, int start, int end) =>
    TurnTrace(turn: turn, startSeq: start, start: DateTime.utc(2026), spans: const [], endSeq: end);

void main() {
  // Copied prefix: seq 1-4, fork boundary at 5, branch's own talk from 6.
  final items = [_user(1, '上文问题'), _assistant(2, '上文回答'), _user(6, '分支问题'), _assistant(7, '分支回答')];
  final turns = [_turn(0, 0, 4), _turn(1, 6, 8)];
  final commands = [
    const CommandNotice(id: 'old', name: 'compact', seq: 3, done: true),
    const CommandNotice(id: 'new', name: 'compact', seq: 9, done: true),
  ];
  final artifacts = [
    const TurnArtifacts(turn: 0, endSeq: 4, files: []),
    const TurnArtifacts(turn: 1, endSeq: 8, files: []),
  ];

  test('branch rows show only post-branch talk under one origin hint', () {
    final rows = deriveRows(
      items: items,
      turns: turns,
      commands: commands,
      artifacts: artifacts,
      isBranch: true,
      branchParentId: 'parent',
      visibleAfterSeq: 5,
    );

    expect(rows.first, isA<BranchOriginRow>());
    expect((rows.first as BranchOriginRow).parentId, 'parent');
    final texts = [
      for (final row in rows)
        switch (row) {
          UserRow(:final item) => item.text,
          AssistantRow(:final item) => item.text,
          _ => null,
        },
    ].whereType<String>();
    expect(texts, ['分支问题', '分支回答']);
    // Inherited commands/artifacts/footnotes do not render either.
    expect(rows.whereType<CommandNoticeRow>().map((r) => r.notice.id), ['new']);
    expect(rows.whereType<ArtifactCardRow>().map((r) => r.group.endSeq), [8]);
    expect(rows.whereType<TurnFootnoteRow>().map((r) => r.trace.turn), isNot(contains(0)));
  });

  test('clean Chat keeps the origin hint and still hides process', () {
    final rows = deriveRows(
      items: items,
      turns: turns,
      cleanChat: true,
      isBranch: true,
      branchParentId: 'parent',
      visibleAfterSeq: 5,
    );
    expect(rows.map((r) => r.runtimeType), [BranchOriginRow, UserRow, AssistantRow]);
  });

  test('boundary not loaded yet: hint shows, loaded talk is not hidden', () {
    final rows = deriveRows(items: items, turns: turns, isBranch: true, branchParentId: 'parent');
    expect(rows.first, isA<BranchOriginRow>());
    expect(rows.whereType<UserRow>(), hasLength(2));
  });

  test('no branch: rows unchanged, no origin hint', () {
    final rows = deriveRows(items: items, turns: turns);
    expect(rows.whereType<BranchOriginRow>(), isEmpty);
    expect(rows.whereType<UserRow>(), hasLength(2));
  });

  // A plain branch confirmed by the shell's local fork record carries
  // no engine parentSession, so branchParentId is null; isBranch (the
  // confirmed verdict) still hides the copied prefix.
  test('plain branch without a named parent still hides the prefix', () {
    final rows = deriveRows(items: items, turns: turns, isBranch: true, visibleAfterSeq: 5);
    expect(rows.first, isA<BranchOriginRow>());
    expect((rows.first as BranchOriginRow).parentId, isNull);
    expect(rows.whereType<UserRow>().map((r) => r.item.text), ['分支问题']);
    expect(rows.whereType<AssistantRow>().map((r) => r.item.text), ['分支回答']);
  });

  test('plain branch, boundary not loaded yet: hint still shows', () {
    final rows = deriveRows(items: items, turns: turns, isBranch: true);
    expect(rows.first, isA<BranchOriginRow>());
  });

  // Regression: a seeded ordinary session (isSeeded, no parent evidence)
  // is not a branch. Even if a boundary leaks in, history shows in full
  // and no origin hint appears — keying off isSeeded alone once hid a
  // whole conversation behind the hint.
  test('seeded ordinary session: full history, no origin hint', () {
    final rows = deriveRows(items: items, turns: turns, visibleAfterSeq: 5);
    expect(rows.whereType<BranchOriginRow>(), isEmpty);
    expect(rows.whereType<UserRow>().map((r) => r.item.text), ['上文问题', '分支问题']);
    expect(rows.whereType<AssistantRow>().map((r) => r.item.text), ['上文回答', '分支回答']);
  });
}
