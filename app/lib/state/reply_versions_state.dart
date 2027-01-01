import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'hosts_state.dart';

/// A version's real session and the durable human prompt for that reply.
typedef ReplyVersion = ({String sessionId, int promptSeq});
typedef ReplyVersionSelection = ({List<ReplyVersion> versions, int index, bool hasEdits});

class _ReplyFork {
  const _ReplyFork(this.parent, this.childSessionId, this.childPromptSeq, this.edited, {this.orphaned = false});

  final ReplyVersion parent;
  final String childSessionId;
  final int? childPromptSeq;
  final bool edited;

  /// The fork was created but the action that made it went stale before it
  /// could be opened or resent into, so nobody is on their way to its first
  /// prompt. It stays a known version (never deleted here) but the drawer
  /// shows it as its own row again instead of hiding it inside the group,
  /// so it can be opened or removed by hand. Binding its first prompt
  /// clears the mark: it became a real version after all.
  final bool orphaned;

  Map<String, Object?> toJson() => {
    'parentSessionId': parent.sessionId,
    'parentPromptSeq': parent.promptSeq,
    'childSessionId': childSessionId,
    'childPromptSeq': ?childPromptSeq,
    if (edited) 'edited': true,
    if (orphaned) 'orphaned': true,
  };
}

class ReplyVersionsState {
  ReplyVersionsState._(this.host, this._forks, this._recent);

  final HostRef host;
  final Map<String, _ReplyFork> _forks;
  final List<String> _recent; // Least to most recently selected.

  late final _roots = _buildRoots();
  late final _turns = _buildTurns();

  Map<String, String> _buildRoots() {
    final roots = <String, String>{};
    // Forks are kept in creation order; a child cannot be a parent first.
    for (final fork in _forks.values) {
      final parent = fork.parent.sessionId;
      roots[fork.childSessionId] = roots[parent] ??= parent;
    }
    return roots;
  }

  ({Map<ReplyVersion, List<ReplyVersion>> versions, Set<ReplyVersion> edited}) _buildTurns() {
    final versions = <ReplyVersion, List<ReplyVersion>>{};
    final edited = <ReplyVersion>{};
    for (final fork in _forks.values) {
      final root = _turnRoot(_authorOf(fork.parent));
      if (fork.edited) edited.add(root);
      final seq = fork.childPromptSeq;
      if (seq != null) (versions[root] ??= [root]).add((sessionId: fork.childSessionId, promptSeq: seq));
    }
    return (versions: versions, edited: edited);
  }

  // The Host copies the log prefix with the original seqs. A prompt before
  // the replaced one is inherited, except the child's own resend (whose seq
  // can differ due to fork markers, queue edits and turn/step events).
  ReplyVersion _authorOf(ReplyVersion prompt) {
    var author = prompt;
    while (true) {
      final fork = _forks[author.sessionId];
      if (fork == null) return author;
      final seq = author.promptSeq;
      final childSeq = fork.childPromptSeq;
      if (seq >= fork.parent.promptSeq || childSeq != null && seq >= childSeq) return author;
      author = (sessionId: fork.parent.sessionId, promptSeq: seq);
    }
  }

  ReplyVersion _turnRoot(ReplyVersion author) {
    var root = author;
    while (true) {
      final fork = _forks[root.sessionId];
      if (fork == null || fork.childPromptSeq != root.promptSeq) return root;
      root = _authorOf(fork.parent);
    }
  }

