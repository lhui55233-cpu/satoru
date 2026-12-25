// What a character reply carries besides words: `[表情:开心]` and
// `[动作:点头]` marks, written by the model as its persona asks
// (runtime/bridge/dsh-go-bridge/cordis.patch.yml). The page shows the words and
// hands the marks to the stage. Pure full-text parsing, with a reader that
// keeps the safe prefixes of one growing Agent reply.

import 'package:dsh_client/companion.dart' show companionReplyMark, companionStripReplyMarks;
import 'package:flutter/foundation.dart';

/// Faces the stage knows (`emotions` in app/assets/companion/stage.js).
const _emotions = {
  '平静': 'calm',
  'calm': 'calm',
  '开心': 'happy',
  '高兴': 'happy',
  'happy': 'happy',
  '害羞': 'shy',
  '脸红': 'shy',
  'shy': 'shy',
  '难过': 'sad',
  '伤心': 'sad',
  'sad': 'sad',
  '生气': 'angry',
  '黑脸': 'angry',
  'angry': 'angry',
  '惊讶': 'surprised',
  'surprised': 'surprised',
  '疑惑': 'confused',
  '困惑': 'confused',
  'confused': 'confused',
  '得意': 'smug',
  'smug': 'smug',
  '困': 'sleepy',
  '犯困': 'sleepy',
  'sleepy': 'sleepy',
  '担心': 'worried',
  'worried': 'worried',
};

/// The stage face for one built-in English or Chinese emotion name.
String? replyEmotionName(String name) => _emotions[name] ?? _emotions[name.toLowerCase()];

const _actions = {
  '点头': 'nod',
  'nod': 'nod',
  '摇头': 'shake',
  'shake': 'shake',
  '歪头': 'tilt',
  'tilt': 'tilt',
  '抬头': 'lookUp',
  'lookUp': 'lookUp',
  '低头': 'duck',
  'duck': 'duck',
  '挥手': 'wave',
  'wave': 'wave',
  '跳一下': 'hop',
  '蹦': 'hop',
  'hop': 'hop',
  '摇尾巴': 'tail',
  'tail': 'tail',
};

enum ReplyMarkKind { emotion, action }

/// Whether [name] is already a built-in mark, which a model's own move of
/// the same name can't take over.
bool replyMarkKnown(ReplyMarkKind kind, String name) {
  final known = kind == ReplyMarkKind.emotion ? _emotions : _actions;
  return known.containsKey(name) || known.containsKey(name.toLowerCase());
}

@immutable
class ReplyMark {
  const ReplyMark(this.kind, this.name, {this.native = false});

  final ReplyMarkKind kind;

  /// The stage's name for it.
  final String name;

  /// One of the model's own expressions or motions, by its raw name.
  final bool native;

  @override
  bool operator ==(Object other) =>
      other is ReplyMark && other.kind == kind && other.name == name && other.native == native;

  @override
  int get hashCode => Object.hash(kind, name, native);

  @override
  String toString() => '${kind.name}:$name';
}

@immutable
class ParsedReply {
  const ParsedReply(this.words, this.marks, [this._rawOffsets = const [], this.endsHardLine = false]);

  /// What to show: the text without marks.
  final String words;

  /// A displayed line ended in a hard break trimmed off [words].
  final bool endsHardLine;

  /// Marks in the order they appear; unknown names are dropped.
  final List<ReplyMark> marks;

  // Each displayed UTF-16 unit still belongs to its original whole-turn text.
  // Removed marks, held partial marks and trimmed whitespace have no entry.
  final Iterable<int> _rawOffsets;

  /// The non-blank word ranges contributed by one saved raw source range.
  /// Parse the whole turn first: a mark can cross a model-round boundary.
  List<({int start, int end})> wordRangesFrom(int rawStart, int rawEnd) {
    final ranges = <({int start, int end})>[];
    final offsets = _rawOffsets.iterator;
    int? start;
    for (var i = 0; i <= words.length; i++) {
      final belongs =
          offsets.moveNext() && offsets.current >= rawStart && offsets.current < rawEnd && words[i].trim().isNotEmpty;
      if (belongs) {
        start ??= i;
      } else if (start != null) {
        ranges.add((start: start, end: i));
        start = null;
      }
    }
    return ranges;
  }
}

