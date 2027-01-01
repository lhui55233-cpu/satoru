// A full-mode conversation belongs to one host and one character source.
// The legacy host-only key belongs to the bundled character. A missing preset
// is remembered so an upgraded host can negotiate the same session again.
import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pets/character_pack.dart' show bundledCharacterKey;
import 'character_screen_origins.dart';
import 'connection_state.dart';
import 'hosts_state.dart';
import 'main_session_state.dart';
import 'phone_state.dart' show phoneChannelProvider;
import 'proactive_greetings.dart';
import 'sessions_state.dart';
import 'time_zones.dart' show detectDeviceTimeZone;
import 'workspaces_state.dart' show WorkspacesStatus, workspacesProvider;

/// The character preset, declared in runtime/bridge/dsh-go-bridge/cordis.patch.yml.
const characterPresetId = 'dsh-go-companion-full';

/// Reads the authoritative archived-session set from one `workspace/follow`
/// baseline (or replace) frame on [client], then cancels the stream.
Future<Set<String>> readCharacterArchivedSessionIds(
  DshClient client, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  await for (final update in client.watchWorkspaces().timeout(timeout)) {
    final full = update is WorkspaceBaseline ? update : workspaceReplaceFrame(update);
    if (full != null) return full.archivedSessionIds.toSet();
    if (update is WorkspaceArchivedUpdate) return update.archivedSessionIds.toSet();
  }
  throw const DshTransportException('Workspace stream ended before baseline');
}

const _sessionsKey = 'companion_sessions';

@immutable
class CharacterBinding {
  const CharacterBinding(
    this.sessionId, {
    this.inlinePersona = false,
    this.full = true,
    this.model,
    this.memoryArchiveId,
    this.memoryControlRevision,
    this.memoryHistoryAfterSeq,
    this.phoneScreenAfterSeq = 0,
    this.earlierPhoneScreenIds = const {},
    this.hadSharedScreenRoom = false,
  });

  factory CharacterBinding.fromJson(Map<String, Object?> json) => CharacterBinding(
    json['id']! as String,
    inlinePersona: json['inline'] == true,
    full: json['full'] == true,
    model: ModelSelection.fromJson(json['model']),
    memoryArchiveId: json['memoryArchiveId'] as String?,
    memoryControlRevision: json['memoryControlRevision'] as int?,
    memoryHistoryAfterSeq: json['memoryHistoryAfterSeq'] as int?,
    phoneScreenAfterSeq: json['phoneScreenAfterSeq'] as int? ?? 0,
    earlierPhoneScreenIds: {for (final id in json['earlierPhoneScreenIds'] as List? ?? const []) id as String},
    hadSharedScreenRoom: json['hadSharedScreenRoom'] == true,
  );

  final String sessionId;

  /// This session has not yet been confirmed to use the character preset.
  final bool inlinePersona;

  /// Opened for full mode (tools, normal approvals). An older binding is the
  /// persona-only, read-only conversation: it is left on the host as it is and
  /// a new one is opened, never widened in the background.
  final bool full;
  final ModelSelection? model;
  final String? memoryArchiveId;
  final int? memoryControlRevision;

  /// The phone's history cutoff this room was bound at. It moves only with a
  /// forget, a never or a deleted line: the one change her transcript cannot
  /// take, so only then does she need a clean session. Null: an older binding.
  final int? memoryHistoryAfterSeq;

  /// Unbound phone screen lines at or before this restart belong to the old room.
  /// Sequence numbers belong to [memoryArchiveId]; canonical line IDs stay intact.
  final int phoneScreenAfterSeq;

  /// These phone presentations began before restart and had no database sequence yet.
  final Set<String> earlierPhoneScreenIds;

  /// Another saved Host had this same room for this role and phone archive.
  /// Retiring its binding cannot make previously unlabelled speech unique.
  final bool hadSharedScreenRoom;

  CharacterBinding _markSharedScreenRoom() => hadSharedScreenRoom
      ? this
      : CharacterBinding(
          sessionId,
          inlinePersona: inlinePersona,
          full: full,
          model: model,
          memoryArchiveId: memoryArchiveId,
          memoryControlRevision: memoryControlRevision,
          memoryHistoryAfterSeq: memoryHistoryAfterSeq,
          phoneScreenAfterSeq: phoneScreenAfterSeq,
          earlierPhoneScreenIds: earlierPhoneScreenIds,
          hadSharedScreenRoom: true,
        );

