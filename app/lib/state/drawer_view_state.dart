// How the drawer organises a host's conversations: user folders (with a
// colour or emoji mark, collapsible, reorderable), a sort order, quiet status
// filters and multi-select.
//
// The official DSH has nothing to hang folders on: `session/*` carries
// titles, `workspace/*` directory workspaces, pins and the archived set, and
// the settings document is a validated schema. So folders live on this phone,
// per host, in shared preferences — like the workspace pins and groups in
// workspaces_state.dart. A conversation is in at most one folder.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';
import 'chat_mode.dart';
import 'hosts_state.dart';
import 'main_session_state.dart';
import 'new_chat_modes.dart' show pendingNewChatModesProvider;
import 'read_list_cache.dart';
import 'read_list_identity.dart';
import 'reply_versions_state.dart';
import 'session_attention_state.dart';
import 'session_created_state.dart';
import 'sessions_state.dart';
import 'workspaces_state.dart';

// ── Folders ──────────────────────────────────────────────────────────────────

/// One user folder. [tint] indexes `DshColors.identity` (0–7); [emoji]
/// replaces the folder glyph. Neither: the plain folder glyph.
class DrawerFolder {
  const DrawerFolder({
    required this.id,
    required this.name,
    this.tint,
    this.emoji,
    this.collapsed = false,
    this.sessionIds = const [],
  });

  static DrawerFolder? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    if (id is! String || id.isEmpty || name is! String || name.trim().isEmpty) return null;
    final tint = json['tint'];
    final emoji = json['emoji'];
    final ids = json['sessions'];
    return DrawerFolder(
      id: id,
      name: name.trim(),
      tint: tint is int && tint >= 0 && tint < markTints ? tint : null,
      emoji: emoji is String && emoji.isNotEmpty ? emoji : null,
      collapsed: json['collapsed'] == true,
      sessionIds: ids is List ? ids.whereType<String>().toList() : const [],
    );
  }

  /// Hues a folder can take (the identity palette).
  static const markTints = 8;

  final String id;
  final String name;
  final int? tint;
  final String? emoji;
  final bool collapsed;

  /// Members, most recently added first.
  final List<String> sessionIds;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'tint': ?tint,
    'emoji': ?emoji,
    if (collapsed) 'collapsed': true,
    'sessions': sessionIds,
  };

  DrawerFolder copyWith({
    String? name,
    int? Function()? tint,
    String? Function()? emoji,
    bool? collapsed,
    List<String>? sessionIds,
  }) => DrawerFolder(
    id: id,
    name: name ?? this.name,
    tint: tint == null ? this.tint : tint(),
    emoji: emoji == null ? this.emoji : emoji(),
    collapsed: collapsed ?? this.collapsed,
    sessionIds: sessionIds ?? this.sessionIds,
  );
}

/// The drawer's list order.
enum DrawerSort {
  /// Latest activity first (the host's `updatedAt`).
  activity,

  /// Newest conversation first (time of its first event).
  created,
}

/// The drawer's view of one host: folders in display order and the sort.
class DrawerView {
  const DrawerView({this.loaded = false, this.folders = const [], this.sort = DrawerSort.activity});

  factory DrawerView.fromJson(Object? json) {
    final map = json is Map ? json : const {};
    final folders = map['folders'];
    final seen = <String>{};
    return DrawerView(
      loaded: true,
      folders: [
        if (folders is List)
          for (final raw in folders)
            if (DrawerFolder.fromJson(raw) case final f? when seen.add(f.id)) f,
      ],
      sort: map['sort'] == 'created' ? DrawerSort.created : DrawerSort.activity,
    );
  }

  final bool loaded;
  final List<DrawerFolder> folders;
  final DrawerSort sort;

  Map<String, Object?> toJson() => {
    'folders': [for (final f in folders) f.toJson()],
    'sort': sort.name,
  };

  DrawerFolder? byId(String? id) {
    if (id == null) return null;
    for (final f in folders) {
      if (f.id == id) return f;
    }
    return null;
  }

  /// Conversation id → the folder it is in.
  Map<String, String> get folderOf => {
    for (final f in folders)
      for (final id in f.sessionIds) id: f.id,
  };

  DrawerView copyWith({List<DrawerFolder>? folders, DrawerSort? sort}) =>
      DrawerView(loaded: loaded, folders: folders ?? this.folders, sort: sort ?? this.sort);
}

/// [DrawerView] of the active host, in shared preferences.
class DrawerViewController extends Notifier<DrawerView> {
  String _key = '';
  Future<void> _loading = Future.value();

  /// Updates run one at a time, in call order: each change reads the state
  /// the previous one left, and the prefs writes land in the same order.
  /// Unserialised, a slow write could land after a newer one and resurrect
  /// the older view on the next launch — sessions filed in a folder came
  /// back outside it.
  Future<void> _queue = Future.value();
  int _seq = 0;