/// Whether [text] carries any reply marks (or, while [streaming], the
/// start of one at its end).
bool replyHasMarks(String text, {bool streaming = false}) =>
    companionReplyMark.hasMatch(text) || (streaming && _partialMark.hasMatch(text));

/// Remove complete stage directions while preserving the layout of saved words.
String replyWithoutCompleteMarks(String text) => companionStripReplyMarks(text);

/// [text] without its marks (and the spaces right after them). While
/// [streaming], a mark still arriving at the end is held back too.
String replyWithoutMarks(String text, {bool streaming = false}) {
  final done = replyWithoutCompleteMarks(text);
  return (streaming ? done.replaceFirst(_partialMark, '') : done).trim();
}

/// Whether a label can be written in a mark at all.
bool replyMarkLabelFits(String label) {
  final trimmed = label.trim();
  return trimmed.isNotEmpty && trimmed == label && label.length <= 40 && !label.contains(RegExp(r'[\]】\n]'));
}

/// [name] in a model's own labels: exactly, else ignoring case.
String? _own(Map<String, String> labels, String name) {
  final exact = labels[name];
  if (exact != null) return exact;
  final lower = name.toLowerCase();
  for (final MapEntry(:key, :value) in labels.entries) {
    if (key.toLowerCase() == lower) return value;
  }
  return null;
}

/// A mark still arriving at the end of the stream: held back so it never flashes.
final _partialMark = RegExp(
  r'[\[【](?:\s*(?:表|表情|动|动作|e|em|emo|emot|emoti|emotio|emotion|a|ac|act|acti|actio|action)?\s*(?:[:：][^\]】\n]{0,40})?)?$',
  caseSensitive: false,
);

/// Reads [text]. While [streaming], a trailing partial mark or character is held back.
/// [emotions] and [actions] map the labels of the model's own expressions and
/// motions to their raw names (character_moves.dart); built-ins come first,
/// since they carry a pose as well as a face.
ParsedReply parseReplyMarks(
  String text, {
  bool streaming = false,
  Map<String, String> emotions = const {},
  Map<String, String> actions = const {},
}) => _parseReplyPart(text, streaming: streaming, emotions: emotions, actions: actions).reply;

/// Reads growing prefixes of one Agent run with a fixed move directory.
/// A replacement run or directory starts a new reader.
class ParsedReplyStream {
  ParsedReplyStream({this.emotions = const {}, this.actions = const {}});

  final Map<String, String> emotions;
  final Map<String, String> actions;
  var _offsets = <int>[];
  var _read = '';
  var _end = 0;
  var _committed = const ParsedReply('', []);

  ParsedReply read(String text, {required bool streaming}) {
    // Stop discards the text, and the host's final text can rewrite what
    // streamed: read it from the start.
    if (!text.startsWith(_read)) {
      _offsets = [];
      _read = '';
      _end = 0;
      _committed = const ParsedReply('', []);
    }
    if (text.length == _end) return _committed;
    final unread = text.substring(_end);
    final part = _parseReplyPart(
      unread,
      streaming: streaming,
      emotions: emotions,
      actions: actions,
      base: _end,
      hasWords: _committed.words.isNotEmpty,
      findCut: true,
    );
    final tail = part.reply;
    // Reuse raw text only when both the prefix and this tail stayed unchanged.
    // Replacing an invalid character preserves length, but not its words.
    final words = tail.words.isEmpty
        ? _committed.words
        : identical(_committed.words, _read) && tail.words == unread
        ? text
        : _committed.words + tail.words;
    final marks = tail.marks.isEmpty
        ? _committed.marks
        : List<ReplyMark>.unmodifiable([..._committed.marks, ...tail.marks]);
    if (part.canCommit) {
      _read = text;
      _end = text.length;
      _offsets.addAll(tail._rawOffsets);
      // A frame may still hold an older reply. Its take count never changes.
      return _committed = ParsedReply(words, marks, _offsets.take(_offsets.length), tail.endsHardLine);
    }
    return ParsedReply(words, marks, _offsets.take(_offsets.length).followedBy(tail._rawOffsets), tail.endsHardLine);
  }
}