  /// Versions of exactly this turn, first answer first. For an inherited
  /// reply the active index is its authoring version, not the current session.
  ReplyVersionSelection? selectionFor(String sessionId, int promptSeq, {Set<String>? availableSessionIds}) {
    final author = _authorOf((sessionId: sessionId, promptSeq: promptSeq));
    final root = _turnRoot(author);
    final turn = _turns.versions[root];
    if (turn == null) return null;
    bool available(String id) => id == sessionId || availableSessionIds == null || availableSessionIds.contains(id);

    final choices = <ReplyVersion>[];
    var index = -1;
    for (final version in turn) {
      var target = _targetFor(version, available);
      if (version == author) {
        index = choices.length;
        target ??= (sessionId: sessionId, promptSeq: promptSeq);
      }
      if (target != null) choices.add(target);
    }
    if (index < 0 || choices.length < 2) return null;
    return (versions: List.unmodifiable(choices), index: index, hasEdits: _turns.edited.contains(root));
  }

  ReplyVersion? _targetFor(ReplyVersion author, bool Function(String) available) {
    final root = _roots[author.sessionId];
    ReplyVersion? inheriting(Iterable<String> ids) {
      for (final id in ids) {
        if (_roots[id] != root || !available(id) || needsPrompt(id)) continue;
        final candidate = (sessionId: id, promptSeq: author.promptSeq);
        if (_authorOf(candidate) == author) return candidate;
      }
      return null;
    }

    // Return to the extension of this exact reply the user last opened. If
    // its author has gone, a surviving prefix can still carry the version.
    return inheriting(_recent.reversed) ?? (available(author.sessionId) ? author : inheriting(_roots.keys));
  }

  /// The session is a newly opened version waiting for its first human input.
  bool needsPrompt(String sessionId) {
    final fork = _forks[sessionId];
    return fork != null && fork.childPromptSeq == null;
  }

  /// A version fork nobody opened (its action went stale): known to the
  /// index, but shown as its own drawer row for manual recovery.
  bool isOrphaned(String sessionId) => _forks[sessionId]?.orphaned ?? false;

  /// Stable identity of a reply-version group, not an action target.
  String drawerGroupId(String sessionId) => _roots[sessionId] ?? sessionId;

  /// Known real session ids in this drawer group (or just [sessionId] for an
  /// ordinary conversation). The host inventory determines availability.
  Set<String> sessionIdsFor(String sessionId) {
    final root = _roots[sessionId];
    if (root == null) return {sessionId};
    return {
      for (final entry in _roots.entries)
        if (entry.value == root) entry.key,
    };
  }

  /// [rows] are already newest first and eligible for this list. If the last
  /// selection isn't among them, keep an eligible version instead of hiding
  /// the whole group (e.g. a fork has not yet sent its prompt).
  List<SessionSummary> collapse(List<SessionSummary> rows) {
    if (_forks.isEmpty) return rows;
    final available = {for (final row in rows) row.sessionId};
    final representatives = <String, String>{};
    for (final id in _recent.reversed) {
      if (available.contains(id) && !needsPrompt(id)) {
        representatives.putIfAbsent(drawerGroupId(id), () => id);
      }
    }
    for (final row in rows) {
      final id = row.sessionId;
      if (!needsPrompt(id)) representatives.putIfAbsent(drawerGroupId(id), () => id);
    }
    return rows.where((row) {
      final id = row.sessionId;
      // An orphaned fork is nobody's current version: keep its own row next
      // to the group's representative instead of hiding it for good.
      if (isOrphaned(id)) return true;
      return representatives.putIfAbsent(drawerGroupId(id), () => id) == id;
    }).toList();
  }

  ReplyVersionsState _record(_ReplyFork fork) {
    if (_roots.containsKey(fork.childSessionId) || fork.parent.sessionId == fork.childSessionId) return this;
    return ReplyVersionsState._(host, {..._forks, fork.childSessionId: fork}, _recent);
  }

  ReplyVersionsState _bind(String childSessionId, int seq) {
    final fork = _forks[childSessionId];
    if (fork == null || fork.childPromptSeq != null) return this;
    return ReplyVersionsState._(host, {
      ..._forks,
      childSessionId: _ReplyFork(fork.parent, childSessionId, seq, fork.edited),
    }, _recent);
  }