  /// Preferences key of [host]'s view.
  static String keyFor(HostRef host) => 'drawer.view.${host.kind.name}.${host.id}';

  /// Longest folder name.
  static const maxName = 20;

  @override
  DrawerView build() {
    final key = keyFor(ref.watch(activeHostProvider));
    _key = key;
    _loading = _load(key);
    return const DrawerView();
  }

  /// Completes once the stored view has loaded.
  Future<void> ready() => _loading;

  Future<void> _load(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (_key != key || state.loaded) return;
      state = raw == null ? const DrawerView(loaded: true) : DrawerView.fromJson(jsonDecode(raw));
    } catch (_) {
      // No preferences backend (tests) or a damaged entry: start empty.
      if (_key == key && !state.loaded) state = const DrawerView(loaded: true);
    }
  }

  /// Applies [change] once the stored view is in, so an early tap can't be
  /// undone by a late load. Queued behind earlier updates (see [_queue]);
  /// a rebuild for the same host (state reset while the stored view
  /// re-loads) is waited out instead of changing the empty view and
  /// persisting it over the folders.
  Future<void> _update(DrawerView Function(DrawerView view) change, {bool Function()? isCurrent}) {
    final key = _key;
    final run = _queue.then((_) async {
      while (key == _key && !state.loaded) {
        await _loading;
      }
      if (key != _key || (isCurrent != null && !isCurrent())) return;
      final next = change(state);
      state = next;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(key, jsonEncode(next.toJson()));
      } catch (_) {
        // Kept in memory for this run.
      }
    });
    _queue = run.catchError((_) {});
    return run;
  }

  /// The stored view is in and every queued update has landed, so reading
  /// [state] (a folder to delete, where sessions were filed) is current.
  Future<void> _settled() async {
    await _queue;
    while (!state.loaded) {
      await _loading;
    }
  }

  String _newId() {
    final taken = {for (final f in state.folders) f.id};
    String id;
    do {
      id = 'f${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${(_seq++).toRadixString(36)}';
    } while (taken.contains(id));
    return id;
  }

  /// Adds a folder at the top and moves [sessionIds] into it; returns its id,
  /// or null when the originating action no longer belongs to this Host.
  Future<String?> createFolder(
    String name, {
    int? tint,
    String? emoji,
    Iterable<String> sessionIds = const [],
    bool Function()? isCurrent,
  }) async {
    String? id;
    await _update((view) {
      final created = _newId();
      id = created;
      final members = sessionIds.toSet();
      return view.copyWith(
        folders: [
          DrawerFolder(id: created, name: _clean(name), tint: tint, emoji: emoji, sessionIds: members.toList()),
          for (final f in view.folders) _without(f, members),
        ],
      );
    }, isCurrent: isCurrent);
    return id;
  }

  /// Renames or re-marks a folder. Pass `() => null` to clear a mark.
  Future<void> updateFolder(String id, {String? name, int? Function()? tint, String? Function()? emoji}) => _update(
    (view) => view.copyWith(
      folders: [
        for (final f in view.folders)
          if (f.id == id) f.copyWith(name: name == null ? null : _clean(name), tint: tint, emoji: emoji) else f,
      ],
    ),
  );

  /// Removes a folder (its conversations stay); returns it and where it was,
  /// for [restoreFolder].
  Future<(DrawerFolder, int)?> deleteFolder(String id, {bool Function()? isCurrent}) async {
    final key = _key;
    await _settled();
    if (key != _key || (isCurrent != null && !isCurrent())) return null;
    final index = state.folders.indexWhere((f) => f.id == id);
    if (index < 0) return null;
    final folder = state.folders[index];
    await _update(
      (view) => view.copyWith(folders: [...view.folders]..removeWhere((f) => f.id == id)),
      isCurrent: isCurrent,
    );
    return (folder, index);
  }

  /// Puts a deleted folder back. Conversations filed elsewhere since stay
  /// where they are now.
  Future<void> restoreFolder(DrawerFolder folder, int index, {bool Function()? isCurrent}) => _update((view) {
    if (view.byId(folder.id) != null) return view;
    final taken = view.folderOf;
    final restored = folder.copyWith(
      sessionIds: [
        for (final id in folder.sessionIds)
          if (!taken.containsKey(id)) id,
      ],
    );
    final folders = [...view.folders]..insert(index.clamp(0, view.folders.length), restored);
    return view.copyWith(folders: folders);
  }, isCurrent: isCurrent);

  Future<void> setCollapsed(String id, bool collapsed) => _update(
    (view) => view.copyWith(
      folders: [
        for (final f in view.folders)
          if (f.id == id) f.copyWith(collapsed: collapsed) else f,
      ],
    ),
  );

  Future<void> toggleCollapsed(String id) async {
    await _settled();
    final folder = state.byId(id);
    if (folder != null) await setCollapsed(id, !folder.collapsed);
  }

  /// Moves [ids] into [folderId] (null: out of any folder). Returns where
  /// each one was before, for [restoreAssignments].
  Future<Map<String, String?>> moveSessions(
    Iterable<String> ids,
    String? folderId, {
    bool Function()? isCurrent,
  }) async {
    final key = _key;
    await _settled();
    if (key != _key || (isCurrent != null && !isCurrent())) return const {};
    final moving = ids.toList();
    final before = state.folderOf;
    final previous = {for (final id in moving) id: before[id]};
    if (folderId != null && state.byId(folderId) == null) return const {};
    final set = moving.toSet();
    await _update(
      (view) => view.copyWith(
        folders: [
          for (final f in view.folders)
            if (f.id == folderId)
              f.copyWith(
                sessionIds: [
                  ...moving,
                  for (final id in f.sessionIds)
                    if (!set.contains(id)) id,
                ],
              )
            else
              _without(f, set),
        ],
      ),
      isCurrent: isCurrent,
    );
    return previous;
  }

  /// Puts conversations back where [moveSessions] found them.
  Future<void> restoreAssignments(Map<String, String?> previous) => _update((view) {
    final set = previous.keys.toSet();
    return view.copyWith(
      folders: [
        for (final f in view.folders)
          f.copyWith(
            sessionIds: [
              for (final MapEntry(:key, :value) in previous.entries)
                if (value == f.id && !f.sessionIds.contains(key)) key,
              for (final id in f.sessionIds)
                if (!set.contains(id) || previous[id] == f.id) id,
            ],
          ),
      ],
    );
  });

  /// Moves the folder at [oldIndex] to [newIndex] (its index once moved).
  Future<void> reorderFolders(int oldIndex, int newIndex) => _update((view) {
    if (oldIndex < 0 || oldIndex >= view.folders.length) return view;
    final folders = [...view.folders];
    final moved = folders.removeAt(oldIndex);
    folders.insert(newIndex.clamp(0, folders.length), moved);
    return view.copyWith(folders: folders);
  });

  Future<void> setSort(DrawerSort sort) => _update((view) => view.copyWith(sort: sort));

  /// Drops only confirmed deleted members, including the last session in a
  /// folder. Absence from a session list is never treated as deletion: a
  /// list can be a partition (active-only while an archive is still
  /// landing), a capped archived read, or a reconnect snapshot, and
  /// pruning on it permanently unfiled conversations that were merely
  /// missing from that read. A stale id is harmless — blocks ignore ids
  /// with no row, and the conversation finds its folder again when a
  /// later list carries it.
  Future<void> forgetSessions(Set<String> ids, {required bool Function() isCurrent}) => _update(
    (view) => view.copyWith(folders: [for (final folder in view.folders) _without(folder, ids)]),
    isCurrent: isCurrent,
  );

  static String _clean(String name) {
    final trimmed = name.trim();
    return trimmed.characters.take(maxName).toString();
  }

  static DrawerFolder _without(DrawerFolder f, Set<String> ids) => f.sessionIds.any(ids.contains)
      ? f.copyWith(
          sessionIds: [
            for (final id in f.sessionIds)
              if (!ids.contains(id)) id,
          ],
        )
      : f;
}