  CharacterBinding _movedOn(int controlRevision) => CharacterBinding(
    sessionId,
    inlinePersona: inlinePersona,
    full: full,
    model: model,
    memoryArchiveId: memoryArchiveId,
    memoryControlRevision: controlRevision,
    memoryHistoryAfterSeq: memoryHistoryAfterSeq,
    phoneScreenAfterSeq: phoneScreenAfterSeq,
    earlierPhoneScreenIds: earlierPhoneScreenIds,
    hadSharedScreenRoom: hadSharedScreenRoom,
  );

  Map<String, Object?> toJson() => {
    'id': sessionId,
    if (inlinePersona) 'inline': true,
    if (full) 'full': true,
    if (model != null) 'model': model!.toJson(),
    if (memoryArchiveId != null) 'memoryArchiveId': memoryArchiveId,
    if (memoryControlRevision != null) 'memoryControlRevision': memoryControlRevision,
    if (memoryHistoryAfterSeq != null) 'memoryHistoryAfterSeq': memoryHistoryAfterSeq,
    if (phoneScreenAfterSeq != 0) 'phoneScreenAfterSeq': phoneScreenAfterSeq,
    if (earlierPhoneScreenIds.isNotEmpty) 'earlierPhoneScreenIds': earlierPhoneScreenIds.toList(),
    if (hadSharedScreenRoom) 'hadSharedScreenRoom': true,
  };
}

String _hostKey(HostRef host) => '${host.kind.name}:${host.id}';

String _characterPrefix(HostRef host) => 'character:${jsonEncode(_hostKey(host))}:';

String _bindingKey(HostRef host, String? sourceKey) =>
    sourceKey == bundledCharacterKey ? _hostKey(host) : '${_characterPrefix(host)}${jsonEncode(sourceKey)}';

final characterScreenOriginsProvider = Provider((ref) => CharacterScreenOrigins());

class CharacterSessions extends Notifier<Map<String, CharacterBinding>> {
  late final screenOrigins = ref.read(characterScreenOriginsProvider);
  Future<void>? _loaded;

  // The bundled role uses a plain Host key. Other roles have a quoted Host
  // key and an independently quoted source key so punctuation is unambiguous.
  String? _screenHostForRole(String key, String? sourceKey) {
    if (sourceKey == bundledCharacterKey) return key.startsWith('character:') ? null : key;
    final suffix = ':${jsonEncode(sourceKey)}';
    final end = key.length - suffix.length;
    if (!key.startsWith('character:') || !key.endsWith(suffix) || end <= 'character:'.length) return null;
    try {
      final host = jsonDecode(key.substring('character:'.length, end));
      return host is String ? host : null;
    } on FormatException {
      return null;
    }
  }

  bool _sameScreenRoom(CharacterBinding binding, String session, String? archive) =>
      binding.sessionId == session &&
      (archive == null || binding.memoryArchiveId == null || binding.memoryArchiveId == archive);

  List<MemoryRow> screenSourcesForRoom({
    required HostRef host,
    required String? sourceKey,
    required CompanionMemoryStore store,
    required String? role,
    required String session,
    required List<MemoryRow> rows,
  }) {
    final archive = store.archive['id'] as String;
    final hosts = {_hostKey(host)};
    var hadSharedRoom = false;
    for (final entry in state.entries) {
      if (!_sameScreenRoom(entry.value, session, archive)) continue;
      final owner = _screenHostForRole(entry.key, sourceKey);
      if (owner == null) continue;
      hosts.add(owner);
      if (entry.value.hadSharedScreenRoom) hadSharedRoom = true;
    }
    final room = ofCharacter(host, sourceKey);
    final earlier = room != null && room.sessionId == session && room.memoryArchiveId == archive
        ? room.earlierPhoneScreenIds
        : const <String>{};
    return screenOrigins.select(
      archive: archive,
      role: role,
      session: session,
      host: _hostKey(host),
      possibleHosts: hosts,
      hadSharedRoom: hadSharedRoom,
      rows: earlier.isEmpty
          ? rows
          : [
              for (final row in rows)
                if (!earlier.contains(row['id'])) row,
            ],
      store: store,
    );
  }

  Map<String, CharacterBinding> _retireScreenBinding(String key, String? role) {
    final next = {...state}..remove(key);
    final old = state[key];
    if (old == null) return next;
    for (final entry in state.entries) {
      if (entry.key == key ||
          _screenHostForRole(entry.key, role) == null ||
          !_sameScreenRoom(entry.value, old.sessionId, old.memoryArchiveId)) {
        continue;
      }
      next[entry.key] = entry.value._markSharedScreenRoom();
    }
    return next;
  }

