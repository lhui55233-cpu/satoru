// Owns the local page for the second renderer of the existing PetOverlay.
// The native owner decides visibility, gestures and retry/fallback. Pixel
// selection does not resolve a pack, open a socket or allocate a WebView.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../l10n/l10n.dart';
import 'character_pack.dart';
import 'character_residency.dart';
import 'character_server.dart';
import 'overlay_channel.dart';
import 'pet_prefs.dart';

@immutable
class CharacterFloatOptions {
  const CharacterFloatOptions({this.enabled = false, this.zoom = 0.9, this.y = 0});

  final bool enabled;
  final double zoom;
  final double y;

  Map<String, String> get query => {
    'mode': 'float',
    'dpr': '3',
    'maxTexture': '2048',
    'maskSize': '512',
    'antialias': '0',
    'floatZoom': '$zoom',
    'floatY': '$y',
  };

  @override
  bool operator ==(Object other) =>
      other is CharacterFloatOptions && other.enabled == enabled && other.zoom == zoom && other.y == y;
  @override
  int get hashCode => Object.hash(enabled, zoom, y);
}

@immutable
class CharacterFloatState {
  const CharacterFloatState({this.loading = false, this.configured = false, this.problem});
  final bool loading;

  /// The native owner accepted the page; this is not proof of a rendered frame.
  final bool configured;
  final String? problem;
}

/// A page capability and its cleanup. Tests replace the socket boundary, not
/// the generation/ownership logic. Never put [page] in logs or diagnostics.
class CharacterFloatPage {
  const CharacterFloatPage(this.page, this.close);
  final Uri page;
  final Future<void> Function() close;
}

typedef CharacterFloatConfigure = Future<void> Function(Uri? page);
typedef CharacterFloatStart = Future<CharacterFloatPage> Function(
  CharacterPackStore store,
  CharacterFloatOptions options,
);

class CharacterFloatSession {
  CharacterFloatSession({
    required this.loadStore,
    required this.startPage,
    required this.configure,
    required this.changed,
  });

  final Future<CharacterPackStore> Function() loadStore;
  final CharacterFloatStart startPage;
  final CharacterFloatConfigure configure;
  final void Function(CharacterFloatState) changed;
  CharacterFloatOptions _options = const CharacterFloatOptions();
  Future<CharacterPackStore>? _storeFuture;
  CharacterPackStore? _store;
  StreamSubscription<int>? _revisions;
  void Function()? _unhook;
  CharacterFloatPage? _page;
  final _closingPages = <CharacterFloatPage>{};
  Future<void> _nativeQueue = Future.value();
  Future<void> _stopQueue = Future.value();
  bool _nativeSent = false;
  bool _closed = false;
  int _generation = 0;

  Future<void> select(CharacterFloatOptions options) async {
    if (_closed || options == _options) return;
    _options = options;
    await _refresh();
  }

  /// The same choice on a new page: the native owner counts faults per page,
  /// so one that fell back to pixels tries again.
  Future<void> retry() async {
    if (!_closed && _options.enabled) await _refresh();
  }

  bool _current(int generation, [int? revision]) =>
      !_closed && _generation == generation && (revision == null || _store?.revision == revision);

  void _publish(CharacterFloatState value) {
    if (!_closed) changed(value);
  }

  Future<void> _native(Future<void> Function() action) {
    final run = _nativeQueue.then((_) => action());
    _nativeQueue = run.then((_) {}, onError: (Object _) {});
    return run;
  }

  Future<CharacterPackStore> _ensureStore() async {
    final pending = _storeFuture ??= loadStore();
    final CharacterPackStore store;
    try {
      store = await pending;
    } on Object {
      if (identical(_storeFuture, pending)) _storeFuture = null;
      rethrow;
    }
    if (!_closed && _store == null) {
      _store = store;
      _unhook = store.beforeChanges(() async {
        ++_generation; // Invalidate checks and server starts before directory mutation.
        await _stopReaders(); // Never await a store operation from this hook.
      });
      _revisions = store.revisions.listen((_) {
        if (!_closed && _options.enabled) unawaited(_refresh());
      });
    }
    return store;
  }

  Future<void> _stopReaders() {
    // The revision event and the mutation hook can both request cleanup.
    // A later caller must also await the first caller's server handlers.
    final run = _stopQueue.then((_) => _stopNow());
    _stopQueue = run.then((_) {}, onError: (Object _) {});
    return run;
  }

  Future<void> _stopNow() async {
    final page = _page;
    _page = null;
    if (page != null) _closingPages.add(page);
    try {
      await _native(() async {
        if (!_nativeSent) return;
        await configure(null); // Native closes its WebView synchronously before replying.
        _nativeSent = false;
      });
    } finally {
      await Future.wait([for (final pending in List.of(_closingPages)) _closePage(pending)]);
    }
  }

  Future<void> _closePage(CharacterFloatPage page) async {
    _closingPages.add(page);
    await page.close();
    _closingPages.remove(page);
  }