final drawerViewProvider = NotifierProvider<DrawerViewController, DrawerView>(DrawerViewController.new);

// ── Filter and selection (this run only) ─────────────────────────────────────

/// The status capsules above the list.
enum DrawerFilter {
  all,
  running,
  pending,
  unread;

  String get label => switch (this) {
    all => appL10n.stateDrawerAll,
    running => appL10n.commonRunning,
    pending => appL10n.stateCordisPending,
    unread => appL10n.stateDrawerUnread,
  };
}

class DrawerFilterController extends Notifier<DrawerFilter> {
  @override
  DrawerFilter build() {
    // Another host: back to everything.
    ref.watch(activeHostProvider);
    return DrawerFilter.all;
  }

  void set(DrawerFilter filter) => state = filter;
}

final drawerFilterProvider = NotifierProvider<DrawerFilterController, DrawerFilter>(DrawerFilterController.new);

/// Multi-select: null when off, else the chosen conversation ids.
class DrawerSelectionController extends Notifier<Set<String>?> {
  @override
  Set<String>? build() {
    ref.watch(activeHostProvider);
    return null;
  }

  bool get active => state != null;

  /// Turns multi-select on, with [first] chosen.
  void start([String? first]) => state = {?first};

  void toggle(String id) {
    final current = state;
    if (current == null) return;
    state = current.contains(id) ? ({...current}..remove(id)) : {...current, id};
  }

  /// Chooses exactly [ids] (全选 / 取消全选).
  void setAll(Iterable<String> ids) {
    if (state != null) state = ids.toSet();
  }

  void end() => state = null;
}

final drawerSelectionProvider = NotifierProvider<DrawerSelectionController, Set<String>?>(
  DrawerSelectionController.new,
);