  ReplyVersionsState _markOrphaned(String childSessionId) {
    final fork = _forks[childSessionId];
    if (fork == null || fork.childPromptSeq != null || fork.orphaned) return this;
    return ReplyVersionsState._(host, {
      ..._forks,
      childSessionId: _ReplyFork(fork.parent, childSessionId, null, fork.edited, orphaned: true),
    }, _recent);
  }

  /// This index over an older on-disk one (read again after a failed load):
  /// disk forks this session never saw survive under the newer records.
  ReplyVersionsState _overDisk(ReplyVersionsState disk) {
    if (disk._forks.isEmpty) return this;
    final forks = {...disk._forks, ..._forks};
    final recent = [...disk._recent.where((id) => !_recent.contains(id)), ..._recent];
    return ReplyVersionsState._(host, forks, recent);
  }

  ReplyVersionsState _select(String sessionId) {
    if (!_roots.containsKey(sessionId) || _recent.lastOrNull == sessionId) return this;
    return ReplyVersionsState._(host, _forks, [..._recent.where((id) => id != sessionId), sessionId]);
  }

  Map<String, Object?> _toJson() => {
    'forks': [for (final fork in _forks.values) fork.toJson()],
    'recent': _recent,
  };

  static ReplyVersionsState _fromJson(HostRef host, Object? raw) {
    final forks = <String, _ReplyFork>{};
    final ids = <String>{};
    final entries = raw is Map ? raw['forks'] : null;
    if (entries is List) {
      for (final entry in entries) {
        if (entry is! Map) continue;
        if (entry
            case {
              'parentSessionId': final String parent,
              'parentPromptSeq': final int seq,
              'childSessionId': final String child,
            }
            when parent.isNotEmpty && child.isNotEmpty && parent != child && !ids.contains(child)) {
          final childSeq = entry['childPromptSeq'];
          forks[child] = _ReplyFork(
            (sessionId: parent, promptSeq: seq),
            child,
            childSeq is int ? childSeq : null,
            entry['edited'] == true,
            orphaned: entry['orphaned'] == true && childSeq is! int,
          );
          ids.addAll([parent, child]);
        }
      }
    }
    final recent = raw is Map ? raw['recent'] : null;
    return ReplyVersionsState._(
      host,
      forks,
      recent is List ? recent.whereType<String>().where(ids.contains).toList() : const [],
    );
  }
}

class ReplyVersionsController extends AsyncNotifier<ReplyVersionsState> {
  // Each host's load and mutations share a chain: a late read/write can't
  // undo a newer choice, even when the user switches away and back.
  final _byHost = <HostRef, Future<ReplyVersionsState>>{};

  /// Hosts whose in-memory index is ahead of disk (a save failed). The next
  /// update for the host rewrites the whole index even if it changes
  /// nothing, so a transient failure heals instead of stranding every
  /// version recorded since as a same-name naked branch after a restart.
  final _dirty = <HostRef>{};

  /// Raw index text that could not be decoded. It is copied aside before
  /// the first overwrite, never silently replaced: the records in it are
  /// the only link between version forks and their originals.
  final _unreadRaw = <HostRef, String>{};

  /// Hosts whose index could not even be read: saving would overwrite
  /// records this session never saw, so the next save reads again and
  /// merges first (or keeps waiting while reads keep failing).
  final _unreadHost = <HostRef>{};
  late HostRef _host;

  static String keyFor(HostRef host) => 'reply.versions.${host.kind.name}.${host.id}';

  @override
  Future<ReplyVersionsState> build() => _forHost(_host = ref.watch(activeHostProvider));

  Future<ReplyVersionsState> _forHost(HostRef host) => _byHost.putIfAbsent(host, () => _load(host));