  int _ownershipEpoch = 0;
  int _bindingsEpoch = 0;
  // Serialize only competing operations on this role and connection lifetime.
  final _pending = <(String, int), Future<void>>{};

  @override
  Map<String, CharacterBinding> build() {
    ref.listen(activeHostProvider, (previous, next) {
      if (previous != next) _ownershipEpoch++;
    });
    ref.listen(activeConnectionProvider.select((value) => value.value?.client), (previous, next) {
      if (!identical(previous, next)) _ownershipEpoch++;
    });
    _loaded = _load();
    return const {};
  }

  Future<void> _load() async {
    // Reconnecting does not invalidate the saved bindings of every host.
    final epoch = _bindingsEpoch;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (ref.mounted && epoch == _bindingsEpoch) screenOrigins.attach(prefs);
      final raw = prefs.getString(_sessionsKey);
      if (raw != null && ref.mounted && epoch == _bindingsEpoch) {
        state = {
          for (final MapEntry(:key, :value) in (jsonDecode(raw) as Map<String, Object?>).entries)
            key: CharacterBinding.fromJson(value! as Map<String, Object?>),
        };
      }
    } on Object {
      // Unreadable: she starts a new conversation.
    }
  }

  Future<bool> _save([bool Function()? current]) async {
    final owner = ref;
    final prefs = await SharedPreferences.getInstance();
    if (!owner.mounted || (current != null && !current())) throw const DshClosedException('host changed');
    return prefs.setString(_sessionsKey, jsonEncode({for (final e in state.entries) e.key: e.value.toJson()}));
  }

  /// Completes once the saved bindings have been read.
  Future<void> get ready => _loaded ?? Future<void>.value();

  CharacterBinding? of(HostRef host) => state[_hostKey(host)];

  CharacterBinding? ofCharacter(HostRef host, String? sourceKey) =>
      sourceKey == bundledCharacterKey ? of(host) : state[_bindingKey(host, sourceKey)];

  /// Read the saved selection after local preferences load, without contacting the Host.
  Future<CharacterBinding?> existingForCharacter(HostRef host, String? sourceKey) async {
    final owner = ref;
    await _loaded;
    return owner.mounted ? ofCharacter(host, sourceKey) : null;
  }

  /// Whether [sessionId] is already bound to a different character on [host].
  bool isBoundToOtherCharacter(HostRef host, String? sourceKey, String sessionId) {
    final ownKey = _bindingKey(host, sourceKey);
    final hostKey = _hostKey(host);
    final prefix = _characterPrefix(host);
    return state.entries.any(
      (entry) =>
          entry.key != ownKey &&
          entry.value.sessionId == sessionId &&
          (entry.key == hostKey || entry.key.startsWith(prefix)),
    );
  }

  Future<CharacterBinding> ensure({String? memoryArchiveId, int? memoryControlRevision, int? memoryHistoryAfterSeq}) =>
      _ensure(
        bundledCharacterKey,
        memoryArchiveId,
        memoryControlRevision,
        memoryHistoryAfterSeq: memoryHistoryAfterSeq,
      );

  Future<CharacterBinding> ensureForCharacter(
    String? sourceKey, {
    String? memoryArchiveId,
    int? memoryControlRevision,
    int? memoryHistoryAfterSeq,
    String? replaceSessionId,
    String? requireSessionId,
  }) {
    if (sourceKey == bundledCharacterKey && replaceSessionId == null && requireSessionId == null) {
      return ensure(
        memoryArchiveId: memoryArchiveId,
        memoryControlRevision: memoryControlRevision,
        memoryHistoryAfterSeq: memoryHistoryAfterSeq,
      );
    }
    return _ensure(
      sourceKey,
      memoryArchiveId,
      memoryControlRevision,
      replaceSessionId: replaceSessionId,
      requireSessionId: requireSessionId,
      memoryHistoryAfterSeq: memoryHistoryAfterSeq,
    );
  }

  /// Start a clean full-mode conversation for this host and character now.
  /// The queued operation archives the binding it actually replaces. Existing
  /// messages remain in the host archive and the new binding uses the current
  /// phone memory generation so the next message can reuse it.
  Future<CharacterBinding> startNewForCharacter(
    String? sourceKey, {
    required String memoryArchiveId,
    required int memoryControlRevision,
    required int memoryHistoryAfterSeq,
    int phoneScreenAfterSeq = 0,
    Set<String> earlierPhoneScreenIds = const {},
    void Function(Set<String>)? onPublished,
  }) => _ensure(
    sourceKey,
    memoryArchiveId,
    memoryControlRevision,
    startNew: true,
    memoryHistoryAfterSeq: memoryHistoryAfterSeq,
    phoneScreenAfterSeq: phoneScreenAfterSeq,
    earlierPhoneScreenIds: earlierPhoneScreenIds,
    onPublished: onPublished,
  );

  /// Explicitly bind an existing full-mode character session on the active host
  /// to [sourceKey]. Verifies the target session uses [characterPresetId],
  /// persists phone memory ownership on the bridge (when supported), restores
  /// the session if it is currently archived on the host, saves the binding,
  /// and archives the replaced room.
  Future<CharacterBinding> bindExistingForCharacter(
    String? sourceKey, {
    required String sessionId,
    required String memoryArchiveId,
    required int memoryControlRevision,
    required int memoryHistoryAfterSeq,
    int phoneScreenAfterSeq = 0,
    Set<String> earlierPhoneScreenIds = const {},
    void Function(Set<String>)? onPublished,
  }) async {
    final owner = ref;
    final epoch = _ownershipEpoch;
    final host = owner.read(activeHostProvider);
    final conn = owner.read(activeConnectionProvider).value;
    if (conn == null) throw const DshClosedException('not connected');
    final key = _bindingKey(host, sourceKey);
    final slot = (key, epoch);
    final previous = _pending[slot] ?? _loaded;
    final release = Completer<void>();
    _pending[slot] = release.future;
    bool current() =>
        owner.mounted &&
        epoch == _ownershipEpoch &&
        owner.read(activeHostProvider) == host &&
        identical(owner.read(activeConnectionProvider).value?.client, conn.client);
    void checkCurrent() {
      if (!current()) throw const DshClosedException('companion selection changed');
    }

    try {
      await previous;
      checkCurrent();
      if (isBoundToOtherCharacter(host, sourceKey, sessionId)) {
        throw const DshRemoteException(
          'companion/session-in-use',
          'This session is already bound to another companion',
        );
      }
      final projections = await conn.client.projections(sessionId);
      checkCurrent();
      if (projections == null) {
        throw const DshRemoteException('session/not-found', 'Missing companion session');
      }
      if (projections.agentPreset != characterPresetId) {
        throw const DshRemoteException('companion/wrong-session', 'Only full companion sessions can be bound');
      }
      final rebound = await conn.client.rebindCompanionPhoneMemory(
        sessionId: sessionId,
        archiveId: memoryArchiveId,
        controlRevision: memoryControlRevision,
        historyAfterSeq: memoryHistoryAfterSeq,
      );
      checkCurrent();
      if (!rebound && conn.client.canReachDshGo) {
        final cap = await conn.client.companionPromptCapability(sessionId);
        checkCurrent();
        // An older bridge with phone memory cannot verify or update the
        // target session's archive/revision; reject instead of letting the
        // next send silently replace the restored chat with an empty room.
        if (cap != null && cap.phoneMemory) {
          throw const DshRemoteException(
            'companion/rebind-unsupported',
            'Upgrade the host engine before rebinding an existing companion session',
          );
        }
      }
      final archivedIds = await readCharacterArchivedSessionIds(conn.client);
      checkCurrent();
      if (archivedIds.contains(sessionId)) {
        await conn.client.unarchiveSession(sessionId);
        checkCurrent();
      }
      final existing = state[key];
      final sameRoom = existing != null && _sameScreenRoom(existing, sessionId, memoryArchiveId);
      final binding = CharacterBinding(
        sessionId,
        inlinePersona: false,
        full: true,
        model: projections.nextModel ?? (sameRoom ? existing.model : null),
        memoryArchiveId: memoryArchiveId,
        memoryControlRevision: memoryControlRevision,
        memoryHistoryAfterSeq: memoryHistoryAfterSeq,
        phoneScreenAfterSeq: sameRoom ? existing.phoneScreenAfterSeq : phoneScreenAfterSeq,
        earlierPhoneScreenIds: sameRoom ? existing.earlierPhoneScreenIds : earlierPhoneScreenIds,
        hadSharedScreenRoom: sameRoom && existing.hadSharedScreenRoom,
      );
      final before = state;
      final changedRoom = existing != null && !_sameScreenRoom(existing, binding.sessionId, binding.memoryArchiveId);
      final next = changedRoom ? _retireScreenBinding(key, sourceKey) : {...state};
      final updated = {...next, key: binding};
      onPublished?.call(binding.earlierPhoneScreenIds);
      state = updated;
      void restore() {
        if (owner.mounted && identical(state, updated)) state = before;
      }

      final bool saved;
      try {
        saved = await _save(current);
      } on Object {
        restore();
        rethrow;
      }
      checkCurrent();
      if (!saved) {
        restore();
        throw StateError('companion session binding was not saved');
      }
      if (existing != null && existing.sessionId != sessionId) {
        try {
          await conn.client.archiveSession(existing.sessionId, stopActivity: false);
        } on DshException {
          // The new binding stands even if archiving the replaced session fails.
        }
      }
      return binding;
    } finally {
      if (identical(_pending[slot], release.future)) _pending.remove(slot);
      release.complete();
    }
  }

  Future<CharacterBinding> _ensure(
    String? sourceKey,
    String? memoryArchiveId,
    int? memoryControlRevision, {
    bool startNew = false,
    String? replaceSessionId,
    String? requireSessionId,
    int? memoryHistoryAfterSeq,
    int? phoneScreenAfterSeq,
    Set<String>? earlierPhoneScreenIds,
    void Function(Set<String>)? onPublished,
  }) async {
    final owner = ref;
    final epoch = _ownershipEpoch;
    final host = owner.read(activeHostProvider);
    final conn = owner.read(activeConnectionProvider).value;
    if (conn == null) throw const DshClosedException('not connected');
    final key = _bindingKey(host, sourceKey);
    final slot = (key, epoch);
    final previous = _pending[slot] ?? _loaded;
    final release = Completer<void>();
    _pending[slot] = release.future;
    bool current() =>
        owner.mounted &&
        epoch == _ownershipEpoch &&
        owner.read(activeHostProvider) == host &&
        identical(owner.read(activeConnectionProvider).value?.client, conn.client);
    void checkCurrent() {
      if (!current()) throw const DshClosedException('companion selection changed');
    }

    try {
      await previous;
      checkCurrent();
      final existing = state[key];
      final screenAfterSeq =
          phoneScreenAfterSeq ??
          (existing?.memoryArchiveId == memoryArchiveId ? existing?.phoneScreenAfterSeq ?? 0 : 0);
      final earlier =
          earlierPhoneScreenIds ??
          (existing != null && existing.memoryArchiveId == memoryArchiveId
              ? existing.earlierPhoneScreenIds
              : const <String>{});
      const retired = DshRemoteException('companion/agent-retry-closed', 'This original session is unavailable');
      if (requireSessionId != null && existing?.sessionId != requireSessionId) throw retired;
      var gone = false;
      SessionProjections? projections;
      Future<CharacterBinding> save(CharacterBinding binding, {bool created = false}) async {
        checkCurrent();
        if (created && memoryArchiveId != null && memoryControlRevision != null && memoryHistoryAfterSeq != null) {
          try {
            // A new room may speak before its first user prompt. Bind the
            // phone generation while it is clean, without preparing a request.
            await conn.client.bindCompanionPhoneMemory(
              sessionId: binding.sessionId,
              archiveId: memoryArchiveId,
              controlRevision: memoryControlRevision,
              historyAfterSeq: memoryHistoryAfterSeq,
            );
          } on DshException {
            // The new room still stands: its first real prompt prepares the
            // phone memory, as on a host without this route.
          }
          checkCurrent();
        }
        final prior = state[key];
        final changedRoom = prior != null && !_sameScreenRoom(prior, binding.sessionId, binding.memoryArchiveId);
        final next = changedRoom ? _retireScreenBinding(key, sourceKey) : {...state};
        if (!changedRoom && prior?.hadSharedScreenRoom == true) binding = binding._markSharedScreenRoom();
        onPublished?.call(binding.earlierPhoneScreenIds);
        state = {...next, key: binding};
        final saved = await _save(current);
        checkCurrent();
        // Starting over must not claim a room the next cold start will not
        // find. An ordinary send keeps working through the live binding.
        if (!saved && startNew) throw StateError('companion session binding was not saved');
        if (created && owner.read(mainSessionProvider) == binding.sessionId) {
          // Built-in greetings fire into the unique main chat only. A
          // character room that is not the main chat gets no set of its
          // own — that was a second main chat receiving her greetings
          // where she never saw them. Setting it as main seeds then.
          unawaited(() async {
            try {
              await seedBuiltInProactiveGreetings(
                conn.client,
                sessionId: binding.sessionId,
                timeZone: await detectDeviceTimeZone(),
              );
            } on Object {
              // The room stands; the next fresh room seeds again.
            }
          }());
        }
        return binding;
      }

      Future<void> restoreModel(String id, ModelSelection? model) async {
        if (model == null) return;
        await conn.client.restoreCompanionSessionModel(id, model);
        checkCurrent();
      }

      Future<void> archiveExisting() async {
        if (existing == null || gone) return;
        try {
          await conn.client.archiveSession(existing.sessionId, stopActivity: false);
        } on DshRemoteException catch (error) {
          if (error.code != 'session/not-found') rethrow;
        }
        checkCurrent();
      }

      // The bound room is the entry point: archived on the host (from the
      // drawer, search, or a room switch that failed after archiving), it is
      // filtered out of every list and the room disappears. Reusing it must
      // restore it, as bindExistingForCharacter does for an explicit switch.
      Future<void> restoreExistingIfArchived() async {
        checkCurrent();
        final registry = owner.read(workspacesProvider);
        final Set<String> archived;
        if (registry.ready) {
          archived = registry.archivedSessionIds.toSet();
        } else if (registry.status == WorkspacesStatus.loading) {
          archived = await readCharacterArchivedSessionIds(conn.client);
          checkCurrent();
        } else {
          // No workspace registry on this host: nothing filters the room by
          // archive state either, so there is nothing to restore.
          return;
        }
        if (!archived.contains(existing!.sessionId)) return;
        await conn.client.unarchiveSession(existing.sessionId);
        checkCurrent();
      }

      if (existing != null) {
        try {
          projections = await conn.client.projections(existing.sessionId);
          gone = projections == null;
        } on DshRemoteException catch (error) {
          if (error.code != 'session/not-found') rethrow;
          gone = true;
        }
        checkCurrent();
        final sameArchive =
            memoryArchiveId == null ||
            (existing.memoryArchiveId == memoryArchiveId && existing.memoryControlRevision == memoryControlRevision);
        if (!startNew && !gone && existing.full && sameArchive && replaceSessionId != existing.sessionId) {
          await restoreExistingIfArchived();
          // Full bindings normally need only this one existence read. A preset
          // changed on the host must be negotiated again before sending.
          if (!existing.inlinePersona &&
              (projections?.agentPreset == null || projections?.agentPreset == characterPresetId)) {
            return existing;
          }
          final selected =
              projections?.agentPreset == characterPresetId ||
              await _selectPreset(conn.client, existing.sessionId, checkCurrent);
          checkCurrent();
          if (selected == !existing.inlinePersona) return existing;
          if (selected) await restoreModel(existing.sessionId, existing.model);
          final binding = CharacterBinding(
            existing.sessionId,
            inlinePersona: !selected,
            model: existing.model,
            memoryArchiveId: existing.memoryArchiveId,
            memoryControlRevision: existing.memoryControlRevision,
            memoryHistoryAfterSeq: existing.memoryHistoryAfterSeq,
            phoneScreenAfterSeq: existing.phoneScreenAfterSeq,
            earlierPhoneScreenIds: existing.earlierPhoneScreenIds,
          );
          return await save(binding);
        }
        // Her diary, impression and merged cards move the control revision on
        // nearly every visit. That alone never ends her conversation: the Host
        // carries this session to the new generation, if this phone still holds
        // it (another phone may have bound it since). A moved history cutoff,
        // an older binding without one, or a Host that refuses still starts clean.
        if (!startNew &&
            !gone &&
            existing.full &&
            !existing.inlinePersona &&
            replaceSessionId != existing.sessionId &&
            memoryArchiveId != null &&
            memoryControlRevision != null &&
            memoryHistoryAfterSeq != null &&
            existing.memoryArchiveId == memoryArchiveId &&
            existing.memoryHistoryAfterSeq == memoryHistoryAfterSeq &&
            (existing.memoryControlRevision ?? memoryControlRevision) < memoryControlRevision &&
            (projections?.agentPreset == null || projections?.agentPreset == characterPresetId)) {
          var moved = false;
          try {
            moved = await conn.client.rebindCompanionPhoneMemory(
              sessionId: existing.sessionId,
              archiveId: memoryArchiveId,
              controlRevision: memoryControlRevision,
              historyAfterSeq: memoryHistoryAfterSeq,
              ifOwned: true,
            );
          } on DshRemoteException {
            // Refused: a clean session below, as on a Host without this route.
          } on DshProtocolException {
            // Unconfirmed: the same.
          }
          checkCurrent();
          // A model observed while the Host answered is in the latest binding.
          final latest = state[key];
          if (moved) {
            await restoreExistingIfArchived();
            return await save(
              (latest?.sessionId == existing.sessionId ? latest! : existing)._movedOn(memoryControlRevision),
            );
          }
        }
        if (requireSessionId != null) throw retired;
        // The old room is archived only once the new binding is saved below:
        // archiving first and then failing to create leaves the still-bound
        // room archived and invisible from every entry.
      }

      final sessions = owner.read(sessionsProvider.notifier);
      final id = await sessions.createForConnection(conn, autoApprove: false, isCurrent: current);
      checkCurrent();
      final model = projections?.nextModel ?? existing?.model;
      CharacterBinding binding(bool selected) => CharacterBinding(
        id,
        inlinePersona: !selected,
        model: model,
        memoryArchiveId: memoryArchiveId,
        memoryControlRevision: memoryControlRevision,
        memoryHistoryAfterSeq: memoryHistoryAfterSeq,
        phoneScreenAfterSeq: screenAfterSeq,
        earlierPhoneScreenIds: earlier,
      );
      final CharacterBinding savedBinding;
      try {
        final selected = await _selectPreset(conn.client, id, checkCurrent);
        checkCurrent();
        if (selected) await restoreModel(id, model);
        savedBinding = await save(binding(selected), created: true);
      } on DshException {
        // Creation succeeded. A transient selection failure may already have
        // applied; next visit negotiates this id, including its original model.
        if (current()) {
          await save(binding(false), created: true);
          try {
            await archiveExisting();
          } on DshException {
            // Keep the original setup failure after saving the partial room.
          }
        }
        rethrow;
      }
      // A retired creation leaves the original room usable. Archive only after
      // saving; an archive failure must not retry or downgrade this binding
      // (the old room then stays findable instead of vanishing).
      try {
        await archiveExisting();
      } on DshClosedException {
        rethrow;
      } on DshException {
        // The new binding stands even if archiving the replaced room fails.
      }
      return savedBinding;
    } finally {
      if (identical(_pending[slot], release.future)) _pending.remove(slot);
      release.complete();
    }
  }

  Future<bool> _selectPreset(DshClient client, String id, void Function() checkCurrent) async {
    try {
      final presets = await client.listAgentPresets();
      checkCurrent();
      if (!presets.any((p) => p.id == characterPresetId && p.broken == null)) return false;
      return await client.selectAgentPreset(id, characterPresetId) == characterPresetId;
    } on DshRemoteException catch (error) {
      if (error.code == 'gateway/method-not-found' || error.code == 'gateway/not-found') return false;
      rethrow;
    }
  }

  /// Keep the last host-observed selection for a session later deleted on
  /// that host. A reconnect or a stale listener cannot change another slot.
  Future<void> rememberModel(HostRef host, String? role, String id, ModelSelection model) async {
    final key = _bindingKey(host, role);
    final old = state[key];
    if (old == null ||
        old.sessionId != id ||
        old.inlinePersona ||
        old.model?.provider == model.provider &&
            old.model?.model == model.model &&
            old.model?.reasoningEffort == model.reasoningEffort) {
      return;
    }
    state = {
      ...state,
      key: CharacterBinding(
        id,
        model: model,
        memoryArchiveId: old.memoryArchiveId,
        memoryControlRevision: old.memoryControlRevision,
        memoryHistoryAfterSeq: old.memoryHistoryAfterSeq,
        phoneScreenAfterSeq: old.phoneScreenAfterSeq,
        earlierPhoneScreenIds: old.earlierPhoneScreenIds,
        hadSharedScreenRoom: old.hadSharedScreenRoom,
      ),
    };
    try {
      await _save();
    } on DshClosedException {
      // The live session listener was disposed while preferences were opening.
    }
  }

  /// Retires pending session checks without discarding the selected model.
  void retirePending() {
    _ownershipEpoch++;
  }

  /// Starts over on the active host: the next message opens a new conversation.
  Future<void> forget() => _forget(bundledCharacterKey);

  Future<void> forgetCharacter(String? sourceKey) => sourceKey == bundledCharacterKey ? forget() : _forget(sourceKey);

  Future<void> _forget(String? sourceKey) async {
    final key = _bindingKey(ref.read(activeHostProvider), sourceKey);
    _ownershipEpoch++;
    await _loaded;
    if (!ref.mounted) return;
    final before = state;
    final old = before[key];
    final cleared = _retireScreenBinding(key, sourceKey);
    state = cleared;
    // Nothing moved: this visit keeps the room a cold start would find. Every
    // binding write publishes a new map, so a later one since then stands.
    void restore() {
      if (old != null && ref.mounted && identical(state, cleared)) state = before;
    }

    final bool saved;
    try {
      saved = await _save();
    } on Object {
      restore();
      rethrow;
    }
    if (saved) return;
    restore();
    throw StateError('companion session binding was not saved');
  }

  /// Phone memory controls cover every host, not only the one now connected.
  /// The old transcripts stay visible on their hosts, but are never continued.
  Future<void> forgetAll() async {
    _ownershipEpoch++;
    _bindingsEpoch++;
    state = const {};
    await _save();
  }
}