// ── What the list shows ──────────────────────────────────────────────────────

enum SessionDay { today, yesterday, thisWeek, earlier }

/// Calendar grouping in local time; weeks start on Monday.
SessionDay sessionDayOf(DateTime at, DateTime now) {
  final local = at.toLocal();
  // Compare calendar dates on a fixed-length day axis, including across DST.
  final today = DateTime.utc(now.year, now.month, now.day);
  final day = DateTime.utc(local.year, local.month, local.day);
  final diff = today.difference(day).inDays;
  if (diff <= 0) return SessionDay.today;
  if (diff == 1) return SessionDay.yesterday;
  final monday = today.subtract(Duration(days: today.weekday - DateTime.monday));
  if (!day.isBefore(monday)) return SessionDay.thisWeek;
  return SessionDay.earlier;
}

Map<SessionDay, String> get sessionDayLabels => {
  SessionDay.today: appL10n.stateDrawerToday,
  SessionDay.yesterday: appL10n.commonYesterday,
  SessionDay.thisWeek: appL10n.stateDrawerThisWeek,
  SessionDay.earlier: appL10n.stateDrawerEarlier,
};

/// The drawer's conversations of the active host after the workspace scope.
class DrawerScope {
  const DrawerScope({
    required this.sessions,
    required this.scoped,
    this.readOnly = false,
    this.status = ReadListStatus.current,
    this.workspaceLabel,
  });

  /// All conversations in scope before status filtering and version folding,
  /// newest activity first.
  final List<SessionSummary> sessions;

  /// A workspace is selected (folders without members in it are hidden).
  final bool scoped;
  final bool readOnly;
  final ReadListStatus status;

  /// Display text only, never a workspace path or an edit/create target.
  final String? workspaceLabel;
}

/// Matches two absolute directory paths for workspace membership, normalizing
/// trailing separators and Windows drive/UNC slash & case conventions.
bool sameWorkspacePath(String a, String b) {
  final left = _normalizeWorkspacePath(a);
  final right = _normalizeWorkspacePath(b);
  return left != null && left == right;
}