  Future<ReplyVersionsState> _load(HostRef host) async {
    String? raw;
    try {
      raw = (await SharedPreferences.getInstance()).getString(keyFor(host));
    } catch (error) {
      debugPrint('Reply version index could not be read: ${error.runtimeType}');
      _unreadHost.add(host);
      return ReplyVersionsState._(host, const {}, const []);
    }
    if (raw == null) return ReplyVersionsState._(host, const {}, const []);
    try {
      return ReplyVersionsState._fromJson(host, jsonDecode(raw));
    } catch (error) {
      debugPrint('Reply version index could not be decoded: ${error.runtimeType}');
      _unreadRaw[host] = raw;
      return ReplyVersionsState._(host, const {}, const []);
    }
  }

  /// Writes [index] for [host]; the returned index is what should live in
  /// memory (it may have merged disk records back in) and whether disk now
  /// holds it. A failed write is retried once at once, then left dirty for
  /// the next update.
  Future<(ReplyVersionsState, bool)> _save(HostRef host, ReplyVersionsState index) async {
    var toWrite = index;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (_unreadHost.contains(host)) {
          final raw = prefs.getString(keyFor(host));
          if (raw != null) {
            try {
              toWrite = toWrite._overDisk(ReplyVersionsState._fromJson(host, jsonDecode(raw)));
            } on FormatException {
              _unreadRaw[host] = raw;
            }
          }
          _unreadHost.remove(host);
        }
        final unread = _unreadRaw[host];
        if (unread != null) {
          // Preserve the unreadable original before replacing it; if even
          // that write fails, keep the main key untouched and stay dirty.
          if (!await prefs.setString('${keyFor(host)}.unread-backup', unread)) continue;
          _unreadRaw.remove(host);
        }
        if (await prefs.setString(keyFor(host), jsonEncode(toWrite._toJson()))) {
          _dirty.remove(host);
          return (toWrite, true);
        }
      } catch (error) {
        debugPrint('Reply version index could not be saved: ${error.runtimeType}');
      }
    }
    _dirty.add(host);
    return (toWrite, false);
  }

  /// Applies [change] in memory and persists it; returns whether the index
  /// reached disk. The in-memory index is published either way, so the
  /// current session keeps grouping versions while disk catches up.
  Future<bool> _update(HostRef host, ReplyVersionsState Function(ReplyVersionsState) change) async {
    final owner = ref;
    var persisted = true;
    final next = _forHost(host).then((current) async {
      final updated = change(current);
      if (identical(current, updated) && !_dirty.contains(host)) return current;
      final (settled, saved) = await _save(host, updated);
      persisted = saved;
      if (owner.mounted && _host == host) state = AsyncData(settled);
      return settled;
    });
    _byHost[host] = next;
    await next;
    return persisted;
  }

  /// Records an edit or regenerate, not a manual fork of a finished turn.
  /// [orphaned] marks a fork its stale action never opened. Returns whether
  /// the record reached disk.
  Future<bool> recordFork(
    HostRef host, {
    required String parentSessionId,
    required int parentPromptSeq,
    required String childSessionId,
    int? childPromptSeq,
    bool edited = false,
    bool orphaned = false,
  }) => _update(
    host,
    (index) => index._record(
      _ReplyFork(
        (sessionId: parentSessionId, promptSeq: parentPromptSeq),
        childSessionId,
        childPromptSeq,
        edited,
        orphaned: orphaned && childPromptSeq == null,
      ),
    ),
  );

  /// The fork exists but its action went stale before opening it: keep the
  /// record, show its row again for manual recovery. No data is deleted.
  Future<bool> markOrphaned(HostRef host, String childSessionId) =>
      _update(host, (index) => index._markOrphaned(childSessionId));

  /// The child's first durable resent human prompt is authoritative.
  Future<void> bindChildPrompt(HostRef host, String childSessionId, int childPromptSeq) =>
      _update(host, (index) => index._bind(childSessionId, childPromptSeq));

  Future<void> select(HostRef host, String sessionId) => _update(host, (index) => index._select(sessionId));
}

final replyVersionsProvider = AsyncNotifierProvider<ReplyVersionsController, ReplyVersionsState>(
  ReplyVersionsController.new,
);