final characterSessionsProvider = NotifierProvider<CharacterSessions, Map<String, CharacterBinding>>(
  CharacterSessions.new,
);

final characterChatIdProvider = Provider.family<String?, String?>(
  (ref, sourceKey) =>
      ref.watch(characterSessionsProvider)[_bindingKey(ref.watch(activeHostProvider), sourceKey)]?.sessionId,
);

/// Whether a conversation is a character's: it stays out of the chat drawer,
/// and its replies aren't "task finished" alerts.
final characterSessionFilterProvider = Provider<bool Function(HostRef host, String sessionId)>((ref) {
  final bindings = ref.watch(characterSessionsProvider);
  return (host, sessionId) => bindings.entries.any(
    (entry) =>
        entry.value.sessionId == sessionId &&
        (entry.key == _hostKey(host) || entry.key.startsWith(_characterPrefix(host))),
  );
});

/// Full-mode character sessions on this phone's own engine, while it is the
/// active host. Native lets exactly these operate the phone with the switch
/// off: the person asking is the go-ahead. A computer's sessions never get it.
final characterLocalSessionIdsProvider = Provider<Set<String>>((ref) {
  if (ref.watch(activeHostProvider) != HostRef.local) return const {};
  final prefix = _characterPrefix(HostRef.local);
  return {
    for (final MapEntry(:key, :value) in ref.watch(characterSessionsProvider).entries)
      if ((key == _hostKey(HostRef.local) || key.startsWith(prefix)) && value.full && !value.inlinePersona)
        value.sessionId,
  };
});