String? _normalizeWorkspacePath(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final isWindowsDrive =
      trimmed.length >= 3 &&
      _isAsciiLetter(trimmed.codeUnitAt(0)) &&
      trimmed.codeUnitAt(1) == 0x3A && // ':'
      (trimmed.codeUnitAt(2) == 0x5C || trimmed.codeUnitAt(2) == 0x2F);
  final isUnc = trimmed.startsWith(r'\\') || trimmed.startsWith('//');
  if (isWindowsDrive || isUnc) {
    var normalized = trimmed.replaceAll('/', r'\');
    if (isWindowsDrive) {
      while (normalized.length > 3 && normalized.endsWith(r'\')) {
        normalized = normalized.substring(0, normalized.length - 1);
      }
    } else {
      while (normalized.length > 2 && normalized.endsWith(r'\')) {
        normalized = normalized.substring(0, normalized.length - 1);
      }
    }
    return normalized.toLowerCase();
  }
  if (trimmed.startsWith('/')) {
    var normalized = trimmed;
    while (normalized.length > 1 && normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }
  return null;
}

bool _isAsciiLetter(int code) => (code >= 0x41 && code <= 0x5A) || (code >= 0x61 && code <= 0x7A);

/// True when `session/list` returned a cold row with no projections at all —
/// the signature of a session written by another DSH process (such as DSH
/// Desktop) after this `dsh web` loaded its startup caches.
bool isExternalColdSession(SessionSummary s) =>
    !s.agentAvailable && s.projectionsKind == null && s.projections.asOfSeq < 0 && s.raw['projections'] == null;

/// Remembers externally-created cold session ids per connection so opening one
/// in DSH Go (which activates `sequenced` projections without mutating the
/// stale `workspace/follow` snapshot) does not make it vanish from its workspace.
final _externalUnindexedProvider = Provider<Set<String>>((ref) {
  ref.watch(readListIdentityProvider);
  ref.watch(readListLiveConnectionProvider);
  return <String>{};
});

/// Null until the list (and a selected workspace's members) have arrived.
final drawerScopeProvider = Provider<DrawerScope?>((ref) {
  final sessions = ref.watch(sessionsProvider);
  final all = sessions.value;
  final identity = ref.watch(readListIdentityProvider);
  final connection = ref.watch(readListLiveConnectionProvider);
  final cache = ref.watch(readListCacheProvider);
  ref.watch(readListCacheChangesProvider);
  final prefs = ref.watch(workspacePrefsProvider);
  final registry = ref.watch(workspacesProvider);
  final registryCurrent = cache.current(registry, identity, connection?.client);
  final workspace = ref.watch(selectedWorkspaceProvider);
  final key = prefs.loaded
      ? readListKey(identity, ReadListKind.sessions, prefs.selected == null ? 'all' : 'workspace:${prefs.selected}')
      : null;
  final validSource = all != null && cache.current(all, identity, connection?.client);
  final activity = cache.refresh(ReadListKind.sessions, identity, all);
  final readOnly = sessions.isLoading || sessions.hasError || activity?.pending == true || activity?.failed == true;
  final status = sessions.hasError || activity?.failed == true
      ? ReadListStatus.failed
      : connection == null
      ? ReadListStatus.offline
      : ReadListStatus.updating;
  final pending = ref.watch(workspaceFilterPendingProvider);
  final workspaceKnown = prefs.selected == null || registryCurrent && registry.ready && workspace != null;
  if (!validSource || pending || !workspaceKnown || cache.origin(all) != null && !prefs.loaded) {
    final cached = cache.get<CachedSessions>(key);
    if (cached == null) return null;
    // Once a registry is known, deletion or a changed path/membership version
    // invalidates the old projection. Offline, only the exact last confirmed
    // selected workspace may be shown; never fall back to all sessions.
    if (prefs.selected != null &&
        registryCurrent &&
        registry.ready &&
        (workspace == null || readWorkspaceVersion(workspace) != cached.workspaceVersion)) {
      return null;
    }
    return DrawerScope(
      sessions: cached.sessions,
      scoped: cached.scoped,
      readOnly: true,
      status: status,
      workspaceLabel: cached.workspaceLabel,
    );
  }
  // A workspace is selected but its members haven't arrived: wait rather
  // than flash every conversation.
  final externalUnindexed = ref.watch(_externalUnindexedProvider);
  for (final s in all) {
    if (isExternalColdSession(s)) externalUnindexed.add(s.sessionId);
  }
  final members = workspace?.sessionIds.toSet();
  final claimed = workspace == null ? const <String>{} : {for (final w in registry.workspaces) ...w.sessionIds};
  final archived = registryCurrent && registry.ready ? registry.archivedSessionIds.toSet() : const <String>{};
  final inScope = [
    for (final s in all)
      if (!archived.contains(s.sessionId) &&
          (members == null ||
              members.contains(s.sessionId) ||
              (!claimed.contains(s.sessionId) &&
                  externalUnindexed.contains(s.sessionId) &&
                  s.cwd != null &&
                  sameWorkspacePath(s.cwd!, workspace!.path))))
        s,
  ];
  final result = DrawerScope(
    sessions: inScope,
    scoped: workspace != null,
    readOnly: readOnly,
    status: readOnly ? status : ReadListStatus.current,
    workspaceLabel: workspace == null
        ? null
        : workspace.title.trim().isNotEmpty
        ? workspace.title.trim()
        : workspaceTitle(workspace),
  );
  // A workspace baseline also supplies the archived set. Do not cache a
  // partial pre-baseline session list or an unconfirmed membership.
  if (!result.readOnly && registry.ready && registryCurrent) {
    final version = workspace == null ? null : readWorkspaceVersion(workspace);
    if (workspace != null && version == null ||
        result.sessions.length > ReadListData.maxRows ||
        (result.workspaceLabel?.length ?? 0) > 512) {
      cache.invalidate(key);
      return result;
    }
    var units = 0;
    for (final row in result.sessions) {
      units += row.sessionId.length;
      if (row.sessionId.length > 256 || units > ReadListData.maxIdentityUnits) {
        cache.invalidate(key);
        return result;
      }
    }
    cache.put(
      key,
      all,
      () => CachedSessions(
        sessions: result.sessions,
        workspaceVersion: version,
        scoped: result.scoped,
        workspaceLabel: result.workspaceLabel,
      ),
      // The registry can deliver an archive frame before SessionsController's
      // independent subscription. Include the actual visible membership, not
      // only the original list revision or selected workspace version.
      projection: ReadListIdentity.of([
        version,
        result.workspaceLabel,
        [for (final row in result.sessions) row.sessionId],
      ]).digest,
    );
  }
  return result;
});

/// 主对话顶部行的数据:主对话 id 本机已知,不等全量 `session/list` 回来
/// 才露面。引擎重启期间列表是只读缓存或还没回来,用缓存/上次摘要先顶上;
/// 实时列表确认它不在了(删了/归档了)才消失,不拿旧摘要冒充还存在。
class MainSessionSummaryController extends Notifier<SessionSummary?> {
  SessionSummary? _last;

  @override
  SessionSummary? build() {
    final mainId = ref.watch(mainSessionProvider);
    if (mainId == null) {
      _last = null;
      return null;
    }
    final scope = ref.watch(drawerScopeProvider);
    final listed =
        scope?.sessions.where((s) => s.sessionId == mainId).firstOrNull ??
        ref.watch(sessionsProvider).value?.where((s) => s.sessionId == mainId).firstOrNull;
    if (listed != null) {
      _last = listed;
      return listed;
    }
    // 实时列表已回来且没有它:确认不存在,清掉保留摘要。
    if (scope != null && !scope.readOnly) {
      _last = null;
      return null;
    }
    if (_last?.sessionId == mainId) return _last;
    // 还没见过它的摘要(冷启动就重启):先露行,标题等列表回来补。
    return SessionSummary(
      sessionId: mainId,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
      running: false,
      blank: false,
      agentAvailable: false,
    );
  }
}

final mainSessionSummaryProvider = NotifierProvider<MainSessionSummaryController, SessionSummary?>(
  MainSessionSummaryController.new,
);

/// The reply-version index is local to the current host.
final drawerReplyVersionsProvider = Provider<ReplyVersionsState?>((ref) {
  final versions = ref.watch(replyVersionsProvider).value;
  return versions?.host == ref.watch(activeHostProvider) ? versions : null;
});

/// Existing pin and folder assignments, grouped without rewriting stored ids.
/// Opening, selecting and deleting a row still use its real representative.
class DrawerOrganization {
  DrawerOrganization(DrawerView view, List<String> pinnedIds, this._versions) : _folderOf = view.folderOf {
    for (final id in pinnedIds) {
      (_pinned[groupId(id)] ??= []).add(id);
    }
    for (final id in _folderOf.keys) {
      (_filed[groupId(id)] ??= []).add(id);
    }
  }

  final ReplyVersionsState? _versions;
  final Map<String, String> _folderOf;
  final _pinned = <String, List<String>>{};
  final _filed = <String, List<String>>{};

  String groupId(String id) => _versions?.drawerGroupId(id) ?? id;
  bool isPinned(String id) => _pinned.containsKey(groupId(id));

  String? folderIdFor(String id) {
    final group = groupId(id);
    // Prefer the original's assignment if older branches disagree.
    return _folderOf[group] ?? _folderOf[_filed[group]?.first];
  }

  // Manage existing assignments under their real ids; a new assignment uses
  // the displayed branch. Resolve duplicate assignments together on removal.
  Iterable<String> pinTargets(String id) => _pinned[groupId(id)] ?? [id];
  Iterable<String> folderTargets(String id) => _filed[groupId(id)] ?? [id];
}

final drawerOrganizationProvider = Provider<DrawerOrganization>(
  (ref) => DrawerOrganization(
    ref.watch(drawerViewProvider),
    ref.watch(workspacesProvider.select((s) => s.pinnedSessionIds)),
    ref.watch(drawerReplyVersionsProvider),
  ),
);

/// One block of the drawer list.
sealed class DrawerBlock {
  const DrawerBlock(this.items);

  final List<SessionSummary> items;
}

/// Pinned conversations that are in no folder.
final class PinnedBlock extends DrawerBlock {
  const PinnedBlock(super.items);
}

/// 她选的主对话:平时在抽屉顶部独立一行(照 Muse 主聊天),不在列表里
/// 重复;多选/只读时回列表最前,功能不丢。不分 Chat/Work。
final class MainBlock extends DrawerBlock {
  const MainBlock(super.items);
}

/// A folder and its members in scope (pinned members first).
final class FolderBlock extends DrawerBlock {
  const FolderBlock(this.folder, super.items, {this.pinnedIds = const {}});

  final DrawerFolder folder;
  final Set<String> pinnedIds;
}

/// The rest, by day of the sort key.
final class DayBlock extends DrawerBlock {
  const DayBlock(this.day, super.items);

  final SessionDay day;
}

/// A status filter's matches, flat (no folders or days).
final class FilteredBlock extends DrawerBlock {
  const FilteredBlock(this.filter, super.items);

  final DrawerFilter filter;
}

/// 一个对话能定死属于哪边:预设 chat 是 Chat、standard 是 Work;
/// 预设缺失/未知(冷会话投影降级)是 null,不知道,不能默认判 Work
/// 把整批会话藏进 Work 那边。
ChatMode? knownSessionChatMode(SessionSummary s) => ChatMode.knownFromPreset(s.projections.agentPreset);

/// 兼容旧调用的非空判断:未知按 Work。列表过滤不要用它,用
/// [sessionShowsInMode]——未知两边都露。
ChatMode sessionChatMode(SessionSummary s) => knownSessionChatMode(s) ?? ChatMode.work;

/// [s] 在 [mode] 那边的列表里露不露面:已知模式只露自己那边,
/// 未知两边都露,等投影回来再归位。
bool sessionShowsInMode(SessionSummary s, ChatMode mode) {
  final known = knownSessionChatMode(s);
  return known == null || known == mode;
}

/// [mode] 那边最近的一个对话;没有就 null(停在新建空状态)。
/// 已知属于这边的优先;只有未知预设的会话时选最近的未知会话
/// (它两边都露面),别停在空状态把它们藏起来。
String? latestSessionIdForMode(List<SessionSummary> sessions, ChatMode mode) {
  SessionSummary? latestKnown;
  SessionSummary? latestUnknown;
  for (final s in sessions) {
    if (s.blank || s.isSubagent) continue;
    final known = knownSessionChatMode(s);
    if (known == mode) {
      if (latestKnown == null || s.updatedAt.isAfter(latestKnown.updatedAt)) latestKnown = s;
    } else if (known == null) {
      if (latestUnknown == null || s.updatedAt.isAfter(latestUnknown.updatedAt)) latestUnknown = s;
    }
  }
  return (latestKnown ?? latestUnknown)?.sessionId;
}

/// Chat | Work 切换的唯一实现(入口只在抽屉顶部胶囊):
/// 老对话模式定死,切到另一边最近的对话,没有就停在新建空状态;
/// 新对话按当前模式预设开,模式记住。
void switchChatMode(WidgetRef ref, ChatMode mode) {
  ref.read(chatModeProvider.notifier).select(mode);
  ref.read(pendingNewChatModesProvider.notifier).selectPreset(mode.presetId);
  final scope = ref.read(drawerScopeProvider);
  final sessions = scope?.sessions ?? ref.read(sessionsProvider).value ?? const <SessionSummary>[];
  ref.read(currentSessionProvider.notifier).select(latestSessionIdForMode(sessions, mode));
}

/// The drawer list as blocks. Every conversation shows once: in its folder
/// if it has one, else under 置顶 if pinned, else under its day. Known
/// conversations show only on their own side; unknown-preset ones show on
/// both rather than being hidden by a guessed mode.
List<DrawerBlock> drawerBlocks({
  required List<SessionSummary> sessions,
  required List<String> pinnedIds,
  required DrawerView view,
  required DrawerFilter filter,
  required Map<String, PendingKind> pending,
  required Set<String> unread,
  required Map<String, DateTime> createdAt,
  required DateTime now,
  bool scoped = false,
  ReplyVersionsState? versions,
  ChatMode mode = ChatMode.work,
  String? mainSessionId,

  /// 主对话已在抽屉顶部独立一行露面:列表里抽掉不重复。多选时
  /// 传 false,主对话回列表最前照常可选可长按。只读缓存时顶部行照常
  /// 露面(引擎重启不等列表),这里仍抽掉不重复。
  bool mainAtDrawerTop = true,
}) {
  // 已知在另一边的才算另一边;未知预设两边都露,不进这个集合,
  // 装着未知会话的文件夹也不会被当另一边的空壳藏掉。
  final otherModeIds = {
    for (final s in sessions)
      if (knownSessionChatMode(s) case final known? when known != mode) s.sessionId,
  };
  // 主对话全局只有一个,不分 Chat/Work:哪边都置顶露面。主对话被
  // 编辑/重答 fork 过时,版本组代表行是另一个 session id——整组都算
  // 主对话,不然顶部一行加列表代表行就是两个主入口。
  final mainGroupIds = mainSessionId == null
      ? const <String>{}
      : (versions?.sessionIdsFor(mainSessionId) ?? {mainSessionId});
  sessions = [
    for (final s in sessions)
      if (sessionShowsInMode(s, mode) || mainGroupIds.contains(s.sessionId)) s,
  ];
  DateTime keyOf(SessionSummary s) =>
      view.sort == DrawerSort.created ? (createdAt[s.sessionId] ?? s.updatedAt) : s.updatedAt;
  bool matches(SessionSummary s) => switch (filter) {
    DrawerFilter.running => s.running,
    DrawerFilter.pending => pending.containsKey(s.sessionId),
    DrawerFilter.unread => unread.contains(s.sessionId),
    DrawerFilter.all => true,
  };
  // Workspace and status decide eligibility before the last selected branch
  // can represent its group. Never fold the inventory shared with search.
  final eligible = filter == DrawerFilter.all ? sessions : sessions.where(matches).toList();
  final sorted = [...(versions?.collapse(eligible) ?? eligible)]
    ..sort((a, b) {
      final byKey = keyOf(b).compareTo(keyOf(a));
      return byKey != 0 ? byKey : a.sessionId.compareTo(b.sessionId);
    });
  if (filter != DrawerFilter.all) {
    // 筛选时主对话符合条件也排第一;不符合就不露面。版本组只留代表行
    // (孤儿分支另露一行回收,不冒充主对话)。
    sorted.removeWhere(
      (s) =>
          mainGroupIds.contains(s.sessionId) &&
          s.sessionId != mainSessionId &&
          (versions?.isOrphaned(s.sessionId) ?? false) == false &&
          sorted.any((r) => r.sessionId == mainSessionId),
    );
    final mainAt = sorted.indexWhere(
      (s) => mainGroupIds.contains(s.sessionId) && !(versions?.isOrphaned(s.sessionId) ?? false),
    );
    if (mainAt > 0) sorted.insert(0, sorted.removeAt(mainAt));
    return [FilteredBlock(filter, sorted)];
  }
  // 主对话从置顶/文件夹/日期组里抽出来单独置顶,只出现一次:整组抽掉,
  // 只留孤儿分支行(标「分支」回收,不算第二个主入口)。多选/只读回
  // 列表时用组代表行当唯一主行。
  SessionSummary? main;
  if (mainSessionId != null) {
    final groupRows = [
      for (final s in sorted)
        if (mainGroupIds.contains(s.sessionId) && !(versions?.isOrphaned(s.sessionId) ?? false)) s,
    ];
    // 精确主行不在折叠前清单时不抽整组:兄弟版本留在列表里露面,
    // 不整组消失。代表行可能是子版本,MainBlock 用代表行。
    if (groupRows.isNotEmpty && eligible.any((s) => s.sessionId == mainSessionId)) {
      main = groupRows.first;
      sorted.removeWhere((s) => groupRows.contains(s));
    }
  }
  final organization = DrawerOrganization(view, pinnedIds, versions);
  final byGroup = {for (final s in sorted) organization.groupId(s.sessionId): s};
  final blocks = <DrawerBlock>[
    if (main != null && !mainAtDrawerTop) MainBlock([main]),
  ];
  final pinned = [
    for (final group in organization._pinned.keys)
      if (byGroup[group] case final s? when organization.folderIdFor(s.sessionId) == null) s,
  ];
  if (pinned.isNotEmpty) blocks.add(PinnedBlock(pinned));
  final membersByFolder = <String, List<SessionSummary>>{};
  for (final s in sorted) {
    final folderId = organization.folderIdFor(s.sessionId);
    if (folderId != null) membersByFolder.putIfAbsent(folderId, () => []).add(s);
  }
  for (final folder in view.folders) {
    final members = membersByFolder[folder.id] ?? const <SessionSummary>[];
    // A just-created empty folder must show even inside a workspace scope,
    // or creating it looks like nothing happened.
    if (members.isEmpty && scoped && folder.sessionIds.isNotEmpty) continue;
    // 成员全在另一边的文件夹不在这边露空壳;真空/成员已删的照常显示。
    if (members.isEmpty && folder.sessionIds.any(otherModeIds.contains)) continue;
    // 只装着主对话的文件夹:主对话已抽去置顶,不留空壳。
    if (members.isEmpty && folder.sessionIds.isNotEmpty && folder.sessionIds.every(mainGroupIds.contains)) {
      continue;
    }
    final pinned = {
      for (final s in members)
        if (organization.isPinned(s.sessionId)) s.sessionId,
    };
    blocks.add(
      FolderBlock(folder, [
        for (final s in members)
          if (pinned.contains(s.sessionId)) s,
        for (final s in members)
          if (!pinned.contains(s.sessionId)) s,
      ], pinnedIds: pinned),
    );
  }
  final days = <SessionDay, List<SessionSummary>>{};
  for (final s in sorted) {
    if (organization.folderIdFor(s.sessionId) != null || organization.isPinned(s.sessionId)) continue;
    days.putIfAbsent(sessionDayOf(keyOf(s), now), () => []).add(s);
  }
  for (final day in SessionDay.values) {
    if (days[day] case final items?) blocks.add(DayBlock(day, items));
  }
  return blocks;
}

/// What 全选 picks: every conversation on screen (members of a collapsed
/// folder are not).
List<String> drawerSelectableIds(List<DrawerBlock> blocks) => [
  for (final block in blocks)
    if (block is! FolderBlock || !block.folder.collapsed)
      for (final s in block.items) s.sessionId,
];

/// Clock for day grouping (tests override it).
final drawerClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// [drawerBlocks] over the live providers; null while the list loads.
List<DrawerBlock>? watchDrawerBlocks(WidgetRef ref, {DateTime? now}) {
  final scope = ref.watch(drawerScopeProvider);
  if (scope == null) return null;
  final view = ref.watch(drawerViewProvider);
  return drawerBlocks(
    sessions: scope.sessions,
    pinnedIds: ref.watch(workspacesProvider.select((s) => s.pinnedSessionIds)),
    view: view,
    filter: ref.watch(drawerFilterProvider),
    pending: scope.readOnly ? const {} : ref.watch(pendingInteractionsProvider),
    unread: scope.readOnly ? const {} : ref.watch(unreadSessionIdsProvider),
    createdAt: view.sort == DrawerSort.created ? ref.watch(sessionCreatedProvider) : const {},
    now: now ?? ref.watch(drawerClockProvider)(),
    scoped: scope.scoped,
    versions: ref.watch(drawerReplyVersionsProvider),
    mode: ref.watch(chatModeProvider),
    mainSessionId: ref.watch(mainSessionProvider),
    // 顶部独立行平时和只读缓存时都露面;只有多选时主对话回列表最前。
    mainAtDrawerTop: ref.watch(drawerSelectionProvider.select((s) => s == null)),
  );
}