  Future<void> _refresh() async {
    final generation = ++_generation;
    final options = _options;
    if (options.enabled) _publish(const CharacterFloatState(loading: true));
    try {
      await _stopReaders();
      if (!_current(generation)) return;
      if (!options.enabled) {
        _publish(const CharacterFloatState());
        return;
      }
      final store = await _ensureStore();
      if (!_current(generation)) return;
      final revision = store.revision;
      final problem = await store.unavailableReason();
      if (!_current(generation, revision)) return;
      if (problem != null) {
        _publish(CharacterFloatState(problem: problem));
        return;
      }
      final page = await startPage(store, options);
      if (!_current(generation, revision)) {
        await _closePage(page);
        return;
      }
      _page = page; // Publish ownership before awaiting the native acknowledgement.
      await _native(() async {
        if (!_current(generation, revision) || !identical(_page, page)) return;
        _nativeSent = true; // A lost reply does not prove native rejected the page.
        try {
          await configure(page.page);
        } on MissingPluginException {
          _nativeSent = false; // This method was not dispatched to a native owner.
          rethrow;
        }
      });
      if (_current(generation, revision) && identical(_page, page)) {
        _publish(const CharacterFloatState(configured: true));
      }
    } on Object catch (error) {
      if (!_current(generation)) return;
      try {
        await _stopReaders();
      } on Object {
        /* Keep the primary stable error. */
      }
      if (_current(generation)) {
        _publish(
          CharacterFloatState(
            problem: switch (error) {
              MissingPluginException() => 'companion_native_unavailable',
              PlatformException() => 'companion_channel_failed',
              FileSystemException() => 'companion_storage',
              SocketException() => 'companion_server_failed',
              _ => 'companion_unavailable',
            },
          ),
        );
      }
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    ++_generation;
    await _revisions?.cancel();
    await _stopReaders();
    _unhook?.call();
    _unhook = null;
  }
}

/// Same-root stores share mutation hooks. Keep the factory, not a failed
/// Future: reopening settings or explicitly reselecting can retry storage.
final characterFloatStoreProvider = Provider<Future<CharacterPackStore> Function()>(
  (ref) =>
      () async => CharacterPackStore(Directory('${(await getApplicationSupportDirectory()).path}/companion')),
);

/// Her pack's own name, for places outside her room (the drawer); null with
/// no pack. The room refreshes it whenever her pack changes.
final characterPackNameProvider = FutureProvider.autoDispose<String?>((ref) async {
  try {
    final store = await ref.watch(characterFloatStoreProvider)();
    // A pack installed or removed anywhere (the room, the workshop) renames her.
    if (ref.mounted) {
      final changes = store.revisions.listen((_) => ref.invalidateSelf());
      ref.onDispose(changes.cancel);
    }
    return (await store.character()).name;
  } on Object {
    return null;
  }
});

/// Subscribe before checking; a late check from a replaced/removed pack is
/// never offered as an enabled choice. Opening settings does not download.
final characterFloatAvailabilityProvider = StreamProvider.autoDispose<String?>((ref) async* {
  final store = await ref.watch(characterFloatStoreProvider)();
  if (!ref.mounted) return;
  final events = StreamController<int>();
  final subscription = store.revisions.listen(events.add);
  ref.onDispose(() {
    unawaited(subscription.cancel());
    unawaited(events.close());
  });
  events.add(store.revision);
  int? checked;
  await for (final _ in events.stream) {
    final revision = store.revision;
    if (checked == revision) continue;
    final reason = await store.unavailableReason();
    if (!ref.mounted) return;
    if (store.revision != revision) continue;
    checked = revision;
    yield reason;
  }
});

/// One controller survives ordinary preference/status changes. Rebuilding it
/// per selection would let an old asynchronous close clear a newer page.
final characterFloatProvider = NotifierProvider<CharacterFloatController, CharacterFloatState>(
  CharacterFloatController.new,
);

class CharacterFloatController extends Notifier<CharacterFloatState> {
  late CharacterFloatSession _session;

  /// See [CharacterFloatSession.retry].
  Future<void> retry() => _session.retry();

  @override
  CharacterFloatState build() {
    final channel = ref.read(petOverlayChannelProvider);
    final session = _session = CharacterFloatSession(
      loadStore: () => ref.read(characterFloatStoreProvider)(),
      startPage: (store, options) async {
        final server = await CharacterServer.start(rootBundle, store.pack);
        return CharacterFloatPage(server.pageUrl(query: options.query), server.close);
      },
      configure: (page) async {
        await channel.configureCharacter(page: page, notice: page == null ? null : appL10n.botsPetOverlayFallback);
      },
      changed: (value) {
        if (ref.mounted) state = value;
      },
    );
    ref.onDispose(() => unawaited(session.close().catchError((Object _) {})));
    void update() {
      // Provider listeners can run during widget build; publish after it.
      scheduleMicrotask(() {
        if (!ref.mounted) return;
        final prefs = ref.read(petPrefsProvider);
        final overlay = ref.read(petOverlayProvider);
        final resident = ref.read(characterResidencyProvider).enabled;
        unawaited(
          session.select(
            CharacterFloatOptions(
              enabled:
                  !overlay.ios &&
                  prefs.loaded &&
                  (resident || prefs.enabled) &&
                  prefs.overlayRenderer == PetOverlayRenderer.character &&
                  overlay.working,
              zoom: prefs.floatZoom,
              y: prefs.floatY,
            ),
          ),
        );
      });
    }

    ref.listen(petPrefsProvider, (_, _) => update());
    ref.listen(characterResidencyProvider.select((value) => value.enabled), (_, _) => update());
    ref.listen(petOverlayProvider.select((value) => value.working), (_, _) => update());
    update();
    return const CharacterFloatState();
  }
}