/// Watched by the app: keeps native's copy of [characterLocalSessionIdsProvider].
final characterPhoneSessionsBridgeProvider = Provider<void>((ref) {
  ref.listen(characterLocalSessionIdsProvider, (previous, next) {
    if (previous == null || !setEquals(previous, next)) {
      unawaited(ref.read(phoneChannelProvider).setCharacterSessions(next));
    }
  }, fireImmediately: true);
});

const _nameKey = 'companion_name';

/// The name the person gave the character; null for the pack's own.
class CharacterNameSetting extends Notifier<String?> {
  Future<void>? _loading;
  Future<void> get ready => _loading ?? Future<void>.value();

  @override
  String? build() {
    _loading = _load();
    return null;
  }

  Future<void> _load() async {
    // The drawer reads the name too, on every screen: no stored name is
    // just the pack's own, never an error there.
    final SharedPreferences prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } on Object {
      return;
    }
    final saved = prefs.getString(_nameKey)?.trim();
    if (saved != null && saved.isNotEmpty && ref.mounted && state == null) state = saved;
  }

  /// [name] from now on; null or blank goes back to the pack's own.
  Future<void> set(String? name) async {
    await setWithResult(name);
  }

  /// Reports the platform's result so callers can check the save landed.
  Future<bool> setWithResult(String? name) async {
    final trimmed = name?.trim();
    final next = trimmed == null || trimmed.isEmpty ? null : trimmed;
    state = next;
    final prefs = await SharedPreferences.getInstance();
    return next == null ? prefs.remove(_nameKey) : prefs.setString(_nameKey, next);
  }
}

final characterNameProvider = NotifierProvider<CharacterNameSetting, String?>(CharacterNameSetting.new);