({ParsedReply reply, bool canCommit}) _parseReplyPart(
  String text, {
  required bool streaming,
  required Map<String, String> emotions,
  required Map<String, String> actions,
  int base = 0,
  bool hasWords = false,
  bool findCut = false,
}) {
  final marks = <ReplyMark>[];
  final kept = StringBuffer();
  final rawOffsets = <int>[];
  var cursor = 0;
  for (final m in companionReplyMark.allMatches(text)) {
    kept.write(text.substring(cursor, m.start));
    rawOffsets.addAll([for (var i = cursor; i < m.start; i++) base + i]);
    cursor = m.end;
    final kind = m[1]!.toLowerCase();
    final name = m[2]!;
    if (kind == '表情' || kind == 'emotion') {
      final builtin = replyEmotionName(name);
      final own = builtin == null ? _own(emotions, name) : null;
      if (builtin != null) marks.add(ReplyMark(ReplyMarkKind.emotion, builtin));
      if (own != null) marks.add(ReplyMark(ReplyMarkKind.emotion, own, native: true));
    } else {
      final builtin = _actions[name] ?? _actions[name.toLowerCase()];
      final own = builtin == null ? _own(actions, name) : null;
      if (builtin != null) marks.add(ReplyMark(ReplyMarkKind.action, builtin));
      if (own != null) marks.add(ReplyMark(ReplyMarkKind.action, own, native: true));
    }
  }
  kept.write(text.substring(cursor));
  rawOffsets.addAll([for (var i = cursor; i < text.length; i++) base + i]);
  var words = kept.toString();
  // Any open raw mark still able to cross the cut starts after the last
  // complete mark, in the literal tail of kept. Kept can also have a partial
  // mark assembled across removed marks. Check it before hiding or trimming.
  final canCommit = findCut && _safeReplyEnd(words);
  if (streaming) {
    final partial = _partialMark.firstMatch(words);
    if (partial != null) {
      words = words.substring(0, partial.start);
      rawOffsets.removeRange(partial.start, rawOffsets.length);
    }
    if (_trailingHighSurrogate.hasMatch(words)) {
      words = words.substring(0, words.length - 1);
      rawOffsets.removeLast();
    }
  }
  final normalized = StringBuffer();
  final offsets = <int>[];
  cursor = 0;
  for (final spaces in RegExp(r'[ \t]{2,}').allMatches(words)) {
    normalized
      ..write(words.substring(cursor, spaces.start))
      ..write(' ');
    offsets
      ..addAll(rawOffsets.getRange(cursor, spaces.start))
      ..add(rawOffsets[spaces.start]);
    cursor = spaces.end;
  }
  normalized.write(words.substring(cursor));
  offsets.addAll(rawOffsets.getRange(cursor, rawOffsets.length));
  final untrimmed = normalized.toString();
  final start = hasWords ? 0 : untrimmed.length - untrimmed.trimLeft().length;
  final visible = hasWords ? untrimmed.trimRight() : untrimmed.trim();
  final end = start + visible.length;
  return (
    reply: ParsedReply(
      visible.replaceAll(_unpairedSurrogate, '\uFFFD'),
      marks,
      List<int>.unmodifiable(offsets.sublist(start, end)),
      (hasWords || visible.isNotEmpty) && _hardLineBreak.hasMatch(untrimmed.substring(end)),
    ),
    canCommit: canCommit,
  );
}

// Hard breaks in the Flutter paragraph layout; CRLF includes LF.
final _hardLineBreak = RegExp(r'[\n\v\f\u2028\u2029]');
final _trailingHighSurrogate = RegExp(r'[\uD800-\uDBFF]$');
final _unpairedSurrogate = RegExp(r'\p{Cs}', unicode: true);

bool _safeReplyEnd(String kept) {
  if (kept.isEmpty) return true;
  if (_trailingHighSurrogate.hasMatch(kept) || kept[kept.length - 1].trim().isEmpty) return false;
  // Both kinds of closer terminate either kind of opener.
  for (var i = kept.length - 1; i >= 0; i--) {
    switch (kept.codeUnitAt(i)) {
      case 0x5b || 0x3010: // [ 【
        return false;
      case 0x5d || 0x3011: // ] 】
        return true;
    }
  }
  return true;
}
